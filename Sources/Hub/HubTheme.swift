import AppKit
import QuartzCore

// MARK: - Фирменный стиль MacGameMode: синий + красный, Liquid Glass, SF

enum HubSection {
    case library
    case settings
}

enum HubTheme {
    static let blue = NSColor(srgbRed: 0.184, green: 0.420, blue: 1.000, alpha: 1)      // #2F6BFF
    static let blueLight = NSColor(srgbRed: 0.440, green: 0.650, blue: 1.000, alpha: 1)
    static let indigo = NSColor(srgbRed: 0.380, green: 0.330, blue: 0.960, alpha: 1)
    static let red = NSColor(srgbRed: 1.000, green: 0.231, blue: 0.306, alpha: 1)       // #FF3B4E
    static let redLight = NSColor(srgbRed: 1.000, green: 0.450, blue: 0.420, alpha: 1)

    // Спокойный фон в духе Steam Big Picture и Xbox Game Mode: умеренно тёмный
    // серо-графитовый градиент с лёгким холодным оттенком, без цветных заливок.
    static let bgTop = NSColor(srgbRed: 0.278, green: 0.294, blue: 0.325, alpha: 1)      // #474A53
    static let bgMid = NSColor(srgbRed: 0.212, green: 0.227, blue: 0.255, alpha: 1)      // #363A41
    static let bgBottom = NSColor(srgbRed: 0.169, green: 0.184, blue: 0.208, alpha: 1)   // #2B2F35
    static let bgGlow = NSColor(srgbRed: 0.56, green: 0.61, blue: 0.69, alpha: 1)

    static let textPrimary = NSColor.white.withAlphaComponent(0.96)
    static let textSecondary = NSColor.white.withAlphaComponent(0.64)
    static let textTertiary = NSColor.white.withAlphaComponent(0.42)
    static let hairline = NSColor.white.withAlphaComponent(0.11)

    static let glassNeutral = NSColor(srgbRed: 0.30, green: 0.42, blue: 0.98, alpha: 0.12)
    static let glassHover = NSColor(srgbRed: 0.34, green: 0.48, blue: 1.00, alpha: 0.22)
    static let glassSelected = NSColor(srgbRed: 0.24, green: 0.45, blue: 1.00, alpha: 0.42)
    static let glassRed = NSColor(srgbRed: 1.00, green: 0.24, blue: 0.31, alpha: 0.20)
    static let glassRedHover = NSColor(srgbRed: 1.00, green: 0.24, blue: 0.31, alpha: 0.36)
    static let glassBlue = NSColor(srgbRed: 0.20, green: 0.42, blue: 1.00, alpha: 0.30)
    static let glassBlueHover = NSColor(srgbRed: 0.22, green: 0.46, blue: 1.00, alpha: 0.46)

    static func font(_ size: CGFloat, _ weight: NSFont.Weight = .regular, rounded: Bool = false) -> NSFont {
        let base = NSFont.systemFont(ofSize: size, weight: weight)
        if rounded, let d = base.fontDescriptor.withDesign(.rounded) {
            return NSFont(descriptor: d, size: size) ?? base
        }
        return base
    }

    static func mono(_ size: CGFloat, _ weight: NSFont.Weight = .semibold) -> NSFont {
        NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
    }

    static func label(_ text: String = "", size: CGFloat, weight: NSFont.Weight = .regular,
                      color: NSColor = textPrimary, rounded: Bool = false) -> NSTextField {
        let l = NSTextField(labelWithString: text)
        l.font = font(size, weight, rounded: rounded)
        l.textColor = color
        l.backgroundColor = .clear
        l.isBordered = false
        l.isEditable = false
        l.isSelectable = false
        l.lineBreakMode = .byTruncatingTail
        l.maximumNumberOfLines = 1
        l.cell?.wraps = false
        l.cell?.isScrollable = false
        return l
    }

    static func wrappingLabel(_ text: String = "", size: CGFloat, weight: NSFont.Weight = .regular,
                              color: NSColor = textPrimary, rounded: Bool = false) -> NSTextField {
        let l = NSTextField(wrappingLabelWithString: text)
        l.font = font(size, weight, rounded: rounded)
        l.textColor = color
        l.isSelectable = false
        l.isEditable = false
        l.drawsBackground = false
        l.isBordered = false
        return l
    }

    static func symbolView(_ name: String, pointSize: CGFloat, weight: NSFont.Weight = .semibold,
                           tint: NSColor = textPrimary) -> NSImageView {
        let iv = NSImageView()
        let cfg = NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
        iv.image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(cfg)
        iv.contentTintColor = tint
        iv.imageScaling = .scaleProportionallyDown
        return iv
    }

