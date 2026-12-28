import AppKit
import QuartzCore

// MARK: - Карточка игры

final class HubGameCard: HubControl {
    let entry: GameEntry
    private let glass = HubGlassPanel(cornerRadius: 22, tint: nil, interactive: true)
    private let ring = HubFlippedView()
    private let iconView = NSImageView()
    private let nameLabel = NSTextField(wrappingLabelWithString: "")
    private let playBadge = HubFlippedView()
    private let playIcon = NSImageView()
    private var iconSide: CGFloat = 84

    var selected = false {
        didSet { updateAppearance(animated: true) }
    }

    init(entry: GameEntry, icon: NSImage) {
        self.entry = entry
        super.init(frame: .zero)
        wantsLayer = true

        glass.setCornerRadius(22)
        addSubview(glass)

        ring.wantsLayer = true
        ring.layer?.cornerRadius = 22
        ring.layer?.borderWidth = 1.5
        ring.layer?.borderColor = NSColor.white.withAlphaComponent(0.80).cgColor
        ring.layer?.shadowColor = HubTheme.blue.cgColor
        ring.layer?.shadowOpacity = 0.95
        ring.layer?.shadowRadius = 16
        ring.layer?.shadowOffset = .zero
        ring.isHidden = true
        addSubview(ring)

        iconView.image = icon
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.wantsLayer = true
        iconView.layer?.shadowColor = NSColor.black.cgColor
        iconView.layer?.shadowOpacity = 0.32
        iconView.layer?.shadowRadius = 11
        iconView.layer?.shadowOffset = CGSize(width: 0, height: -5)
        iconView.layer?.masksToBounds = false
        addSubview(iconView)

        nameLabel.stringValue = entry.name
        nameLabel.font = HubTheme.font(13, .semibold, rounded: true)
        nameLabel.textColor = NSColor.white.withAlphaComponent(0.86)
        nameLabel.alignment = .center
        nameLabel.maximumNumberOfLines = 2
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.cell?.wraps = true
        nameLabel.cell?.isScrollable = false
        nameLabel.cell?.truncatesLastVisibleLine = true
        addSubview(nameLabel)

        playBadge.wantsLayer = true
        playBadge.layer?.cornerRadius = 11
        playBadge.layer?.backgroundColor = HubTheme.blue.cgColor
        playBadge.layer?.borderWidth = 1
        playBadge.layer?.borderColor = NSColor.white.withAlphaComponent(0.45).cgColor
        playBadge.isHidden = true
        addSubview(playBadge)

        playIcon.image = NSImage(systemSymbolName: "play.fill", accessibilityDescription: "Запустить")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 8.5, weight: .bold))
        playIcon.contentTintColor = .white
        playIcon.imageScaling = .scaleProportionallyDown
        playBadge.addSubview(playIcon)

        updateAppearance(animated: false)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func setIconSide(_ side: CGFloat) {
        if abs(iconSide - side) > 0.5 {
            iconSide = side
            needsLayout = true
        }
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        let h = bounds.height
        glass.frame = bounds
        ring.frame = bounds
        let side = iconSide
        let iconX = floor((w - side) / 2)
        let iconY: CGFloat = 18
        iconView.frame = NSRect(x: iconX, y: iconY, width: side, height: side)

        let textTop = iconY + side + 10
        let textW = max(0, w - 20)
        nameLabel.frame = NSRect(x: 10, y: textTop, width: textW, height: min(34, max(16, h - textTop - 10)))

        let badgeSide: CGFloat = 22
        playBadge.frame = NSRect(x: w - badgeSide - 12, y: 12, width: badgeSide, height: badgeSide)
        playIcon.frame = NSRect(x: 6, y: 5, width: 10, height: 11)
    }

    private func updateAppearance(animated: Bool) {
        if selected {
            glass.setTint(NSColor(hex: 0x2F6BFF, alpha: 0.34))
            ring.isHidden = false
            playBadge.isHidden = false
            nameLabel.textColor = NSColor.white.withAlphaComponent(0.98)
        } else if hovering {
            glass.setTint(NSColor(white: 1, alpha: 0.07))
            ring.isHidden = true
            playBadge.isHidden = true
            nameLabel.textColor = NSColor.white.withAlphaComponent(0.94)
        } else {
            glass.setTint(nil)
            ring.isHidden = true
            playBadge.isHidden = true
            nameLabel.textColor = NSColor.white.withAlphaComponent(0.84)
        }
    }

    override func updateHover() { updateAppearance(animated: false) }
    override func updatePress() { alphaValue = pressed ? 0.88 : 1.0 }
}

