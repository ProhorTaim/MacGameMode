import Foundation
import Darwin

// MARK: - Выход из игрового режима и watchdog

extension GameModeEngine {

    // MARK: Dock: бэкап/временный auto-hide и восстановление

    func prepareDockPrefs(_ state: inout GameModeState) -> Bool {
        try? fm.removeItem(at: backupURL)
        let exported = run("/usr/bin/defaults", ["export", "com.apple.dock", backupURL.path])
        guard exported.status == 0, fm.fileExists(atPath: backupURL.path) else {
            log("defaults export завершился с ошибкой: \(exported.status) \(exported.err)")
            return false
        }
        state.dockBackupPath = backupURL.path
        state.dockTouched = true
        _ = run("/usr/bin/defaults", ["write", "com.apple.dock", "autohide", "-bool", "true"])
        // Огромная задержка показа: Dock работает (нужен для полноэкранных окон),
        // но не вылезает при случайном заходе курсора к нижнему краю экрана.
        _ = run("/usr/bin/defaults", ["write", "com.apple.dock", "autohide-delay", "-float", "1000"])
        _ = run("/usr/bin/defaults", ["write", "com.apple.dock", "autohide-time-modifier", "-float", "0.15"])
        return true
    }

    /// Перезапускает Dock, чтобы он применил новые настройки (autohide или их восстановление).
    /// Dock остаётся запущенным: без него приложения не могут перейти в полноэкранный режим.
    func restartDock() {
        let plist = "/System/Library/LaunchAgents/com.apple.Dock.plist"
        guard let program = programPath(fromPlist: plist) else { return }
        let old = pids(withPath: program)
        guard !old.isEmpty else { return }
        for pid in old { _ = kill(pid, SIGTERM) }
        // Ждём, пока launchd поднимет новый Dock (не дольше 1.5 с).
        let deadline = Date().addingTimeInterval(1.5)
        while Date() < deadline {
            usleep(80_000)
            if !pids(withPath: program).filter({ !old.contains($0) }).isEmpty { break }
        }
    }

    func restoreDockPrefs(_ state: GameModeState) {
        if let path = state.dockBackupPath, fm.fileExists(atPath: path) {
            // defaults import не удаляет ключи, которых нет в бэкапе, — чистим их вручную.
            let backupKeys = Set((plistDict(path) ?? [:]).keys)
            let r = run("/usr/bin/defaults", ["import", "com.apple.dock", path])
            for key in ["autohide", "autohide-delay", "autohide-time-modifier"] where !backupKeys.contains(key) {
                _ = run("/usr/bin/defaults", ["delete", "com.apple.dock", key])
            }
            log("defaults import: status \(r.status) \(r.err.trimmingCharacters(in: .whitespacesAndNewlines))")
            try? fm.removeItem(atPath: path)
        } else if state.dockTouched {
            for key in ["autohide", "autohide-delay", "autohide-time-modifier"] {
                _ = run("/usr/bin/defaults", ["delete", "com.apple.dock", key])
            }
            log("временные ключи Dock удалены")
        }
    }

    // MARK: Выход

