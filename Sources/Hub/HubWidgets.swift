import AppKit
import QuartzCore

// MARK: - Небольшие общие элементы интерфейса хаба

extension NSColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255.0,
                  green: CGFloat((hex >> 8) & 0xFF) / 255.0,
                  blue: CGFloat(hex & 0xFF) / 255.0,
                  alpha: alpha)
    }
}

/// Стеклянная кнопка-пилюля (или круглая иконка, если title пустой).
final class HubPillButton: HubControl {
    enum Style {
        case neutral       // обычная стеклянная кнопка
        case primary       // фирменная синяя
        case destructive   // фирменная красная (выход)
        case ghost         // почти прозрачная, проявляется при наведении
        case selected      // выбранный пункт навигации
    }

    private let glass: HubGlassPanel
    private let iconView = NSImageView()
    private let titleLabel = HubLabelField(labelWithString: "")
    private let style: Style
    private var titleText: String
    private var symbolName: String?
    private var fontSize: CGFloat
    private var bold: Bool
    /// Оптическая поправка положения иконки внутри кнопки (pt).
    var iconOffset: CGSize = .zero

    init(symbol: String? = nil, title: String = "", style: Style = .neutral,
         fontSize: CGFloat = 13, bold: Bool = true, cornerRadius: CGFloat? = nil) {
        self.titleText = title
        self.symbolName = symbol
        self.style = style
        self.fontSize = fontSize
        self.bold = bold
        glass = HubGlassPanel(cornerRadius: cornerRadius ?? 14, tint: nil, interactive: true)
        super.init(frame: .zero)
        wantsLayer = true
        addSubview(glass)
        if let fixed = cornerRadius { glassCorner = fixed }

        iconView.imageScaling = .scaleProportionallyDown
        iconView.contentTintColor = HubTheme.textPrimary
        iconView.isHidden = symbol == nil
        addSubview(iconView)

        titleLabel.stringValue = titleText
        titleLabel.font = HubTheme.font(fontSize, bold ? .semibold : .medium)
        titleLabel.textColor = HubTheme.textPrimary
        titleLabel.alignment = .center
        titleLabel.lineBreakMode = .byClipping
        titleLabel.maximumNumberOfLines = 1
        titleLabel.cell?.wraps = false
        titleLabel.cell?.isScrollable = false
        titleLabel.isHidden = title.isEmpty
        addSubview(titleLabel)

        setSymbol(symbol)
        updateTint()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private var glassCorner: CGFloat?

    func setTitle(_ text: String) {
        titleText = text
        titleLabel.stringValue = text
        titleLabel.isHidden = text.isEmpty
        needsLayout = true
    }

    func setSymbol(_ name: String?) {
        symbolName = name
        if let name {
            let weight: NSFont.Weight = bold ? .semibold : .medium
            let cfg = NSImage.SymbolConfiguration(pointSize: fontSize + 1, weight: weight)
            iconView.image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
                .withSymbolConfiguration(cfg)
            iconView.isHidden = false
        } else {
            iconView.image = nil
            iconView.isHidden = true
        }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        glass.frame = bounds
        let radius = glassCorner ?? min(bounds.height, bounds.width) / 2
        glass.setCornerRadius(radius)
        titleLabel.font = HubTheme.font(fontSize, bold ? .semibold : .medium)

        let hasTitle = !titleText.isEmpty
        let hasIcon = symbolName != nil
        let iconSize: CGFloat = hasIcon ? ceil(fontSize + 3) : 0
        let gap: CGFloat = hasIcon && hasTitle ? 7 : 0
        // Ячейка NSTextField добавляет ~4 pt полей с каждой стороны — учитываем это,
        // иначе подпись кнопки обрезается многоточием.
        let cellPad: CGFloat = 8
        let maxTextWidth = max(cellPad, bounds.width - iconSize - gap - 12)
        let textSize = hasTitle
            ? (titleText as NSString).size(withAttributes: [.font: HubTheme.font(fontSize, bold ? .semibold : .medium)])
            : .zero
        let textW = hasTitle ? min(ceil(textSize.width) + cellPad, maxTextWidth) : 0
        let textH = hasTitle ? ceil(textSize.height) + 2 : 0
        let contentW = iconSize + gap + textW
        let startX = max(0, floor((bounds.width - contentW) / 2))
        if hasIcon {
            iconView.frame = NSRect(x: startX + iconOffset.width,
                                    y: floor((bounds.height - iconSize) / 2) + iconOffset.height,
                                    width: iconSize, height: iconSize)
        } else {
            iconView.frame = .zero
        }
        if hasTitle {
            titleLabel.frame = NSRect(x: startX + iconSize + gap, y: floor((bounds.height - textH) / 2),
                                      width: textW, height: textH)
        } else {
            titleLabel.frame = .zero
        }
    }

    private func currentTint() -> NSColor {
        let hover = hovering && isEnabled
        let pressed = pressed && isEnabled
        switch style {
        case .neutral:
            if pressed { return NSColor(hex: 0x2F6BFF, alpha: 0.50) }
            if hover { return NSColor(white: 1, alpha: 0.16) }
            return NSColor(white: 1, alpha: 0.07)
        case .primary:
            if pressed { return NSColor(hex: 0x1F55E6, alpha: 0.90) }
            if hover { return NSColor(hex: 0x3D7BFF, alpha: 0.82) }
            return NSColor(hex: 0x2F6BFF, alpha: 0.70)
        case .destructive:
            if pressed { return NSColor(hex: 0xE02A42, alpha: 0.88) }
            if hover { return NSColor(hex: 0xFF4A5C, alpha: 0.80) }
            return NSColor(hex: 0xFF3B4E, alpha: 0.55)
        case .ghost:
            if pressed { return NSColor(hex: 0x2F6BFF, alpha: 0.50) }
            if hover { return NSColor(hex: 0x3D7BFF, alpha: 0.38) }
            return .clear
        case .selected:
            if pressed { return NSColor(hex: 0x2A61F0, alpha: 0.85) }
            if hover { return NSColor(hex: 0x3D7BFF, alpha: 0.76) }
            return NSColor(hex: 0x2F6BFF, alpha: 0.62)
        }
    }

    private func updateTint() {
        glass.setTint(currentTint())
        iconView.contentTintColor = HubTheme.textPrimary
        titleLabel.textColor = HubTheme.textPrimary
    }

    override func updateHover() {
        updateTint()
    }

    override func updatePress() {
        alphaValue = isEnabled ? (pressed ? 0.84 : 1.0) : 0.45
        updateTint()
    }
}

// MARK: - Индикатор-радиокнопка для списка разрешений

final class HubRadioIndicator: HubFlippedView {
    var selected: Bool = false {
        didSet { update() }
    }
    var focused: Bool = false {
        didSet { update() }
    }
    private let outer = CALayer()
    private let inner = CALayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        outer.borderWidth = 1.5
        outer.cornerRadius = 8
        inner.cornerRadius = 4
        layer?.addSublayer(outer)
        layer?.addSublayer(inner)
        update()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let side: CGFloat = 18
        outer.frame = CGRect(x: (bounds.width - side) / 2, y: (bounds.height - side) / 2, width: side, height: side)
        outer.cornerRadius = side / 2
        let innerSide: CGFloat = 8
        inner.frame = CGRect(x: (bounds.width - innerSide) / 2, y: (bounds.height - innerSide) / 2, width: innerSide, height: innerSide)
        inner.cornerRadius = innerSide / 2
        CATransaction.commit()
    }

