import AppKit
import QuartzCore

// MARK: - Общие типы навигации

enum HubAction {
    case left, right, up, down
    case confirm, back
    case toggleSection
}

struct HubGameItem {
    let entry: GameEntry
    let icon: NSImage
}

protocol HubRootDelegate: AnyObject {
    func hubLaunchGame(_ entry: GameEntry)
    func hubRefreshGames()
    func hubBrowseGame()
    func hubExitMode()
    func hubSelectResolution(_ spec: String)
    func hubSetToggle(key: String, value: Bool)
    func hubPageChanged(_ section: HubSection)
}

// MARK: - Всплывающее сообщение (например, ошибка запуска игры)

final class HubToastView: HubFlippedView {
    private let glass = HubGlassPanel(cornerRadius: 21, tint: NSColor(hex: 0xFF3B4E, alpha: 0.30))
    private let iconView = NSImageView()
    private let label = HubTheme.label("", size: 12.5, weight: .semibold)
    private var text: String = ""

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        addSubview(glass)
        iconView.imageScaling = .scaleProportionallyDown
        iconView.contentTintColor = NSColor.white.withAlphaComponent(0.95)
        addSubview(iconView)
        label.textColor = NSColor.white.withAlphaComponent(0.96)
        label.maximumNumberOfLines = 1
        label.lineBreakMode = .byTruncatingTail
        addSubview(label)
        isHidden = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func configure(message: String, symbol: String, tint: NSColor) {
        text = message
        label.stringValue = message
        glass.setTint(tint.withAlphaComponent(0.30))
        iconView.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 14, weight: .semibold))
        iconView.contentTintColor = NSColor.white.withAlphaComponent(0.95)
        needsLayout = true
    }

    func preferredWidth(maxWidth: CGFloat) -> CGFloat {
        let textW = ceil((text as NSString).size(withAttributes: [.font: HubTheme.font(13.5, .semibold)]).width)
        return min(maxWidth, max(260, textW + 18 + 10 + 20 + 22))
    }

    override func layout() {
        super.layout()
        glass.frame = bounds
        glass.setCornerRadius(bounds.height / 2)
        let iconSide: CGFloat = 18
        iconView.frame = NSRect(x: 16, y: floor((bounds.height - iconSide) / 2), width: iconSide, height: iconSide)
        label.font = HubTheme.font(13.5, .semibold)
        label.frame = NSRect(x: iconView.frame.maxX + 9, y: floor((bounds.height - 18) / 2),
                             width: max(0, bounds.width - iconView.frame.maxX - 9 - 18), height: 18)
    }
}

// MARK: - Корневое представление хаба

final class HubRootView: HubFlippedView {
    weak var delegate: HubRootDelegate?

    let background = HubBackgroundView()
    let topBar = HubTopBar()
    let sidebar = HubSidebar()
    let libraryView = HubLibraryView()
    let settingsView = HubSettingsView()
    let loadingView = HubLoadingView()
    let toastView = HubToastView()

    private(set) var section: HubSection = .library
    private(set) var sidebarCollapsed = false
    private(set) var loadingMode: LoadingMode = .hidden

    enum LoadingMode {
        case hidden
        case game      // запуск игры из хаба (можно отменить сообщением агента)
        case shutdown  // выключение режима
        case loadingOnly // хаб запущен только ради экрана загрузки (`gamemode play`)
    }

    private var statFreedMB = 0
    private var statClosedApps = 0
    private var lastDisplayText = ""
    private var toastTimer: Timer?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true

        addSubview(background)
        addSubview(topBar)
        addSubview(sidebar)
        addSubview(libraryView)
        addSubview(settingsView)
        addSubview(loadingView)
        addSubview(toastView)

        loadingView.isHidden = true
        loadingView.alphaValue = 0
        settingsView.isHidden = true

        topBar.onBurger = { [weak self] in self?.toggleSidebar() }
        topBar.onExit = { [weak self] in self?.delegate?.hubExitMode() }
        sidebar.onSelect = { [weak self] section in self?.show(section: section) }
        sidebar.onExit = { [weak self] in self?.delegate?.hubExitMode() }
        libraryView.onLaunch = { [weak self] entry in self?.launchFromLibrary(entry) }
        libraryView.onRefresh = { [weak self] in self?.delegate?.hubRefreshGames() }
        libraryView.onBrowse = { [weak self] in self?.delegate?.hubBrowseGame() }
        settingsView.onSelectResolution = { [weak self] spec in self?.delegate?.hubSelectResolution(spec) }
        settingsView.onToggle = { [weak self] key, value in self?.delegate?.hubSetToggle(key: key, value: value) }

