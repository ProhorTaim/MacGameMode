import AppKit
import QuartzCore

// MARK: - Фирменный стиль MacGameMode: синий + красный, Liquid Glass, SF

// MARK: - Текстовые поля с оптической поправкой по вертикали

/// NSTextField по умолчанию рисует строку чуть выше геометрической середины
/// (свободный вынос снизу визуально поднимает текст). Сдвигаем область отрисовки
/// на 1.5 pt вниз, чтобы подписи в кнопках, строках и с иконками стояли по центру.
final class HubLabelCell: NSTextFieldCell {
    override func drawingRect(forBounds rect: NSRect) -> NSRect {
        var r = super.drawingRect(forBounds: rect)
        let dy: CGFloat = 1.5
        if controlView?.isFlipped ?? false {
            r.origin.y += dy
        } else {
            r.origin.y -= dy
        }
        return r
    }
}

final class HubLabelField: NSTextField {
    override class var cellClass: AnyClass? {
        get { HubLabelCell.self }
        set {}
    }
}

enum HubSection {
    case library
    case settings
}

enum HubLayout {
    /// Единая сетка отступов хаба (pt).
    static let margin: CGFloat = 10
    static let gap: CGFloat = 12
    static let topBarHeight: CGFloat = 60
    static let sidebarWidthWide: CGFloat = 214
    static let sidebarWidthCompact: CGFloat = 190
    /// Правый желоб библиотеки: в нём живёт вертикальный скроллбар,
    /// поэтому карточки и шапка заканчиваются до него и не «прыгают».
    static let libraryGutter: CGFloat = 24
}

enum HubTheme {
    static let blue = NSColor(srgbRed: 0.184, green: 0.420, blue: 1.000, alpha: 1)      // #2F6BFF
    static let blueLight = NSColor(srgbRed: 0.440, green: 0.650, blue: 1.000, alpha: 1)
    static let indigo = NSColor(srgbRed: 0.380, green: 0.330, blue: 0.960, alpha: 1)
    static let red = NSColor(srgbRed: 1.000, green: 0.231, blue: 0.306, alpha: 1)       // #FF3B4E
    static let redLight = NSColor(srgbRed: 1.000, green: 0.450, blue: 0.420, alpha: 1)

    // Спокойный абстрактный фон: глубокий сине-графитовый градиент с мягкими
    // «полярными» свечениями и плавными волнами. Цвета приглушённые, чтобы
    // интерфейс и иконки оставались главными.
    static let bgTop = NSColor(srgbRed: 0.082, green: 0.110, blue: 0.184, alpha: 1)      // #151C2F
    static let bgMid = NSColor(srgbRed: 0.055, green: 0.075, blue: 0.129, alpha: 1)      // #0E1321
    static let bgBottom = NSColor(srgbRed: 0.031, green: 0.043, blue: 0.078, alpha: 1)   // #080B14
    static let bgGlow = NSColor(srgbRed: 0.36, green: 0.48, blue: 0.95, alpha: 1)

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
        let l = HubLabelField(labelWithString: text)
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
        let l = HubLabelField(wrappingLabelWithString: text)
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

/// Блики на гранях стекла: диагональный блик, светлая верхняя фаска и
/// градиентная окантовка. Для выбранных элементов добавляется акцентный кант.
final class HubGlassRimView: HubFlippedView {
    var cornerRadius: CGFloat = 0 { didSet { needsDisplay = true } }
    var rimIntensity: CGFloat = 0.6 { didSet { needsDisplay = true } }
    var accentColor: NSColor?
    var accentStrength: CGFloat = 0 { didSet { needsDisplay = true } }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let w = bounds.width, h = bounds.height
        guard w > 3, h > 3 else { return }
        let r = max(0, min(cornerRadius, min(w, h) / 2))
        let rect = bounds.insetBy(dx: 0.75, dy: 0.75)
        let path = CGPath(roundedRect: rect, cornerWidth: max(0, r - 0.75), cornerHeight: max(0, r - 0.75), transform: nil)
        let space = CGColorSpaceCreateDeviceRGB()
        let i = max(0, min(1.6, rimIntensity))
        let white = NSColor.white

