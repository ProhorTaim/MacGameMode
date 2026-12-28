import AppKit
import CoreGraphics

/// Панель-«пилюля» поверх всех окон (включая полноэкранные игры), не забирающая фокус у игры.
final class HUDPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

final class HUDButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class HUDSlider: NSSlider {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Декоративная точка-индикатор: не должна перехватывать клики у кнопки.
final class HUDClickThroughView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// HUD создаётся лениво: пока режим не включали, никакие окна AppKit не создаются.
/// Это важно для восстановления после падения агента: при запуске UI-агенты ещё
/// заморожены, и создание NSPanel на старте могло бы зависнуть на синхронном XPC.
///
/// Визуально это один контейнер в правом верхнем углу, который плавно
/// трансформируется между состояниями (верхний правый угол всегда закреплён):
///  - компактный круглый индикатор (42×42, иконка геймпада + зелёная точка);
///  - развёрнутая «пилюля» (56 pt высотой, ширина по тексту) с кнопкой «Выйти»
///    и стрелкой, раскрывающей регуляторы яркости и громкости.
/// Через 5 секунд после показа активного HUD пилюля сама сворачивается в индикатор.
/// Клик по индикатору разворачивает её обратно (меню); клик вне или пауза сворачивают.
/// Глобальная горячая клавиша ⌃⌥⌘H разворачивает пилюлю, забирает фокус у игры
/// (освобождая захваченный курсор) и переводит курсор на HUD; повторное нажатие
/// сворачивает пилюлю и возвращает фокус игре.
final class HUDController: NSObject, NSWindowDelegate {
    private let pillHeight: CGFloat = 56
    private let controlsRowHeight: CGFloat = 44
    private let sideMargin: CGFloat = 14
    private let topMargin: CGFloat = 12
    private let indicatorSize: CGFloat = 42
    private let controlsMinWidth: CGFloat = 420
    private let morphDuration: CFTimeInterval = 0.28
    /// Через сколько секунд после показа активного HUD свернуть его в индикатор.
    private let autoCollapseDelay: TimeInterval = 5.0
    /// Через сколько секунд свернуть меню, открытое кликом по индикатору.
    private let menuAutoCollapseDelay: TimeInterval = 8.0
    /// Пока раскрыты регуляторы яркости/громкости, не сворачиваем слишком быстро.
    private let controlsAutoCollapseDelay: TimeInterval = 15.0

    private let titleText = "ИГРОВОЙ РЕЖИМ"
    private let titleFont = NSFont.systemFont(ofSize: 10.5, weight: .heavy)
    private let subtitleFont = NSFont.systemFont(ofSize: 11.5, weight: .medium)
    private let valueFont = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .medium)

    private var panel: HUDPanel?
    private var effectView: NSVisualEffectView?
    private var dimView: NSView?
    private var expandedContent: NSView?
    private var iconView: NSImageView?
    private var titleLabel: NSTextField?
    private var subtitleLabel: NSTextField?
    private var exitButton: HUDButton?
    private var chevronButton: HUDButton?
    private var compactContainer: NSView?
    private var indicatorButton: HUDButton?
    private var indicatorDot: NSView?

    // Регуляторы яркости и громкости (вторая строка раскрытой пилюли).
    private var controlsContainer: NSView?
    private var controlsSeparator: NSView?
    private var brightnessIcon: NSImageView?
    private var brightnessSlider: HUDSlider?
    private var brightnessLabel: NSTextField?
    private var volumeIcon: NSImageView?
    private var volumeSlider: HUDSlider?
    private var volumeLabel: NSTextField?

    private var screenObserver: NSObjectProtocol?
    private var collapseTimer: Timer?
    private var mouseMonitor: Any?

    // Плавная трансформация: progress 0 — круглый индикатор, 1 — пилюля;
    // controlsProgress 0 — свёрнутые регуляторы, 1 — раскрытая вторая строка.
    private var progress: CGFloat = 0
    private var targetProgress: CGFloat = 0
    private var controlsProgress: CGFloat = 0
    private var targetControls: CGFloat = 0
    private var animStartProgress: CGFloat = 0
    private var animStartControls: CGFloat = 0
    private var animStartTime: CFTimeInterval = 0
    private var animTimer: Timer?
    private var controlsExpanded = false

    /// Режим реально активен (показан HUD активного режима, а не «Включаю…»/«Возвращаю…»).
    private var activeHUD = false
    /// Пилюля открыта кликом по индикатору / стрелке / горячей клавишей:
    /// закрывается кликом вне, потерей фокуса или по таймеру.
    private var menuOpen = false
    private var currentSubtitle = ""
    private var lastMenuExpandAt: Date = .distantPast