        sidebar.setSelected(.library)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    // MARK: Страницы и боковая панель

    func show(section newSection: HubSection) {
        section = newSection
        sidebar.setSelected(newSection)
        libraryView.isHidden = newSection != .library
        settingsView.isHidden = newSection != .settings
        hideToast()
        layoutPages()
        delegate?.hubPageChanged(newSection)
    }

    private func toggleSidebar() {
        setSidebarCollapsed(!sidebarCollapsed)
    }

    func setSidebarCollapsed(_ collapsed: Bool) {
        sidebarCollapsed = collapsed
        sidebar.isHidden = collapsed
        needsLayout = true
    }

    private func launchFromLibrary(_ entry: GameEntry) {
        guard loadingMode == .hidden else { return }
        showLoadingForGame(entry)
        delegate?.hubLaunchGame(entry)
    }

    // MARK: Экран загрузки

    func showLoadingForGame(_ entry: GameEntry) {
        loadingView.showGame(name: entry.name, path: entry.path)
        loadingMode = .game
        hideToast()
        fadeInLoading()
        layoutLoading()
    }

    func showLoadingForGame(name: String, path: String) {
        loadingView.showGame(name: name, path: path)
        loadingMode = .game
        hideToast()
        fadeInLoading()
        layoutLoading()
    }

    /// Уведомление от агента: показать/обновить экран загрузки, не сбрасывая его,
    /// если хаб уже показывает загрузку (например, при смене игры во время входа).
    func showExternalLoading(name: String, path: String) {
        switch loadingMode {
        case .loadingOnly:
            loadingView.showGame(name: name, path: path)
            layoutLoading()
        case .hidden:
            if section != .library { show(section: .library) }
            showLoadingForGame(name: name, path: path)
        default:
            break
        }
    }

    func beginInLoadingOnlyMode(name: String, path: String) {
        loadingView.showGame(name: name, path: path)
        loadingMode = .loadingOnly
        loadingView.isHidden = false
        loadingView.alphaValue = 1
        layoutLoading()
    }

    func showShutdown() {
        guard loadingMode != .shutdown else { return }
        loadingView.showShutdown()
        loadingMode = .shutdown
        topBar.setExitEnabled(false)
        hideToast()
        if loadingView.isHidden || loadingView.alphaValue < 1 {
            fadeInLoading()
        }
        layoutLoading()
    }