        func strokeGradient(colors: [CGColor], locations: [CGFloat], from: CGPoint, to: CGPoint, lineWidth: CGFloat) {
            ctx.saveGState()
            ctx.addPath(path)
            ctx.setLineWidth(lineWidth)
            ctx.replacePathWithStrokedPath()
            ctx.clip()
            if let g = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: locations) {
                ctx.drawLinearGradient(g, start: from, end: to,
                                       options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            }
            ctx.restoreGState()
        }

        // 1. Мягкий диагональный блик по поверхности стекла (плавный, без жёсткой границы).
        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()
        let sheenColors = [
            white.withAlphaComponent(min(0.30, 0.135 * i)).cgColor,
            white.withAlphaComponent(min(0.12, 0.052 * i)).cgColor,
            white.withAlphaComponent(min(0.03, 0.014 * i)).cgColor,
            white.withAlphaComponent(0).cgColor
        ] as CFArray
        if let g = CGGradient(colorsSpace: space, colors: sheenColors, locations: [0, 0.30, 0.60, 1]) {
            ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: 0), end: CGPoint(x: w * 0.95, y: h * 0.95),
                                   options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }
        ctx.restoreGState()

        // 2. Верхняя фаска: тонкая светлая линия, тающая к середине.
        ctx.saveGState()
        ctx.addPath(path)
        ctx.setLineWidth(0.9)
        ctx.replacePathWithStrokedPath()
        ctx.clip()
        let bevelColors = [
            white.withAlphaComponent(min(0.55, 0.34 * i)).cgColor,
            white.withAlphaComponent(min(0.14, 0.08 * i)).cgColor,
            white.withAlphaComponent(0).cgColor
        ] as CFArray
        if let g = CGGradient(colorsSpace: space, colors: bevelColors, locations: [0, 0.26, 0.58]) {
            ctx.drawLinearGradient(g, start: CGPoint(x: w * 0.25, y: 0), end: CGPoint(x: w * 0.25, y: h),
                                   options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }
        ctx.restoreGState()

        // 3. Основной блик по граням: ярче сверху и слева, уходит в прозрачность вниз/вправо.
        let rimColors: [CGColor] = [
            white.withAlphaComponent(min(0.88, 0.50 * i)).cgColor,
            white.withAlphaComponent(min(0.36, 0.18 * i)).cgColor,
            white.withAlphaComponent(min(0.10, 0.045 * i)).cgColor,
            white.withAlphaComponent(0).cgColor
        ]
        strokeGradient(colors: rimColors, locations: [0, 0.26, 0.68, 1],
                       from: CGPoint(x: 0, y: 0), to: CGPoint(x: w, y: h),
                       lineWidth: 1.0 + 0.25 * min(1, accentStrength))

        // 4. Акцентный кант выбранного элемента (синий + светлый блик).
        let a = max(0, min(1, accentStrength))
        if a > 0.01, let accent = accentColor {
            let accentColors: [CGColor] = [
                accent.withAlphaComponent(0.94 * a).cgColor,
                white.withAlphaComponent(0.70 * a).cgColor,
                accent.withAlphaComponent(0.35 * a).cgColor,
                accent.withAlphaComponent(0.10 * a).cgColor,
                accent.withAlphaComponent(0.55 * a).cgColor,
                accent.withAlphaComponent(0.88 * a).cgColor
            ]
            strokeGradient(colors: accentColors, locations: [0, 0.18, 0.38, 0.56, 0.78, 1],
                           from: CGPoint(x: 0, y: h * 0.15), to: CGPoint(x: w, y: h * 0.85),
                           lineWidth: 1.55)
        }
    }
}

