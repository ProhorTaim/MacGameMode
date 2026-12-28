import AppKit
import Carbon
import IOKit.pwr_mgt

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let engine = GameModeEngine.shared
    let engineQueue = DispatchQueue(label: "local.gamemode.engine", qos: .userInitiated)
    let hud = HUDController()
    let osd = OSDController()
    var mediaKeys: MediaKeyController?

    var statusItem: NSStatusItem?
    var hotKeyRef: EventHotKeyRef?
    var hudHotKeyRef: EventHotKeyRef?
    var hotKeyHandler: EventHandlerRef?
    var pollTimer: Timer?
    var signalSources: [DispatchSourceSignal] = []

    var active = false
    var busy = false
    var exiting = false
    var pendingAction: String?
    var terminateRequested = false
    var tickCount = 0
    var sleepAssertion: IOPMAssertionID = 0
    var hasSleepAssertion = false

    // Сессия игры (лаунчер или `gamemode play`)
    var gameApp: NSRunningApplication?
    var gameSpec: PlayCommand?
    var gameLaunchDate: Date?
    var gameIsLauncher = false
    var gameWasAlreadyRunning = false
    var gameExecutablePath: String?
    var gameLaunchSeq = 0
    // Разворот окна игры на весь экран (Accessibility; без разрешения — только активация)
    var gameWindowDone = false
    var gameWindowInFlight = false
    var gameWindowAttempts = 0
    var gameWindowPid: Int32 = 0
    var gameWindowPermLogged = false
    var axPromptShown = false
    var pendingPlay: PlayCommand?
    var launcher: LauncherWindowController?
    let launcherGrace: TimeInterval = 6.0

    let hotKeySignature: OSType = 0x474D4F44 // 'GMOD'

    // MARK: Жизненный цикл

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        hud.onExit = { [weak self] in self?.beginExit() }
        _ = engine.loadConfig()
        setupHotKey()
        setupSignals()
        setupTimer()
        let keys = MediaKeyController(osd: osd) { [weak self] line in self?.engine.log(line) }
        keys.onChange = { [weak self] in self?.hud.refreshControlsFromSystem() }
        mediaKeys = keys

        if let leftover = engine.loadState(), leftover.active {
            // Восстановление после падения агента: UI-агенты ещё заморожены, поэтому
            // не создаём ни HUD, ни пункт меню, пока не вернём систему в норму.
            engine.log("Найдено незавершённое состояние (phase=\(leftover.phase)) — восстанавливаю систему")
            busy = true
            engineQueue.async {
                _ = self.engine.exit(reason: "crash-recovery")
                DispatchQueue.main.async {
                    self.busy = false
                    self.exiting = false
                    self.active = false
                    self.pendingAction = nil
                    self.updateStatusIcon()
                    self.handleLaunchArguments()
                    self.terminateIfRequested()
                }
            }
        } else {
            updateStatusIcon()
            handleLaunchArguments()
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if busy {
            terminateRequested = true
            return .terminateCancel
        }
        if active || (engine.loadState()?.active ?? false) {
            engine.log("Завершение приложения — выхожу из игрового режима")
            _ = engine.exit(reason: "app-quit")
            active = false
            endSleepAssertion()
            mediaKeys?.disable()
            hud.hide()
        }
        return .terminateNow
    }

    private func handleLaunchArguments() {
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--play"), i + 1 < args.count {
            var gameArgs: [String] = []
            if let sep = args[(i + 2)...].firstIndex(of: "--") {
                gameArgs = Array(args[(sep + 1)...])
            }
            beginPlay(PlayCommand(action: "play", path: args[i + 1], name: "", args: gameArgs.isEmpty ? nil : gameArgs))
        } else if args.contains("--launcher") {
            showLauncher()
        } else if args.contains("--enter") {
            beginEnter()
        } else if args.contains("--exit") {
            beginExit()
        } else if args.contains("--toggle") {
            toggle()
        }
    }

    // MARK: Пункт в строке меню

    /// Создаёт пункт в строке меню один раз (по требованию — после восстановления).
    private func setupStatusItem() {
        guard statusItem == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            let image = NSImage(systemSymbolName: "gamecontroller", accessibilityDescription: "Игровой режим")
            image?.isTemplate = true
            button.image = image
            button.toolTip = "Game Mode · ⌃⌥⌘G"
        }
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        item.menu = menu
        statusItem = item
    }

    private func updateStatusIcon() {
        setupStatusItem()
        let on = active || (engine.loadState()?.active ?? false)
        let name = on ? "gamecontroller.fill" : "gamecontroller"
        let image = NSImage(systemSymbolName: name, accessibilityDescription: "Игровой режим")
        image?.isTemplate = true
        statusItem?.button?.image = image
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let isActive = active || (engine.loadState()?.active ?? false)

        let toggleItem = NSMenuItem(
            title: isActive ? "Выйти из игрового режима   ⌃⌥⌘G" : "Включить игровой режим   ⌃⌥⌘G",
            action: #selector(menuToggle),
            keyEquivalent: ""
        )
        toggleItem.target = self
        menu.addItem(toggleItem)

        if !isActive {
            let playItem = NSMenuItem(
                title: "Запустить игру…",
                action: #selector(menuPlay),
                keyEquivalent: ""
            )
            playItem.target = self
            menu.addItem(playItem)
        }

        if !GameWindowHelper.isTrusted {
            // Системный запрос показывается не всегда (например, после отказа),
            // поэтому даём прямой переход в нужный раздел настроек.
            let permissionItem = NSMenuItem(
                title: "Разрешить управление Mac (клавиши яркости и полный экран)…",
                action: #selector(menuOpenAccessibilitySettings),
                keyEquivalent: ""
            )
            permissionItem.target = self
            menu.addItem(permissionItem)
        }

        let reopenItem = NSMenuItem(
            title: "Открывать приложения после выхода",
            action: #selector(menuToggleReopen),
            keyEquivalent: ""
        )
        reopenItem.target = self
        reopenItem.state = engine.loadConfig().reopenApps ? .on : .off
        menu.addItem(reopenItem)

        menu.addItem(.separator())

        let infoTitle: String
        if isActive, let state = engine.loadState() {
            infoTitle = "Закрыто приложений: \(state.quitApps.count) · освобождено ~\(state.freedEstimateMB) МБ"
        } else {
            infoTitle = isActive ? "Игровой режим включён" : "Обычный режим"
        }
        let infoItem = NSMenuItem(title: infoTitle, action: nil, keyEquivalent: "")
        infoItem.isEnabled = false
        menu.addItem(infoItem)

        menu.addItem(.separator())

        let folderItem = NSMenuItem(title: "Папка поддержки и логи", action: #selector(menuOpenSupport), keyEquivalent: "")
        folderItem.target = self
        menu.addItem(folderItem)

        let quitItem = NSMenuItem(title: "Выход", action: #selector(menuQuit), keyEquivalent: "")
        quitItem.target = self
        menu.addItem(quitItem)
    }

    @objc private func menuToggle() { toggle() }
    @objc private func menuPlay() { showLauncher() }
    @objc private func menuOpenAccessibilitySettings() {
        engine.log("открываю раздел настроек для разрешения: \(GameWindowHelper.accessibilitySettingsPath)")
        if !GameWindowHelper.openAccessibilitySettings() {
            engine.log("не удалось открыть Системные настройки; откройте вручную: \(GameWindowHelper.accessibilityPermissionHint)")
        }
    }
    @objc private func menuToggleReopen() { engine.updateReopenApps(!engine.loadConfig().reopenApps) }
    @objc private func menuOpenSupport() { NSWorkspace.shared.open(engine.supportDir) }
    @objc private func menuQuit() { NSApp.terminate(nil) }

    // MARK: Глобальные горячие клавиши: ⌃⌥⌘G — вход/выход, ⌃⌥⌘H — вызвать HUD и освободить курсор

    private func setupHotKey() {
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let selfPointer = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(
            GetApplicationEventTarget(),
            { (_, event, userData) -> OSStatus in
                guard let event, let userData else { return OSStatus(eventNotHandledErr) }
                var hotKeyID = EventHotKeyID()
                let err = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                if err == noErr {
                    let delegate = Unmanaged<AppDelegate>.fromOpaque(userData).takeUnretainedValue()
                    if hotKeyID.id == 1 {
                        DispatchQueue.main.async { delegate.toggle() }
                    } else if hotKeyID.id == 2 {
                        DispatchQueue.main.async { delegate.summonHUD() }
                    }
                }
                return noErr
            },
            1,
            &eventType,
            selfPointer,
            &hotKeyHandler
        )
        let hotKeyID = EventHotKeyID(signature: hotKeySignature, id: 1)
        let modifiers = UInt32(cmdKey | optionKey | controlKey)
        let status = RegisterEventHotKey(
            UInt32(kVK_ANSI_G),
            modifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )
        if status != noErr {
            engine.log("не удалось зарегистрировать горячую клавишу ⌃⌥⌘G: status \(status)")
        }

        // ⌃⌥⌘H — вызвать пилюлю HUD поверх полноэкранной игры и освободить захваченный курсор.
        let hudHotKeyID = EventHotKeyID(signature: hotKeySignature, id: 2)
        let hudStatus = RegisterEventHotKey(
            UInt32(kVK_ANSI_H),
            modifiers,
            hudHotKeyID,
            GetApplicationEventTarget(),
            0,
            &hudHotKeyRef
        )
        if hudStatus != noErr {
            engine.log("не удалось зарегистрировать горячую клавишу ⌃⌥⌘H: status \(hudStatus)")
        }
    }

    /// Горячая клавиша ⌃⌥⌘H: развернуть HUD поверх всех окон и отпустить курсор из захвата игры.
    private func summonHUD() {
        hud.toggleFromHotKey()
    }

    // MARK: Сигналы (SIGTERM/SIGINT/SIGHUP → штатное завершение с восстановлением)

    private func setupSignals() {
        for sig in [SIGTERM, SIGINT, SIGHUP] {
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            source.setEventHandler { [weak self] in
                guard let self else { return }
                self.engine.log("Получен сигнал \(sig) — завершаюсь с восстановлением")
                NSApp.terminate(nil)
            }
            source.resume()
            signalSources.append(source)
        }
    }

    // MARK: Таймер: команды от CLI + watchdog

    private func setupTimer() {
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in self?.onTick() }
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }

    private func onTick() {
        if let command = engine.takeCommand() {
            if command.hasPrefix("{"),
               let data = command.data(using: .utf8),
               let req = try? JSONDecoder().decode(PlayCommand.self, from: data) {
                if req.action == "play" {
                    beginPlay(req)
                } else if req.action == "launcher" {
                    showLauncher()
                }
            } else {
                switch command {
                case "enter": beginEnter()
                case "exit": beginExit()
                case "toggle": toggle()
                case "hud": summonHUD()
                default: break
                }
            }
        }
        if active && !busy {
            tickCount += 1
            if tickCount % 4 == 0 {
                engineQueue.async { [weak self] in self?.engine.enforceFrozen() }
            }
            // Если разрешение на управление Mac выдали уже в режиме — апгрейдим наблюдение до event tap.
            mediaKeys?.retryIfNeeded()
            monitorGame()
        }
    }

    /// Выполняет отложенное действие после завершения текущей операции.
    private func runPending() {
        if let p = pendingPlay {
            pendingPlay = nil
            beginPlay(p)
            return
        }
        if let pending = pendingAction {
            pendingAction = nil
            perform(action: pending)
        }
    }

    // MARK: Вход / выход

    func toggle() {
        if active { beginExit() } else { beginEnter() }
    }

    private func perform(action: String) {
        if action == "exit" { beginExit() } else if action == "enter" { beginEnter() }
    }

    private func beginEnter() {
        if busy {
            pendingAction = exiting ? "enter" : "exit"
            return
        }
        guard !active else { return }
        // Разрешение на управление Mac (Accessibility) нужно и для разворота игры, и для перехвата клавиш яркости/громкости.
        requestAccessibilityPromptIfNeeded()
        launcher?.close()
        busy = true
        pendingAction = nil
        hud.showWorking("Включаю игровой режим…")

        let config = engine.loadConfig()
        let candidates = config.quitApps ? appsToQuit(config: config) : []
        engineQueue.async {
            let result = self.engine.enter(config: config, appsToQuit: candidates)
            DispatchQueue.main.async {
                self.busy = false
                self.active = result.ok
                if result.ok {
                    self.mediaKeys?.enable()
                    self.hud.showActive(freedMB: result.state.freedEstimateMB)
                    if config.preventSleep { self.beginSleepAssertion() }
                } else {
                    self.mediaKeys?.disable()
                    self.hud.hide()
                }
                self.updateStatusIcon()
                self.runPending()
                self.terminateIfRequested()
            }
        }
    }

    private func terminateIfRequested() {
        if terminateRequested && !busy {
            terminateRequested = false
            NSApp.terminate(nil)
        }
    }

    private func beginExit(reason: String = "app") {
        if busy {
            if !exiting { pendingAction = "exit" }
            return
        }
        guard active || (engine.loadState()?.active ?? false) else {
            active = false
            mediaKeys?.disable()
            hud.hide()
            return
        }
        // Ручной выход (или автовыход по завершении игры): мониторинг игры больше не нужен.
        // play-reset — служебный выход перед повтором `play`, его отложенный запуск сохраняем.
        if reason != "play-reset" { pendingPlay = nil }
        gameLaunchSeq += 1
        gameApp = nil
        gameSpec = nil
        gameLaunchDate = nil
        gameIsLauncher = false
        gameWasAlreadyRunning = false
        gameExecutablePath = nil
        gameWindowDone = false
        gameWindowInFlight = false
        gameWindowAttempts = 0
        gameWindowPid = 0
        gameWindowPermLogged = false
        busy = true
        exiting = true
        pendingAction = nil
        hud.showWorking("Возвращаю систему…")
        engineQueue.async {
            _ = self.engine.exit(reason: reason)
            DispatchQueue.main.async {
                self.busy = false
                self.exiting = false
                self.active = false
                self.endSleepAssertion()
                self.mediaKeys?.disable()
                self.hud.hide()
                self.updateStatusIcon()
                self.runPending()
                self.terminateIfRequested()
            }
        }
    }

    // MARK: Какие приложения закрывать

    private func appsToQuit(config: GameModeConfig, game: PlayCommand? = nil, runningGame: NSRunningApplication? = nil) -> [QuitCandidate] {
        var result: [QuitCandidate] = []
        let me = getpid()
        for app in NSWorkspace.shared.runningApplications {
            guard app.activationPolicy == .regular, app.processIdentifier != me else { continue }
            guard let url = app.bundleURL else { continue }
            let bundleID = app.bundleIdentifier ?? ""
            if bundleID == "com.apple.finder" || bundleID == "local.gamemode.agent" { continue }
            if let game, appMatchesGame(app, spec: game, running: runningGame) { continue }
            if config.keepBundleIDs.contains(bundleID) { continue }

            let name = app.localizedName ?? url.deletingPathExtension().lastPathComponent
            let fileName = url.lastPathComponent
            let baseName = url.deletingPathExtension().lastPathComponent
            let keptByName = config.keepAppNames.contains {
                $0.caseInsensitiveCompare(name) == .orderedSame
                    || $0.caseInsensitiveCompare(fileName) == .orderedSame
                    || $0.caseInsensitiveCompare(baseName) == .orderedSame
            }
            if keptByName { continue }

            let pid = app.processIdentifier
            result.append(QuitCandidate(
                bundleID: bundleID,
                name: name,
                path: url.path,
                pid: pid,
                rssKB: engine.rssKB(of: pid)
            ))
        }
        return result
    }

    // MARK: Запуск игры (лаунчер / `gamemode play`) и автовыход после её завершения

    func showLauncher() {
        if busy || active || (engine.loadState()?.active ?? false) {
            engine.log("лаунчер: игровой режим уже активен или выполняется операция — окно не открываю")
            return
        }
        if launcher == nil {
            let c = LauncherWindowController()
            c.extraFolders = { [weak self] in self?.engine.loadConfig().gameFolders ?? [] }
            c.displayModeChoices = { [weak self] in self?.engine.displayModeChoices() ?? [] }
            c.currentDisplayMode = { [weak self] in self?.engine.loadConfig().displayMode ?? "lowest" }
            c.onDisplayModeChange = { [weak self] spec in
                guard let self else { return }
                var config = self.engine.loadConfig()
                guard config.displayMode != spec else { return }
                config.displayMode = spec
                self.engine.saveConfig(config)
                self.engine.log("лаунчер: разрешение экрана при запуске → \(spec)")
            }
            c.onLaunch = { [weak self] spec in self?.beginPlay(spec) }
            launcher = c
        }
        launcher?.show()
        requestAccessibilityPromptIfNeeded()
    }

    private func appMatchesGame(_ app: NSRunningApplication, spec: PlayCommand, running: NSRunningApplication?) -> Bool {
        if let running, app.processIdentifier == running.processIdentifier { return true }
        let gamePath = URL(fileURLWithPath: (spec.path as NSString).expandingTildeInPath).standardizedFileURL.resolvingSymlinksInPath().path
        if let url = app.bundleURL?.standardizedFileURL.resolvingSymlinksInPath() {
            let p = url.path
            if p == gamePath || p.hasPrefix(gamePath + "/") { return true }
        }
        if !spec.name.isEmpty {
            // Ярлыки/обёртки с тем же названием, но другим путём (например, копия игры на внешнем томе).
            let appURL = app.bundleURL
            let names = [app.localizedName, appURL?.deletingPathExtension().lastPathComponent, appURL?.lastPathComponent]
            if names.contains(where: { $0 == spec.name }) { return true }
        }
        let bid = GameLibrary.infoPlist(atApp: URL(fileURLWithPath: gamePath)).flatMap { $0["CFBundleIdentifier"] as? String } ?? ""
        if !bid.isEmpty && app.bundleIdentifier == bid { return true }
        return false
    }

    private func runningGameApp(for url: URL) -> NSRunningApplication? {
        let target = url.standardizedFileURL.resolvingSymlinksInPath().path
        let bid = GameLibrary.infoPlist(atApp: url).flatMap { $0["CFBundleIdentifier"] as? String } ?? ""
        return NSWorkspace.shared.runningApplications.first { app in
            guard !app.isTerminated, app.processIdentifier != getpid() else { return false }
            if app.bundleURL?.standardizedFileURL.resolvingSymlinksInPath().path == target { return true }
            if !bid.isEmpty && app.bundleIdentifier == bid { return true }
            return false
        }
    }

    /// Что нельзя трогать шагу «топ прожорливых»: игру и её процессы/файлы.
    private func hogProtection(for url: URL, running: NSRunningApplication?) -> HogProtection {
        var p = HogProtection()
        let gamePath = url.standardizedFileURL.resolvingSymlinksInPath().path
        p.pathPrefixes = [gamePath]
        var roots = Set<Int32>()
        if let running, !running.isTerminated { roots.insert(running.processIdentifier) }
        let all = engine.allPids()
        for pid in all {
            if let path = engine.executablePath(of: pid), path == gamePath || path.hasPrefix(gamePath + "/") {
                roots.insert(pid)
            }
        }
        if !roots.isEmpty {
            p.pids = roots
            var ppidOf: [Int32: Int32] = [:]
            for pid in all {
                if let info = engine.procBSDInfo(of: pid) { ppidOf[pid] = Int32(info.pbi_ppid) }
            }
            var changed = true
            while changed {
                changed = false
                for (pid, ppid) in ppidOf where !p.pids.contains(pid) && p.pids.contains(ppid) {
                    p.pids.insert(pid)
                    changed = true
                }
            }
        }
        return p
    }

    private func updateGameState(name: String, path: String, pid: Int32, autoExit: Bool) {
        engineQueue.async { [weak self] in
            self?.engine.markGame(name: name, path: path, pid: pid, autoExit: autoExit)
        }
    }

    /// Вход в режим (если ещё не вошли) и запуск выбранной игры; после её выхода — автовыход.
    func beginPlay(_ raw: PlayCommand) {
        var spec = raw
        let url = URL(fileURLWithPath: (raw.path as NSString).expandingTildeInPath).standardizedFileURL.resolvingSymlinksInPath()
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue, url.pathExtension.lowercased() == "app" else {
            engine.log("play: не найден .app игры: \(raw.path)")
            return
        }
        if spec.name.isEmpty { spec.name = GameLibrary.displayName(forApp: url) }
        spec.path = url.path
        if busy { pendingPlay = spec; return }
        launcher?.close()

        if active {
            launchOrAttachGame(spec, url: url)
            return
        }
        if engine.loadState()?.active == true {
            // Состояние «активно», но фаза не active (агент не довёл вход/выход) — сначала восстанавливаем систему.
            pendingPlay = spec
            beginExit(reason: "play-reset")
            return
        }

        // Разрешение на управление Mac (Accessibility) нужно и для разворота игры, и для перехвата клавиш яркости/громкости.
        requestAccessibilityPromptIfNeeded()
        busy = true
        pendingPlay = nil
        hud.showWorking("Включаю игровой режим…")
        let config = engine.loadConfig()
        let running = runningGameApp(for: url)
        let protection = hogProtection(for: url, running: running)
        let candidates = config.quitApps ? appsToQuit(config: config, game: spec, runningGame: running) : []
        engineQueue.async {
            let result = self.engine.enter(config: config, appsToQuit: candidates, protection: protection)
            DispatchQueue.main.async {
                self.busy = false
                self.active = result.ok
                self.updateStatusIcon()
                if result.ok {
                    self.mediaKeys?.enable()
                    if config.preventSleep { self.beginSleepAssertion() }
                    self.hud.showActive(freedMB: result.state.freedEstimateMB, gameName: spec.name)
                    // Если за время входа пользователь попросил выйти или запустить другую игру,
                    // не запускаем устаревший запрос — runPending ниже займётся новым.
                    if self.pendingAction != "exit" && self.pendingPlay == nil {
                        self.launchOrAttachGame(spec, url: url)
                    }
                } else {
                    self.mediaKeys?.disable()
                    self.hud.hide()
                    self.engine.log("play: не удалось войти в игровой режим")
                }
                self.runPending()
                self.terminateIfRequested()
            }
        }
    }

    private func launchOrAttachGame(_ spec: PlayCommand, url: URL) {
        // Новый запуск отменяет доставку результата предыдущего незавершённого запуска.
        gameLaunchSeq += 1
        let seq = gameLaunchSeq
        if let running = runningGameApp(for: url) {
            attachGameSession(app: running, spec: spec, alreadyRunning: true)
            return
        }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        config.createsNewApplicationInstance = false
        if let args = spec.args, !args.isEmpty { config.arguments = args }
        NSWorkspace.shared.openApplication(at: url, configuration: config) { [weak self] app, error in
            DispatchQueue.main.async {
                guard let self else { return }
                // Пока приложение запускалось, пользователь мог выйти из режима или запустить другую игру.
                guard self.active, seq == self.gameLaunchSeq else {
                    self.engine.log("play: результат запуска \(spec.name) уже неактуален (режим выключен или выбрана другая игра) — не слежу")
                    return
                }
                if let app, error == nil {
                    // Приложение может успеть завершиться сразу (скриптовая обёртка) — это не ошибка запуска:
                    // monitorGame разберётся и либо отключит автовыход, либо дождётся конца игры.
                    self.attachGameSession(app: app, spec: spec, alreadyRunning: false)
                } else {
                    let msg = error?.localizedDescription ?? "приложение не запустилось"
                    self.engine.log("play: не удалось запустить \(spec.name) (\(url.path)): \(msg)")
                    self.hud.showActive(
                        freedMB: self.engine.loadState()?.freedEstimateMB ?? 0,
                        note: "Не удалось запустить \(spec.name) — выйдите: ⌃⌥⌘G"
                    )
                    self.beginExit(reason: "play-launch-failed")
                }
            }
        }
    }

    private func attachGameSession(app: NSRunningApplication, spec: PlayCommand, alreadyRunning: Bool) {
        gameApp = app
        gameSpec = spec
        gameWasAlreadyRunning = alreadyRunning
        gameLaunchDate = alreadyRunning ? (app.launchDate ?? Date()) : Date()
        gameIsLauncher = alreadyRunning ? false : GameLibrary.isLauncherApp(path: spec.path)
        gameExecutablePath = app.executableURL?.path
        // У очень быстрой скриптовой обёртки NSRunningApplication.processIdentifier может быть -1:
        // приложение уже завершилось к моменту callback. Храним 0 («pid неизвестен»), а не отрицательный pid.
        let rawPid = app.processIdentifier
        let pid = rawPid > 0 ? rawPid : 0
        let pidText = pid > 0 ? "pid \(pid)" : "pid неизвестен — процесс уже завершился"
        let how = alreadyRunning ? "уже была запущена — слежу за ней" : "запущена"
        let autoNote = alreadyRunning
            ? "да"
            : (gameIsLauncher ? "если проживёт ≥ \(Int(launcherGrace)) с, иначе выйти вручную" : "если проживёт ≥ \(Int(launcherGrace)) с, иначе выйти вручную")
        engine.log("игра: \(spec.name) (\(pidText)) \(how); автовыход: \(autoNote)")
        updateGameState(name: spec.name, path: spec.path, pid: pid, autoExit: true)
        if let state = engine.loadState() {
            hud.showActive(freedMB: state.freedEstimateMB, gameName: spec.name)
        }
        gameWindowDone = false
        gameWindowInFlight = false
        gameWindowAttempts = 0
        gameWindowPid = pid
        gameWindowPermLogged = false
        // Окно должно появиться на переднем плане и (при разрешении на управление Mac / Accessibility)
        // развернуться на весь экран. Без разрешения игра всё равно видна и активна.
        GameWindowHelper.activate(app)
        tryApplyGameWindow()
    }

    /// Показывает системный запрос разрешения (Accessibility; на macOS 27+ — «Обход
    /// защиты системы и приложений») один раз за запуск агента.
    /// Вызывается при открытии лаунчера — до входа в режим, чтобы разрешение можно было
    /// выдать заранее и окно игры сразу открылось на весь экран.
    private func requestAccessibilityPromptIfNeeded() {
        guard !GameWindowHelper.isTrusted, !axPromptShown else { return }
        axPromptShown = true
        let trusted = GameWindowHelper.requestTrust()
        engine.log(trusted
            ? "разрешение на управление Mac (Accessibility) уже выдано — разворот игры и клавиши яркости/громкости работают"
            : "запрошено разрешение на управление Mac (Accessibility) — оно нужно для разворота игры на весь экран и перехвата клавиш яркости/громкости. Если GameMode не появился в списке сам: \(GameWindowHelper.accessibilityPermissionHint)")
    }

    /// Выводит окно игры на передний план и пытается развернуть его на весь экран.
    /// Вызывается после запуска/привязки к игре и на каждом тике, пока окно не развёрнуто.
    private func tryApplyGameWindow() {
        guard !gameWindowDone, let app = gameApp else { return }
        let pid = app.processIdentifier
        guard pid > 0, pid == gameWindowPid else { return }
        let name = gameSpec?.name ?? "игра"

        guard GameWindowHelper.isTrusted else {
            if !gameWindowPermLogged {
                gameWindowPermLogged = true
                engine.log("игра: \(name) — окно не развернуть на весь экран без разрешения на управление Mac (Accessibility): \(GameWindowHelper.accessibilityPermissionHint)")
            }
            return
        }
        guard !gameWindowInFlight else { return }
        if gameWindowAttempts >= 40 {
            gameWindowDone = true
            engine.log("игра: \(name) — окно не удалось развернуть на весь экран (не появилось доступное окно или приложение не поддерживает)")
            return
        }

        let seq = gameLaunchSeq
        let firstAttempt = gameWindowAttempts == 0
        let target = CGDisplayBounds(CGMainDisplayID())
        gameWindowInFlight = true
        gameWindowAttempts += 1
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let outcome = GameWindowHelper.makeFullScreen(pid: pid, target: target, bringToFront: firstAttempt)
            DispatchQueue.main.async {
                guard let self else { return }
                guard self.gameLaunchSeq == seq, self.gameWindowPid == pid, self.gameApp != nil else { return }
                self.gameWindowInFlight = false
                if outcome.finished {
                    self.gameWindowDone = true
                    self.engine.log("игра: \(name) — \(outcome.message)")
                } else if self.gameWindowAttempts >= 40 {
                    self.gameWindowDone = true
                    self.engine.log("игра: \(name) — окно не удалось развернуть на весь экран: \(outcome.message)")
                }
            }
        }
    }

    /// Раз в тик проверяет, жива ли игра. Если завершилась — выходит из режима.
    /// Исключение: только что запущенное приложение закрылось за первые 6 с
    /// (скриптовая обёртка, лаунчер передал управление другой программе, либо игра упала
    /// при старте) — тогда автовыход отключается, чтобы не выйти из режима посреди запуска;
    /// пользователь выходит вручную. Уже работавшая до входа игра считается «взрослой».
    private func monitorGame() {
        guard let app = gameApp else { return }
        // Проверяем сам процесс (kill(pid, 0) + путь исполняемого файла), а не только
        // NSRunningApplication.isTerminated: у LaunchServices эта отметка для уже работавшей
        // или убитой извне игры может запаздывать на десятки секунд.
        let pid = app.processIdentifier
        let stillAlive: Bool
        if pid > 0 {
            stillAlive = !app.isTerminated && isGameProcessAlive(pid: pid, expectedPath: gameExecutablePath)
        } else {
            stillAlive = false
        }
        if stillAlive {
            tryApplyGameWindow()
            return
        }
        let lived = Date().timeIntervalSince(gameLaunchDate ?? Date())
        let wasLauncher = gameIsLauncher
        let wasAlreadyRunning = gameWasAlreadyRunning
        let spec = gameSpec
        let name = spec?.name ?? "игра"
        // Уже работавшая до входа игра не подпадает под 6-секундную «паузу» даже если её
        // запустили за пару секунд до `gamemode play`.
        let armed = wasAlreadyRunning || lived >= launcherGrace
        gameLaunchSeq += 1
        gameApp = nil
        gameSpec = nil
        gameLaunchDate = nil
        gameIsLauncher = false
        gameWasAlreadyRunning = false
        gameExecutablePath = nil
        gameWindowDone = false
        gameWindowInFlight = false
        gameWindowAttempts = 0
        gameWindowPid = 0
        gameWindowPermLogged = false

        if armed {
            let worked = wasAlreadyRunning ? "была запущена до входа" : "работала \(Int(lived)) с"
            engine.log("игра завершилась: \(name) (\(worked)) — выхожу из игрового режима")
            beginExit(reason: "game-exit")
        } else {
            let kind = wasLauncher ? "обёртка/лаунчер" : "приложение"
            engine.log("\(kind) «\(name)» завершилось через \(String(format: "%.1f", lived)) с (< \(Int(launcherGrace)) с) — автовыход отключён, выйдите вручную (⌃⌥⌘G)")
            engineQueue.async { [weak self] in self?.engine.setGameAutoExit(false) }
            let freed = engine.loadState()?.freedEstimateMB ?? 0
            let note = wasLauncher
                ? "Лаунчер закрылся — выйдите: ⌃⌥⌘G"
                : "Игра закрылась сразу — выйдите: ⌃⌥⌘G"
            hud.showActive(freedMB: freed, gameName: name, note: note)
        }
    }

    /// Жив ли ещё процесс игры. Проверяем и путь бинарника, чтобы не спутать с новым процессом,
    /// которому система успела выдать тот же pid. Зомби (proc_pidpath уже не отвечает) считаем завершившимся.
    private func isGameProcessAlive(pid: Int32, expectedPath: String?) -> Bool {
        guard kill(pid, 0) == 0 else { return false }
        guard let actual = engine.executablePath(of: pid) else { return false }
        guard let expectedPath, !expectedPath.isEmpty else { return true }
        if actual == expectedPath { return true }
        let a = URL(fileURLWithPath: actual).resolvingSymlinksInPath().path
        let e = URL(fileURLWithPath: expectedPath).resolvingSymlinksInPath().path
        return a == e
    }

    // MARK: Не даём системе уснуть в игровом режиме

    private func beginSleepAssertion() {
        guard !hasSleepAssertion else { return }
        var id: IOPMAssertionID = 0
        let reason = "GameMode: prevent idle sleep" as CFString
        let kr = IOPMAssertionCreateWithName(
            kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
            IOPMAssertionLevel(kIOPMAssertionLevelOn),
            reason,
            &id
        )
        if kr == kIOReturnSuccess {
            sleepAssertion = id
            hasSleepAssertion = true
        }
    }

    private func endSleepAssertion() {
        if hasSleepAssertion {
            IOPMAssertionRelease(sleepAssertion)
            hasSleepAssertion = false
        }
    }
}