// MARK: - Сетка карточек с адаптивной раскладкой

final class HubLibraryGrid: HubFlippedView {
    var onSelect: ((Int) -> Void)?
    var onLaunch: ((Int) -> Void)?

    private(set) var cards: [HubGameCard] = []
    private(set) var selectedIndex = 0
    private(set) var columns = 4
    private(set) var cardHeight: CGFloat = 158
    private(set) var iconSide: CGFloat = 82
    private let spacing: CGFloat = 14
    private let insetX: CGFloat = 4
    private let insetY: CGFloat = 2

    func setItems(_ items: [HubGameItem], keepSelection: Bool) {
        for card in cards { card.removeFromSuperview() }
        cards = []
        var old = selectedIndex
        for (i, item) in items.enumerated() {
            let card = HubGameCard(entry: item.entry, icon: item.icon)
            card.onClick = { [weak self] in self?.select(index: i, notify: true, scroll: false) }
            card.onDoubleClick = { [weak self] in
                guard let self else { return }
                self.select(index: i, notify: true, scroll: false)
                self.onLaunch?(i)
            }
            cards.append(card)
            addSubview(card)
        }
        if !keepSelection { old = 0 }
        selectedIndex = max(0, min(old, max(0, cards.count - 1)))
        for (i, card) in cards.enumerated() { card.selected = i == selectedIndex }
    }

    func select(index: Int, notify: Bool, scroll: Bool) {
        guard !cards.isEmpty else { return }
        let clamped = max(0, min(index, cards.count - 1))
        if clamped != selectedIndex {
            cards[selectedIndex].selected = false
            selectedIndex = clamped
            cards[selectedIndex].selected = true
            if notify { onSelect?(selectedIndex) }
        }
        if scroll {
            _ = cards[selectedIndex].scrollToVisible(cards[selectedIndex].bounds)
        }
    }

    func relayout(width: CGFloat) {
        let available = max(100, width - insetX * 2)
        let minCard: CGFloat = width >= 1000 ? 176 : 152
        let maxCols = width >= 1320 ? 7 : 6
        columns = max(2, min(maxCols, Int((available + spacing) / (minCard + spacing))))
        let cardW = floor((available - spacing * CGFloat(columns - 1)) / CGFloat(columns))
        iconSide = HubTheme.clamp(floor(cardW * 0.50), 56, 100)
        cardHeight = 18 + iconSide + 10 + 34 + 12

        let rows = max(1, Int(ceil(Double(cards.count) / Double(columns))))
        let contentH = insetY + CGFloat(rows) * cardHeight + CGFloat(max(0, rows - 1)) * spacing + insetY + 8
        let newSize = NSSize(width: width, height: max(contentH, 10))
        if abs(frame.width - newSize.width) > 0.5 || abs(frame.height - newSize.height) > 0.5 {
            setFrameSize(newSize)
        }
        for (i, card) in cards.enumerated() {
            let row = i / columns
            let col = i % columns
            let x = insetX + CGFloat(col) * (cardW + spacing)
            let y = insetY + CGFloat(row) * (cardHeight + spacing)
            card.setIconSide(iconSide)
            card.frame = NSRect(x: floor(x), y: floor(y), width: cardW, height: cardHeight)
            card.needsLayout = true
        }
    }
}

// MARK: - Пустое состояние / загрузка списка игр

