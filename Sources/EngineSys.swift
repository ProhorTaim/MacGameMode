import Foundation
import Darwin

// MARK: - Системные helper-функции (процессы, plist, launchctl, defaults)

extension GameModeEngine {

    // MARK: Процессы

    func allPids() -> [Int32] {
        let n = proc_listallpids(nil, 0)
        guard n > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(n) + 64)
        let got = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        guard got > 0 else { return [] }
        return Array(pids.prefix(Int(got)))
    }

    func executablePath(of pid: Int32) -> String? {
        var buf = [CChar](repeating: 0, count: 4096)
        let n = proc_pidpath(pid, &buf, UInt32(buf.count))
        guard n > 0 else { return nil }
        return String(cString: buf)
    }

    func pids(withPath path: String) -> [Int32] {
        let me = getpid()
        var result: [Int32] = []
        for pid in allPids() where pid != me {
            if executablePath(of: pid) == path { result.append(pid) }
        }
        return result
    }

    func rssKB(of pid: Int32) -> Int {
        var info = proc_taskinfo()
        let size = Int32(MemoryLayout<proc_taskinfo>.size)
        let r = proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &info, size)
        guard r == size else { return 0 }
        return Int(info.pti_resident_size / 1024)
    }

    func isAlive(_ pid: Int32, path: String? = nil) -> Bool {
        guard kill(pid, 0) == 0 else { return false }
        if let path { return executablePath(of: pid) == path }
        return true
    }

    // MARK: Запуск утилит

    func run(_ launchPath: String, _ args: [String]) -> RunResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: launchPath)
        process.arguments = args
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        process.standardInput = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return RunResult(status: -1, out: "", err: "\(error)")
        }
        let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return RunResult(
            status: process.terminationStatus,
            out: String(decoding: outData, as: UTF8.self),
            err: String(decoding: errData, as: UTF8.self)
        )
    }

    // MARK: launchctl / plist

    func jobPid(_ label: String) -> Int32? {
        let r = run("/bin/launchctl", ["print", "gui/\(uid)/\(label)"])
        guard r.status == 0 else { return nil }
        for rawLine in r.out.split(separator: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("pid = "), let value = Int32(line.dropFirst("pid = ".count)) {
                return value
            }
        }
        return nil
    }

    func plistDict(_ path: String) -> [String: Any]? {
        guard let data = fm.contents(atPath: path),
              let obj = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)
        else { return nil }
        return obj as? [String: Any]
    }

    func programPath(fromPlist path: String) -> String? {
        guard let dict = plistDict(path) else { return nil }
        if let program = dict["Program"] as? String { return program }
        if let args = dict["ProgramArguments"] as? [String], let first = args.first { return first }
        return nil
    }

    func title(for label: String) -> String {
        switch label {
        case "com.apple.Dock.agent": return "Dock"
        case "com.apple.Finder": return "Finder и рабочий стол"
        case "com.apple.WindowManager.agent": return "WindowManager"
        case "com.apple.controlcenter": return "Пункт управления"
        case "com.apple.MenuBarAgent": return "Строка меню"
        case "com.apple.SystemUIServer.agent": return "SystemUIServer"
        case "com.apple.notificationcenterui.agent": return "Центр уведомлений"
        case "com.apple.campo": return "Siri AI"
        case "com.apple.Siri.agent": return "Siri"
        case "com.apple.chronod": return "Виджеты (chronod)"
        case "com.apple.wallpaper.agent": return "Обои (WallpaperAgent)"
        default: return label
        }
    }

    // MARK: Расширения виджетов / обоев и helper'ы Dock

    func isKillableExtension(_ path: String) -> Bool {
        let base = (path as NSString).lastPathComponent
        if path.contains(".appex/") && (path.contains("Widget") || path.contains("Wallpaper")) { return true }
        if base.hasPrefix("WidgetRenderer") { return true }
        // Dock и его XPC-помощников (com.apple.dock.extra, DockHelper) не трогаем:
        // Dock в режиме остаётся жив (нужен для полноэкранного режима) и сам поднимает
        // helper заново через ~10 с, поэтому его убийство превращалось в бесконечный
        // цикл «watchdog убил → Dock перезапустил».
        return false
    }

    /// Убивает процессы-расширения (виджеты, обои, рендереры, helper'ы Dock).
    /// Родители (chronod, wallpaper.agent) к этому моменту заморожены, поэтому
    /// перезапустить убитые расширения никто не может — память реально освобождается.
    func killExtensionProcesses() -> (count: Int, rssKB: Int) {
        let me = getpid()
        var count = 0
        var totalKB = 0
        for pid in allPids() where pid != me {
            guard let path = executablePath(of: pid), isKillableExtension(path) else { continue }
            let kb = rssKB(of: pid)
            if kill(pid, SIGKILL) == 0 {
                count += 1
                totalKB += kb
            }
        }
        return (count, totalKB)
    }

    // MARK: Карантин одного агента: kill → поймать перезапуск → SIGSTOP

    /// Убивает процесс(ы) задания и ловит новый экземпляр, который поднимает launchd,
    /// сразу отправляя ему SIGSTOP. Такой «замороженный эмбрион» не жрёт CPU и почти не занимает память.
    func quarantine(_ label: String, plistPath: String, program explicitProgram: String? = nil, title explicitTitle: String? = nil, timeout: TimeInterval = 2.5) -> FrozenItem? {
        guard let program = explicitProgram ?? programPath(fromPlist: plistPath) else { return nil }
        let me = getpid()

        let initial = allPids()
        let seen = Set(initial)
        let oldPids = initial.filter { $0 != me && executablePath(of: $0) == program }
        let beforeKB = oldPids.reduce(0) { $0 + rssKB(of: $1) }

        // Если по пути процесса никого нет, но задание всё же запущено — добиваем по pid из launchctl.
        var extraPid: Int32? = nil
        if oldPids.isEmpty, let jp = jobPid(label), jp != me { extraPid = jp }

        for pid in oldPids { _ = kill(pid, SIGKILL) }
        if let jp = extraPid { _ = kill(jp, SIGKILL) }

        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            for pid in allPids() where pid != me && !seen.contains(pid) {
                guard executablePath(of: pid) == program else { continue }
                // Новый экземпляр: сразу SIGSTOP, затем подтверждаем, что процесс тот же и жив.
                guard kill(pid, SIGSTOP) == 0 else { continue }
                usleep(12_000)
                if executablePath(of: pid) == program, kill(pid, SIGSTOP) == 0 {
                    let afterKB = rssKB(of: pid)
                    let item = FrozenItem(
                        label: label,
                        title: explicitTitle ?? title(for: label),
                        pid: pid,
                        program: program,
                        plistPath: plistPath,
                        rssBeforeKB: beforeKB,
                        rssAfterKB: afterKB
                    )
                    log("заморожен \(label): pid \(pid), \(beforeKB / 1024) → \(afterKB / 1024) МБ")
                    return item
                }
            }
            usleep(4_000)
        }
        log("не удалось поймать перезапуск \(label)")
        return nil
    }

    // MARK: Фоновые агенты и XPC-помощники (только не-KeepAlive — перезапустятся по требованию)

    /// Убивает фоновые демоны и XPC-помощники из проверенных списков
    /// `backgroundAgentLabels` и `backgroundXPCHelperNames`.
    /// - KeepAlive-задания не трогаем: launchd тут же поднимет их заново.
    /// - Не трогаем программу, которая обслуживает хотя бы одно KeepAlive-задание.
    /// - Каждый pid проходит через `isHogProtected`: игра и её потомки, keep-списки
    ///   пользователя, замороженные агенты, защищённые имена и чужие .app-помощники исключены.
    func killBackgroundAgents(config: GameModeConfig, state: GameModeState, protection: HogProtection = HogProtection()) -> (agents: [KilledAgent], rssKB: Int) {
        let dir = "/System/Library/LaunchAgents"
        guard let files = try? fm.contentsOfDirectory(atPath: dir) else { return ([], 0) }

        // label -> (программа, plist); отдельно — программы, занятые KeepAlive-заданиями.
        var allowedLabels: [String: (program: String, plist: String)] = [:]
        var keepAlivePrograms = Set<String>()
        for file in files.sorted() where file.hasSuffix(".plist") {
            let full = dir + "/" + file
            guard let dict = plistDict(full),
                  let label = dict["Label"] as? String,
                  let program = programPath(fromPlist: full)
            else { continue }
            if dict["KeepAlive"] != nil {
                keepAlivePrograms.insert(program)
                continue
            }
            if backgroundAgentLabels.contains(label) {
                allowedLabels[label] = (program, full)
            }
        }
        // У одной программы может быть несколько заданий launchd (например, mdworker_shared).
        // Убиваем программу, только если она не занята KeepAlive-заданием.
        var allowedPrograms = Set<String>()
        var programToAgent: [String: (label: String, plist: String)] = [:]
        for (label, info) in allowedLabels where !keepAlivePrograms.contains(info.program) {
            allowedPrograms.insert(info.program)
            if programToAgent[info.program] == nil { programToAgent[info.program] = (label, info.plist) }
        }

        // Один проход по процессам текущего пользователя: путь к бинарнику -> pid'ы.
        let myUID = getuid()
        let ancestors = ancestorPids()
        var pidsByPath: [String: [Int32]] = [:]
        for pid in allPids() where pid > 1 && !ancestors.contains(pid) {
            guard let info = procBSDInfo(of: pid), info.pbi_uid == myUID else { continue }
            // SIGSTOP/SZOMBIE пропускаем.
            if info.pbi_status == 4 || info.pbi_status == 5 { continue }
            guard let path = executablePath(of: pid) else { continue }
            pidsByPath[path, default: []].append(pid)
        }

        var agents: [KilledAgent] = []
        var totalKB = 0
        for path in pidsByPath.keys.sorted() {
            let base = (path as NSString).lastPathComponent
            let info: (label: String, plist: String)
            if allowedPrograms.contains(path), let found = programToAgent[path] {
                info = found
            } else if isSystemExecutablePath(path), Self.backgroundXPCHelperNames.contains(base) {
                info = (base, "")
            } else {
                continue
            }
            for pid in pidsByPath[path] ?? [] {
                if isHogProtected(pid: pid, path: path, config: config, state: state, protection: protection) { continue }
                let kb = rssKB(of: pid)
                if kill(pid, SIGKILL) == 0 {
                    agents.append(KilledAgent(label: info.label, plistPath: info.plist, rssKB: kb, program: path))
                    totalKB += kb
                }
            }
        }
        return (agents, totalKB)
    }

    // MARK: Закрытие обычных приложений

    func quitApps(_ apps: [QuitCandidate]) {
        let me = getpid()
        var targets: [(pid: Int32, path: String?)] = []
        for app in apps {
            guard app.pid > 0, app.pid != me, kill(app.pid, 0) == 0 else { continue }
            let execPath = executablePath(of: app.pid)
            targets.append((app.pid, execPath))
            _ = kill(app.pid, SIGTERM)
        }
        let killDeadline = Date().addingTimeInterval(1.2)
        while Date() < killDeadline && targets.contains(where: { isAlive($0.pid, path: $0.path) }) {
            usleep(25_000)
        }
        for t in targets where isAlive(t.pid, path: t.path) {
            _ = kill(t.pid, SIGKILL)
        }
        // Даём ядру мгновение прибрать завершённые процессы.
        usleep(80_000)
    }
}