    private func fadeInLoading() {
        loadingView.isHidden = false
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            loadingView.alphaValue = 1
            return
        }
        loadingView.alphaValue = 0
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.28
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            loadingView.animator().alphaValue = 1
        }
    }

    private func fadeOutLoading(completion: (() -> Void)? = nil) {
        loadingMode = .hidden
        topBar.setExitEnabled(true)
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            loadingView.isHidden = true
            loadingView.alphaValue = 0
            completion?()
            return
        }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.22
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            loadingView.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            guard let self else { return }
            self.loadingView.isHidden = true
            self.loadingView.alphaValue = 0
            completion?()
        })
    }

    /// Агент сообщил, что запуск игры не удался: возвращаем библиотеку и показываем ошибку.
    func cancelLoading(message: String?) {
        guard loadingMode == .game else { return }
        let text = (message?.isEmpty == false) ? message! : "Не удалось запустить игру"
        fadeOutLoading { [weak self] in
            self?.showToast(message: text, symbol: "exclamationmark.triangle.fill", tint: HubTheme.red)
        }
    }

    // MARK: Данные

    func setGamesLoading() {
        libraryView.setLoading(true)
        refreshSidebarStats()
    }

    func setGames(_ items: [HubGameItem]) {
        libraryView.setGames(items)
        refreshSidebarStats()
    }

    func updateStats(freedMB: Int, closedApps: Int) {
        statFreedMB = freedMB
        statClosedApps = closedApps
        refreshSidebarStats()
    }

    func configureSettings(choices: [DisplayModeChoice], selectedSpec: String, quitApps: Bool,
                           reopenApps: Bool, preventSleep: Bool, currentDisplay: String, focusFirst: Bool) {
        settingsView.setData(choices: choices, selectedSpec: selectedSpec, quitApps: quitApps,
                             reopenApps: reopenApps, preventSleep: preventSleep, currentDisplay: currentDisplay)
        settingsView.layoutSubtreeIfNeeded()
        if focusFirst { settingsView.focusFirst() }
    }

    func setSettingsSelection(_ spec: String) {
        settingsView.setSelectedSpec(spec)
    }

    private func displayTextFull() -> String {
        let w = Int(round(bounds.width))
        let h = Int(round(bounds.height))
        let scale = window?.backingScaleFactor ?? 1
        let pxW = Int((CGFloat(w) * scale).rounded())
        let pxH = Int((CGFloat(h) * scale).rounded())
        return "\(w)×\(h) pt (backing \(pxW)×\(pxH) px)"
    }

    private func displayTextShort() -> String {
        "\(Int(round(bounds.width)))×\(Int(round(bounds.height))) pt"
    }

    private func refreshSidebarStats() {
        sidebar.updateStats(freedMB: statFreedMB, closedApps: statClosedApps,
                            gamesCount: libraryView.gameCount, displayText: displayTextShort())
    }

    // MARK: Клавиатура и геймпад

    func handle(_ action: HubAction) {
        guard loadingMode == .hidden else { return }
        if action == .toggleSection {
            show(section: section == .library ? .settings : .library)
            return
        }
        switch section {
        case .library:
            if action == .back { return }
            libraryView.handle(action)
        case .settings:
            if action == .back {
                show(section: .library)
            } else {
                settingsView.handle(action)
            }
        }
    }

    // MARK: Всплывающие сообщения

    func showToast(message: String, symbol: String = "exclamationmark.triangle.fill", tint: NSColor = HubTheme.red) {
        toastTimer?.invalidate()
        toastView.configure(message: message, symbol: symbol, tint: tint)
        toastView.isHidden = false
        toastView.alphaValue = 1
        needsLayout = true
        layoutSubtreeIfNeeded()
        let timer = Timer(timeInterval: 5.0, repeats: false) { [weak self] _ in
            self?.hideToast()
        }
        RunLoop.main.add(timer, forMode: .common)
        toastTimer = timer
    }

    func hideToast() {
        toastTimer?.invalidate()
        toastTimer = nil
        toastView.isHidden = true
    }

    // MARK: Раскладка

    private func layoutPages() {
        let w = bounds.width
        let h = bounds.height
        topBar.frame = NSRect(x: 0, y: 0, width: w, height: 58)
        background.frame = bounds

        let bodyTop: CGFloat = 62
        let margin: CGFloat = 14
        let bodyH = max(0, h - bodyTop - margin)
        var contentX: CGFloat = margin
        if !sidebarCollapsed {
            let sideW: CGFloat = w < 1100 ? 196 : 228
            sidebar.frame = NSRect(x: margin, y: bodyTop, width: sideW, height: bodyH)
            sidebar.isHidden = false
            contentX = margin + sideW + 14
        } else {
            sidebar.isHidden = true
        }
        let contentW = max(0, w - contentX - margin)
        let pageFrame = NSRect(x: contentX, y: bodyTop, width: contentW, height: bodyH)
        libraryView.frame = pageFrame
        settingsView.frame = pageFrame
        layoutSubtreeIfNeeded()
    }

    private func layoutLoading() {
        loadingView.frame = bounds
        loadingView.needsLayout = true
    }

    override func layout() {
        super.layout()
        background.frame = bounds
        topBar.frame = NSRect(x: 0, y: 0, width: bounds.width, height: 58)

        let w = bounds.width
        let h = bounds.height
        let bodyTop: CGFloat = 62
        let margin: CGFloat = 14
        let bodyH = max(0, h - bodyTop - margin)
        var contentX: CGFloat = margin
        if !sidebarCollapsed {
            let sideW: CGFloat = w < 1100 ? 196 : 228
            sidebar.frame = NSRect(x: margin, y: bodyTop, width: sideW, height: bodyH)
            contentX = margin + sideW + 14
        }
        let contentW = max(0, w - contentX - margin)
        let pageFrame = NSRect(x: contentX, y: bodyTop, width: contentW, height: bodyH)
        if libraryView.frame != pageFrame { libraryView.frame = pageFrame } else { libraryView.needsLayout = true }
        if settingsView.frame != pageFrame { settingsView.frame = pageFrame } else { settingsView.needsLayout = true }

        loadingView.frame = bounds

        let display = displayTextFull()
        if display != lastDisplayText {
            lastDisplayText = display
            settingsView.setCurrentDisplay(display)
            refreshSidebarStats()
        }

        if !toastView.isHidden {
            let maxW = max(260, w - 80)
            let tw = toastView.preferredWidth(maxWidth: maxW)
            let th: CGFloat = 42
            toastView.frame = NSRect(x: floor((w - tw) / 2), y: h - 70, width: tw, height: th)
        }
    }
}
