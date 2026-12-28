import AppKit

// MARK: - Верхняя панель хаба: бургер, бренд, часы, батарея, выход

final class HubBadgeView: HubFlippedView {
    private let glass = HubGlassPanel(cornerRadius: 11, tint: NSColor(hex: 0x2F6BFF, alpha: 0.34))
    private let label = HubTheme.label("", size: 9.5, weight: .heavy, color: HubTheme.textPrimary)
    private var text: String

    init(text: String) {
        self.text = text
        super.init(frame: .zero)
        addSubview(glass)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: HubTheme.font(9.5, .heavy),
            .foregroundColor: NSColor.white.withAlphaComponent(0.92),
            .kern: 1.1
        ]
        label.attributedStringValue = NSAttributedString(string: text, attributes: attrs)
        addSubview(label)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    var preferredWidth: CGFloat {
        let w = ceil((text as NSString).size(withAttributes: [
            .font: HubTheme.font(9.5, .heavy),
            .kern: 1.1
        ]).width)
        return w + 22
    }

    override func layout() {
        super.layout()
        glass.frame = bounds
        let size = label.attributedStringValue.size()
        label.frame = NSRect(x: 11, y: floor((bounds.height - size.height) / 2),
                             width: bounds.width - 22, height: ceil(size.height))
    }
}

final class HubTopBar: HubFlippedView {
    var onBurger: (() -> Void)?
    var onExit: (() -> Void)?

    private let burgerButton = HubPillButton(symbol: "line.3.horizontal", title: "", style: .neutral, fontSize: 14)
    private let brandIcon = NSImageView()
    private static let brandText = "MacGameMode"
    private let brandLabel = HubTheme.label(brandText, size: 15.5, weight: .bold, rounded: true)
    private let badge = HubBadgeView(text: "ИГРОВОЙ РЕЖИМ")
    private let clockLabel = HubTheme.label("--:--", size: 16, weight: .semibold)
    private let dateLabel = HubTheme.label("", size: 10.5, weight: .medium, color: HubTheme.textSecondary)
    private let batteryGlass = HubGlassPanel(cornerRadius: 16, tint: NSColor(white: 1, alpha: 0.05))
    private let batteryIcon = NSImageView()
    private let batteryBolt = NSImageView()
    private let batteryLabel = HubTheme.label("—", size: 12, weight: .medium)
    private let exitButton = HubPillButton(symbol: "power", title: "Выйти", style: .destructive, fontSize: 12.5)

    private var batteryText = "—"

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true

        if let icon = HubTheme.appIcon.copy() as? NSImage {
            icon.size = NSSize(width: 64, height: 64)
            brandIcon.image = icon
        } else {
            brandIcon.image = HubTheme.appIcon
        }
        brandIcon.imageScaling = .scaleProportionallyUpOrDown

        clockLabel.font = HubTheme.mono(16.5, .semibold)
        clockLabel.alignment = .right
        dateLabel.alignment = .right