    /// Приложение, которое было на переднем плане до вызова HUD горячей клавишей:
    /// ему возвращаем фокус при сворачивании, чтобы игра снова захватила курсор.
    private var previousFrontmostApp: NSRunningApplication?
    private var cursorFreedByHotKey = false

    var onExit: (() -> Void)?

    override init() {
        super.init()
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self, let panel = self.panel, panel.isVisible else { return }
            self.layout(progress: self.progress)
        }
    }

    deinit {
        collapseTimer?.invalidate()
        animTimer?.invalidate()
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        if let mouseMonitor { NSEvent.removeMonitor(mouseMonitor) }
    }

    // MARK: Создание единственной панели (только по требованию)

    private func makePanel() -> HUDPanel {
        let panel = HUDPanel(
            contentRect: NSRect(x: 0, y: 0, width: indicatorSize, height: indicatorSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.alphaValue = 0.97
        panel.ignoresMouseEvents = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.delegate = self

        let content = NSView(frame: NSRect(x: 0, y: 0, width: indicatorSize, height: indicatorSize))
        content.autoresizingMask = [.width, .height]
        panel.contentView = content

        // Стеклянная подложка с затемняющим слоем: на белом/ярком фоне игры «стеклянная»
        // панель становится светлой, и белый текст HUD перестаёт читаться.
        let effectView = NSVisualEffectView()
        effectView.material = .hudWindow
        effectView.blendingMode = .behindWindow
        effectView.state = .active
        effectView.wantsLayer = true
        effectView.layer?.cornerRadius = indicatorSize / 2
        effectView.layer?.masksToBounds = true
        effectView.layer?.borderWidth = 1
        effectView.layer?.borderColor = NSColor(white: 1, alpha: 0.16).cgColor
        content.addSubview(effectView)
        self.effectView = effectView

        let dimView = NSView()
        dimView.wantsLayer = true
        dimView.layer?.backgroundColor = NSColor(calibratedWhite: 0.07, alpha: 0.60).cgColor
        dimView.layer?.cornerRadius = indicatorSize / 2
        dimView.layer?.masksToBounds = true
        effectView.addSubview(dimView)
        self.dimView = dimView

        // Развёрнутое содержимое: верхняя строка (иконка + текст + стрелка + «Выйти»)
        // и раскрывающаяся вторая строка с яркостью и громкостью.
        let expanded = NSView()
        effectView.addSubview(expanded)
        self.expandedContent = expanded

        let iconView = NSImageView()
        iconView.image = NSImage(systemSymbolName: "gamecontroller.fill", accessibilityDescription: "Игровой режим")
        iconView.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 17, weight: .semibold)
        iconView.contentTintColor = NSColor(white: 1, alpha: 0.95)
        expanded.addSubview(iconView)
        self.iconView = iconView

        let titleLabel = NSTextField(labelWithString: titleText)
        titleLabel.font = titleFont
        titleLabel.textColor = NSColor(white: 1, alpha: 0.95)
        titleLabel.maximumNumberOfLines = 1
        titleLabel.lineBreakMode = .byClipping
        expanded.addSubview(titleLabel)
        self.titleLabel = titleLabel

        let subtitleLabel = NSTextField(labelWithString: "")
        subtitleLabel.font = subtitleFont
        subtitleLabel.textColor = NSColor(white: 1, alpha: 0.72)
        subtitleLabel.maximumNumberOfLines = 1
        subtitleLabel.lineBreakMode = .byTruncatingTail
        expanded.addSubview(subtitleLabel)
        self.subtitleLabel = subtitleLabel

        let exitButton = HUDButton()
        exitButton.isBordered = false
        exitButton.wantsLayer = true
        exitButton.layer?.cornerRadius = 13
        exitButton.layer?.backgroundColor = NSColor(white: 1, alpha: 0.16).cgColor
        exitButton.attributedTitle = NSAttributedString(
            string: "Выйти",
            attributes: [
                .font: NSFont.systemFont(ofSize: 11.5, weight: .semibold),
                .foregroundColor: NSColor(white: 1, alpha: 0.96)
            ]
        )
        exitButton.target = self
        exitButton.action = #selector(exitPressed)
        expanded.addSubview(exitButton)
        self.exitButton = exitButton

        let chevron = HUDButton()
        chevron.isBordered = false
        chevron.wantsLayer = true
        chevron.layer?.cornerRadius = 8
        chevron.layer?.backgroundColor = NSColor(white: 1, alpha: 0.12).cgColor
        chevron.imagePosition = .imageOnly
        chevron.imageScaling = .scaleProportionallyDown
        chevron.contentTintColor = NSColor(white: 1, alpha: 0.90)
        chevron.image = NSImage(systemSymbolName: "chevron.down", accessibilityDescription: "Яркость и звук")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 10, weight: .bold))
        chevron.toolTip = "Яркость и звук"
        chevron.setAccessibilityLabel("Яркость и звук")
        chevron.target = self
        chevron.action = #selector(chevronPressed)
        expanded.addSubview(chevron)
        self.chevronButton = chevron

        // Вторая строка: яркость (слева) и громкость (справа).
        let controls = NSView()
        controls.isHidden = true
        controls.alphaValue = 0
        expanded.addSubview(controls)
        self.controlsContainer = controls

        let separator = NSView()
        separator.wantsLayer = true
        separator.layer?.backgroundColor = NSColor(white: 1, alpha: 0.10).cgColor
        controls.addSubview(separator)
        self.controlsSeparator = separator

        let bIcon = NSImageView()
        bIcon.image = NSImage(systemSymbolName: "sun.max.fill", accessibilityDescription: "Яркость")
        bIcon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
        bIcon.contentTintColor = NSColor(white: 1, alpha: 0.86)
        controls.addSubview(bIcon)
        self.brightnessIcon = bIcon

        let bSlider = makeSlider(action: #selector(brightnessChanged(_:)), label: "Яркость")
        controls.addSubview(bSlider)
        self.brightnessSlider = bSlider

        let bLabel = makeValueLabel()
        controls.addSubview(bLabel)
        self.brightnessLabel = bLabel

        let vIcon = NSImageView()
        vIcon.image = NSImage(systemSymbolName: "speaker.wave.2.fill", accessibilityDescription: "Громкость")
        vIcon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
        vIcon.contentTintColor = NSColor(white: 1, alpha: 0.86)
        controls.addSubview(vIcon)
        self.volumeIcon = vIcon

        let vSlider = makeSlider(action: #selector(volumeChanged(_:)), label: "Громкость")
        controls.addSubview(vSlider)
        self.volumeSlider = vSlider

        let vLabel = makeValueLabel()
        controls.addSubview(vLabel)
        self.volumeLabel = vLabel

        // Компактное содержимое: круглая кнопка-индикатор с иконкой и зелёной точкой.
        let compact = NSView()
        effectView.addSubview(compact)
        self.compactContainer = compact

        let indicator = HUDButton()
        indicator.isBordered = false
        indicator.imagePosition = .imageOnly
        indicator.imageScaling = .scaleProportionallyDown
        let symbol = NSImage(systemSymbolName: "gamecontroller.fill", accessibilityDescription: "Игровой режим")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 17, weight: .semibold))
        indicator.image = symbol
        indicator.contentTintColor = NSColor(white: 1, alpha: 0.95)
        indicator.toolTip = "Игровой режим — открыть меню"
        indicator.target = self
        indicator.action = #selector(indicatorPressed)
        compact.addSubview(indicator)
        self.indicatorButton = indicator

        let dot = HUDClickThroughView()
        dot.wantsLayer = true
        dot.layer?.backgroundColor = NSColor.systemGreen.cgColor
        dot.layer?.cornerRadius = 4
        dot.layer?.borderWidth = 1.5
        dot.layer?.borderColor = NSColor(calibratedWhite: 0.08, alpha: 0.95).cgColor
        compact.addSubview(dot)
        self.indicatorDot = dot

        return panel
    }

    private func makeSlider(action: Selector, label: String) -> HUDSlider {
        let slider = HUDSlider()
        slider.minValue = 0
        slider.maxValue = 1
        slider.isContinuous = true
        slider.controlSize = .small
        slider.sliderType = .linear
        // HUD всегда тёмный. Явная тёмная тема нужна и для ползунков: без неё
        // AppKit при каждой смене ширины во время анимации перерисовывает
        // незаполненную часть дорожки в светлой теме (белой), и она на мгновение
        // «вспыхивает» вместо серой.
        slider.appearance = NSAppearance(named: .darkAqua)
        slider.trackFillColor = NSColor(white: 1, alpha: 0.85)
        slider.target = self
        slider.action = action
        slider.setAccessibilityLabel(label)
        return slider
    }

    private func makeValueLabel() -> NSTextField {
        let label = NSTextField(labelWithString: "—")
        label.font = valueFont
        label.textColor = NSColor(white: 1, alpha: 0.68)
        label.alignment = .right
        label.maximumNumberOfLines = 1
        label.lineBreakMode = .byClipping
        return label
    }

    private func ensurePanel() -> HUDPanel {
        if let panel { return panel }
        let created = makePanel()
        panel = created
        return created
    }

    // MARK: Действия

    @objc private func exitPressed() {
        guard let exitButton, exitButton.isEnabled else { return }
        // Защита от случайного двойного клика по индикатору: второй клик попадает
        // в кнопку «Выйти», которая после трансформации оказывается под курсором.
        if menuOpen, Date().timeIntervalSince(lastMenuExpandAt) < 0.4 { return }
        menuOpen = false
        controlsExpanded = false
        previousFrontmostApp = nil
        cursorFreedByHotKey = false
        updateChevron()
        removeMouseMonitor()
        cancelCollapse()
        if panel?.isKeyWindow == true { panel?.resignKey() }
        onExit?()
    }

    @objc private func indicatorPressed() {
        expandFromIndicator()
    }

    @objc private func chevronPressed() {
        guard activeHUD, let panel else { return }
        controlsExpanded.toggle()
        updateChevron()
        if controlsExpanded {
            refreshControls()
            if !panel.isVisible { panel.orderFrontRegardless() }
            panel.makeKeyAndOrderFront(nil)
        }
        if !menuOpen {
            menuOpen = true
            installMouseMonitor()
        }
        animate(to: 1, controls: controlsExpanded ? 1 : 0)
        scheduleCollapse(after: controlsExpanded ? controlsAutoCollapseDelay : menuAutoCollapseDelay)
    }

    @objc private func brightnessChanged(_ sender: NSSlider) {
        let value = Float(sender.doubleValue)
        brightnessLabel?.stringValue = "\(Int((value * 100).rounded()))%"
        _ = SystemControls.setBrightness(value)
        bumpCollapseTimerAfterControlUse()
    }

    @objc private func volumeChanged(_ sender: NSSlider) {
        let value = Float(sender.doubleValue)
        volumeLabel?.stringValue = "\(Int((value * 100).rounded()))%"
        _ = SystemControls.setVolume(value)
        bumpCollapseTimerAfterControlUse()
    }

    private func bumpCollapseTimerAfterControlUse() {
        guard activeHUD, menuOpen || controlsExpanded else { return }
        scheduleCollapse(after: controlsAutoCollapseDelay)
    }

    private func refreshControls() {
        if let value = SystemControls.currentBrightness() {
            brightnessSlider?.isEnabled = true
            brightnessSlider?.alphaValue = 1
            brightnessSlider?.doubleValue = Double(value)
            brightnessLabel?.stringValue = "\(Int((value * 100).rounded()))%"
            brightnessLabel?.alphaValue = 1
        } else {
            brightnessSlider?.isEnabled = false
            brightnessSlider?.alphaValue = 0.35
            brightnessLabel?.stringValue = "—"
            brightnessLabel?.alphaValue = 0.5
        }
        if let value = SystemControls.currentVolume() {
            volumeSlider?.isEnabled = true
            volumeSlider?.alphaValue = 1
            volumeSlider?.doubleValue = Double(value)
            volumeLabel?.stringValue = "\(Int((value * 100).rounded()))%"
            volumeLabel?.alphaValue = 1
        } else {
            volumeSlider?.isEnabled = false
            volumeSlider?.alphaValue = 0.35
            volumeLabel?.stringValue = "—"
            volumeLabel?.alphaValue = 0.5
        }
    }

    private func updateChevron() {
        let name = controlsExpanded ? "chevron.up" : "chevron.down"
        chevronButton?.image = NSImage(systemSymbolName: name, accessibilityDescription: "Яркость и звук")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 10, weight: .bold))
    }

    // MARK: Публичное API

    /// Обновляет открытые ползунки после изменения яркости/громкости клавишами.
    func refreshControlsFromSystem() {
        guard activeHUD, controlsExpanded else { return }
        refreshControls()
    }

    func showWorking(_ text: String) {
        let panel = ensurePanel()
        let wasVisible = panel.isVisible
        activeHUD = false
        menuOpen = false
        resetControls()
        previousFrontmostApp = nil
        cursorFreedByHotKey = false
        cancelCollapse()
        removeMouseMonitor()
        if panel.isKeyWindow { panel.resignKey() }
        currentSubtitle = text
        subtitleLabel?.stringValue = text
        exitButton?.isEnabled = false
        exitButton?.alphaValue = 0.45
        if wasVisible {
            panel.orderFrontRegardless()
            animate(to: 1, controls: 0)
        } else {
            stopAnimation()
            progress = 1
            targetProgress = 1
            controlsProgress = 0
            targetControls = 0
            layout(progress: 1)
            panel.orderFrontRegardless()
            panel.invalidateShadow()
        }
    }

    func showActive(freedMB: Int, gameName: String? = nil, note: String? = nil) {
        let panel = ensurePanel()
        let wasVisible = panel.isVisible
        activeHUD = true
        menuOpen = false
        resetControls()
        previousFrontmostApp = nil
        cursorFreedByHotKey = false
        removeMouseMonitor()
        cancelCollapse()
        if panel.isKeyWindow { panel.resignKey() }
        let text: String
        if let note, !note.isEmpty {
            text = note
        } else if let gameName, !gameName.isEmpty {
            text = "Игра: \(gameName) · ⌃⌥⌘G — выйти"
        } else {
            text = "Освобождено ~\(freedMB) МБ · ⌃⌥⌘G — выйти"
        }
        currentSubtitle = text
        subtitleLabel?.stringValue = text
        exitButton?.isEnabled = true
        exitButton?.alphaValue = 1
        if wasVisible {
            panel.orderFrontRegardless()
            animate(to: 1, controls: 0)
        } else {
            stopAnimation()
            progress = 1
            targetProgress = 1
            controlsProgress = 0
            targetControls = 0
            layout(progress: 1)
            panel.orderFrontRegardless()
            panel.invalidateShadow()
        }
        scheduleCollapse(after: autoCollapseDelay)
    }

    /// Скрывает HUD, только если панель уже была создана (не создаёт её).
    func hide() {
        activeHUD = false
        menuOpen = false
        resetControls()
        previousFrontmostApp = nil
        cursorFreedByHotKey = false
        cancelCollapse()
        removeMouseMonitor()
        stopAnimation()
        if panel?.isKeyWindow == true { panel?.resignKey() }
        panel?.orderOut(nil)
        progress = 0
        targetProgress = 0
        controlsProgress = 0
        targetControls = 0
    }

    /// Горячая клавиша ⌃⌥⌘H: вызвать пилюлю, освободив курсор из захвата игры;
    /// повторное нажатие — свернуть и вернуть фокус игре.
    func toggleFromHotKey() {
        guard activeHUD, let panel, panel.isVisible else { return }
        if menuOpen {
            collapse(reactivateGame: true)
        } else {
            presentFromHotKey()
        }
    }

    // MARK: Сворачивание в индикатор и меню

    private func resetControls() {
        controlsExpanded = false
        controlsProgress = 0
        targetControls = 0
        updateChevron()
    }

    private func collapse(reactivateGame: Bool = true) {
        cancelCollapse()
        removeMouseMonitor()
        guard activeHUD, let panel, panel.isVisible else { return }
        let wasMenu = menuOpen
        let shouldReactivate = reactivateGame && cursorFreedByHotKey
        let previous = previousFrontmostApp
        menuOpen = false
        cursorFreedByHotKey = false
        previousFrontmostApp = nil
        if controlsExpanded { controlsExpanded = false; updateChevron() }
        if wasMenu || panel.isKeyWindow {
            panel.resignKey()
        }
        animate(to: 0, controls: 0)
        if shouldReactivate, let previous, !previous.isTerminated, NSApp.isActive {
            _ = previous.activate(options: [.activateIgnoringOtherApps, .activateAllWindows])
        }
    }

    private func expandFromIndicator() {
        guard activeHUD, let panel, progress < 0.5 else { return }
        let wasVisible = panel.isVisible
        cancelCollapse()
        menuOpen = true
        lastMenuExpandAt = Date()
        controlsExpanded = false
        updateChevron()
        if !wasVisible { panel.orderFrontRegardless() }
        panel.makeKeyAndOrderFront(nil)
        installMouseMonitor()
        animate(to: 1, controls: 0)
        scheduleCollapse(after: menuAutoCollapseDelay)
    }

    /// Вызов пилюли горячей клавишей: активируем GameMode (игра теряет фокус и
    /// отпускает захваченный курсор), разворачиваем HUD и переводим курсор на него.
    private func presentFromHotKey() {
        guard activeHUD, let panel else { return }
        if let front = NSWorkspace.shared.frontmostApplication,
           front.processIdentifier != getpid() {
            previousFrontmostApp = front
            cursorFreedByHotKey = true
        }
        cancelCollapse()
        menuOpen = true
        if !panel.isVisible { panel.orderFrontRegardless() }
        installMouseMonitor()
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        panel.orderFrontRegardless()
        _ = CGAssociateMouseAndMouseCursorPosition(1)
        animate(to: 1, controls: controlsExpanded ? 1 : 0)
        scheduleCollapse(after: controlsExpanded ? controlsAutoCollapseDelay : menuAutoCollapseDelay)
        // Курсор переводим уже после завершения трансформации (0.28 с), иначе он окажется
        // в середине старого места индикатора, а не на развёрнутой пилюле.
        moveCursorToPanel(retriesLeft: 8, delay: 0.36)
    }

    /// Переводит курсор на развёрнутую пилюлю. После смены разрешения или выхода из
    /// захвата мыши WindowServer может отклонить первый запрос (kCGErrorInvalidContext),
    /// поэтому проверяем результат и повторяем попытку, пока курсор не окажется на панели.
    private func moveCursorToPanel(retriesLeft: Int, delay: TimeInterval) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.menuOpen, let panel = self.panel, panel.isVisible else { return }
            _ = CGAssociateMouseAndMouseCursorPosition(1)
            let frame = panel.frame
            let primaryHeight = NSScreen.screens.first(where: { $0.frame.origin == .zero })?.frame.height
                ?? NSScreen.screens.first?.frame.height ?? 0
            let point = CGPoint(x: frame.midX, y: primaryHeight - frame.midY)
            let warped = CGWarpMouseCursorPosition(point)
            if warped != .success {
                _ = CGDisplayMoveCursorToPoint(CGMainDisplayID(), point)
            }
            _ = CGAssociateMouseAndMouseCursorPosition(1)
            guard retriesLeft > 0 else { return }
            if let loc = CGEvent(source: nil)?.location,
               abs(loc.x - point.x) > 40 || abs(loc.y - point.y) > 40 {
                self.moveCursorToPanel(retriesLeft: retriesLeft - 1, delay: 0.25)
            }
        }
    }

    private func scheduleCollapse(after delay: TimeInterval) {
        cancelCollapse()
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            guard let self else { return }
            self.collapseTimer = nil
            self.collapse()
        }
        RunLoop.main.add(timer, forMode: .common)
        collapseTimer = timer
    }

    private func cancelCollapse() {
        collapseTimer?.invalidate()
        collapseTimer = nil
    }

    /// Клик в любое другое приложение, пока открыто меню-пилюля, сворачивает его обратно.
    /// (Клики по самому HUD глобальный монитор не получает — они обрабатываются кнопками.)
    private func installMouseMonitor() {
        removeMouseMonitor()
        mouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            DispatchQueue.main.async {
                guard let self, self.menuOpen else { return }
                self.collapse(reactivateGame: false)
            }
        }
    }

    private func removeMouseMonitor() {
        if let mouseMonitor {
            NSEvent.removeMonitor(mouseMonitor)
            self.mouseMonitor = nil
        }
    }

    // MARK: NSWindowDelegate

    func windowDidResignKey(_ notification: Notification) {
        guard menuOpen, (notification.object as? NSWindow) === panel else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.menuOpen, let panel = self.panel, !panel.isKeyWindow else { return }
            self.collapse(reactivateGame: false)
        }
    }

    // MARK: Анимация трансформации (верхний правый угол закреплён)

    private func animate(to target: CGFloat, controls: CGFloat) {
        let oldTarget = targetProgress
        let oldControls = targetControls
        targetProgress = target
        targetControls = controls
        guard let panel, panel.isVisible else {
            stopAnimation()
            progress = target
            targetProgress = target
            controlsProgress = controls
            targetControls = controls
            layout(progress: progress)
            return
        }
        if abs(progress - target) < 0.0005 && abs(controlsProgress - controls) < 0.0005 {
            stopAnimation()
            progress = target
            controlsProgress = controls
            layout(progress: progress)
            return
        }
        // Уже идём к этой же цели — не перезапускаем анимацию.
        if animTimer != nil && abs(oldTarget - target) < 0.0005 && abs(oldControls - controls) < 0.0005 { return }
        animStartProgress = progress
        animStartControls = controlsProgress
        animStartTime = CACurrentMediaTime()
        animTimer?.invalidate()
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            self?.stepAnimation()
        }
        RunLoop.main.add(timer, forMode: .common)
        animTimer = timer
    }

    private func stepAnimation() {
        guard let panel, panel.isVisible else {
            stopAnimation()
            return
        }
        let elapsed = CACurrentMediaTime() - animStartTime
        let raw = min(1, max(0, elapsed / morphDuration))
        let eased = smoothstep(raw)
        progress = animStartProgress + (targetProgress - animStartProgress) * eased
        controlsProgress = animStartControls + (targetControls - animStartControls) * eased
        if raw >= 1 {
            progress = targetProgress
            controlsProgress = targetControls
            stopAnimation()
            layout(progress: progress)
            panel.invalidateShadow()
        } else {
            layout(progress: progress)
        }
    }

    private func stopAnimation() {
        animTimer?.invalidate()
        animTimer = nil
    }

    // MARK: Раскладка

    private func targetScreen() -> NSScreen? {
        // Если панель уже видна, привязываемся к экрану, на котором находится её
        // правый верхний угол: так контейнер не «перепрыгивает» на другой монитор
        // посреди анимации сворачивания, даже если курсор мыши уже там.
        if let panel, panel.isVisible, panel.frame.width > 0 {
            let corner = NSPoint(x: panel.frame.maxX - 1, y: panel.frame.maxY - 1)
            if let screen = NSScreen.screens.first(where: { NSMouseInRect(corner, $0.frame, false) }) {
                return screen
            }
        }
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens.first
    }

    private func smoothstep(_ x: CGFloat) -> CGFloat {
        let v = min(1, max(0, x))
        return v * v * (3 - 2 * v)
    }

    /// Ширина пилюли по тексту (без второй строки регуляторов).
    private func expandedWidth(for screen: NSScreen?) -> CGFloat {
        // +6 pt запаса: NSTextField добавляет небольшой внутренний отступ и место под «…»,
        // без него последние буквы подзаголовка могли обрезаться вплотную.
        let titleW = ceil((titleText as NSString).size(withAttributes: [.font: titleFont]).width) + 6
        let subtitleW = currentSubtitle.isEmpty
            ? 0
            : ceil((currentSubtitle as NSString).size(withAttributes: [.font: subtitleFont]).width) + 6
        let textW = max(titleW, subtitleW)
        // 16 (слева) + 22 (иконка) + 11 + текст + 11 + 26 (стрелка) + 8 + 66 (кнопка) + 12 (справа)
        let chrome: CGFloat = 16 + 22 + 11 + 11 + 26 + 8 + 66 + 12
        let minWidth = chrome + titleW
        let available = max(minWidth, (screen?.frame.width ?? 1470) - 2 * sideMargin)
        let maxWidth = max(minWidth, min(available, 760))
        return ceil(min(max(chrome + textW, minWidth), maxWidth))
    }

    private func layout(progress rawProgress: CGFloat) {
        guard let panel, let content = panel.contentView, let effectView, let dimView,
              let expandedContent, let compactContainer, let subtitleLabel else { return }
        let screen = targetScreen()
        guard let screenFrame = (screen ?? NSScreen.main)?.frame else { return }
        let t = min(1, max(0, rawProgress))
        let cp = min(1, max(0, controlsProgress))

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        let wText = expandedWidth(for: screen)
        let available = max(0, screenFrame.width - 2 * sideMargin)
        let wControls = max(wText, min(controlsMinWidth, min(available, 760)))
        let wExpanded = wText + (wControls - wText) * cp
        let expandedHeight = pillHeight + controlsRowHeight * cp
        let width = indicatorSize + (wExpanded - indicatorSize) * t
        let height = indicatorSize + (expandedHeight - indicatorSize) * t
        let frame = NSRect(
            x: screenFrame.maxX - sideMargin - width,
            y: screenFrame.maxY - topMargin - height,
            width: width,
            height: height
        )
        panel.setFrame(frame, display: true)
        content.frame = NSRect(origin: .zero, size: frame.size)
        effectView.frame = content.bounds
        dimView.frame = effectView.bounds
        let radius = min(height / 2, pillHeight / 2)
        effectView.layer?.cornerRadius = radius
        dimView.layer?.cornerRadius = radius

        // Компактный индикатор закреплён в правом верхнем углу панели и плавно растворяется.
        let compactAlpha = 1 - smoothstep(t / 0.45)
        compactContainer.frame = NSRect(
            x: width - indicatorSize,
            y: height - indicatorSize,
            width: indicatorSize,
            height: indicatorSize
        )
        compactContainer.alphaValue = compactAlpha
        compactContainer.isHidden = compactAlpha <= 0.005
        indicatorButton?.frame = compactContainer.bounds
        indicatorDot?.frame = NSRect(x: 27, y: 7, width: 8, height: 8)
        indicatorButton?.isEnabled = activeHUD && !menuOpen && t < 0.35

        // Развёрнутое содержимое прижато к левому краю растущей панели и обрезается
        // её границами: контейнер раскрывается влево, а содержимое проявляется.
        let expandedAlpha = smoothstep((t - 0.18) / 0.82)
        expandedContent.frame = NSRect(x: 0, y: height - expandedHeight, width: wExpanded, height: expandedHeight)
        expandedContent.alphaValue = expandedAlpha
        expandedContent.isHidden = expandedAlpha <= 0.005
        layoutExpandedSubviews(width: wExpanded, expandedHeight: expandedHeight, controlsProgress: cp, subtitleLabel: subtitleLabel)
    }

    private func layoutExpandedSubviews(width w: CGFloat, expandedHeight: CGFloat, controlsProgress cp: CGFloat, subtitleLabel: NSTextField) {
        guard let iconView, let titleLabel, let exitButton, let chevronButton,
              let controlsContainer, let controlsSeparator,
              let brightnessIcon, let brightnessSlider, let brightnessLabel,
              let volumeIcon, let volumeSlider, let volumeLabel else { return }
        let titleSize = (titleText as NSString).size(withAttributes: [.font: titleFont])
        let subtitleSize = currentSubtitle.isEmpty
            ? .zero
            : (currentSubtitle as NSString).size(withAttributes: [.font: subtitleFont])
        let titleH = ceil(titleSize.height) + 1
        let subtitleH = subtitleSize.height > 0 ? ceil(subtitleSize.height) + 1 : 0

        let headerBottom = controlsRowHeight * cp
        let headerCenterY = headerBottom + pillHeight / 2
        iconView.frame = NSRect(x: 16, y: headerCenterY - 11, width: 22, height: 22)
        exitButton.frame = NSRect(x: w - 12 - 66, y: headerCenterY - 13, width: 66, height: 26)
        chevronButton.frame = NSRect(x: exitButton.frame.minX - 8 - 26, y: headerCenterY - 13, width: 26, height: 26)
        let textX: CGFloat = 16 + 22 + 11
        let textWidth = max(0, chevronButton.frame.minX - 11 - textX)
        let blockH = titleH + (subtitleH > 0 ? 1 + subtitleH : 0)
        let bottom = headerBottom + floor((pillHeight - blockH) / 2)
        if subtitleH > 0 {
            subtitleLabel.frame = NSRect(x: textX, y: bottom, width: textWidth, height: subtitleH)
            titleLabel.frame = NSRect(x: textX, y: bottom + subtitleH + 1, width: textWidth, height: titleH)
        } else {
            titleLabel.frame = NSRect(x: textX, y: bottom, width: textWidth, height: titleH)
            subtitleLabel.frame = .zero
        }

        // Вторая строка: два регулятора рядом, разделитель сверху.
        controlsContainer.frame = NSRect(x: 0, y: 0, width: w, height: controlsRowHeight)
        controlsContainer.alphaValue = cp
        controlsContainer.isHidden = cp <= 0.005
        controlsSeparator.frame = NSRect(x: 16, y: controlsRowHeight - 1, width: max(0, w - 32), height: 1)

        let innerX: CGFloat = 16
        let innerW = max(0, w - 32)
        let gap: CGFloat = 16
        let groupW = max(0, (innerW - gap) / 2)
        let contentCenterY = (controlsRowHeight - 1) / 2
        let iconSide: CGFloat = 16
        let valueW: CGFloat = 34
        let spacing: CGFloat = 7

        func layoutGroup(x: CGFloat, icon: NSImageView, slider: HUDSlider, label: NSTextField) {
            icon.frame = NSRect(x: x, y: contentCenterY - iconSide / 2, width: iconSide, height: iconSide)
            let labelX = x + groupW - valueW
            label.frame = NSRect(x: labelX, y: contentCenterY - 7, width: valueW, height: 14)
            let sliderX = x + iconSide + spacing
            let sliderW = max(0, labelX - spacing - sliderX)
            slider.frame = NSRect(x: sliderX, y: contentCenterY - 10, width: sliderW, height: 20)
        }
        layoutGroup(x: innerX, icon: brightnessIcon, slider: brightnessSlider, label: brightnessLabel)
        layoutGroup(x: innerX + groupW + gap, icon: volumeIcon, slider: volumeSlider, label: volumeLabel)
    }
}
