import AppKit
import CoreGraphics

/// Панель-индикатор (OSD): не забирает фокус, не ловит клики, видна поверх всех
/// окон, включая полноэкранную игру, на всех рабочих столах.
final class OSDPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Полоска уровня с плавным заполнением: рисуем сами, чтобы OSD выглядел аккуратно
/// и на тёмном, и на светлом фоне игры (своя подложка + затемнение, как у HUD).
final class OSDLevelBar: NSView {
    private let trackLayer = CALayer()
    private let fillLayer = CALayer()
    private let barHeight: CGFloat = 8
    private(set) var level: CGFloat = 0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false
        trackLayer.backgroundColor = NSColor(white: 1, alpha: 0.22).cgColor
        trackLayer.cornerRadius = barHeight / 2
        fillLayer.backgroundColor = NSColor(white: 1, alpha: 0.96).cgColor
        fillLayer.cornerRadius = barHeight / 2
        layer?.addSublayer(trackLayer)
        layer?.addSublayer(fillLayer)
        updateLayerFrames(animated: false)
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        updateLayerFrames(animated: false)
    }

    /// Задаёт уровень 0…1. При animated = true ширина заполнения плавно доезжает
    /// до нового значения (для быстрых серий нажатий клавиш выглядит живее).
    func setLevel(_ newValue: Float, animated: Bool) {
        level = CGFloat(min(1, max(0, newValue)))
        updateLayerFrames(animated: animated)
    }

    private func updateLayerFrames(animated: Bool) {
        guard bounds.width > 0, bounds.height > 0 else { return }
        let h = min(barHeight, bounds.height)
        let y = (bounds.height - h) / 2
        let barFrame = CGRect(x: 0, y: y, width: bounds.width, height: h)
        let fillFrame = CGRect(x: 0, y: y, width: max(0, bounds.width * level), height: h)
        if animated {
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.14)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
            trackLayer.frame = barFrame
            fillLayer.frame = fillFrame
            CATransaction.commit()
        } else {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            trackLayer.frame = barFrame
            fillLayer.frame = fillFrame
            CATransaction.commit()
        }
    }
}

/// Всплывающий индикатор яркости/громкости в стиле системного OSD, но свой:
/// тёмная «капсула» внизу по центру экрана с иконкой, плавной полоской уровня
/// и процентами. Появляется при нажатии аппаратных клавиш яркости/громкости/mute
/// в игровом режиме и через ~1.4 с плавно исчезает.
final class OSDController {
    enum Kind {
        case brightness
        case volume
    }

    private let size = NSSize(width: 264, height: 64)
    private let bottomMargin: CGFloat = 56
    private let visibleAlpha: CGFloat = 0.97
    private let hideDelay: TimeInterval = 1.35

    private var panel: OSDPanel?
    private var levelBar: OSDLevelBar?
    private var iconView: NSImageView?
    private var valueLabel: NSTextField?
    private var hideTimer: Timer?
    private var hideGeneration = 0
    private var screenObserver: NSObjectProtocol?