    static func clamp<T: Comparable>(_ value: T, _ lo: T, _ hi: T) -> T {
        min(max(value, lo), hi)
    }

    static let brandGradientColors: [CGColor] = [blue.cgColor, indigo.cgColor, red.cgColor]

    static func brandGradientLayer() -> CAGradientLayer {
        let g = CAGradientLayer()
        g.colors = brandGradientColors
        g.locations = [0, 0.55, 1]
        g.startPoint = CGPoint(x: 0.0, y: 0.5)
        g.endPoint = CGPoint(x: 1.0, y: 0.5)
        return g
    }

    /// Иконка приложения из бандла (Resources/AppIcon.icns) с запасным вариантом.
    static let appIcon: NSImage = {
        let exe = Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])
        let macosDir = exe.deletingLastPathComponent()
        var candidates: [URL] = [
            macosDir.deletingLastPathComponent().appendingPathComponent("Resources/AppIcon.icns"),
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Resources/AppIcon.icns")
        ]
        if let u = Bundle.main.url(forResource: "AppIcon", withExtension: "icns") { candidates.insert(u, at: 0) }
        for url in candidates where FileManager.default.fileExists(atPath: url.path) {
            if let img = NSImage(contentsOf: url) { return img }
        }
        // Запасной вариант: фирменный squircle с символом геймпада.
        let size = NSSize(width: 256, height: 256)
        let img = NSImage(size: size)
        img.lockFocus()
        let rect = NSRect(origin: .zero, size: size).insetBy(dx: 24, dy: 24)
        let path = NSBezierPath(roundedRect: rect, xRadius: 52, yRadius: 52)
        NSGradient(colors: [blue, indigo, red])?.draw(in: path, angle: -45)
        let cfg = NSImage.SymbolConfiguration(pointSize: 110, weight: .semibold)
            .applying(NSImage.SymbolConfiguration(paletteColors: [.white]))
        if let sym = NSImage(systemSymbolName: "gamecontroller.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(cfg) {
            sym.draw(in: NSRect(x: 52, y: 74, width: 152, height: 108))
        }
        img.unlockFocus()
        return img
    }()
}

/// Базовая view с перевёрнутой системой координат (y вниз) — удобно для ручной раскладки.
class HubFlippedView: NSView {
    override var isFlipped: Bool { true }
}

// MARK: - Стеклянная панель (Liquid Glass на macOS 26+, NSVisualEffectView на старых)

final class HubGlassPanel: HubFlippedView {
    let content = HubFlippedView()
    private(set) var cornerRadius: CGFloat
    private var glassView: NSView?
    private var dimView: HubFlippedView?
    private var currentTint: NSColor?

    init(cornerRadius: CGFloat, tint: NSColor? = nil, interactive: Bool = false) {
        self.cornerRadius = cornerRadius
        self.currentTint = tint
        super.init(frame: .zero)
        wantsLayer = true
        if #available(macOS 26.0, *) {
            let g = NSGlassEffectView()
            g.cornerRadius = cornerRadius
            g.style = .regular
            g.contentView = content
            g.tintColor = tint
            if #available(macOS 27.0, *) {
                g.effectIsInteractive = interactive
            }
            addSubview(g)
            glassView = g
        } else {
            let e = NSVisualEffectView()
            e.material = .hudWindow
            e.blendingMode = .behindWindow
            e.state = .active
            e.wantsLayer = true
            e.layer?.cornerRadius = cornerRadius
            e.layer?.masksToBounds = true
            addSubview(e)
            let dim = HubFlippedView()
            dim.wantsLayer = true
            dim.layer?.backgroundColor = NSColor(srgbRed: 0.055, green: 0.075, blue: 0.16, alpha: 0.62).cgColor
            dim.layer?.cornerRadius = cornerRadius
            dim.layer?.masksToBounds = true
            dim.layer?.borderWidth = 1
            dim.layer?.borderColor = NSColor.white.withAlphaComponent(0.10).cgColor
            e.addSubview(dim)
            dim.addSubview(content)
            dimView = dim
            glassView = e
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func setCornerRadius(_ r: CGFloat) {
        cornerRadius = r
        if #available(macOS 26.0, *), let g = glassView as? NSGlassEffectView { g.cornerRadius = r }
        dimView?.layer?.cornerRadius = r
        (glassView as? NSVisualEffectView)?.layer?.cornerRadius = r
        needsLayout = true
    }

    func setTint(_ color: NSColor?) {
        currentTint = color
        if #available(macOS 26.0, *), let g = glassView as? NSGlassEffectView {
            g.tintColor = color
        } else if let dim = dimView {
            if let c = color {
                let base = NSColor(srgbRed: 0.055, green: 0.075, blue: 0.16, alpha: 0.62)
                let mixed = NSColor(srgbRed: min(1, base.redComponent * 0.55 + c.redComponent * c.alphaComponent * 0.9),
                                    green: min(1, base.greenComponent * 0.55 + c.greenComponent * c.alphaComponent * 0.9),
                                    blue: min(1, base.blueComponent * 0.55 + c.blueComponent * c.alphaComponent * 0.9),
                                    alpha: 0.78)
                dim.layer?.backgroundColor = mixed.cgColor
            } else {
                dim.layer?.backgroundColor = NSColor(srgbRed: 0.055, green: 0.075, blue: 0.16, alpha: 0.62).cgColor
            }
        }
    }

    func setInteractive(_ interactive: Bool) {
        if #available(macOS 27.0, *), let g = glassView as? NSGlassEffectView {
            g.effectIsInteractive = interactive
        }
    }

    override func layout() {
        super.layout()
        glassView?.frame = bounds
        dimView?.frame = glassView?.bounds ?? .zero
        content.frame = bounds
    }
}

