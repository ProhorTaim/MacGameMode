import AppKit
import QuartzCore

// MARK: - Карточка игры (вид «Сетка»)

final class HubGameCard: HubControl {
    let entry: GameEntry
    private let glass = HubGlassPanel(cornerRadius: 22, tint: NSColor(hex: 0x0D162B, alpha: 0.22), interactive: true)
    private let ring = HubFlippedView()
    private let iconView = NSImageView()
    private let nameLabel = NSTextField(wrappingLabelWithString: "")
    private let playBadge = HubFlippedView()
    private let playIcon = NSImageView()
    private var iconSide: CGFloat = 96

    var selected = false {
        didSet { updateAppearance(animated: true) }
    }

    init(entry: GameEntry, icon: NSImage) {
        self.entry = entry
        super.init(frame: .zero)
        wantsLayer = true

        addSubview(glass)

        ring.wantsLayer = true
        ring.layer?.cornerRadius = 22
        ring.layer?.borderWidth = 1.5
        ring.layer?.borderColor = NSColor.white.withAlphaComponent(0.72).cgColor
        ring.layer?.shadowColor = HubTheme.blue.cgColor
        ring.layer?.shadowOpacity = 0.85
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
        nameLabel.font = HubTheme.font(13.5, .semibold, rounded: true)
        nameLabel.textColor = NSColor.white.withAlphaComponent(0.90)
        nameLabel.alignment = .center
        nameLabel.maximumNumberOfLines = 2
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.cell?.wraps = true
        nameLabel.cell?.isScrollable = false
        nameLabel.cell?.truncatesLastVisibleLine = true
        addSubview(nameLabel)

        playBadge.wantsLayer = true
        playBadge.layer?.cornerRadius = 12
        playBadge.layer?.backgroundColor = HubTheme.blue.cgColor
        playBadge.layer?.borderWidth = 1
        playBadge.layer?.borderColor = NSColor.white.withAlphaComponent(0.55).cgColor
        playBadge.isHidden = true
        addSubview(playBadge)

        playIcon.image = NSImage(systemSymbolName: "play.fill", accessibilityDescription: "Запустить")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 9, weight: .bold))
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
        let iconY: CGFloat = 16
        iconView.frame = NSRect(x: iconX, y: iconY, width: side, height: side)

        let textTop = iconY + side + 10
        let textW = max(0, w - 18)
        nameLabel.frame = NSRect(x: 9, y: textTop, width: textW, height: min(36, max(16, h - textTop - 8)))

        let badgeSide: CGFloat = 24
        playBadge.frame = NSRect(x: w - badgeSide - 10, y: 10, width: badgeSide, height: badgeSide)
        playIcon.frame = NSRect(x: 7, y: 5, width: 10, height: 12)
    }

    private func updateAppearance(animated: Bool) {
        if selected {
            glass.setTint(NSColor(hex: 0x2F6BFF, alpha: 0.40))
            glass.setHighlight(accent: HubTheme.blue, intensity: 1.0, accentStrength: 1.0)
            ring.isHidden = false
            playBadge.isHidden = false
            nameLabel.textColor = NSColor.white.withAlphaComponent(0.99)
        } else if hovering {
            glass.setTint(NSColor(hex: 0x2F6BFF, alpha: 0.14))
            glass.setHighlight(accent: nil, intensity: 0.84)
            ring.isHidden = true
            playBadge.isHidden = true
            nameLabel.textColor = NSColor.white.withAlphaComponent(0.96)
        } else {
            glass.setTint(NSColor(hex: 0x0D162B, alpha: 0.20))
            glass.setHighlight(accent: nil, intensity: 0.60)
            ring.isHidden = true
            playBadge.isHidden = true
            nameLabel.textColor = NSColor.white.withAlphaComponent(0.88)
        }
    }

    override func updateHover() { updateAppearance(animated: false) }
    override func updatePress() { alphaValue = pressed ? 0.88 : 1.0 }
}

// MARK: - Сетка карточек с адаптивной раскладкой

final class HubLibraryGrid: HubLibraryCollection {
    private var cards: [HubGameCard] = []
    private(set) var cardHeight: CGFloat = 170
    private(set) var iconSide: CGFloat = 96
    private let spacing: CGFloat = 14

    override func rebuild() {
        for card in cards { card.removeFromSuperview() }
        cards = []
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
    }

    override func applySelection() {
        for (i, card) in cards.enumerated() { card.selected = i == selectedIndex }
    }

    override func cell(at index: Int) -> HubControl? {
        guard index >= 0, index < cards.count else { return nil }
        return cards[index]
    }