    init() {
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.repositionIfVisible()
        }
    }

    deinit {
        hideTimer?.invalidate()
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
    }

    // MARK: Создание панели (лениво — только когда реально показали OSD)

    private func ensurePanel() -> OSDPanel {
        if let panel { return panel }
        let panel = OSDPanel(
            contentRect: NSRect(origin: .zero, size: size),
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
        panel.alphaValue = 0
        panel.ignoresMouseEvents = true
        panel.becomesKeyOnlyIfNeeded = true

        let content = NSView(frame: NSRect(origin: .zero, size: size))
        content.autoresizingMask = [.width, .height]
        panel.contentView = content

        let effectView = NSVisualEffectView(frame: content.bounds)
        effectView.autoresizingMask = [.width, .height]
        effectView.material = .hudWindow
        effectView.blendingMode = .behindWindow
        effectView.state = .active
        effectView.wantsLayer = true
        effectView.layer?.cornerRadius = size.height / 2
        effectView.layer?.masksToBounds = true
        effectView.layer?.borderWidth = 1
        effectView.layer?.borderColor = NSColor(white: 1, alpha: 0.16).cgColor
        content.addSubview(effectView)

        let dimView = NSView(frame: effectView.bounds)
        dimView.autoresizingMask = [.width, .height]
        dimView.wantsLayer = true
        dimView.layer?.backgroundColor = NSColor(calibratedWhite: 0.07, alpha: 0.62).cgColor
        dimView.layer?.cornerRadius = size.height / 2
        dimView.layer?.masksToBounds = true
        effectView.addSubview(dimView)

        let icon = NSImageView(frame: NSRect(x: 24, y: 20, width: 24, height: 24))
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.contentTintColor = NSColor(white: 1, alpha: 0.95)
        dimView.addSubview(icon)
        iconView = icon

        let bar = OSDLevelBar(frame: NSRect(x: 64, y: 28, width: 132, height: 8))
        dimView.addSubview(bar)
        levelBar = bar

        let label = NSTextField(labelWithString: "0%")
        label.frame = NSRect(x: 204, y: 23, width: 42, height: 18)
        label.font = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
        label.textColor = NSColor(white: 1, alpha: 0.88)
        label.alignment = .right
        label.maximumNumberOfLines = 1
        label.lineBreakMode = .byClipping
        dimView.addSubview(label)
        valueLabel = label

        self.panel = panel
        return panel
    }

    // MARK: Показ/скрытие

    func showBrightness(level: Float) {
        show(kind: .brightness, level: level, muted: false)
    }

    func showVolume(level: Float, muted: Bool) {
        show(kind: .volume, level: level, muted: muted)
    }

    private func show(kind: Kind, level: Float, muted: Bool) {
        let panel = ensurePanel()
        hideTimer?.invalidate()
        hideTimer = nil
        hideGeneration += 1

        let wasVisible = panel.isVisible && panel.alphaValue > 0.05
        let target = targetFrame(for: panel)
        let clamped = min(1, max(0, level))
        let shownLevel: Float = (kind == .volume && muted) ? 0 : clamped

        iconView?.image = NSImage(
            systemSymbolName: symbolName(kind: kind, level: clamped, muted: muted),
            accessibilityDescription: kind == .brightness ? "Яркость" : "Громкость"
        )?.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 18, weight: .semibold))
        valueLabel?.stringValue = "\(Int((Double(shownLevel) * 100).rounded()))%"

        if !wasVisible {
            panel.alphaValue = 0
            panel.setFrame(target.offsetBy(dx: 0, dy: -10), display: false)
            levelBar?.setLevel(0, animated: false)
            panel.orderFrontRegardless()
            panel.invalidateShadow()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.20
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().alphaValue = self.visibleAlpha
                panel.animator().setFrame(target, display: true)
            }
            levelBar?.setLevel(shownLevel, animated: true)
        } else {
            if panel.frame != target { panel.setFrame(target, display: true) }
            panel.orderFrontRegardless()
            levelBar?.setLevel(shownLevel, animated: true)
        }

        let timer = Timer(timeInterval: hideDelay, repeats: false) { [weak self] _ in
            self?.hideTimer = nil
            self?.dismissAnimated()
        }
        RunLoop.main.add(timer, forMode: .common)
        hideTimer = timer
    }

    private func symbolName(kind: Kind, level: Float, muted: Bool) -> String {
        switch kind {
        case .brightness:
            return "sun.max.fill"
        case .volume:
            if muted { return "speaker.slash.fill" }
            if level <= 0.001 { return "speaker.fill" }
            if level < 0.34 { return "speaker.wave.1.fill" }
            if level < 0.67 { return "speaker.wave.2.fill" }
            return "speaker.wave.3.fill"
        }
    }

    private func dismissAnimated() {
        hideTimer?.invalidate()
        hideTimer = nil
        guard let panel, panel.isVisible else { return }
        hideGeneration += 1
        let generation = hideGeneration
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.35
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            guard let self, self.hideGeneration == generation, self.hideTimer == nil else { return }
            panel.orderOut(nil)
        })
    }

    /// Мгновенно убрать OSD (например, при выходе из игрового режима).
    func hideImmediately() {
        hideTimer?.invalidate()
        hideTimer = nil
        hideGeneration += 1
        guard let panel else { return }
        panel.alphaValue = 0
        panel.orderOut(nil)
    }

    // MARK: Раскладка

    private func targetFrame(for panel: OSDPanel) -> NSRect {
        // Привязываемся к экрану, где сейчас курсор (обычно это монитор с игрой),
        // иначе — к основному.
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) }
            ?? NSScreen.main
            ?? NSScreen.screens.first
        let frame = screen?.frame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        return NSRect(
            x: round(frame.midX - size.width / 2),
            y: round(frame.minY + bottomMargin),
            width: size.width,
            height: size.height
        )
    }

    private func repositionIfVisible() {
        guard let panel, panel.isVisible else { return }
        panel.setFrame(targetFrame(for: panel), display: true)
    }
}
