import AppKit
import QuartzCore
import CoreGraphics
import IOKit.ps
import GameController
import UniformTypeIdentifiers

/// Полноэкранное безрамочное окно хаба: умеет становиться ключевым без заголовка.
final class HubWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

final class HubAppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, HubRootDelegate {
    let engine = GameModeEngine.shared
    let options: HubLaunchOptions

    var window: HubWindow!
    var root: HubRootView!

    private var clockTimer: Timer?
    private var watchdogTimer: Timer?
    private var gamepadTimer: Timer?
    private var keyMonitor: Any?
    private var observerTokens: [NSObjectProtocol] = []
    private var displayRefreshWork: DispatchWorkItem?
    private var scanGeneration = 0
    private let scanQueue = DispatchQueue(label: "local.gamemode.hub.scan", qos: .userInitiated)
    private let launchedAt = Date()
    private var sawActiveState = false
    private var batteryTick = 0
    private var exitRequested = false
    private var shuttingDown = false
    /// Открытый системный диалог выбора приложения: пока он показан, клавиатура
    /// и геймпад принадлежат ему, а не хабу.
    private var activeOpenPanel: NSOpenPanel?
    private var lastPad = PadState()
    private var lastFreedMB = -1
    private var lastClosedApps = -1
    private var libraryStyle: HubLibraryStyle = .console
    /// Хаб уже показывает интерактивный интерфейс (а не экран входа/загрузки).
    private var interactiveReady = false

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.dateFormat = "HH:mm"
        return f
    }()

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.dateFormat = "EEE, d MMM"
        return f
    }()

    init(options: HubLaunchOptions) {
        self.options = options
        super.init()
    }

    // MARK: Жизненный цикл приложения

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        buildWindow()
        installKeyMonitor()
        installObservers()
        installTimers()
        startInitialMode()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        shuttingDown = true
        clockTimer?.invalidate()
        watchdogTimer?.invalidate()
        gamepadTimer?.invalidate()
        displayRefreshWork?.cancel()
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        for token in observerTokens {
            NotificationCenter.default.removeObserver(token)
            DistributedNotificationCenter.default().removeObserver(token)
        }
        observerTokens = []
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    // MARK: Окно во весь экран главного дисплея

    private var primaryScreen: NSScreen? {
        NSScreen.screens.first ?? NSScreen.main
    }

    private func buildWindow() {
        let screenFrame = primaryScreen?.frame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let win = HubWindow(contentRect: screenFrame, styleMask: [.borderless], backing: .buffered, defer: false)
        win.setFrame(screenFrame, display: false)
        win.isOpaque = true
        win.backgroundColor = .black
        win.hasShadow = false
        // Выше невидимого окна MenuBar (уровень 24), иначе физические клики
        // в верхней полосе экрана перехватывает системная строка меню.
        win.level = .statusBar
        win.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        win.isMovable = false
        win.isMovableByWindowBackground = false
        win.acceptsMouseMovedEvents = true
        win.isReleasedWhenClosed = false
        win.animationBehavior = .none
        win.delegate = self
        win.title = "MacGameMode"

        let view = HubRootView(frame: NSRect(origin: .zero, size: screenFrame.size))
        view.autoresizingMask = [.width, .height]
        view.delegate = self
        win.contentView = view
        window = win
        root = view

        win.makeKeyAndOrderFront(nil)
        win.orderFrontRegardless()
        NSApp.activate(ignoringOtherApps: true)
    }

    private func presentWindow() {
        guard window != nil else { return }
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
        NSApp.activate(ignoringOtherApps: true)
    }

    private func startInitialMode() {
        switch options.mode {
        case .hub:
            interactiveReady = true
            let config = engine.loadConfig()
            libraryStyle = HubLibraryStyle.from(config.libraryStyle)
            root.setLibraryStyle(libraryStyle, notify: false)
            refreshSettings(focusFirst: false)
            refreshGames()
            presentWindow()
            engine.log("хаб запущен (интерактивный режим)")
        case .loading:
            root.beginInLoadingOnlyMode(name: options.gameName, path: options.gamePath)
            presentWindow()
            engine.log("хаб запущен (экран загрузки: \(options.gameName))")
        case .enter:
            root.beginInEnteringMode()
            presentWindow()
            engine.log("хаб запущен (экран включения режима)")
        }
        updateClock()
        updateBattery()
    }

    // MARK: Таймеры

    private func installTimers() {
        let clock = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.updateClock()
            self?.root.refreshControlCenterIfOpen()
            self?.batteryTick += 1
            if self?.batteryTick ?? 0 >= 5 {
                self?.batteryTick = 0
                self?.updateBattery()
            }
        }
        RunLoop.main.add(clock, forMode: .common)
        clockTimer = clock

        let watchdog = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            self?.watchdogTick()
        }
        RunLoop.main.add(watchdog, forMode: .common)
        watchdogTimer = watchdog

        let padTimer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            self?.pollGamepad()
        }
        RunLoop.main.add(padTimer, forMode: .common)
        gamepadTimer = padTimer
    }

    private func updateClock() {
        let now = Date()
        root.topBar.updateClock(Self.timeFormatter.string(from: now),
                                dateText: Self.dateFormatter.string(from: now))
    }

    private func updateBattery() {
        guard let info = Self.batteryInfo() else {
            root.topBar.updateBattery(level: nil, charging: false)
            return
        }
        root.topBar.updateBattery(level: info.level, charging: info.charging)
    }

    private static func batteryInfo() -> (level: Int, charging: Bool)? {
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() as? [CFTypeRef] else {
            return nil
        }
        for source in list {
            guard let raw = IOPSGetPowerSourceDescription(snapshot, source)?.takeUnretainedValue(),
                  let desc = raw as? [String: Any] else { continue }
            guard (desc[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType else { continue }
            let current = desc[kIOPSCurrentCapacityKey] as? Int
            let maxCap = desc[kIOPSMaxCapacityKey] as? Int
            guard let current, let maxCap, maxCap > 0 else { continue }
            let level = max(0, min(100, Int((Double(current) / Double(maxCap) * 100.0).rounded())))
            let charging = (desc[kIOPSIsChargingKey] as? Bool) ?? false
            return (level, charging)
        }
        return nil
    }

    // MARK: Watchdog: родитель, состояние режима

    private func parentIsGone() -> Bool {
        if options.parentPID > 0 {
            if kill(options.parentPID, 0) != 0 && errno == ESRCH { return true }
            return false
        }
        return getppid() == 1
    }

    private func watchdogTick() {
        guard !shuttingDown else { return }
        if parentIsGone() {
            engine.log("хаб: агент завершился — закрываю хаб")
            shutdownSelf()
            return
        }
        let state = engine.loadState()
        if let state, state.active {
            sawActiveState = true
            let freed = state.freedEstimateMB
            let closed = state.quitApps.count
            if freed != lastFreedMB || closed != lastClosedApps {
                lastFreedMB = freed
                lastClosedApps = closed
                root.updateStats(freedMB: freed, closedApps: closed)
            }
            return
        }
        // Экран входа: как только агент включил режим, открываем интерфейс хаба.
        // Уведомление enterFinished обычно приходит раньше; это страховка.
        if options.mode == .enter && !interactiveReady {
            return
        }
        // Режим выключен (state.json отсутствует или active=false).
        if interactiveReady {
            if sawActiveState || Date().timeIntervalSince(launchedAt) > 3.0 {
                engine.log("хаб: игровой режим не активен — закрываю хаб")
                shutdownSelf()
            }
        } else if sawActiveState {
            engine.log("хаб: игровой режим выключен — закрываю экран загрузки")
            shutdownSelf()
        }
    }

    /// Превращает экран входа в полноценный хаб: подгружает настройки и библиотеку,
    /// плавно убирает экран «Включаю игровой режим…».
    private func activateEnteredHub() {
        guard options.mode == .enter, !interactiveReady, !shuttingDown else { return }
        interactiveReady = true
        let config = engine.loadConfig()
        libraryStyle = HubLibraryStyle.from(config.libraryStyle)
        root.setLibraryStyle(libraryStyle, notify: false)
        refreshSettings(focusFirst: false)
        refreshGames()
        root.finishEntering()
        engine.log("хаб: вход в режим завершён, открываю библиотеку")
    }

    private func shutdownSelf() {
        guard !shuttingDown else { return }
        shuttingDown = true
        NSApp.terminate(nil)
    }

    // MARK: Наблюдатели

    private func installObservers() {
        let center = NotificationCenter.default
        observerTokens.append(center.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            self?.screensChanged()
        })

        let distributed = DistributedNotificationCenter.default()
        observerTokens.append(distributed.addObserver(
            forName: HubNotify.cancelLoading, object: nil, queue: .main
        ) { [weak self] note in
            let message = note.userInfo?["message"] as? String
            self?.root.cancelLoading(message: message)
        })
        observerTokens.append(distributed.addObserver(
            forName: HubNotify.showLoading, object: nil, queue: .main
        ) { [weak self] note in
            guard let self else { return }
            let info = note.userInfo
            let name = info?["name"] as? String ?? ""
            let path = info?["path"] as? String ?? ""
            self.root.showExternalLoading(name: name, path: path)
        })
        observerTokens.append(distributed.addObserver(
            forName: HubNotify.showShutdown, object: nil, queue: .main
        ) { [weak self] _ in
            self?.root.showShutdown()
        })
        observerTokens.append(distributed.addObserver(
            forName: HubNotify.enterFinished, object: nil, queue: .main
        ) { [weak self] _ in
            self?.activateEnteredHub()
        })
        observerTokens.append(distributed.addObserver(
            forName: HubNotify.show, object: nil, queue: .main
        ) { [weak self] _ in
            self?.presentWindow()
        })
    }

    private func screensChanged() {
        guard !shuttingDown, let frame = primaryScreen?.frame else { return }
        if window.frame != frame {
            window.setFrame(frame, display: true)
        }
        let size = frame.size
        if root.frame.size != size {
            root.frame = NSRect(origin: .zero, size: size)
        }
        window.contentView?.frame = NSRect(origin: .zero, size: size)
        root.needsLayout = true
        root.layoutSubtreeIfNeeded()

        // После переключения разрешения дисплея обновляем подписи и список режимов.
        displayRefreshWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.shuttingDown, self.interactiveReady else { return }
            self.refreshSettings(focusFirst: false)
        }
        displayRefreshWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }

    // MARK: Клавиатура

    private func installKeyMonitor() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            return self.handleKey(event) ? nil : event
        }
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        // Клавиши чужого окна (например, системного диалога выбора файла)
        // не перехватываем.
        if activeOpenPanel != nil { return false }
        if let window, event.window !== window { return false }
        let code = event.keyCode
        let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])

        // Системные сочетания скриншотов (⌘⇧3/4/5/6, в том числе с ⌃ — в буфер)
        // не перехватываем, чтобы они работали поверх открытого хаба.
        if mods.contains(.command), mods.contains(.shift), [20, 21, 22, 23].contains(code) {
            return false
        }

        if mods.contains(.command) {
            if code == 12 { requestExitMode() } // ⌘Q — штатный выход из режима
            return true
        }
        if mods.contains(.option) || mods.contains(.control) { return true }
        if mods.contains(.shift) {
            if code == 48 { root.handle(.toggleSection) }
            return true
        }

        let repeatable = [123, 124, 125, 126].contains(code)
        if event.isARepeat && !repeatable {
            return true
        }
        switch code {
        case 123: root.handle(.left)
        case 124: root.handle(.right)
        case 125: root.handle(.down)
        case 126: root.handle(.up)
        case 36, 76, 49: root.handle(.confirm)
        case 53: root.handle(.back)
        case 48: root.handle(.toggleSection)
        default: break
        }
        return true
    }

    // MARK: Геймпад (GameController): крестовина/стик, A, B, Menu

    private struct PadState: Equatable {
        var up = false, down = false, left = false, right = false
        var confirm = false, back = false, menu = false
    }

    private func pollGamepad() {
        guard !shuttingDown else { return }
        if activeOpenPanel != nil { lastPad = PadState(); return }
        guard let pad = GCController.controllers().compactMap({ $0.extendedGamepad }).first else {
            lastPad = PadState()
            return
        }
        let t: Float = 0.45
        let state = PadState(
            up: pad.dpad.up.isPressed || pad.leftThumbstick.up.value > t,
            down: pad.dpad.down.isPressed || pad.leftThumbstick.down.value > t,
            left: pad.dpad.left.isPressed || pad.leftThumbstick.left.value > t,
            right: pad.dpad.right.isPressed || pad.leftThumbstick.right.value > t,
            confirm: pad.buttonA.isPressed,
            back: pad.buttonB.isPressed,
            menu: pad.buttonMenu.isPressed
        )
        func pressed(_ new: Bool, _ old: Bool) -> Bool { new && !old }
        if pressed(state.up, lastPad.up) { root.handle(.up) }
        if pressed(state.down, lastPad.down) { root.handle(.down) }
        if pressed(state.left, lastPad.left) { root.handle(.left) }
        if pressed(state.right, lastPad.right) { root.handle(.right) }
        if pressed(state.confirm, lastPad.confirm) { root.handle(.confirm) }
        if pressed(state.back, lastPad.back) { root.handle(.back) }
        if pressed(state.menu, lastPad.menu) { root.handle(.toggleSection) }
        lastPad = state
    }

    // MARK: Данные

    private func currentDisplaySummary() -> String {
        if let record = engine.currentDisplayRecord(displayID: CGMainDisplayID()) {
            return record.summary
        }
        let scale = window?.backingScaleFactor ?? 1
        let w = Int(root.bounds.width.rounded())
        let h = Int(root.bounds.height.rounded())
        return "\(w)×\(h) pt (backing \(Int((CGFloat(w) * scale).rounded()))×\(Int((CGFloat(h) * scale).rounded())) px)"
    }

    private func refreshSettings(focusFirst: Bool) {
        guard interactiveReady else { return }
        let config = engine.loadConfig()
        let choices = engine.displayModeChoices()
        root.configureSettings(
            choices: choices,
            selectedSpec: config.displayMode,
            quitApps: config.quitApps,
            reopenApps: config.reopenApps,
            preventSleep: config.preventSleep,
            currentDisplay: currentDisplaySummary(),
            focusFirst: focusFirst
        )
    }

    private func refreshGames() {
        scanGeneration += 1
        let generation = scanGeneration
        root.setGamesLoading()
        let folders = engine.loadConfig().gameFolders
        scanQueue.async { [weak self] in
            let entries = GameLibrary.discoveredGames(extraFolders: folders)
            DispatchQueue.main.async {
                guard let self, !self.shuttingDown, generation == self.scanGeneration, self.interactiveReady else { return }
                let items = entries.map { entry -> HubGameItem in
                    let icon = NSWorkspace.shared.icon(forFile: entry.path)
                    icon.size = NSSize(width: 128, height: 128)
                    return HubGameItem(entry: entry, icon: icon)
                }
                self.root.setGames(items)
            }
        }
    }

    private func send(_ command: PlayCommand) {
        let encoder = JSONEncoder()
        guard let data = try? encoder.encode(command),
              let text = String(data: data, encoding: .utf8) else { return }
        engine.writeCommand(text)
    }

    private func notifyHub(_ name: Notification.Name, userInfo: [String: String]? = nil) {
        DistributedNotificationCenter.default().postNotificationName(
            name, object: nil, userInfo: userInfo, deliverImmediately: true
        )
    }

    // MARK: HubRootDelegate

    func hubLaunchGame(_ entry: GameEntry) {
        guard interactiveReady, !exitRequested else { return }
        engine.log("хаб: запускаю игру «\(entry.name)»")
        send(PlayCommand(action: "hubPlay", path: entry.path, name: entry.name))
    }

    func hubRefreshGames() {
        refreshGames()
    }

    func hubBrowseGame() {
        guard interactiveReady, !exitRequested else { return }
        // Повторный клик по «Добавить игру» просто поднимает уже открытый диалог.
        if let existing = activeOpenPanel {
            existing.makeKeyAndOrderFront(nil)
            return
        }
        let panel = NSOpenPanel()
        panel.title = "Добавить игру"
        panel.message = "Выберите приложение игры (.app)"
        panel.prompt = "Запустить"
        panel.allowedContentTypes = [.applicationBundle]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.treatsFilePackagesAsDirectories = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications")

        // Окно хаба висит на уровне .statusBar (выше строки меню), поэтому
        // системный диалог оказывался под ним. На время выбора опускаем хаб
        // до обычного уровня, а диалог поднимаем над ним; после закрытия
        // возвращаем хаб на его уровень и делаем ключевым.
        let hubLevel = window?.level ?? .statusBar
        window?.level = .normal
        panel.level = .modalPanel
        activeOpenPanel = panel
        NSApp.activate(ignoringOtherApps: true)
        panel.begin { [weak self] response in
            guard let self else { return }
            self.activeOpenPanel = nil
            self.window?.level = hubLevel
            self.presentWindow()
            guard response == .OK, let url = panel.url else { return }
            guard let entry = GameLibrary.makeEntry(url: url, forced: true) else {
                self.root.showToast(message: "Не удалось открыть выбранное приложение")
                return
            }
            self.root.showLoadingForGame(entry)
            self.hubLaunchGame(entry)
        }
        panel.orderFrontRegardless()
    }

    func hubExitMode() {
        requestExitMode()
    }

    private func requestExitMode() {
        guard !exitRequested else { return }
        exitRequested = true
        engine.log("хаб: запрошен выход из игрового режима")
        root.showShutdown()
        send(PlayCommand(action: "exit"))
    }

    func hubSelectResolution(_ spec: String) {
        guard interactiveReady else { return }
        engine.log("хаб: выбрано разрешение \(spec)")
        send(PlayCommand(action: "display", value: spec))
    }

    func hubSetToggle(key: String, value: Bool) {
        guard interactiveReady else { return }
        send(PlayCommand(action: "setting", path: key, value: value ? "1" : "0"))
    }

    func hubSetSetting(key: String, value: String) {
        guard interactiveReady else { return }
        if key == "libraryStyle" {
            let style = HubLibraryStyle.from(value)
            libraryStyle = style
            send(PlayCommand(action: "setting", path: key, value: style.rawValue))
        }
    }

    func hubPageChanged(_ section: HubSection) {
        if section == .settings {
            refreshSettings(focusFirst: true)
        }
    }
}