final class HubEmptyStateView: HubFlippedView {
    private let glass = HubGlassPanel(cornerRadius: 28, tint: NSColor(white: 1, alpha: 0.04))
    private let iconView = HubTheme.symbolView("gamecontroller", pointSize: 38, weight: .regular, tint: HubTheme.textSecondary)
    private let spinner = HubSpinnerView()
    private let titleLabel = HubTheme.label("", size: 18, weight: .semibold, rounded: true)
    private let subtitleLabel = HubTheme.wrappingLabel("", size: 12.5, weight: .regular, color: HubTheme.textSecondary)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        addSubview(glass)
        addSubview(iconView)
        addSubview(spinner)
        addSubview(titleLabel)
        addSubview(subtitleLabel)
        spinner.isHidden = true
        titleLabel.alignment = .center
        subtitleLabel.alignment = .center
        titleLabel.maximumNumberOfLines = 2
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func showLoading() {
        spinner.isHidden = false
        iconView.isHidden = true
        titleLabel.stringValue = "Ищу установленные игры…"
        subtitleLabel.stringValue = "Проверяю /Applications, Steam, Epic, CrossOver и папки из настроек."
        needsLayout = true
    }

    func showEmpty() {
        spinner.isHidden = true
        iconView.isHidden = false
        titleLabel.stringValue = "Игр пока нет"
        subtitleLabel.stringValue = "Нажмите «Добавить игру», чтобы выбрать .app вручную, или добавьте папки с играми в gameFolders в config.json и нажмите «Обновить»."
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let panelW = min(460, max(280, bounds.width - 40))
        let panelH: CGFloat = 214
        let panelX = floor((bounds.width - panelW) / 2)
        let panelY = floor((bounds.height - panelH) / 2)
        glass.frame = NSRect(x: panelX, y: panelY, width: panelW, height: panelH)
        glass.setCornerRadius(28)

        let iconSide: CGFloat = 46
        iconView.frame = NSRect(x: floor(bounds.midX - iconSide / 2), y: panelY + 26, width: iconSide, height: iconSide)
        spinner.lineWidth = 3.5
        spinner.frame = NSRect(x: floor(bounds.midX - 14), y: panelY + 40, width: 28, height: 28)

        titleLabel.frame = NSRect(x: panelX + 24, y: panelY + 86, width: panelW - 48, height: 24)
        subtitleLabel.frame = NSRect(x: panelX + 30, y: panelY + 118, width: panelW - 60, height: 74)
    }
}

// MARK: - Страница «Библиотека игр»

final class HubLibraryView: HubFlippedView {
    var onLaunch: ((GameEntry) -> Void)?
    var onRefresh: (() -> Void)?
    var onBrowse: (() -> Void)?

    private let titleLabel = HubTheme.label("Библиотека игр", size: 25, weight: .bold, rounded: true)
    private let subtitleLabel = HubTheme.label("", size: 12.5, weight: .medium, color: HubTheme.textSecondary)
    private let refreshButton = HubPillButton(symbol: "arrow.clockwise", title: "", style: .neutral, fontSize: 13)
    private let addButton = HubPillButton(symbol: "plus", title: "Добавить игру", style: .primary, fontSize: 12.5)
    private let scroll = HubScroll.make()
    private let grid = HubLibraryGrid()
    private let emptyView = HubEmptyStateView()

    private var entries: [GameEntry] = []
    private var isLoadingGames = true

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        addSubview(titleLabel)
        addSubview(subtitleLabel)
        addSubview(refreshButton)
        addSubview(addButton)
        scroll.documentView = grid
        addSubview(scroll)
        addSubview(emptyView)

        refreshButton.onClick = { [weak self] in self?.onRefresh?() }
        addButton.onClick = { [weak self] in self?.onBrowse?() }
        grid.onLaunch = { [weak self] index in
            guard let self, index >= 0, index < self.entries.count else { return }
            self.onLaunch?(self.entries[index])
        }
        grid.onSelect = { [weak self] _ in self?.updateSubtitle() }

