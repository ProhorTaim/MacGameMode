import Foundation
import AppKit
import Darwin

// MARK: - Динамическое завершение самых прожорливых процессов (топ по памяти)

/// Что нельзя трогать при добивании «топ прожорливых»: процессы запускаемой/работающей
/// игры (они и их потомки) и файлы внутри её бандла.
struct HogProtection {
    var pids: Set<Int32> = []
    var pathPrefixes: [String] = []
}

extension GameModeEngine {

    struct HogCandidate {
        let pid: Int32
        let name: String
        let path: String
        let rssKB: Int
    }

    /// Процессы, которые нельзя трогать, даже если они попали в топ по памяти:
    /// инфраструктура входа в сессию, окна, буфер обмена, права доступа и т.п.
    static let protectedHogNames: Set<String> = [
        "loginwindow", "WindowServer", "launchd", "Dock", "com.apple.dock.extra", "DockHelper",
        "Finder", "SystemUIServer",
        "ControlCenter", "MenuBarAgent", "NotificationCenter", "WindowManager",
        "Siri", "Siri AI", "chronod", "WallpaperAgent",
        "tccd", "lsd", "cfprefsd", "distnoted", "pboard", "pbs", "SecurityAgent",
        "CoreServicesUIAgent", "UserNotificationCenter", "universalaccessd", "universalAccessAuthWarn",
        "opendirectoryd", "runningboardd", "talagent", "talagentd", "logind", "PowerUIAgent",
        "System Events", "Watchdog",
        // Ввод, раскладка, звук, Bluetooth и авторизация — нужны и в игре.
        "TextInputSwitcher", "TextInputMenuAgent", "keyboardservicesd", "AudioComponentRegistrar",
        "coreaudiod", "audioaccessoryd", "bluetoothuserd", "BTLEServerAgent",
        "coreautha", "coreauthd", "lockoutagent", "containermanagerd", "filevaultd",
        // Сеть, сертификаты, геймпады, компилятор шейдеров Metal, вспомогательные службы окон.
        "trustd", "secd", "neagent", "networkserviceproxy", "gamecontrolleragentd",
        "MTLCompilerService", "AccessibilityUIServer", "AXVisualSupportAgent", "ViewBridgeAuxiliary",
        // Локальное обнаружение устройств и Continuity: после kill/перезапуска эти службы
        // могут показать системный запрос «Разрешить … находить устройства в локальной сети?»
        // (в диалоге они отображаются как «unknown»), поэтому не трогаем их и в топ-N.
        "rapportd", "AMPDeviceDiscoveryAgent", "SidecarRelay", "ContinuityCaptureAgent",
        "CMFSyncAgent", "familycircled"
    ]

    /// Повторно добиваем вернувшийся прожорливый процесс или фонового агента, только если он
    /// уже «наел» 50 МБ, и не больше 3 раз за сессию на каждый путь — чтобы не устраивать
    /// бесконечную гонку с launchd. Порог 50 МБ, а не 20: мелкие фоновые демоны после kill
    /// часто перезапускаются по первому же запросу клиента, и охота за ними на 20 МБ даёт
    /// сотни лишних kill'ов без реальной экономии памяти.
    static let hogRekillThresholdKB = 50 * 1024
    static let hogRekillMaxAttempts = 3

    /// Системные пути: их процессы-помощники можно динамически завершать.
    func isSystemExecutablePath(_ path: String) -> Bool {
        let prefixes = ["/System/", "/usr/", "/bin/", "/sbin/", "/Library/Apple/"]
        // Внутри /System/Applications тоже лежит системное (Safari и т.п.), но обычные приложения
        // всё равно отсекаются по activationPolicy == .regular.
        return prefixes.contains { path.hasPrefix($0) }
    }

