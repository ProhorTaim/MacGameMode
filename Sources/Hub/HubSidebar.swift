import AppKit

// MARK: - Пункт боковой панели

final class HubSidebarItem: HubControl {
    private let iconView = NSImageView()
    private let titleLabel = HubLabelField(labelWithString: "")
    private let badgeView = HubFlippedView()
    private let badgeLabel = HubLabelField(labelWithString: "")
    private var badgeText: String

    var selected = false {
        didSet { updateAppearance() }
    }

    init(symbol: String, title: String, badge: String = "") {
        self.badgeText = badge
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 13
        layer?.masksToBounds = false

        iconView.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 15, weight: .semibold))
        iconView.imageScaling = .scaleProportionallyDown
        iconView.contentTintColor = HubTheme.textSecondary
        addSubview(iconView)

        titleLabel.stringValue = title
        titleLabel.font = HubTheme.font(13, .semibold)
        titleLabel.textColor = HubTheme.textSecondary
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.maximumNumberOfLines = 1
        addSubview(titleLabel)

        badgeView.wantsLayer = true
        badgeView.layer?.cornerRadius = 9
        badgeView.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.10).cgColor
        badgeView.isHidden = badge.isEmpty
        addSubview(badgeView)

        badgeLabel.stringValue = badge
        badgeLabel.font = HubTheme.mono(10.5, .semibold)
        badgeLabel.textColor = HubTheme.textSecondary
        badgeLabel.alignment = .center
        badgeLabel.maximumNumberOfLines = 1
        badgeView.addSubview(badgeLabel)

        updateAppearance()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func setBadge(_ text: String) {
        badgeText = text
        badgeLabel.stringValue = text
        badgeView.isHidden = text.isEmpty
        needsLayout = true
    }

    override func layout() {
        super.layout()
        iconView.frame = NSRect(x: 12, y: floor((bounds.height - 18) / 2), width: 18, height: 18)
        var titleMaxX = bounds.width - 12
        if !badgeText.isEmpty {
            let textW = ceil((badgeText as NSString).size(withAttributes: [.font: HubTheme.mono(10.5, .semibold)]).width)
            let badgeW = max(22, textW + 12)
            let badgeH: CGFloat = 18
            let badgeX = bounds.width - 10 - badgeW
            badgeView.frame = NSRect(x: badgeX, y: floor((bounds.height - badgeH) / 2), width: badgeW, height: badgeH)
            badgeLabel.frame = NSRect(x: 0, y: floor((badgeH - 13) / 2), width: badgeW, height: 14)
            titleMaxX = badgeX - 8
        } else {
            badgeView.frame = .zero
        }
        let titleX = iconView.frame.maxX + 10
        titleLabel.frame = NSRect(x: titleX, y: floor((bounds.height - 18) / 2),
                                  width: max(0, titleMaxX - titleX), height: 18)
    }

    private func updateAppearance() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if selected {
            layer?.backgroundColor = NSColor(hex: 0x2F6BFF, alpha: 0.60).cgColor
            titleLabel.textColor = NSColor.white.withAlphaComponent(0.98)
            iconView.contentTintColor = NSColor.white.withAlphaComponent(0.98)
            badgeView.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.22).cgColor
            badgeLabel.textColor = NSColor.white.withAlphaComponent(0.95)
        } else if hovering && isEnabled {
            layer?.backgroundColor = NSColor.white.withAlphaComponent(pressed ? 0.14 : 0.08).cgColor
            titleLabel.textColor = NSColor.white.withAlphaComponent(0.92)
            iconView.contentTintColor = NSColor.white.withAlphaComponent(0.92)
            badgeView.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.14).cgColor
            badgeLabel.textColor = NSColor.white.withAlphaComponent(0.82)
        } else {
            layer?.backgroundColor = NSColor.clear.cgColor
            titleLabel.textColor = HubTheme.textSecondary
            iconView.contentTintColor = HubTheme.textSecondary
            badgeView.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.10).cgColor
            badgeLabel.textColor = HubTheme.textSecondary
        }
        CATransaction.commit()
    }

    override func updateHover() { updateAppearance() }
    override func updatePress() { updateAppearance() }
}

// MARK: - Боковая панель (Apple-style сайдбар в стекле)

final class HubSidebar: HubFlippedView {
    var onSelect: ((HubSection) -> Void)?
    var onExit: (() -> Void)?

    // Немного более матовое системное стекло, чтобы текст сайдбара оставался
    // читаемым поверх иконок и карточек, уходящих под него.
    private let glass = HubGlassPanel(cornerRadius: 24, tint: NSColor(hex: 0x0B1324, alpha: 0.34), style: .regular)
    private let sectionLabel = HubLabelField(labelWithString: "")
    private let libraryItem = HubSidebarItem(symbol: "gamecontroller.fill", title: "Игры")
    private let settingsItem = HubSidebarItem(symbol: "gearshape.fill", title: "Настройки")
    private let separator = HubHairline()
    private let statsTitle = HubLabelField(labelWithString: "")
    private let statFreedIcon = HubTheme.symbolView("memorychip", pointSize: 11, weight: .semibold, tint: HubTheme.textTertiary)
    private let statClosedIcon = HubTheme.symbolView("rectangle.stack.fill", pointSize: 11, weight: .semibold, tint: HubTheme.textTertiary)
    private let statDisplayIcon = HubTheme.symbolView("display", pointSize: 11, weight: .semibold, tint: HubTheme.textTertiary)
    private let statFreed = HubTheme.label("—", size: 11.5, weight: .medium, color: HubTheme.textSecondary)
    private let statClosed = HubTheme.label("—", size: 11.5, weight: .medium, color: HubTheme.textSecondary)
    private let statDisplay = HubTheme.label("—", size: 11.5, weight: .medium, color: HubTheme.textSecondary)
    private let hints = HubLabelField(wrappingLabelWithString: "")
    private let exitButton = HubPillButton(symbol: "power", title: "Выйти из режима", style: .destructive, fontSize: 12)
    private var closedAppsCount = 0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        addSubview(glass)