        emptyView.showLoading()
        updateVisibility()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private static func pluralGames(_ n: Int) -> String {
        let mod10 = n % 10
        let mod100 = n % 100
        if mod11_14(mod100) { return "игр" }
        if mod10 == 1 { return "игра" }
        if mod10 >= 2 && mod10 <= 4 { return "игры" }
        return "игр"
    }

    private static func mod11_14(_ v: Int) -> Bool { v >= 11 && v <= 14 }

    func setLoading(_ loading: Bool) {
        isLoadingGames = loading
        refreshButton.isEnabled = !loading
        if loading {
            entries = []
            grid.setItems([], keepSelection: false)
            emptyView.showLoading()
        }
        updateVisibility()
        updateSubtitle()
        needsLayout = true
    }

    func setGames(_ items: [HubGameItem]) {
        isLoadingGames = false
        refreshButton.isEnabled = true
        entries = items.map { $0.entry }
        grid.setItems(items, keepSelection: false)
        if items.isEmpty {
            emptyView.showEmpty()
        }
        updateVisibility()
        updateSubtitle()
        needsLayout = true
        relayoutGrid()
        scrollTop()
    }

    private func scrollTop() {
        scroll.contentView.scroll(to: .zero)
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    var gameCount: Int { entries.count }

    func selectedEntry() -> GameEntry? {
        let i = grid.selectedIndex
        guard i >= 0, i < entries.count else { return nil }
        return entries[i]
    }

    /// Обработка клавиш/геймпада на странице библиотеки.
    func handle(_ action: HubAction) {
        guard !entries.isEmpty else { return }
        let idx = grid.selectedIndex
        let cols = grid.columns
        switch action {
        case .left:
            if idx % cols > 0 { grid.select(index: idx - 1, notify: true, scroll: true) }
        case .right:
            if idx % cols < cols - 1 && idx + 1 < entries.count {
                grid.select(index: idx + 1, notify: true, scroll: true)
            }
        case .up:
            if idx - cols >= 0 { grid.select(index: idx - cols, notify: true, scroll: true) }
        case .down:
            if idx + cols < entries.count { grid.select(index: idx + cols, notify: true, scroll: true) }
        case .confirm:
            if let entry = selectedEntry() { onLaunch?(entry) }
        case .back, .toggleSection:
            break
        }
    }

    private func updateVisibility() {
        let empty = entries.isEmpty
        scroll.isHidden = empty
        emptyView.isHidden = !empty
        refreshButton.isHidden = empty && !isLoadingGames ? false : false
    }

    private func updateSubtitle() {
        if isLoadingGames {
            subtitleLabel.stringValue = "Ищу установленные игры…"
            return
        }
        if entries.isEmpty {
            subtitleLabel.stringValue = "Установленные игры не найдены"
            return
        }
        let idx = grid.selectedIndex
        let selected = (idx >= 0 && idx < entries.count) ? entries[idx].name : ""
        let base = "\(entries.count) \(Self.pluralGames(entries.count)) · выберите и нажмите ↵"
        subtitleLabel.stringValue = selected.isEmpty ? base : "\(base) · выбрано: \(selected)"
    }

    private func relayoutGrid() {
        let width = scroll.contentSize.width
        guard width > 10 else { return }
        grid.relayout(width: width)
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        let h = bounds.height
        let headerH: CGFloat = 64

        let addW: CGFloat = 166
        let addH: CGFloat = 34
        let btnY: CGFloat = 8
        addButton.frame = NSRect(x: w - addW, y: btnY, width: addW, height: addH)
        refreshButton.frame = NSRect(x: addButton.frame.minX - 8 - 34, y: btnY, width: 34, height: addH)

        let textRight = refreshButton.frame.minX - 14
        titleLabel.frame = NSRect(x: 4, y: 2, width: max(0, textRight - 4), height: 32)
        subtitleLabel.frame = NSRect(x: 5, y: 37, width: max(0, textRight - 5), height: 18)

        let scrollFrame = NSRect(x: 0, y: headerH, width: w, height: max(0, h - headerH))
        scroll.frame = scrollFrame
        emptyView.frame = scrollFrame
        relayoutGrid()
    }
}
