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

    // Игровой хаб — отдельный helper-процесс GameModeHub.app
    var hubProcess: Process?
    var hubKind: HubLaunchMode?
    var hubExpected = false            // интерактивный хаб должен быть на экране (режим активен, игры нет)
    var gameHasLoadingOverlay = false  // поверх запускаемой игры сейчас экран загрузки хаба
    var hubKillDeadline: Date?
    var hubCrashTimes: [Date] = []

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
            killHub(reason: "завершение приложения")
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
        // Пока на экране игровой хаб или его экран загрузки, пилюля HUD не нужна.
        if hubProcess?.isRunning == true { return }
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
                } else if req.action == "hubPlay" {
                    beginHubPlay(req)
                } else if req.action == "exit" {
                    beginExit()
                } else if req.action == "display" {
                    applyHubDisplay(req.value ?? "")
                } else if req.action == "setting" {
                    applyHubSetting(key: req.path, value: req.value)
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
        if hubProcess != nil { killHub(reason: "новый вход в режим") }
        busy = true
        pendingAction = nil
        // Сразу показываем полноэкранный экран входа — такой же, как при выключении
        // режима. После завершения входа он плавно уступит место библиотеке хаба.
        if !launchHub(mode: .enter) {
            hud.showWorking("Включаю игровой режим…")
        }

        let config = engine.loadConfig()
        let candidates = config.quitApps ? appsToQuit(config: config) : []
        engineQueue.async {
            let result = self.engine.enter(config: config, appsToQuit: candidates)
            DispatchQueue.main.async {
                self.busy = false
                self.active = result.ok
                if result.ok {
                    self.mediaKeys?.enable()
                    if config.preventSleep { self.beginSleepAssertion() }
                    if self.hubProcess?.isRunning == true {
                        // Экран входа уже на экране — превращаем его в интерактивный хаб.
                        self.hubKind = .hub
                        self.hubExpected = true
                        self.notifyHub(HubNotify.enterFinished)
                    } else if !self.launchHub(mode: .hub) {
                        // Если helper не запустился — остаёмся с активной пилюлей HUD,
                        // чтобы режимом всё равно можно было управлять.
                        self.hud.showActive(freedMB: result.state.freedEstimateMB)
                    }
                } else {
                    if self.hubKind == .enter { self.killHub(reason: "не удалось включить режим") }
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
            killHub(reason: "режим уже выключен")
            mediaKeys?.disable()
            endSleepAssertion()
            hud.hide()
            return
        }
        // Ручной выход: мониторинг игры больше не нужен.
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
        gameHasLoadingOverlay = false
        hubKillDeadline = nil
        hubExpected = false
        busy = true
        exiting = true
        pendingAction = nil
        // Если хаб уже на экране (или крутит экран загрузки) — показываем на нём
        // «Выключаю режим…» и убиваем его только после восстановления системы.
        // Иначе, как и раньше, работает пилюля HUD.
        if hubProcess != nil {
            notifyHub(HubNotify.showShutdown)
            hud.hide()
        } else {
            hud.showWorking("Возвращаю систему…")
        }
        engineQueue.async {
            _ = self.engine.exit(reason: reason)
            DispatchQueue.main.async {
                self.busy = false
                self.exiting = false
                self.active = false
                self.endSleepAssertion()
                self.mediaKeys?.disable()
                self.killHub(reason: "режим выключен")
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
            if bundleID == "com.apple.finder" || bundleID == "local.gamemode.agent" || bundleID == "local.gamemode.hub" { continue }
            if let hubPID = hubProcess?.processIdentifier, app.processIdentifier == hubPID { continue }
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

    // MARK: Игровой хаб (helper-процесс GameModeHub.app)

    private func hubExecutableURL() -> URL? {
        let bundled = Bundle.main.bundleURL
            .appendingPathComponent("Contents/Helpers/GameModeHub.app/Contents/MacOS/GameModeHub")
        if FileManager.default.isExecutableFile(atPath: bundled.path) { return bundled }
        let exe = Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])
        let alt = exe.deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Helpers/GameModeHub.app/Contents/MacOS/GameModeHub")
        return FileManager.default.isExecutableFile(atPath: alt.path) ? alt : nil
    }

    private func notifyHub(_ name: Notification.Name, userInfo: [String: String]? = nil) {
        DistributedNotificationCenter.default().postNotificationName(
            name, object: nil, userInfo: userInfo, deliverImmediately: true
        )
    }

    /// Запускает helper хаба: интерактивный (`--hub`) или только экран загрузки (`--loading`).
    @discardableResult
    private func launchHub(mode: HubLaunchMode, gameName: String = "", gamePath: String = "") -> Bool {
        if hubProcess != nil { killHub(reason: "перезапуск хаба") }
        guard let executable = hubExecutableURL() else {
            engine.log("хаб: не найден GameModeHub.app в составе GameMode.app")
            return false
        }
        let process = Process()
        process.executableURL = executable
        var args: [String]
        switch mode {
        case .hub:
            args = ["--hub"]
        case .loading:
            args = ["--loading", gameName, gamePath]
        case .enter:
            args = ["--enter"]
        }
        args += ["--parent", "\(getpid())"]
        process.arguments = args
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            engine.log("хаб: не удалось запустить GameModeHub: \(error.localizedDescription)")
            return false
        }
        let pid = process.processIdentifier
        process.terminationHandler = { [weak self] _ in
            DispatchQueue.main.async { self?.hubProcessTerminated(pid: pid) }
        }
        hubProcess = process
        hubKind = mode
        hubKillDeadline = nil
        gameHasLoadingOverlay = false
        hubExpected = (mode == .hub)
        hud.hide()
        switch mode {
        case .hub:
            engine.log("хаб: запущен интерактивный хаб (pid \(pid))")
        case .loading:
            engine.log("хаб: запущен экран загрузки «\(gameName)» (pid \(pid))")
        case .enter:
            engine.log("хаб: запущен экран включения режима (pid \(pid))")
        }
        return true
    }

    /// Закрывает процесс хаба (если он запущен) и сбрасывает связанные флаги.
    private func killHub(reason: String) {
        hubExpected = false
        gameHasLoadingOverlay = false
        hubKillDeadline = nil
        guard let process = hubProcess else {
            hubKind = nil
            return
        }
        let pid = process.processIdentifier
        hubProcess = nil
        hubKind = nil
        engine.log("хаб: закрываю процесс (pid \(pid), причина: \(reason))")
        if process.isRunning { process.terminate() }
        // Страховка: если хаб не завершился по SIGTERM, добиваем, чтобы он не висел поверх игры.
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.4) {
            if process.isRunning, pid > 0 { kill(pid, SIGKILL) }
        }
    }

    private func hubProcessTerminated(pid: pid_t) {
        guard let process = hubProcess, process.processIdentifier == pid else { return }
        hubProcess = nil
        let kind = hubKind
        hubKind = nil
        hubKillDeadline = nil
        let wasExpected = hubExpected
        hubExpected = false

        if gameHasLoadingOverlay {
            // Хаб упал, пока поверх игры висел экран загрузки — просто показываем HUD игры.
            gameHasLoadingOverlay = false
            if active, !busy, !exiting, let spec = gameSpec, gameApp != nil {
                hud.showActive(freedMB: engine.loadState()?.freedEstimateMB ?? 0, gameName: spec.name)
            }
        }
        if wasExpected {
            engine.log("хаб: процесс завершился неожиданно")
            if active, !busy, !exiting { scheduleHubRelaunch() }
        } else if kind != nil {
            engine.log("хаб: процесс завершился")
        }
    }

    /// Перезапуск интерактивного хаба после неожиданного падения (не больше 3 раз за 30 с).
    private func scheduleHubRelaunch() {
        let now = Date()
        hubCrashTimes = hubCrashTimes.filter { now.timeIntervalSince($0) < 30 }
        guard hubCrashTimes.count < 3 else {
            engine.log("хаб: слишком часто завершается — оставляю HUD")
            hud.showActive(freedMB: engine.loadState()?.freedEstimateMB ?? 0, note: "Хаб недоступен — выйдите: ⌃⌥⌘G")
            return
        }
        hubCrashTimes.append(now)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self, self.active, !self.busy, !self.exiting else { return }
            guard self.pendingAction != "exit", self.pendingPlay == nil, self.gameApp == nil else { return }
            guard let state = self.engine.loadState(), state.active, state.phase == "active", state.gameName == nil else { return }
            guard self.hubProcess == nil else { return }
            if !self.launchHub(mode: .hub) {
                self.hud.showActive(freedMB: state.freedEstimateMB, note: "Хаб недоступен — выйдите: ⌃⌥⌘G")
            }
        }
    }

    /// Сообщает хабу, что запуск игры не удался: хаб убирает экран загрузки и показывает ошибку.
    private func rejectHubPlay(_ message: String) {
        engine.log("хаб: запуск игры отклонён — \(message)")
        gameHasLoadingOverlay = false
        hubKillDeadline = nil
        if let process = hubProcess, process.isRunning {
            hubExpected = true
            notifyHub(HubNotify.cancelLoading, userInfo: ["message": message])
        } else if active, !busy, !exiting {
            scheduleHubRelaunch()
            if hubProcess == nil {
                hud.showActive(freedMB: engine.loadState()?.freedEstimateMB ?? 0, note: "\(message) — выйдите: ⌃⌥⌘G")
            }
        }
    }

    /// Команда хаба `hubPlay`: запуск выбранной в хабе игры.
    private func beginHubPlay(_ raw: PlayCommand) {
        guard active, !busy, !exiting else {
            engine.log("хаб: hubPlay проигнорирован (режим занят)")
            return
        }
        guard hubProcess != nil else { return }
        guard gameApp == nil else {
            rejectHubPlay("Игра уже запущена")
            return
        }
        let url = URL(fileURLWithPath: (raw.path as NSString).expandingTildeInPath).standardizedFileURL.resolvingSymlinksInPath()
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue, url.pathExtension.lowercased() == "app" else {
            rejectHubPlay("Игра не найдена: \(raw.name.isEmpty ? raw.path : raw.name)")
            return
        }
        var spec = raw
        spec.action = "play"
        spec.path = url.path
        if spec.name.isEmpty { spec.name = GameLibrary.displayName(forApp: url) }
        hubExpected = false
        launchOrAttachGame(spec, url: url, fromHub: true)
    }

    /// Команда хаба `display`: сохранить выбор разрешения и переключить дисплей прямо в режиме.
    private func applyHubDisplay(_ raw: String) {
        let spec = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !spec.isEmpty else { return }
        guard active, !busy, !exiting, hubProcess?.isRunning == true else {
            engine.log("хаб: команда разрешения проигнорирована (режим не активен или хаб закрыт)")
            return
        }
        var config = engine.loadConfig()
        guard config.displayMode != spec else { return }
        config.displayMode = spec
        engine.saveConfig(config)
        engine.log("хаб: разрешение экрана → \(spec)")
        engineQueue.async { [weak self] in self?.engine.switchDisplayDuringMode(spec: spec) }
    }

    /// Команда хаба `setting`: изменить настройку режима (ключ в path, значение в value).
    private func applyHubSetting(key: String, value: String?) {
        guard active, !busy, !exiting, hubProcess?.isRunning == true else {
            engine.log("хаб: команда настройки «\(key)» проигнорирована (режим не активен или хаб закрыт)")
            return
        }
        let on = value == "1" || value?.lowercased() == "true" || value?.lowercased() == "yes"
        var config = engine.loadConfig()
        switch key {
        case "quitApps":
            guard config.quitApps != on else { return }
            config.quitApps = on
            engine.saveConfig(config)
            engine.log("хаб: закрывать приложения при входе → \(on ? "да" : "нет")")
        case "reopenApps":
            guard config.reopenApps != on else { return }
            engine.updateReopenApps(on)
            engine.log("хаб: открывать приложения после выхода → \(on ? "да" : "нет")")
        case "preventSleep":
            guard config.preventSleep != on else { return }
            config.preventSleep = on
            engine.saveConfig(config)
            if on { beginSleepAssertion() } else { endSleepAssertion() }
            engine.log("хаб: не давать Mac засыпать → \(on ? "да" : "нет")")
        case "libraryStyle":
            let raw = (value ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard let style = HubLibraryStyle(rawValue: raw) else { return }
            guard config.libraryStyle != style.rawValue else { return }
            config.libraryStyle = style.rawValue
            engine.saveConfig(config)
            engine.log("хаб: вид библиотеки → \(style.title.lowercased())")
        default:
            break
        }
    }

    /// Экран загрузки поверх игры закрывается, когда окно игры готово (или истёк срок ожидания).
    /// После этого хаб убивается, а на экране появляется активная пилюля HUD.
    private func maybeDismissLoadingHub() {
        guard gameHasLoadingOverlay, let deadline = hubKillDeadline else { return }
        guard gameWindowDone || Date() >= deadline else { return }
        gameHasLoadingOverlay = false
        hubKillDeadline = nil
        if hubProcess != nil { killHub(reason: "игра готова") }
        guard active, !busy, !exiting, gameApp != nil, let spec = gameSpec else { return }
        hud.showActive(freedMB: engine.loadState()?.freedEstimateMB ?? 0, gameName: spec.name)
    }

    /// После выхода игры режим остаётся включённым: открываем хаб заново.
    private func returnToHubAfterGame() {
        guard active, !busy, !exiting, pendingAction != "exit", pendingPlay == nil else { return }
        guard let state = engine.loadState(), state.active else { return }
        if !launchHub(mode: .hub) {
            hud.showActive(freedMB: state.freedEstimateMB, note: "Хаб недоступен — выйдите: ⌃⌥⌘G")
        }
    }

    // MARK: Запуск игры (лаунчер / `gamemode play`) и возврат в хаб после её завершения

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

    /// Вход в режим (если ещё не вошли) и запуск выбранной игры; после её выхода — возврат в игровой хаб.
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
        if busy {
            pendingPlay = spec
            notifyHub(HubNotify.showLoading, userInfo: ["name": spec.name, "path": spec.path])
            return
        }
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
        // Пока идёт вход в режим, показываем полноэкранный экран загрузки (хаб в режиме `--loading`).
        // Если helper не запустился — работает обычная пилюля HUD.
        if !launchHub(mode: .loading, gameName: spec.name, gamePath: spec.path) {
            hud.showWorking("Включаю игровой режим…")
        }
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
                    // Если за время входа пользователь попросил выйти или запустить другую игру,
                    // не запускаем устаревший запрос — runPending ниже займётся новым.
                    if self.pendingAction != "exit" && self.pendingPlay == nil {
                        self.launchOrAttachGame(spec, url: url)
                    }
                } else {
                    self.mediaKeys?.disable()
                    self.killHub(reason: "не удалось войти в игровой режим")
                    self.hud.hide()
                    self.engine.log("play: не удалось войти в игровой режим")
                }
                self.runPending()
                self.terminateIfRequested()
            }
        }
    }

    private func launchOrAttachGame(_ spec: PlayCommand, url: URL, fromHub: Bool = false) {
        // Новый запуск отменяет доставку результата предыдущего незавершённого запуска.
        gameLaunchSeq += 1
        let seq = gameLaunchSeq
        if let hub = hubProcess, hub.isRunning {
            // Экран загрузки: обновляем имя (прямой `gamemode play`) или показываем его поверх
            // интерактивного хаба, если игра запускается напрямую при уже открытом хабе.
            hubExpected = false
            notifyHub(HubNotify.showLoading, userInfo: ["name": spec.name, "path": spec.path])
        }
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
                    // monitorGame разберётся и вернёт хаб.
                    self.attachGameSession(app: app, spec: spec, alreadyRunning: false)
                } else {
                    let msg = error?.localizedDescription ?? "приложение не запустилось"
                    self.engine.log("play: не удалось запустить \(spec.name) (\(url.path)): \(msg)")
                    if fromHub {
                        // Режим не выключаем: хаб просто убирает экран загрузки и показывает ошибку.
                        self.rejectHubPlay("Не удалось запустить \(spec.name)")
                    } else {
                        self.hud.showActive(
                            freedMB: self.engine.loadState()?.freedEstimateMB ?? 0,
                            note: "Не удалось запустить \(spec.name) — выйдите: ⌃⌥⌘G"
                        )
                        self.beginExit(reason: "play-launch-failed")
                    }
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
        engine.log("игра: \(spec.name) (\(pidText)) \(how); после выхода вернётся игровой хаб")
        updateGameState(name: spec.name, path: spec.path, pid: pid, autoExit: true)
        gameWindowDone = false
        gameWindowInFlight = false
        gameWindowAttempts = 0
        gameWindowPid = pid
        gameWindowPermLogged = false
        if let hub = hubProcess, hub.isRunning {
            // Пока окно игры не готово, поверх неё крутится экран загрузки хаба.
            // Как только окно развернётся (или истечёт срок ожидания), хаб будет убит и появится HUD.
            hubExpected = false
            gameHasLoadingOverlay = true
            hubKillDeadline = Date().addingTimeInterval(GameWindowHelper.isTrusted ? 12.0 : 2.5)
            hud.hide()
        } else {
            gameHasLoadingOverlay = false
            hubKillDeadline = nil
            if let state = engine.loadState() {
                hud.showActive(freedMB: state.freedEstimateMB, gameName: spec.name)
            }
        }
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
            maybeDismissLoadingHub()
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
                self.maybeDismissLoadingHub()
            }
        }
    }

    /// Раз в тик проверяет, жива ли игра. Если завершилась — режим НЕ выключается:
    /// текущая игра забывается, а на экран возвращается игровой хаб.
    /// Так происходит и для «взрослой» игры, и для обёртки/лаунчера, закрывшейся за первые 6 с
    /// (режим просто остаётся включённым с хабом — пользователь может запустить игру снова или выйти).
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
            maybeDismissLoadingHub()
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
        gameHasLoadingOverlay = false
        hubKillDeadline = nil

        if hubProcess != nil { killHub(reason: "игра завершилась") }
        engineQueue.async { [weak self] in self?.engine.clearGame() }

        if armed {
            let worked = wasAlreadyRunning ? "была запущена до входа" : "работала \(Int(lived)) с"
            engine.log("игра завершилась: \(name) (\(worked)) — возвращаюсь в игровой хаб")
        } else {
            let kind = wasLauncher ? "обёртка/лаунчер" : "приложение"
            engine.log("\(kind) «\(name)» завершилось через \(String(format: "%.1f", lived)) с (< \(Int(launcherGrace)) с) — возвращаюсь в хаб, режим остаётся включённым")
        }
        returnToHubAfterGame()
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