        sectionLabel.attributedStringValue = NSAttributedString(
            string: "ИГРОВОЙ РЕЖИМ",
            attributes: [.font: HubTheme.font(9.5, .heavy), .foregroundColor: HubTheme.textTertiary, .kern: 1.2]
        )
        statsTitle.attributedStringValue = NSAttributedString(
            string: "СОСТОЯНИЕ",
            attributes: [.font: HubTheme.font(9.5, .heavy), .foregroundColor: HubTheme.textTertiary, .kern: 1.2]
        )
        addSubview(sectionLabel)
        addSubview(libraryItem)
        addSubview(settingsItem)
        addSubview(separator)
        addSubview(statsTitle)
        addSubview(statFreedIcon)
        addSubview(statClosedIcon)
        addSubview(statDisplayIcon)
        addSubview(statFreed)
        addSubview(statClosed)
        addSubview(statDisplay)
        addSubview(hints)
        addSubview(exitButton)

        libraryItem.onClick = { [weak self] in self?.onSelect?(.library) }
        settingsItem.onClick = { [weak self] in self?.onSelect?(.settings) }
        exitButton.onClick = { [weak self] in self?.onExit?() }

        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 4
        hints.attributedStringValue = NSAttributedString(
            string: "↑ ↓ ← →   выбор\n↵   запустить\nEsc   назад",
            attributes: [
                .font: HubTheme.font(10.5, .medium),
                .foregroundColor: HubTheme.textTertiary,
                .paragraphStyle: paragraph
            ]
        )
        hints.maximumNumberOfLines = 3
        hints.isSelectable = false
        hints.drawsBackground = false
        hints.isBordered = false
        hints.alignment = .left
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func setSelected(_ section: HubSection) {
        libraryItem.selected = section == .library
        settingsItem.selected = section == .settings
    }

    func updateStats(freedMB: Int, closedApps: Int, gamesCount: Int, displayText: String) {
        let freed: String
        if freedMB >= 1024 {
            freed = String(format: "Освобождено ~%.1f ГБ", Double(freedMB) / 1024.0)
        } else {
            freed = "Освобождено ~\(freedMB) МБ"
        }
        let freedText = freedMB > 0 ? freed : "Память освобождается…"
        if statFreed.stringValue != freedText { statFreed.stringValue = freedText }
        closedAppsCount = closedApps
        updateClosedText(availableWidth: statClosed.bounds.width)
        let displayValue = "Экран: \(displayText)"
        if statDisplay.stringValue != displayValue { statDisplay.stringValue = displayValue }
        libraryItem.setBadge(gamesCount > 0 ? "\(gamesCount)" : "")
    }

    /// На узкой панели (960×600) полная подпись не помещается — сокращаем её,
    /// чтобы число закрытых приложений всегда оставалось видимым.
    private func updateClosedText(availableWidth: CGFloat) {
        let full = "Закрыто приложений: \(closedAppsCount)"
        let short = "Закрыто: \(closedAppsCount)"
        let font = HubTheme.font(11.5, .medium)
        let fullW = ceil((full as NSString).size(withAttributes: [.font: font]).width)
        // Запас на внутренние поля NSTextField, иначе последний символ обрезается.
        let text = availableWidth > 0 && fullW + 6 > availableWidth ? short : full
        if statClosed.stringValue != text { statClosed.stringValue = text }
        statClosed.toolTip = full
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        let h = bounds.height
        glass.frame = bounds

        let x: CGFloat = 10
        let innerW = max(0, w - x * 2)
        sectionLabel.frame = NSRect(x: 18, y: 20, width: innerW - 16, height: 13)
        libraryItem.frame = NSRect(x: x, y: 40, width: innerW, height: 42)
        settingsItem.frame = NSRect(x: x, y: 86, width: innerW, height: 42)
        separator.frame = NSRect(x: 18, y: 141, width: max(0, w - 36), height: 1)
        statsTitle.frame = NSRect(x: 18, y: 154, width: innerW - 16, height: 13)

        let rowH: CGFloat = 26
        var y: CGFloat = 178
        let statTextX: CGFloat = 36
        let statTextW = max(0, w - statTextX - 14)
        for (icon, label) in [(statFreedIcon, statFreed), (statClosedIcon, statClosed), (statDisplayIcon, statDisplay)] {
            icon.frame = NSRect(x: 18, y: y + 5, width: 14, height: 14)
            label.frame = NSRect(x: statTextX, y: y + 4, width: statTextW, height: 17)
            y += rowH
        }
        updateClosedText(availableWidth: statTextW)

        let exitH: CGFloat = 36
        let exitY = h - 10 - exitH
        exitButton.frame = NSRect(x: x, y: exitY, width: innerW, height: exitH)

        let hintH: CGFloat = 48
        let hintY = exitY - 10 - hintH
        hints.frame = NSRect(x: 18, y: hintY, width: innerW - 12, height: hintH)
    }
}