final class HubGlassPanel: HubFlippedView {
    enum GlassStyle {
        case clear      // прозрачное стекло: фон и цвет просвечивают сильнее
        case regular    // более плотное матовое стекло
    }

    let content = HubFlippedView()
    private(set) var cornerRadius: CGFloat
    private var glassView: NSView?
    private var dimView: HubFlippedView?
    private var currentTint: NSColor?
    private let glassStyle: GlassStyle
    private let rimView = HubGlassRimView()

    init(cornerRadius: CGFloat, tint: NSColor? = nil, interactive: Bool = false,
         style: GlassStyle = .clear) {
        self.cornerRadius = cornerRadius
        self.currentTint = tint
        self.glassStyle = style
        super.init(frame: .zero)
        wantsLayer = true
        if #available(macOS 26.0, *) {
            let g = NSGlassEffectView()
            g.cornerRadius = cornerRadius
            g.style = style == .clear ? .clear : .regular
            g.contentView = content
            g.tintColor = tint
            Self.setGlassInteractive(interactive, on: g)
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
            let base = Self.fallbackBase(style: style)
            dim.layer?.backgroundColor = base.cgColor
            dim.layer?.cornerRadius = cornerRadius
            dim.layer?.masksToBounds = true
            dim.layer?.borderWidth = 1
            dim.layer?.borderColor = NSColor.white.withAlphaComponent(0.10).cgColor
            e.addSubview(dim)
            dim.addSubview(content)
            dimView = dim
            glassView = e
        }
        rimView.cornerRadius = cornerRadius
        rimView.autoresizingMask = [.width, .height]
        addSubview(rimView)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private static func setGlassInteractive(_ interactive: Bool, on view: NSView?) {
        guard #available(macOS 27.0, *),
              let view,
              view.responds(to: NSSelectorFromString("setEffectIsInteractive:")) else { return }
        view.setValue(interactive, forKey: "effectIsInteractive")
    }

    private static func fallbackBase(style: GlassStyle) -> NSColor {
        switch style {
        case .clear:
            return NSColor(srgbRed: 0.030, green: 0.045, blue: 0.085, alpha: 0.34)
        case .regular:
            return NSColor(srgbRed: 0.040, green: 0.055, blue: 0.105, alpha: 0.50)
        }
    }

    func setCornerRadius(_ r: CGFloat) {
        cornerRadius = r
        if #available(macOS 26.0, *), let g = glassView as? NSGlassEffectView { g.cornerRadius = r }
        dimView?.layer?.cornerRadius = r
        (glassView as? NSVisualEffectView)?.layer?.cornerRadius = r
        rimView.cornerRadius = r
        needsLayout = true
    }

    /// Настраивает блики на гранях: intensity — общая сила блика,
    /// accentStrength — акцентный кант выбранного состояния.
    func setHighlight(accent: NSColor?, intensity: CGFloat = 0.62, accentStrength: CGFloat = 0) {
        rimView.accentColor = accent
        rimView.rimIntensity = intensity
        rimView.accentStrength = accentStrength
    }

    func setTint(_ color: NSColor?) {
        currentTint = color
        if #available(macOS 26.0, *), let g = glassView as? NSGlassEffectView {
            g.tintColor = color
        } else if let dim = dimView {
            let base = Self.fallbackBase(style: glassStyle)
            if let c = color {
                let a = c.alphaComponent
                let mixed = NSColor(srgbRed: min(1, base.redComponent * 0.60 + c.redComponent * a * 0.85),
                                    green: min(1, base.greenComponent * 0.60 + c.greenComponent * a * 0.85),
                                    blue: min(1, base.blueComponent * 0.60 + c.blueComponent * a * 0.85),
                                    alpha: min(0.62, base.alphaComponent + 0.24 * a))
                dim.layer?.backgroundColor = mixed.cgColor
            } else {
                dim.layer?.backgroundColor = base.cgColor
            }
        }
    }

    func setInteractive(_ interactive: Bool) {
        Self.setGlassInteractive(interactive, on: glassView)
    }

    override func layout() {
        super.layout()
        glassView?.frame = bounds
        dimView?.frame = glassView?.bounds ?? .zero
        content.frame = bounds
        rimView.frame = bounds
        rimView.cornerRadius = cornerRadius
    }
}