    private func update() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if selected {
            outer.borderColor = HubTheme.blue.cgColor
            outer.backgroundColor = HubTheme.blue.withAlphaComponent(0.22).cgColor
            inner.backgroundColor = NSColor.white.cgColor
        } else {
            outer.borderColor = (focused ? NSColor.white.withAlphaComponent(0.75) : NSColor.white.withAlphaComponent(0.32)).cgColor
            outer.backgroundColor = NSColor.clear.cgColor
            inner.backgroundColor = NSColor.clear.cgColor
        }
        CATransaction.commit()
    }
}

// MARK: - Прокручиваемая область без фона

/// Клип-вью, который жёстко фиксирует горизонтальный сдвиг: даже если документ
/// случайно окажется шире области, горизонтальной прокрутки не возникнет.
/// Fade-края ставятся не сюда, а на неподвижную обёртку вокруг NSScrollView
/// (`scrollHost` в `HubLibraryView`): слой clip-вью прокручивается вместе с
/// контентом, и маска «уезжала» бы со скроллом.
final class HubClipView: NSClipView {
    override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect {
        var rect = super.constrainBoundsRect(proposedBounds)
        rect.origin.x = 0
        return rect
    }
}

/// Скролл-вью с глобальным подавлением hover на время прокрутки: карточки,
/// проезжающие под неподвижным курсором, не должны подсвечиваться.
final class HubScrollView: NSScrollView {
    private var boundsObserver: NSObjectProtocol?

    /// Начинает следить за сменой положения clip-вью: колесо, трекпад,
    /// программный scroll(to:) и прокрутка к выбранной строке по стрелкам.
    func installHoverGate() {
        contentView.postsBoundsChangedNotifications = true
        boundsObserver = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification,
            object: contentView,
            queue: .main
        ) { _ in
            HubHoverGate.noteScroll()
        }
    }

    deinit {
        if let boundsObserver { NotificationCenter.default.removeObserver(boundsObserver) }
    }

    override func scrollWheel(with event: NSEvent) {
        HubHoverGate.noteScroll()
        // Библиотека и настройки скроллятся только по вертикали: гасим
        // горизонтальную составляющую жеста, иначе сетку/список можно слегка сдвинуть.
        let dx = event.scrollingDeltaX
        let dy = event.scrollingDeltaY
        if abs(dx) > 0.01 {
            let clip = contentView
            if abs(dy) < 0.01 {
                if clip.bounds.origin.x != 0 {
                    clip.scroll(to: NSPoint(x: 0, y: clip.bounds.origin.y))
                }
                return
            }
            if let cg = event.cgEvent?.copy() {
                cg.setDoubleValueField(.scrollWheelEventPointDeltaAxis2, value: 0)
                cg.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2, value: 0)
                cg.setIntegerValueField(.scrollWheelEventDeltaAxis2, value: 0)
                if let stripped = NSEvent(cgEvent: cg) {
                    super.scrollWheel(with: stripped)
                    if clip.bounds.origin.x != 0 {
                        clip.scroll(to: NSPoint(x: 0, y: clip.bounds.origin.y))
                    }
                    return
                }
            }
        }
        super.scrollWheel(with: event)
        if contentView.bounds.origin.x != 0 {
            contentView.scroll(to: NSPoint(x: 0, y: contentView.bounds.origin.y))
        }
    }
}

enum HubScroll {
    static func make() -> NSScrollView {
        let scroll = HubScrollView(frame: .zero)
        scroll.contentView = HubClipView(frame: .zero)
        scroll.drawsBackground = false
        scroll.hasHorizontalScroller = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.automaticallyAdjustsContentInsets = false
        scroll.verticalScrollElasticity = .allowed
        scroll.horizontalScrollElasticity = .none
        scroll.borderType = .noBorder
        scroll.documentView = HubFlippedView()
        scroll.installHoverGate()
        return scroll
    }
}

// MARK: - Тонкая полоса-разделитель

final class HubHairline: HubFlippedView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = HubTheme.hairline.cgColor
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}