// MARK: - Кликабельная основа (мышь + наведение + двойной клик)

class HubControl: HubFlippedView {
    var onClick: (() -> Void)?
    var onDoubleClick: (() -> Void)?
    var isEnabled = true {
        didSet {
            alphaValue = isEnabled ? 1 : 0.45
            if !isEnabled { hovering = false; pressed = false; updateHover(); updatePress() }
        }
    }
    private(set) var hovering = false
    private(set) var pressed = false
    private var trackingArea: NSTrackingArea?

    override var acceptsFirstResponder: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() {
        super.resetCursorRects()
        if isEnabled { addCursorRect(bounds, cursor: .pointingHand) }
    }

    /// Клики по декоративным подвью (иконки, подписи, стекло) получает сам контрол,
    /// но вложенные интерактивные контролы (например, переключатель в строке) — приоритет.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, isEnabled else { return nil }
        let local = convert(point, from: superview)
        guard bounds.contains(local) else { return nil }
        for sub in subviews.reversed() where sub is HubControl {
            let subPoint = sub.convert(point, from: superview)
            if let hit = sub.hitTest(subPoint) { return hit }
        }
        return self
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = trackingArea { removeTrackingArea(t) }
        let t = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(t)
        trackingArea = t
    }

    override func mouseEntered(with event: NSEvent) {
        hovering = true
        updateHover()
    }

    override func mouseExited(with event: NSEvent) {
        hovering = false
        updateHover()
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        pressed = true
        updatePress()
    }

    override func mouseUp(with event: NSEvent) {
        guard isEnabled else { return }
        let wasPressed = pressed
        pressed = false
        updatePress()
        guard wasPressed else { return }
        let local = convert(event.locationInWindow, from: nil)
        guard bounds.contains(local) else { return }
        if event.clickCount >= 2, let onDoubleClick {
            onDoubleClick()
        } else {
            onClick?()
        }
    }

    func updateHover() {}
    func updatePress() {}
}

// MARK: - Фон: глубокий синий с синим и красным свечением

final class HubBackgroundView: HubFlippedView {
    override var isOpaque: Bool { true }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let w = bounds.width, h = bounds.height
        guard w > 0, h > 0 else { return }
        let space = CGColorSpaceCreateDeviceRGB()
        let maxSide = max(w, h)