    func procBSDInfo(of pid: Int32) -> proc_bsdinfo? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        let r = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size)
        guard r == size else { return nil }
        return info
    }

    /// Собственный процесс и все его предки — их не трогаем никогда.
    func ancestorPids() -> Set<Int32> {
        var result: Set<Int32> = [getpid()]
        var current = getpid()
        for _ in 0..<64 {
            guard let info = procBSDInfo(of: current), info.pbi_ppid > 1 else { break }
            let parent = Int32(info.pbi_ppid)
            if result.contains(parent) { break }
            result.insert(parent)
            current = parent
        }
        return result
    }

    /// Является ли pid потомком одного из roots (по цепочке ppid).
    func isDescendant(_ pid: Int32, of roots: Set<Int32>) -> Bool {
        guard !roots.isEmpty else { return false }
        var current = pid
        for _ in 0..<64 {
            if roots.contains(current) { return true }
            guard let info = procBSDInfo(of: current), info.pbi_ppid > 1 else { return false }
            current = Int32(info.pbi_ppid)
        }
        return false
    }

    /// Можно ли процесс считать «прожорливым» кандидатом на завершение.
    func isHogProtected(pid: Int32, path: String, config: GameModeConfig, state: GameModeState, protection: HogProtection = HogProtection()) -> Bool {
        let name = (path as NSString).lastPathComponent
        if pid <= 1 { return true }
        if ancestorPids().contains(pid) { return true }
        // Игра (запущенная или уже работающая) и её дочерние процессы неприкосновенны.
        if protection.pids.contains(pid) || isDescendant(pid, of: protection.pids) { return true }
        for prefix in protection.pathPrefixes where !prefix.isEmpty {
            let base = prefix.hasSuffix("/") ? String(prefix.dropLast()) : prefix
            if path == base || path.hasPrefix(base + "/") { return true }
        }
        if name == "GameMode" || name.lowercased().hasPrefix("gamemode") || path.contains("GameMode.app/") { return true }
        if Self.protectedHogNames.contains(name) { return true }
        if isKillableExtension(path) { return true }
        // Помощники сторонних приложений (внутри .app-бандла, например Mac Mouse Fix Helper)
        // не трогаем: их закрывает/перезапускает само приложение, а не наш «топ прожорливых».
        if path.contains(".app/Contents/") && !isSystemExecutablePath(path) { return true }

        // Замороженные нами агенты и их процессы — не трогаем (иначе launchd поднимет их заново).
        for item in state.frozen where item.pid == pid || item.program == path { return true }

        // Пользовательские исключения: по bundle id, имени приложения или имени процесса/помощника.
        if let app = NSRunningApplication(processIdentifier: pid) {
            let bundleID = app.bundleIdentifier ?? ""
            if !bundleID.isEmpty && config.keepBundleIDs.contains(bundleID) { return true }
            // Обычные (regular) приложения закрываются отдельным шагом quitApps — здесь их не трогаем,
            // чтобы не убивать их в обход quitApps=false и не ломать их помощников.
            if app.activationPolicy == .regular { return true }
            let appName = app.localizedName ?? ""
            let bundleFile = app.bundleURL?.lastPathComponent ?? ""
            let base = app.bundleURL?.deletingPathExtension().lastPathComponent ?? ""
            for keep in config.keepAppNames where !keep.isEmpty {
                if keep.caseInsensitiveCompare(appName) == .orderedSame
                    || keep.caseInsensitiveCompare(bundleFile) == .orderedSame
                    || keep.caseInsensitiveCompare(base) == .orderedSame { return true }
            }
        }
        let lowerName = name.lowercased()
        for keep in config.keepAppNames where !keep.isEmpty {
            if lowerName.contains(keep.lowercased()) { return true }
        }
        return false
    }

    /// Программы, занятые KeepAlive-заданиями launchd (включая пользовательские LaunchAgents).
    /// Их убивать бессмысленно: launchd поднимет процесс заново, а часть из них — системные
    /// службы (iCloud, ввод, звук и т.п.), которые нужны и во время игры.
    func keepAlivePrograms() -> Set<String> {
        let dirs = [
            "/System/Library/LaunchAgents",
            "/Library/LaunchAgents",
            (NSHomeDirectory() as NSString).appendingPathComponent("Library/LaunchAgents")
        ]
        var result = Set<String>()
        for dir in dirs {
            guard let files = try? fm.contentsOfDirectory(atPath: dir) else { continue }
            for file in files where file.hasSuffix(".plist") {
                let full = dir + "/" + file
                guard let dict = plistDict(full), dict["KeepAlive"] != nil,
                      let program = programPath(fromPlist: full) else { continue }
                result.insert(program)
            }
        }
        return result
    }

    /// Топ-N процессов текущего пользователя по памяти (RSS), которые можно завершить.
    func topHogCandidates(config: GameModeConfig, state: GameModeState, limit: Int, protection: HogProtection = HogProtection()) -> [HogCandidate] {
        guard limit > 0 else { return [] }
        let myUID = getuid()
        let ancestors = ancestorPids()
        let keepAlive = keepAlivePrograms()
        // Программы, уже убитые шагом фоновых агентов: не тратим на них места в топ-N,
        // их повторные запуски и так добивает watchdog (enforceTopHogs).
        var alreadyKilled = Set<String>()
        for agent in state.killedAgents {
            if let program = agent.program, !program.isEmpty {
                alreadyKilled.insert(program)
            } else if !agent.plistPath.isEmpty, let program = programPath(fromPlist: agent.plistPath) {
                alreadyKilled.insert(program)
            }
        }
        var result: [HogCandidate] = []
        for pid in allPids() where pid > 1 && !ancestors.contains(pid) {
            guard let info = procBSDInfo(of: pid), info.pbi_uid == myUID else { continue }
            // SSTOP (4) и SZOMB (5) пропускаем.
            if info.pbi_status == 4 || info.pbi_status == 5 { continue }
            guard let path = executablePath(of: pid) else { continue }
            if keepAlive.contains(path) || alreadyKilled.contains(path) { continue }
            let rss = rssKB(of: pid)
            if rss <= 0 { continue }
            if isHogProtected(pid: pid, path: path, config: config, state: state, protection: protection) { continue }
            let name = (path as NSString).lastPathComponent
            result.append(HogCandidate(pid: pid, name: name, path: path, rssKB: rss))
        }
        result.sort { $0.rssKB > $1.rssKB }
        return Array(result.prefix(limit))
    }

    /// Завершает топ-N самых прожорливых процессов (SIGTERM, затем SIGKILL).
    func killTopHogs(state: inout GameModeState, config: GameModeConfig, protection: HogProtection = HogProtection()) -> (count: Int, rssKB: Int) {
        let candidates = topHogCandidates(config: config, state: state, limit: config.topHogsCount, protection: protection)
        guard !candidates.isEmpty else {
            log("топ-прожорливых: подходящих процессов нет")
            return (0, 0)
        }
        var killed: [KilledHog] = []
        var totalKB = 0
        for c in candidates {
            guard kill(c.pid, SIGTERM) == 0 else { continue }
            let deadline = Date().addingTimeInterval(0.2)
            while Date() < deadline && isAlive(c.pid, path: c.path) { usleep(20_000) }
            if isAlive(c.pid, path: c.path) { _ = kill(c.pid, SIGKILL) }
            usleep(10_000)
            killed.append(KilledHog(name: c.name, path: c.path, pid: c.pid, rssKB: c.rssKB))
            totalKB += c.rssKB
            log("добит прожорливый процесс: \(c.name) (pid \(c.pid), ~\(c.rssKB / 1024) МБ)")
        }
        state.topHogs = killed
        return (killed.count, totalKB)
    }

    /// Watchdog: если убитый прожорливый процесс или фоновый агент (например, siriactionsd,
    /// перезапускаемый launchd по LaunchEvents при смене состояния приложений) вернулся и снова
    /// набрал память — добиваем его ещё раз. Возвращает true, если были изменения.
    func enforceTopHogs(state: inout GameModeState) -> Bool {
        guard !state.topHogs.isEmpty || !state.killedAgents.isEmpty else { return false }
        var watch: [(name: String, path: String)] = []
        var seen = Set<String>()
        for hog in state.topHogs where seen.insert(hog.path).inserted {
            watch.append((hog.name, hog.path))
        }
        // Фоновые агенты, убитые при входе: часть из них launchd перезапускает по событиям
        // (закрытие/открытие приложений, запуск игры) — возвращаем их в «чёрный список», пока режим активен.
        let frozenPrograms = Set(state.frozen.map { $0.program })
        for agent in state.killedAgents {
            let program: String?
            if let saved = agent.program, !saved.isEmpty {
                program = saved
            } else if !agent.plistPath.isEmpty {
                program = programPath(fromPlist: agent.plistPath)
            } else {
                program = nil
            }
            guard let program, !frozenPrograms.contains(program),
                  seen.insert(program).inserted else { continue }
            watch.append(((program as NSString).lastPathComponent, program))
        }
        guard !watch.isEmpty else { return false }

        var changed = false
        let me = getpid()
        for entry in watch {
            let attempts = hogRekillCounts[entry.path] ?? 0
            if attempts >= Self.hogRekillMaxAttempts { continue }
            for pid in pids(withPath: entry.path) where pid != me {
                let kb = rssKB(of: pid)
                guard kb >= Self.hogRekillThresholdKB else { continue }
                guard (hogRekillCounts[entry.path] ?? 0) < Self.hogRekillMaxAttempts else { break }
                _ = kill(pid, SIGTERM)
                usleep(25_000)
                if isAlive(pid, path: entry.path) { _ = kill(pid, SIGKILL) }
                hogRekillCounts[entry.path, default: 0] += 1
                state.hogsRekilled += 1
                changed = true
                log("watchdog: повторно добит \(entry.name) (pid \(pid), ~\(kb / 1024) МБ)")
            }
        }
        return changed
    }
}