// MARK: - Кликабельная основа (мышь + наведение + двойной клик)

/// Глобальный «стоп-кран» для hover-эффектов на время прокрутки колесом/трекпадом:
/// при скролле под неподвижным курсором AppKit шлёт mouseEntered карточкам,
/// которые проезжают под ним. Без этого они бы все подсвечивались как наведённые.
enum HubHoverGate {
    private static var scrollUntil: CFTimeInterval = 0
    private static let controls = NSHashTable<HubControl>.weakObjects()

    static var isScrolling: Bool { CACurrentMediaTime() < scrollUntil }

    static func register(_ control: HubControl) {
        controls.add(control)
    }

    static func noteScroll() {
        scrollUntil = CACurrentMediaTime() + 0.28
        for control in controls.allObjects where control.hovering {
            control.clearHoverForScroll()
        }
    }
}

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

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        HubHoverGate.register(self)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var acceptsFirstResponder: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() {
        super.resetCursorRects()
        if isEnabled { addCursorRect(bounds, cursor: .pointingHand) }
    }

    /// Клики по декоративным подвью (иконки, подписи, стекло) получает сам контрол,
    /// а вложенные интерактивные контролы (переключатель, слайдер и т. п.) — приоритет.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, alphaValue > 0.01, isEnabled else { return nil }
        let local = convert(point, from: superview)
        guard bounds.contains(local) else { return nil }
        // Спрашиваем обычный обход подвью: он корректно учитывает скрытые элементы
        // и вложенность, а затем «поднимаем» декоративные подвью до самого контрола.
        if let hit = super.hitTest(point) {
            if hit is HubControl || hit is NSControl { return hit }
        }
        return self
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = trackingArea { removeTrackingArea(t) }
        let t = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(t)
        trackingArea = t
    }

    override func mouseEntered(with event: NSEvent) {
        guard !HubHoverGate.isScrolling else {
            if hovering { hovering = false; updateHover() }
            return
        }
        hovering = true
        updateHover()
    }

    override func mouseMoved(with event: NSEvent) {
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        let want = isEnabled && inside && !HubHoverGate.isScrolling
        if want != hovering {
            hovering = want
            updateHover()
        }
    }

    override func mouseExited(with event: NSEvent) {
        hovering = false
        updateHover()
    }

    fileprivate func clearHoverForScroll() {
        guard hovering else { return }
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

        // Глубокий сине-графитовый градиент по диагонали.
        if let base = CGGradient(colorsSpace: space,
                                 colors: [HubTheme.bgTop.cgColor, HubTheme.bgMid.cgColor, HubTheme.bgBottom.cgColor] as CFArray,
                                 locations: [0, 0.48, 1]) {
            ctx.drawLinearGradient(base, start: CGPoint(x: w * 0.15, y: 0), end: CGPoint(x: w * 0.85, y: h),
                                   options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }

        func glow(_ center: CGPoint, radius: CGFloat, color: NSColor, strength: CGFloat) {
            let colors = [color.withAlphaComponent(strength).cgColor,
                          color.withAlphaComponent(strength * 0.36).cgColor,
                          color.withAlphaComponent(0).cgColor] as CFArray
            guard let g = CGGradient(colorsSpace: space, colors: colors, locations: [0, 0.48, 1]) else { return }
            ctx.drawRadialGradient(g, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius, options: [])
        }

        // Мягкие цветовые пятна: синее слева сверху, бирюзовое справа,
        // фиолетовое снизу и едва заметный тёплый красный акцент.
        glow(CGPoint(x: w * 0.10, y: -h * 0.04), radius: maxSide * 0.72, color: NSColor(srgbRed: 0.18, green: 0.36, blue: 0.98, alpha: 1), strength: 0.34)
        glow(CGPoint(x: w * 0.94, y: h * 0.22), radius: maxSide * 0.58, color: NSColor(srgbRed: 0.11, green: 0.58, blue: 0.68, alpha: 1), strength: 0.20)
        glow(CGPoint(x: w * 0.62, y: h * 1.06), radius: maxSide * 0.66, color: NSColor(srgbRed: 0.34, green: 0.28, blue: 0.95, alpha: 1), strength: 0.24)
        glow(CGPoint(x: w * 0.98, y: h * 0.86), radius: maxSide * 0.40, color: NSColor(srgbRed: 0.95, green: 0.26, blue: 0.38, alpha: 1), strength: 0.12)
        glow(CGPoint(x: w * 0.44, y: h * 0.44), radius: maxSide * 0.55, color: NSColor(srgbRed: 0.52, green: 0.64, blue: 0.95, alpha: 1), strength: 0.07)

        // Плавные полупрозрачные волны-ленты добавляют абстрактной глубины,
        // не отвлекая от содержимого.
        func wave(top: CGFloat, mid: CGFloat, bottom: CGFloat, thickness: CGFloat, color: NSColor, alpha: CGFloat) {
            let path = CGMutablePath()
            let t = h * thickness
            path.move(to: CGPoint(x: -w * 0.08, y: h * top))
            path.addCurve(to: CGPoint(x: w * 1.08, y: h * bottom),
                          control1: CGPoint(x: w * 0.30, y: h * mid - t),
                          control2: CGPoint(x: w * 0.72, y: h * mid + t))
            path.addLine(to: CGPoint(x: w * 1.08, y: h * bottom + t))
            path.addCurve(to: CGPoint(x: -w * 0.08, y: h * top + t),
                          control1: CGPoint(x: w * 0.72, y: h * mid + t * 2.3),
                          control2: CGPoint(x: w * 0.30, y: h * mid + t * 0.25))
            path.closeSubpath()
            ctx.saveGState()
            ctx.addPath(path)
            ctx.clip()
            if let g = CGGradient(colorsSpace: space,
                                  colors: [color.withAlphaComponent(0).cgColor,
                                           color.withAlphaComponent(alpha).cgColor,
                                           color.withAlphaComponent(alpha * 0.55).cgColor,
                                           color.withAlphaComponent(0).cgColor] as CFArray,
                                  locations: [0, 0.28, 0.68, 1]) {
                ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: 0), end: CGPoint(x: w, y: h * 0.35),
                                       options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            }
            ctx.restoreGState()
        }
        let mist = NSColor(srgbRed: 0.62, green: 0.72, blue: 0.98, alpha: 1)
        wave(top: 0.20, mid: 0.34, bottom: 0.42, thickness: 0.16, color: mist, alpha: 0.075)
        wave(top: 0.56, mid: 0.72, bottom: 0.66, thickness: 0.13, color: NSColor(srgbRed: 0.40, green: 0.50, blue: 0.98, alpha: 1), alpha: 0.070)
        wave(top: 0.80, mid: 0.90, bottom: 0.94, thickness: 0.09, color: NSColor(srgbRed: 0.55, green: 0.60, blue: 0.90, alpha: 1), alpha: 0.045)

        // Лёгкое затемнение по краям, чтобы сфокусировать взгляд в центре.
        if let v = CGGradient(colorsSpace: space,
                              colors: [NSColor.black.withAlphaComponent(0).cgColor,
                                       NSColor.black.withAlphaComponent(0.30).cgColor] as CFArray,
                              locations: [0.62, 1.0]) {
            let c = CGPoint(x: w * 0.5, y: h * 0.46)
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
