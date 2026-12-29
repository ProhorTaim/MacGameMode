import AppKit

// MARK: - Верхняя панель хаба: бургер, бренд, часы, батарея, выход

final class HubTopBar: HubFlippedView {
    var onBurger: (() -> Void)?
    var onExit: (() -> Void)?
    var onControlCenter: (() -> Void)?

    private let burgerButton = HubPillButton(symbol: "line.3.horizontal", title: "", style: .neutral, fontSize: 14)
    private let brandIcon = NSImageView()
    private static let brandText = "MacGameMode"
    private let brandLabel = HubTheme.label(brandText, size: 16.5, weight: .bold, rounded: true)
    private let clockLabel = HubTheme.label("--:--", size: 16, weight: .semibold)
    private let dateLabel = HubTheme.label("", size: 10.5, weight: .medium, color: HubTheme.textSecondary)
    private let batteryGlass = HubGlassPanel(cornerRadius: 17, tint: NSColor(white: 1, alpha: 0.07))
    private let batteryIcon = NSImageView()
    private let batteryBolt = NSImageView()
    private let batteryLabel = HubTheme.label("—", size: 12, weight: .medium)
    private let controlCenterButton = HubPillButton(symbol: "switch.2", title: "", style: .neutral, fontSize: 13)
    private let exitButton = HubPillButton(symbol: "power", title: "Выйти", style: .destructive, fontSize: 12.5)

    private var batteryText = "—"

    var controlCenterButtonFrame: NSRect { controlCenterButton.frame }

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
        addSubview(batteryGlass)
        addSubview(batteryIcon)
        addSubview(batteryBolt)
        addSubview(batteryLabel)
        addSubview(clockLabel)
        addSubview(dateLabel)
        addSubview(controlCenterButton)
        addSubview(exitButton)

        controlCenterButton.toolTip = "Пункт управления"
        // Три горизонтальные полоски SF Symbol визуально смещены влево на 1 pt
        // относительно центра круглой кнопки — компенсируем оптически.
        burgerButton.iconOffset = CGSize(width: 1, height: 0)
        burgerButton.onClick = { [weak self] in self?.onBurger?() }
        exitButton.onClick = { [weak self] in self?.onExit?() }
        controlCenterButton.onClick = { [weak self] in self?.onControlCenter?() }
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
        let leftMargin: CGFloat = 12
        let rightMargin: CGFloat = 12

        // Левая группа: бургер, иконка, название.
        burgerButton.frame = NSRect(x: leftMargin, y: midY - 18, width: 36, height: 36)
        brandIcon.frame = NSRect(x: burgerButton.frame.maxX + 10, y: midY - 15, width: 30, height: 30)
        let brandFont = HubTheme.font(16.5, .bold, rounded: true)
        let brandWidth = ceil((Self.brandText as NSString).size(withAttributes: [.font: brandFont]).width) + 6
        brandLabel.frame = NSRect(x: brandIcon.frame.maxX + 9, y: midY - 12, width: brandWidth, height: 24)

        // Правая группа: «Выйти», батарея, пункт управления, часы.
        let exitW: CGFloat = 100
        let exitH: CGFloat = 36
        exitButton.frame = NSRect(x: bounds.width - rightMargin - exitW, y: midY - exitH / 2, width: exitW, height: exitH)

        let batteryW: CGFloat = 80
        let batteryH: CGFloat = 34
        let batteryX = exitButton.frame.minX - 10 - batteryW
        batteryGlass.frame = NSRect(x: batteryX, y: midY - batteryH / 2, width: batteryW, height: batteryH)
        batteryGlass.setCornerRadius(batteryH / 2)
        batteryIcon.frame = NSRect(x: batteryX + 12, y: midY - 10, width: 24, height: 20)
        batteryBolt.frame = NSRect(x: batteryX + 12 + 6, y: midY - 10 + 5, width: 12, height: 11)
        batteryLabel.frame = NSRect(x: batteryX + 41, y: midY - 8, width: batteryW - 48, height: 17)

        // Кнопка собственного «Пункта управления» — слева от батареи.
        let ccSide: CGFloat = 36
        let ccX = batteryX - 10 - ccSide
        controlCenterButton.frame = NSRect(x: ccX, y: midY - ccSide / 2, width: ccSide, height: ccSide)

        let clockSize = clockLabel.intrinsicContentSize
        let dateSize = dateLabel.intrinsicContentSize
        let clockW = max(ceil(clockSize.width), ceil(dateSize.width)) + 4
        let clockX = ccX - 16 - clockW
        clockLabel.frame = NSRect(x: clockX, y: midY - 17, width: clockW, height: 21)
        dateLabel.frame = NSRect(x: clockX, y: midY + 4, width: clockW, height: 15)
    }
}
