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
    func hubSetSetting(key: String, value: String)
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
    private let dismissLayer = HubDismissLayer()
    private let controlCenterPanel = HubControlCenterPanel()

    private(set) var section: HubSection = .library
    private(set) var sidebarCollapsed = false
    private(set) var loadingMode: LoadingMode = .hidden

    // Плавное скрытие/показ сайдбара: 0 — сайдбар на месте, 1 — полностью скрыт.
    // В отличие от sidebarCollapsed (целевое состояние) меняется каждый кадр,
    // поэтому контент и сайдбар едут синхронно без рывка.
    private var sidebarSlide: CGFloat = 0
    private var sidebarTimer: Timer?
    private var sidebarAnimStart: CFTimeInterval = 0
    private var sidebarAnimFrom: CGFloat = 0
    private var sidebarAnimTo: CGFloat = 0
    private var sidebarAnimDuration: CFTimeInterval = 0

    enum LoadingMode {
        case hidden
        case game      // запуск игры из хаба (можно отменить сообщением агента)
        case shutdown  // выключение режима
        case loadingOnly // хаб запущен только ради экрана загрузки (`gamemode play`)
        case enter     // вход в режим: экран «Включаю игровой режим…» до готовности хаба
    }

    private var statFreedMB = 0
    private var statClosedApps = 0
    private var lastDisplayText = ""
    private var toastTimer: Timer?
    private var controlCenterOpen = false
    private var controlCenterAnimToken = 0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true

        addSubview(background)
        // Библиотека лежит под сайдбаром и шапкой: её контент — единое целое
        // на всё окно, а стекло сайдбара и верхняя панель перекрывают его.
        addSubview(libraryView)
        addSubview(settingsView)
        addSubview(sidebar)
        addSubview(topBar)
        addSubview(dismissLayer)
        addSubview(controlCenterPanel)
        addSubview(loadingView)
        addSubview(toastView)

        loadingView.isHidden = true
        loadingView.alphaValue = 0
        settingsView.isHidden = true
        dismissLayer.isHidden = true
        dismissLayer.alphaValue = 0
        controlCenterPanel.isHidden = true
        controlCenterPanel.alphaValue = 0

        topBar.onBurger = { [weak self] in self?.toggleSidebar() }
        topBar.onExit = { [weak self] in self?.delegate?.hubExitMode() }
        topBar.onControlCenter = { [weak self] in self?.toggleControlCenter() }
        sidebar.onSelect = { [weak self] section in self?.show(section: section) }
        sidebar.onExit = { [weak self] in self?.delegate?.hubExitMode() }
        libraryView.onLaunch = { [weak self] entry in self?.launchFromLibrary(entry) }
        libraryView.onRefresh = { [weak self] in self?.delegate?.hubRefreshGames() }
        libraryView.onBrowse = { [weak self] in self?.delegate?.hubBrowseGame() }
        libraryView.onStyleChange = { [weak self] style in
            self?.delegate?.hubSetSetting(key: "libraryStyle", value: style.rawValue)
        }
        settingsView.onSelectResolution = { [weak self] spec in self?.delegate?.hubSelectResolution(spec) }
        settingsView.onToggle = { [weak self] key, value in self?.delegate?.hubSetToggle(key: key, value: value) }
        dismissLayer.onDismiss = { [weak self] in self?.closeControlCenter() }
        controlCenterPanel.onFeedback = { [weak self] message in self?.showToast(message: message) }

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
        guard sidebarCollapsed != collapsed else { return }
        sidebarCollapsed = collapsed
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            sidebarTimer?.invalidate()
            sidebarTimer = nil
            sidebarSlide = collapsed ? 1 : 0
            applySidebarLayout()
            return
        }
        if !collapsed { sidebar.isHidden = false }
        animateSidebar(to: collapsed ? 1 : 0)
    }

    /// Запускает анимацию слайда сайдбара и перестройки контента.
    /// При повторном нажатии бургера стартует с текущей позиции, без скачка.
    private func animateSidebar(to target: CGFloat) {
        sidebarTimer?.invalidate()
        let from = sidebarSlide
        let distance = abs(target - from)
        guard distance > 0.001 else {
            sidebarSlide = target
            finishSidebarAnimation()
            return
        }
        sidebarAnimFrom = from
        sidebarAnimTo = target
        sidebarAnimStart = CACurrentMediaTime()
        sidebarAnimDuration = 0.28 * max(0.35, Double(distance))
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            self?.sidebarAnimationTick()
        }
        RunLoop.main.add(timer, forMode: .common)
        sidebarTimer = timer
        sidebarAnimationTick()
    }

    private func sidebarAnimationTick() {
        let elapsed = CACurrentMediaTime() - sidebarAnimStart
        let raw = max(0, min(1, elapsed / max(0.001, sidebarAnimDuration)))
        let eased = raw * raw * (3 - 2 * raw) // плавный easeInOut
        sidebarSlide = sidebarAnimFrom + (sidebarAnimTo - sidebarAnimFrom) * CGFloat(eased)
        applySidebarLayout()
        if raw >= 1 { finishSidebarAnimation() }
    }

    private func finishSidebarAnimation() {
        sidebarTimer?.invalidate()
        sidebarTimer = nil
        sidebarSlide = sidebarCollapsed ? 1 : 0
        applySidebarLayout()
    }

    /// Раскладывает сайдбар и сдвигает/растягивает контент текущей страницы.
    /// Во время анимации пересчитываем только видимую страницу, чтобы не
    /// тратить кадры на скрытую; при переключении раздела layoutPages()
    /// выставит актуальный contentLeft обеим страницам.
    private func applySidebarLayout() {
        guard bounds.width > 0, bounds.height > 0 else { return }
        let frames = pageFrame(for: bounds)
        sidebar.frame = frames.sidebar
        sidebar.alphaValue = max(0, 1 - sidebarSlide)
        sidebar.isHidden = sidebarCollapsed && sidebarSlide >= 0.999
        if section == .library {
            libraryView.contentLeft = frames.contentX
        } else {
            settingsView.contentLeft = frames.contentX
        }
    }

    // MARK: Пункт управления (яркость, громкость, Wi‑Fi, Bluetooth)

    private func toggleControlCenter() {
        if controlCenterOpen { closeControlCenter() } else { openControlCenter() }
    }

    private func openControlCenter() {
        guard loadingMode == .hidden else { return }
        hideToast()
        controlCenterAnimToken += 1
        controlCenterOpen = true
        let panel = controlCenterPanel
        let dismiss = dismissLayer
        panel.refreshAll()
        // Пересчитываем только панель, не трогая раскладку библиотеки:
        // иначе открытие пункта управления перестраивало карточки и сдвигало скроллбар.
        layoutControlCenter()
        panel.needsLayout = true
        panel.isHidden = false
        dismiss.isHidden = false
        panel.layer?.removeAnimation(forKey: "ccPopup")
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            panel.layer?.transform = CATransform3DIdentity
            panel.alphaValue = 1
            dismiss.alphaValue = 1
            return
        }
        panel.alphaValue = 0
        dismiss.alphaValue = 0
        // Лёгкий подъём из-под кнопки: стеклянная панель всплывает и проявляется.
        let pop = CABasicAnimation(keyPath: "transform")
        pop.fromValue = NSValue(caTransform3D: CATransform3DScale(CATransform3DMakeTranslation(0, -8, 0), 0.96, 0.96, 1))
        pop.toValue = NSValue(caTransform3D: CATransform3DIdentity)
        pop.duration = 0.24
        pop.timingFunction = CAMediaTimingFunction(name: .easeOut)
        panel.layer?.transform = CATransform3DIdentity
        panel.layer?.add(pop, forKey: "ccPopup")
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.22
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
            dismiss.animator().alphaValue = 1
        }
    }

    private func closeControlCenter(immediate: Bool = false) {
        guard controlCenterOpen || !controlCenterPanel.isHidden else { return }
        controlCenterOpen = false
        controlCenterAnimToken += 1
        let token = controlCenterAnimToken
        let panel = controlCenterPanel
        let dismiss = dismissLayer
        if immediate || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            panel.layer?.removeAnimation(forKey: "ccPopup")
            panel.layer?.transform = CATransform3DIdentity
            panel.isHidden = true
            panel.alphaValue = 1
            dismiss.isHidden = true
            dismiss.alphaValue = 1
            return
        }
        let pop = CABasicAnimation(keyPath: "transform")
        pop.fromValue = NSValue(caTransform3D: CATransform3DIdentity)
        pop.toValue = NSValue(caTransform3D: CATransform3DScale(CATransform3DMakeTranslation(0, -6, 0), 0.97, 0.97, 1))
        pop.duration = 0.16
        pop.timingFunction = CAMediaTimingFunction(name: .easeIn)
        panel.layer?.removeAnimation(forKey: "ccPopup")
        panel.layer?.add(pop, forKey: "ccPopup")
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.16
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0
            dismiss.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            guard let self, self.controlCenterAnimToken == token, !self.controlCenterOpen else { return }
            panel.layer?.removeAnimation(forKey: "ccPopup")
            panel.layer?.transform = CATransform3DIdentity
            panel.isHidden = true
            panel.alphaValue = 1
            dismiss.isHidden = true
            dismiss.alphaValue = 1
        })
    }

    /// Периодическое обновление значений, пока панель открыта (не мешает перетаскиванию ползунков).
    func refreshControlCenterIfOpen() {
        guard controlCenterOpen, !controlCenterPanel.isHidden, NSEvent.pressedMouseButtons == 0 else { return }
        controlCenterPanel.refreshValues()
    }

    func setLibraryStyle(_ style: HubLibraryStyle, notify: Bool) {
        libraryView.setStyle(style, notify: notify)
    }

    private func launchFromLibrary(_ entry: GameEntry) {
        guard loadingMode == .hidden else { return }
        showLoadingForGame(entry)
        delegate?.hubLaunchGame(entry)
    }

    // MARK: Экран загрузки

    func showLoadingForGame(_ entry: GameEntry) {
        closeControlCenter()
        loadingView.showGame(name: entry.name, path: entry.path)
        loadingMode = .game
        hideToast()
        fadeInLoading()
        layoutLoading()
    }

    func showLoadingForGame(name: String, path: String) {
        closeControlCenter()
        loadingView.showGame(name: name, path: path)
        loadingMode = .game
        hideToast()
        fadeInLoading()
        layoutLoading()
    }

    /// Уведомление от агента: показать/обновить экран загрузки, не сбрасывая его,
    /// если хаб уже показывает загрузку (например, при смене игры во время входа).
    func showExternalLoading(name: String, path: String) {
        closeControlCenter()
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
        closeControlCenter()
        loadingView.showGame(name: name, path: path)
        loadingMode = .loadingOnly
        loadingView.isHidden = false
        loadingView.alphaValue = 1
        layoutLoading()
    }

    /// Начальный экран при включении режима — в том же стиле, что и выключение.
    func beginInEnteringMode() {
        closeControlCenter()
        loadingView.showEntering()
        loadingMode = .enter
        loadingView.isHidden = false
        loadingView.alphaValue = 1
        topBar.setExitEnabled(false)
        layoutLoading()
    }

    /// Агент завершил вход в режим: плавно открываем библиотеку под экраном входа.
    func finishEntering() {
        guard loadingMode == .enter else { return }
        fadeOutLoading()
    }

    func showShutdown() {
        guard loadingMode != .shutdown else { return }
        closeControlCenter()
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
            loadingView.frame = .zero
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
            self.loadingView.frame = .zero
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
        // Любая навигация с клавиатуры/геймпада может прокрутить список под
        // неподвижным курсором — гасим hover, как и при прокрутке колесом.
        HubHoverGate.noteScroll()
        guard loadingMode == .hidden else { return }
        if controlCenterOpen {
            if action == .back { closeControlCenter() }
            return
        }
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

    private func pageFrame(for bounds: NSRect) -> (sidebar: NSRect, page: NSRect, sideW: CGFloat, contentX: CGFloat) {
        let sideW = bounds.width < 1100 ? HubLayout.sidebarWidthCompact : HubLayout.sidebarWidthWide
        let bodyTop = HubLayout.topBarHeight
        let bodyH = max(0, bounds.height - bodyTop - HubLayout.margin)
        let visible = max(0, 1 - sidebarSlide)
        // Сайдбар уезжает за левый край окна и растворяется, контент в это же
        // время плавно растягивается от contentX к левому отступу.
        let sidebarX = HubLayout.margin - sidebarSlide * (sideW + HubLayout.margin + 16)
        let sidebarRect = NSRect(x: sidebarX, y: bodyTop, width: sideW, height: bodyH)
        let contentX = HubLayout.margin + visible * (sideW + HubLayout.gap)
        let contentW = max(0, bounds.width - contentX - HubLayout.margin)
        let pageRect = NSRect(x: contentX, y: bodyTop, width: contentW, height: bodyH)
        return (sidebarRect, pageRect, sideW, contentX)
    }

    private func layoutPages() {
        topBar.frame = NSRect(x: 0, y: 0, width: bounds.width, height: HubLayout.topBarHeight)
        background.frame = bounds
        let frames = pageFrame(for: bounds)
        sidebar.frame = frames.sidebar
        sidebar.alphaValue = max(0, 1 - sidebarSlide)
        sidebar.isHidden = sidebarCollapsed && sidebarSlide >= 0.999
        libraryView.frame = bounds
        libraryView.contentLeft = frames.contentX
        settingsView.frame = bounds
        settingsView.contentLeft = frames.contentX
        layoutSubtreeIfNeeded()
    }

    private func layoutControlCenter() {
        guard controlCenterOpen else { return }
        let w = bounds.width
        let anchor = convert(topBar.controlCenterButtonFrame, from: topBar)
        let panelW = HubControlCenterPanel.preferredWidth
        let panelH = HubControlCenterPanel.preferredHeight
        let maxX = max(HubLayout.margin, w - HubLayout.margin - panelW)
        let panelX = min(max(HubLayout.margin, anchor.midX - panelW / 2), maxX)
        controlCenterPanel.frame = NSRect(x: floor(panelX), y: HubLayout.topBarHeight + 6, width: panelW, height: panelH)
        controlCenterPanel.needsLayout = true
    }

    private func layoutLoading() {
        loadingView.frame = bounds
        loadingView.needsLayout = true
    }

    override func layout() {
        super.layout()
        background.frame = bounds
        let w = bounds.width
        let h = bounds.height
        topBar.frame = NSRect(x: 0, y: 0, width: w, height: HubLayout.topBarHeight)

        let frames = pageFrame(for: bounds)
        sidebar.frame = frames.sidebar
        sidebar.alphaValue = max(0, 1 - sidebarSlide)
        sidebar.isHidden = sidebarCollapsed && sidebarSlide >= 0.999
        if libraryView.frame != bounds {
            libraryView.frame = bounds
        } else {
            libraryView.needsLayout = true
        }
        libraryView.contentLeft = frames.contentX
        if settingsView.frame != bounds {
            settingsView.frame = bounds
        } else {
            settingsView.needsLayout = true
        }
        settingsView.contentLeft = frames.contentX

        loadingView.frame = loadingView.isHidden ? .zero : bounds
        dismissLayer.frame = bounds
        layoutControlCenter()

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