    @discardableResult
    func exit(reason: String) -> Bool {
        guard let state = loadState(), state.active else {
            if fm.fileExists(atPath: stateURL.path) { removeState() }
            return false
        }
        log("=== exit (\(reason)): start, phase=\(state.phase) ===")

        // Если система перезагружалась после входа в режим — сервисы уже свежие,
        // нужно только вернуть настройки Dock и очистить состояние (приложения не трогаем).
        let bootDate = Date().addingTimeInterval(-ProcessInfo.processInfo.systemUptime)
        if bootDate > state.startedAt {
            restoreDockPrefs(state)
            if state.dockTouched { restartDock() }
            removeState()
            try? fm.removeItem(at: backupURL)
            log("=== exit: была перезагрузка, сервисы уже свежие; состояние очищено ===")
            return true
        }

        // 1. Сначала возвращаем настройки Dock и исходный режим дисплея,
        //    чтобы перезапущенный Dock и приложения стартовали уже с ними.
        restoreDockPrefs(state)
        if state.dockTouched { restartDock() }
        restoreDisplayMode(state)
        saveState(state)

        // 2. Будим и убиваем замороженные процессы — launchd поднимет их заново «с нуля».
        var restarted = 0
        for item in state.frozen {
            for pid in pids(withPath: item.program) {
                _ = kill(pid, SIGCONT)
                _ = kill(pid, SIGKILL)
                restarted += 1
            }
        }
        log("разбужено и перезапущено процессов: \(restarted)")

        // 3. Ждём, пока launchd поднимет все задания. Те, что запускаются по требованию
        //    (например, chronod), стартуем через launchctl kickstart.
        if !state.frozen.isEmpty {
            let autoDeadline = Date().addingTimeInterval(0.7)
            while Date() < autoDeadline && state.frozen.contains(where: { pids(withPath: $0.program).isEmpty }) {
                usleep(60_000)
            }
            for item in state.frozen where pids(withPath: item.program).isEmpty {
                let r = run("/bin/launchctl", ["kickstart", "gui/\(uid)/\(item.label)"])
                log("kickstart \(item.label): status \(r.status) \(r.err.trimmingCharacters(in: .whitespacesAndNewlines))")
            }
            let deadline = Date().addingTimeInterval(6.0)
            var missing = state.frozen
            while Date() < deadline {
                missing = missing.filter { pids(withPath: $0.program).isEmpty }
                if missing.isEmpty { break }
                usleep(80_000)
            }
            if !missing.isEmpty {
                log("WARN: не вернулись автоматически: \(missing.map { $0.label }.joined(separator: ", "))")
            }
        }

        // 4. Даём виджетам/обоям/Siri время подняться.
        usleep(1_100_000)

        // 5. Открываем обратно приложения, закрытые при входе в режим.
        if state.reopenApps && !state.quitApps.isEmpty {
            var opened = 0
            for app in state.quitApps {
                var success = false
                if !app.bundleID.isEmpty {
                    let r = run("/usr/bin/open", ["-g", "-b", app.bundleID])
                    success = r.status == 0
                }
                if !success, fm.fileExists(atPath: app.path) {
                    let r = run("/usr/bin/open", ["-g", app.path])
                    success = r.status == 0
                    if !success { log("не удалось открыть \(app.name): \(r.err)") }
                }
                if success { opened += 1 }
                usleep(160_000)
            }
            log("повторно открыто приложений: \(opened) из \(state.quitApps.count)")
        }

        removeState()
        try? fm.removeItem(at: backupURL)
        log("=== exit: done ===")
        return true
    }

    // MARK: Watchdog (вызывается агентом раз в секунду, пока режим активен)

    func enforceFrozen() {
        guard var state = loadState(), state.active, state.phase == "active" else { return }
        var changed = false

        for i in state.frozen.indices {
            let item = state.frozen[i]
            let current = pids(withPath: item.program)
            if current.isEmpty {
                if item.pid == 0 { continue } // задание по требованию так и не запущено — нечего делать
                let misses = (missingTicks[item.label] ?? 0) + 1
                missingTicks[item.label] = misses
                if misses >= 2 {
                    missingTicks[item.label] = 0
                    if let again = quarantine(item.label, plistPath: item.plistPath, program: item.program, title: item.title, timeout: 0.8) {
                        state.frozen[i].pid = again.pid
                        state.frozen[i].rssAfterKB = again.rssAfterKB
                        changed = true
                        log("watchdog: заново перехвачен \(item.label) → pid \(again.pid)")
                    } else {
                        state.frozen[i].pid = 0
                        state.frozen[i].rssAfterKB = 0
                        changed = true
                        log("watchdog: \(item.label) убит и пока не перезапущен (pid 0)")
                    }
                }
            } else if item.pid != 0 && current.count == 1 && current[0] == item.pid {
                // Всё как надо: процесс на месте. Идемпотентно шлём SIGSTOP ещё раз.
                missingTicks[item.label] = 0
                _ = kill(item.pid, SIGSTOP)
            } else {
                // Процесс появился (задание по требованию) или launchd поднял новый экземпляр.
                // Убиваем и ловим перезапуск заново, чтобы не держать в памяти полноценный процесс.
                missingTicks[item.label] = 0
                if let again = quarantine(item.label, plistPath: item.plistPath, program: item.program, title: item.title, timeout: 0.8) {
                    state.frozen[i].pid = again.pid
                    state.frozen[i].rssAfterKB = again.rssAfterKB
                    changed = true
                    log("watchdog: перезаморожен \(item.label) → pid \(again.pid), \(again.rssAfterKB / 1024) МБ")
                } else {
                    state.frozen[i].pid = 0
                    state.frozen[i].rssAfterKB = 0
                    changed = true
                    log("watchdog: \(item.label) убит, перезапуск не требуется (pid 0)")
                }
            }
        }

        if state.extensionsEnabled {
            let ext = killExtensionProcesses()
            if ext.count > 0 {
                state.extensionsKilled += ext.count
                changed = true
                log("watchdog: убито расширений \(ext.count) (~\(ext.rssKB / 1024) МБ)")
            }
        }

        if enforceTopHogs(state: &state) { changed = true }

        if changed { saveState(state) }
    }

    func updateReopenApps(_ value: Bool) {
        var config = loadConfig()
        config.reopenApps = value
        saveConfig(config)
        if var state = loadState(), state.active {
            state.reopenApps = value
            saveState(state)
        }
    }
}