        // Основной графитовый градиент: светлее вверху, мягко темнеет книзу.
        if let base = CGGradient(colorsSpace: space,
                                 colors: [HubTheme.bgTop.cgColor, HubTheme.bgMid.cgColor, HubTheme.bgBottom.cgColor] as CFArray,
                                 locations: [0, 0.42, 1]) {
            ctx.drawLinearGradient(base, start: CGPoint(x: 0, y: 0), end: CGPoint(x: w * 0.25, y: h),
                                   options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }

        // Большое мягкое холодное свечение сверху по центру — как свет в Steam Big Picture,
        // чтобы фон не выглядел «плоской заливкой» и не проваливался в чёрный.
        let topGlow = CGPoint(x: w * 0.5, y: -h * 0.10)
        let topColors = [
            HubTheme.bgGlow.withAlphaComponent(0.22).cgColor,
            HubTheme.bgGlow.withAlphaComponent(0.07).cgColor,
            HubTheme.bgGlow.withAlphaComponent(0.0).cgColor
        ] as CFArray
        if let g = CGGradient(colorsSpace: space, colors: topColors, locations: [0, 0.42, 1]) {
            ctx.drawRadialGradient(g, startCenter: topGlow, startRadius: 0,
                                   endCenter: topGlow, endRadius: maxSide * 0.78, options: [])
        }

        // Лёгкий тёплый контровой свет у нижнего правого угла (намёк на фирменный красный,
        // но почти нейтральный — цвет остаётся только на акцентах интерфейса).
        let lowGlow = CGPoint(x: w * 0.92, y: h * 1.02)
        let lowColors = [
            NSColor(srgbRed: 0.42, green: 0.46, blue: 0.54, alpha: 0.13).cgColor,
            NSColor(srgbRed: 0.42, green: 0.46, blue: 0.54, alpha: 0.0).cgColor
        ] as CFArray
        if let g = CGGradient(colorsSpace: space, colors: lowColors, locations: [0, 1]) {
            ctx.drawRadialGradient(g, startCenter: lowGlow, startRadius: 0,
                                   endCenter: lowGlow, endRadius: maxSide * 0.55, options: [])
        }

        // Совсем мягкое затемнение по краям для объёма.
        if let v = CGGradient(colorsSpace: space,
                              colors: [NSColor.black.withAlphaComponent(0).cgColor,
                                       NSColor.black.withAlphaComponent(0.13).cgColor] as CFArray,
                              locations: [0.68, 1.0]) {
            let c = CGPoint(x: w * 0.5, y: h * 0.48)
            ctx.drawRadialGradient(v, startCenter: c, startRadius: 0, endCenter: c, endRadius: maxSide * 0.86, options: [])
        }
    }
}

// MARK: - Вращающийся градиентный индикатор загрузки (Core Animation)

final class HubSpinnerView: HubFlippedView {
    private let trackLayer = CAShapeLayer()
    private let orbitLayer = CALayer()
    private let gradientLayer = CAGradientLayer()
    private let arcMask = CAShapeLayer()
    private var animating = false
    var lineWidth: CGFloat = 6

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.actions = ["bounds": NSNull(), "position": NSNull()]
        trackLayer.fillColor = NSColor.clear.cgColor
        trackLayer.strokeColor = NSColor.white.withAlphaComponent(0.12).cgColor
        trackLayer.lineWidth = lineWidth
        layer?.addSublayer(trackLayer)

        orbitLayer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        orbitLayer.actions = ["bounds": NSNull(), "position": NSNull(), "transform": NSNull()]
        layer?.addSublayer(orbitLayer)

        gradientLayer.type = .conic
        gradientLayer.colors = [HubTheme.blue.cgColor, HubTheme.indigo.cgColor, HubTheme.red.cgColor, HubTheme.blue.cgColor]
        gradientLayer.locations = [0, 0.45, 0.8, 1]
        gradientLayer.startPoint = CGPoint(x: 0.5, y: 0.5)
        gradientLayer.endPoint = CGPoint(x: 0.5, y: 0.0)
        gradientLayer.actions = ["bounds": NSNull(), "position": NSNull()]
        gradientLayer.mask = arcMask
        orbitLayer.addSublayer(gradientLayer)

        arcMask.fillColor = NSColor.clear.cgColor
        arcMask.strokeColor = NSColor.white.cgColor
        arcMask.lineCap = .round
        arcMask.lineWidth = lineWidth
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        guard bounds.width > 2, let host = layer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let c = CGPoint(x: bounds.midX, y: bounds.midY)
        let r = max(2, min(bounds.width, bounds.height) / 2 - lineWidth / 2 - 2)
        let circle = CGPath(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r), transform: nil)
        trackLayer.frame = bounds
        trackLayer.path = circle
        trackLayer.lineWidth = lineWidth

        let start = -CGFloat.pi / 2
        let arc = CGMutablePath()
        arc.addArc(center: c, radius: r, startAngle: start, endAngle: start + CGFloat.pi * 1.35, clockwise: false)
        arcMask.frame = bounds
        arcMask.path = arc
        arcMask.lineWidth = lineWidth
        gradientLayer.frame = bounds
        orbitLayer.bounds = CGRect(origin: .zero, size: bounds.size)
        orbitLayer.position = c
        _ = host
        CATransaction.commit()
        startAnimatingIfNeeded()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            orbitLayer.removeAnimation(forKey: "spin")
            animating = false
        } else {
            startAnimatingIfNeeded()
        }
    }

    private func startAnimatingIfNeeded() {
        guard window != nil, !animating, bounds.width > 2 else { return }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { return }
        let anim = CABasicAnimation(keyPath: "transform.rotation.z")
        anim.fromValue = 0
        anim.toValue = -CGFloat.pi * 2
        anim.duration = 1.05
        anim.repeatCount = .infinity
        anim.timingFunction = CAMediaTimingFunction(name: .linear)
        orbitLayer.add(anim, forKey: "spin")
        animating = true
    }
}