    override func relayout(width: CGFloat, height: CGFloat) {
        let avail = availableWidth(for: width)
        let minCard: CGFloat = 136
        let maxCols = 10
        columns = max(2, min(maxCols, Int((avail + spacing) / (minCard + spacing))))
        let cardW = floor((avail - spacing * CGFloat(columns - 1)) / CGFloat(columns))
        let rows = max(1, Int(ceil(Double(cards.count) / Double(columns))))
        let preferredIconSide = HubTheme.clamp(floor(cardW * 0.58), 66, 122)
        let heightPerCard = (height - CGFloat(max(0, rows - 1)) * spacing - insetY * 2 - 12) / CGFloat(rows)
        iconSide = min(preferredIconSide, max(24, floor(heightPerCard - 72)))
        cardHeight = 16 + iconSide + 10 + 36 + 10

        let contentH = insetY + CGFloat(rows) * cardHeight + CGFloat(max(0, rows - 1)) * spacing + insetY + 12
        let newSize = NSSize(width: max(10, width), height: max(contentH, 10))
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

// MARK: - Страница «Библиотека игр»

final class HubLibraryView: HubFlippedView {
    var onLaunch: ((GameEntry) -> Void)?
    var onRefresh: (() -> Void)?
    var onBrowse: (() -> Void)?
    var onStyleChange: ((HubLibraryStyle) -> Void)?

    private let titleLabel = HubTheme.label("Библиотека игр", size: 26, weight: .bold, rounded: true)
    private let subtitleLabel = HubTheme.label("", size: 12.5, weight: .medium, color: HubTheme.textSecondary)
    private let refreshButton = HubPillButton(symbol: "arrow.clockwise", title: "", style: .neutral, fontSize: 13.5)
    private let addButton = HubPillButton(symbol: "plus", title: "Добавить игру", style: .primary, fontSize: 12.5)
    private let styleSwitcher = HubStyleSwitcher()
    private let scroll = HubScroll.make()
    private let consoleView = HubLibraryConsole()
    private let emptyView = HubEmptyStateView()
    private var collection: HubLibraryCollection = HubLibraryGrid()

    private var entries: [GameEntry] = []
    private var items: [HubGameItem] = []
    private var isLoadingGames = true
    private(set) var style: HubLibraryStyle = .console

    private let headerH: CGFloat = 62

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        addSubview(titleLabel)
        addSubview(subtitleLabel)
        addSubview(refreshButton)
        addSubview(addButton)
        addSubview(styleSwitcher)
        addSubview(scroll)
        addSubview(consoleView)
        addSubview(emptyView)

        consoleView.onSelect = { [weak self] _ in self?.updateSubtitle() }
        consoleView.onLaunch = { [weak self] index in
            guard let self, index >= 0, index < self.entries.count else { return }
            self.onLaunch?(self.entries[index])
        }
        collection = makeCollection(.grid)
        configureCallbacks(collection)
        scroll.documentView = collection

        refreshButton.onClick = { [weak self] in self?.onRefresh?() }
        addButton.onClick = { [weak self] in self?.onBrowse?() }
        styleSwitcher.onSelect = { [weak self] newStyle in
            self?.setStyle(newStyle, notify: true)
        }
        styleSwitcher.setStyle(.console)

        emptyView.showLoading()
        updateVisibility()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func makeCollection(_ newStyle: HubLibraryStyle) -> HubLibraryCollection {
        switch newStyle {
        case .console: return HubLibraryConsole()
        case .grid: return HubLibraryGrid()
        case .list: return HubLibraryList()
        }
    }

    private func configureCallbacks(_ target: HubLibraryCollection) {
        target.onSelect = { [weak self] _ in self?.updateSubtitle() }
        target.onLaunch = { [weak self] index in
            guard let self, index >= 0, index < self.entries.count else { return }
            self.onLaunch?(self.entries[index])
        }
    }

    private var activeCollection: HubLibraryCollection {
        style == .console ? consoleView : collection
    }

    /// Переключает вид библиотеки (консоль / сетка / список). При notify == true
    /// сообщает наружу, чтобы агент сохранил выбор в config.json.
    func setStyle(_ newStyle: HubLibraryStyle, notify: Bool) {
        let resolved = HubLibraryStyle.from(newStyle.rawValue)
        styleSwitcher.setStyle(resolved)
        guard resolved != style else { return }
        let previousIndex = activeCollection.selectedIndex
        style = resolved

        if resolved == .console {
            consoleView.setItems(items, selected: previousIndex)
        } else {
            let next = makeCollection(resolved)
            configureCallbacks(next)
            next.setItems(items, selected: previousIndex)
            collection = next
            scroll.documentView = next
        }
        if notify { onStyleChange?(resolved) }
        updateVisibility()
        updateSubtitle()
        needsLayout = true
        layoutSubtreeIfNeeded()
        if resolved == .console {
            consoleView.relayout(width: bounds.width, height: max(0, bounds.height - headerH))
        } else {
            relayoutCollection()
            scrollTop()
            collection.layoutSubtreeIfNeeded()
            collection.select(index: previousIndex, notify: false, scroll: true)
        }
    }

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
            items = []
            collection.setItems([], selected: 0)
            consoleView.setItems([], selected: 0)
            emptyView.showLoading()
        }
        updateVisibility()
        updateSubtitle()
        needsLayout = true
    }