        batteryIcon.imageScaling = .scaleProportionallyDown
        batteryIcon.contentTintColor = HubTheme.textPrimary
        batteryIcon.image = NSImage(systemSymbolName: "battery.100", accessibilityDescription: "Батарея")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 18, weight: .semibold))
        batteryBolt.imageScaling = .scaleProportionallyDown
        batteryBolt.contentTintColor = .white
        batteryBolt.image = NSImage(systemSymbolName: "bolt.fill", accessibilityDescription: "Зарядка")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 7.5, weight: .heavy))
        batteryBolt.isHidden = true
        batteryLabel.font = HubTheme.mono(12, .medium)
        batteryLabel.textColor = HubTheme.textPrimary
        batteryLabel.alignment = .left

        addSubview(burgerButton)
        addSubview(brandIcon)
        addSubview(brandLabel)
        addSubview(badge)
        addSubview(batteryGlass)
        addSubview(batteryIcon)
        addSubview(batteryBolt)
        addSubview(batteryLabel)
        addSubview(clockLabel)
        addSubview(dateLabel)
        addSubview(exitButton)

        burgerButton.onClick = { [weak self] in self?.onBurger?() }
        exitButton.onClick = { [weak self] in self?.onExit?() }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func setExitEnabled(_ enabled: Bool) {
        exitButton.isEnabled = enabled
    }

    func updateClock(_ timeText: String, dateText: String) {
        if clockLabel.stringValue != timeText { clockLabel.stringValue = timeText }
        if dateLabel.stringValue != dateText { dateLabel.stringValue = dateText }
        needsLayout = true
    }

    func updateBattery(level: Int?, charging: Bool) {
        if let level {
            batteryText = "\(level)%"
            let bucket: String
            switch level {
            case 88...: bucket = "100"
            case 63...: bucket = "75"
            case 38...: bucket = "50"
            case 13...: bucket = "25"
            default: bucket = "0"
            }
            let symbolName = charging ? "battery.100.bolt" : "battery.\(bucket)"
            batteryIcon.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: "Батарея")?
                .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 18, weight: .semibold))
            batteryBolt.isHidden = true
            if charging {
                batteryIcon.contentTintColor = NSColor(hex: 0x5BE38A)
            } else if level <= 20 {
                batteryIcon.contentTintColor = HubTheme.redLight
            } else {
                batteryIcon.contentTintColor = HubTheme.textPrimary
            }
        } else {
            batteryText = "—"
            batteryIcon.image = NSImage(systemSymbolName: "battery.100", accessibilityDescription: "Питание")?
                .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 18, weight: .semibold))
            batteryIcon.contentTintColor = HubTheme.textSecondary
            batteryBolt.isHidden = true
        }
        if batteryLabel.stringValue != batteryText { batteryLabel.stringValue = batteryText }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let h = bounds.height
        let midY = floor(h / 2)
        let leftMargin: CGFloat = 16
        let rightMargin: CGFloat = 16

        // Левая группа: бургер, иконка, название, бейдж.
        burgerButton.frame = NSRect(x: leftMargin, y: midY - 17, width: 34, height: 34)
        brandIcon.frame = NSRect(x: burgerButton.frame.maxX + 12, y: midY - 14, width: 28, height: 28)
        let brandFont = HubTheme.font(15.5, .bold, rounded: true)
        let brandWidth = ceil((Self.brandText as NSString).size(withAttributes: [.font: brandFont]).width) + 4
        brandLabel.frame = NSRect(x: brandIcon.frame.maxX + 8, y: midY - 12, width: brandWidth, height: 24)

        // Правая группа: «Выйти», батарея, часы.
        let exitW: CGFloat = 98
        let exitH: CGFloat = 34
        exitButton.frame = NSRect(x: bounds.width - rightMargin - exitW, y: midY - exitH / 2, width: exitW, height: exitH)

        let batteryW: CGFloat = 78
        let batteryH: CGFloat = 32
        let batteryX = exitButton.frame.minX - 10 - batteryW
        batteryGlass.frame = NSRect(x: batteryX, y: midY - batteryH / 2, width: batteryW, height: batteryH)
        batteryGlass.setCornerRadius(batteryH / 2)
        batteryIcon.frame = NSRect(x: batteryX + 11, y: midY - 10, width: 24, height: 20)
        batteryBolt.frame = NSRect(x: batteryX + 11 + 6, y: midY - 10 + 5, width: 12, height: 11)
        batteryLabel.frame = NSRect(x: batteryX + 39, y: midY - 8, width: batteryW - 46, height: 17)

        let clockSize = clockLabel.intrinsicContentSize
        let dateSize = dateLabel.intrinsicContentSize
        let clockW = max(ceil(clockSize.width), ceil(dateSize.width)) + 4
        let clockX = batteryX - 14 - clockW
        clockLabel.frame = NSRect(x: clockX, y: midY - 17, width: clockW, height: 21)
        dateLabel.frame = NSRect(x: clockX, y: midY + 4, width: clockW, height: 15)

        // Бейдж показываем, если между брендом и часами есть место.
        let badgeX = brandLabel.frame.maxX + 10
        let badgeW = badge.preferredWidth
        let canShowBadge = badgeX + badgeW + 18 <= clockX
        badge.isHidden = !canShowBadge
        if canShowBadge {
            badge.frame = NSRect(x: badgeX, y: midY - 11, width: badgeW, height: 22)
        } else {
            badge.frame = .zero
        }
    }
}