    func setGames(_ items: [HubGameItem]) {
        isLoadingGames = false
        refreshButton.isEnabled = true
        self.items = items
        entries = items.map { $0.entry }
        if style == .console {
            consoleView.setItems(items, selected: 0)
        } else {
            collection.setItems(items, selected: 0)
        }
        if items.isEmpty {
            consoleView.setItems([], selected: 0)
            emptyView.showEmpty()
        }
        updateVisibility()
        updateSubtitle()
        needsLayout = true
        layoutSubtreeIfNeeded()
        if style == .console {
            consoleView.relayout(width: bounds.width, height: max(0, bounds.height - headerH))
        } else {
            relayoutCollection()
            scrollTop()
        }
    }

    private func scrollTop() {
        scroll.contentView.scroll(to: .zero)
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    var gameCount: Int { entries.count }

    func selectedEntry() -> GameEntry? {
        let i = activeCollection.selectedIndex
        guard i >= 0, i < entries.count else { return nil }
        return entries[i]
    }

    /// Обработка клавиш/геймпада на странице библиотеки.
    func handle(_ action: HubAction) {
        guard !entries.isEmpty else { return }
        switch action {
        case .left, .right, .up, .down:
            activeCollection.move(action)
        case .confirm:
            if let entry = selectedEntry() { onLaunch?(entry) }
        case .back, .toggleSection:
            break
        }
    }

    private func updateVisibility() {
        let empty = entries.isEmpty
        scroll.isHidden = empty || style == .console
        consoleView.isHidden = empty || style != .console
        emptyView.isHidden = !empty
        styleSwitcher.isHidden = empty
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
        let idx = activeCollection.selectedIndex
        let selected = (idx >= 0 && idx < entries.count) ? entries[idx].name : ""
        let base = "\(entries.count) \(Self.pluralGames(entries.count)) · ↵ запустить"
        subtitleLabel.stringValue = selected.isEmpty ? base : "\(base) · выбрано: \(selected)"
    }

    /// Ширина документа всегда равна ширине страницы (без вычета скроллбара):
    /// иначе при первом же перерасчёте раскладки карточки сжимались и между
    /// библиотекой и скроллбаром появлялся лишний зазор.
    private func relayoutCollection() {
        let width = max(10, bounds.width)
        let height = max(0, bounds.height - headerH)
        collection.relayout(width: width, height: height)
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        let h = bounds.height
        let contentRight = max(0, w - HubLayout.libraryGutter)

        let btnH: CGFloat = 36
        let btnY: CGFloat = 4
        let addW: CGFloat = 156
        addButton.frame = NSRect(x: contentRight - addW, y: btnY, width: addW, height: btnH)
        refreshButton.frame = NSRect(x: addButton.frame.minX - 8 - btnH, y: btnY, width: btnH, height: btnH)

        let switcherW: CGFloat = 108
        let switcherH: CGFloat = 36
        let switcherX = refreshButton.frame.minX - 8 - switcherW
        styleSwitcher.frame = NSRect(x: switcherX, y: btnY + floor((btnH - switcherH) / 2), width: switcherW, height: switcherH)

        let textRight = max(0, switcherX - 14)
        titleLabel.frame = NSRect(x: 0, y: 0, width: textRight, height: 34)
        subtitleLabel.frame = NSRect(x: 1, y: 36, width: max(0, textRight - 1), height: 18)

        let viewport = NSRect(x: 0, y: headerH, width: w, height: max(0, h - headerH))
        scroll.frame = viewport
        consoleView.frame = viewport
        emptyView.frame = viewport
        if style == .console {
            consoleView.relayout(width: viewport.width, height: viewport.height)
        } else {
            relayoutCollection()
        }
    }
}
