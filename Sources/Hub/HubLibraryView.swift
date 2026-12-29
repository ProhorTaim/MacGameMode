import AppKit
import QuartzCore

// MARK: - Карточка игры (вид «Сетка»)

/// Треугольник «играть» для круглой кнопки карточки: рисуется векторно и
/// центрируется по геометрическому центру круга (с оптическим сдвигом вправо).
final class HubPlayGlyph: HubFlippedView {
    override func draw(_ dirtyRect: NSRect) {
        let w = bounds.width
        let h = bounds.height
        guard w > 2, h > 2 else { return }
        let triW = floor(w * 0.42)
        let triH = floor(h * 0.46)
        let x = (w - triW) / 2 + 0.5
        let y = (h - triH) / 2
        let path = NSBezierPath()
        path.move(to: NSPoint(x: x, y: y))
        path.line(to: NSPoint(x: x, y: y + triH))
        path.line(to: NSPoint(x: x + triW, y: y + triH / 2))
        path.close()
        path.lineJoinStyle = .round
        path.lineWidth = 1.5
        NSColor.white.setFill()
        NSColor.white.setStroke()
        path.fill()
        path.stroke()
    }
}

final class HubGameCard: HubControl {
    let entry: GameEntry
    var onPlay: (() -> Void)?
    private let glass = HubGlassPanel(cornerRadius: 22, tint: NSColor(hex: 0x0D162B, alpha: 0.22), interactive: true)
    private let iconView = NSImageView()
    private let nameLabel = HubLabelField(wrappingLabelWithString: "")
    private let playBadge = HubControl()
    private let playGlass = HubGlassPanel(cornerRadius: 12, interactive: true)
    private let playIcon = HubPlayGlyph()
    private var iconSide: CGFloat = 96

    var selected = false {
        didSet { updateAppearance(animated: true) }
    }

    init(entry: GameEntry, icon: NSImage) {
        self.entry = entry
        super.init(frame: .zero)
        wantsLayer = true

        addSubview(glass)

        // Иконка без layer/тени: на macOS 27 layer-backed NSImageView с тенью
        // в прокручиваемой области может рисовать только тень без картинки.
        iconView.image = icon
        iconView.imageScaling = .scaleProportionallyUpOrDown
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

        playGlass.setTint(NSColor(hex: 0x2F6BFF, alpha: 0.68))
        playBadge.isHidden = true
        playBadge.onClick = { [weak self] in self?.onPlay?() }
        addSubview(playBadge)
        playBadge.addSubview(playGlass)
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
        let side = iconSide
        let iconX = floor((w - side) / 2)
        let iconY: CGFloat = 14
        iconView.frame = NSRect(x: iconX, y: iconY, width: side, height: side)

        let textTop = iconY + side + 8
        let textW = max(0, w - 18)
        nameLabel.frame = NSRect(x: 9, y: textTop, width: textW, height: min(36, max(16, h - textTop - 10)))

        let badgeSide: CGFloat = 24
        playBadge.frame = NSRect(x: w - badgeSide - 10, y: 10, width: badgeSide, height: badgeSide)
        playGlass.frame = playBadge.bounds
        playGlass.setCornerRadius(badgeSide / 2)
        playIcon.frame = playBadge.bounds
        playIcon.needsDisplay = true
    }

    private func updateAppearance(animated: Bool) {
        if selected {
            glass.setTint(NSColor(hex: 0x2F6BFF, alpha: 0.38))
            playBadge.isHidden = false
            nameLabel.textColor = NSColor.white.withAlphaComponent(0.99)
        } else if hovering {
            glass.setTint(NSColor(hex: 0x2F6BFF, alpha: 0.16))
            playBadge.isHidden = true
            nameLabel.textColor = NSColor.white.withAlphaComponent(0.96)
        } else {
            glass.setTint(NSColor(hex: 0x0D162B, alpha: 0.20))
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
            card.onPlay = { [weak self] in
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
        let minCard: CGFloat = 156
        let maxCols = 10
        columns = max(2, min(maxCols, Int((avail + spacing) / (minCard + spacing))))
        let cardW = floor((avail - spacing * CGFloat(columns - 1)) / CGFloat(columns))
        let rows = max(1, Int(ceil(Double(cards.count) / Double(columns))))
        // Иконка — главный элемент карточки: заметно крупная, без попыток
        // уместить все строки в высоту экрана (сетка прокручивается).
        iconSide = HubTheme.clamp(floor(cardW * 0.70), 72, 128)
        cardHeight = 14 + iconSide + 8 + 36 + 12

        let contentH = contentTop + CGFloat(rows) * cardHeight + CGFloat(max(0, rows - 1)) * spacing + contentBottom
        let newSize = NSSize(width: max(10, width), height: max(contentH, 10))
        if abs(frame.width - newSize.width) > 0.5 || abs(frame.height - newSize.height) > 0.5 {
            setFrameSize(newSize)
        }
        for (i, card) in cards.enumerated() {
            let row = i / columns
            let col = i % columns
            let x = contentLeft + insetX + CGFloat(col) * (cardW + spacing)
            let y = contentTop + insetY + CGFloat(row) * (cardHeight + spacing)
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
    private let selectedLabel = HubTheme.label("", size: 12.5, weight: .medium, color: HubTheme.textSecondary)
    private let refreshButton = HubPillButton(symbol: "arrow.clockwise", title: "", style: .neutral, fontSize: 13.5)
    private let addButton = HubPillButton(symbol: "plus", title: "Добавить игру", style: .primary, fontSize: 12.5)
    private let styleSwitcher = HubStyleSwitcher()
    private let scroll = HubScroll.make()
    /// Неподвижная обёртка вокруг скролла: маска fade-краёв висит на её слое,
    /// поэтому не зависит от прокрутки clip-вью и документа.
    private let scrollHost = HubFlippedView()
    private let consoleView = HubLibraryConsole()
    private let emptyView = HubEmptyStateView()
    private var collection: HubLibraryCollection = HubLibraryGrid()
    /// Маски fade-краёв живут на неподвижных слоях (скролл-контейнер и консоль),
    /// а не на прокручиваемом clip-вью, поэтому не движутся вместе с контентом.
    private let scrollFadeMask = CAGradientLayer()
    private let consoleFadeMask = CAGradientLayer()

    private var entries: [GameEntry] = []
    private var items: [HubGameItem] = []
    private var isLoadingGames = true
    private(set) var style: HubLibraryStyle = .console

    // Заголовок и две строки подзаголовка (включая «Выбрано: …»): блок
    // центрируется по одной горизонтали с вкладками и кнопками шапки.
    private let headerH: CGFloat = 76
    /// Насколько ниже шапки заканчивается fade-in: контент не просвечивает под заголовком.
    private let topFadeIn: CGFloat = 24
    /// Высота нижнего fade-out у самой границы окна.
    private let fadeBottomH: CGFloat = 56
    /// Насколько последняя строка/карточка заходит в нижний fade, чтобы не было пустого зазора.
    private let fadeBottomContentInset: CGFloat = 20
    /// Левый отступ контентной области (правее сайдбара). Сама библиотека
    /// занимает всё окно и уходит под стекло сайдбара.
    var contentLeft: CGFloat = 0 {
        didSet {
            if abs(oldValue - contentLeft) > 0.5 {
                needsLayout = true
                if window != nil { layoutSubtreeIfNeeded() }
            }
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        // Сначала контент (скролл/консоль/пустое состояние), затем шапка:
        // заголовок и кнопки должны быть выше прокручиваемых карточек и кликабельны.
        scrollHost.wantsLayer = true
        scrollHost.addSubview(scroll)
        addSubview(scrollHost)
        addSubview(consoleView)
        addSubview(emptyView)
        addSubview(titleLabel)
        addSubview(subtitleLabel)
        addSubview(selectedLabel)
        addSubview(refreshButton)
        addSubview(addButton)
        addSubview(styleSwitcher)

        scrollHost.layer?.masksToBounds = true
        scrollHost.layer?.mask = scrollFadeMask
        consoleView.layer?.mask = consoleFadeMask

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
            consoleView.contentLeft = contentLeft
            consoleView.topInset = HubLayout.topBarHeight + headerH
            consoleView.relayout(width: bounds.width, height: bounds.height)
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
            consoleView.contentLeft = contentLeft
            consoleView.topInset = HubLayout.topBarHeight + headerH
            consoleView.relayout(width: bounds.width, height: bounds.height)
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
        scrollHost.isHidden = empty || style == .console
        consoleView.isHidden = empty || style != .console
        emptyView.isHidden = !empty
        styleSwitcher.isHidden = empty
    }

    private func updateSubtitle() {
        if isLoadingGames {
            subtitleLabel.stringValue = "Ищу установленные игры…"
            selectedLabel.stringValue = ""
            selectedLabel.isHidden = true
            return
        }
        if entries.isEmpty {
            subtitleLabel.stringValue = "Установленные игры не найдены"
            selectedLabel.stringValue = ""
            selectedLabel.isHidden = true
            return
        }
        let idx = activeCollection.selectedIndex
        let selected = (idx >= 0 && idx < entries.count) ? entries[idx].name : ""
        subtitleLabel.stringValue = "\(entries.count) \(Self.pluralGames(entries.count)) · ↵ запустить"
        selectedLabel.stringValue = selected.isEmpty ? "" : "Выбрано: \(selected)"
        selectedLabel.isHidden = selected.isEmpty
    }

    /// Ширина документа всегда равна ширине страницы (без вычета скроллбара):
    /// иначе при первом же перерасчёте раскладки карточки сжимались и между
    /// библиотекой и скроллбаром появлялся лишний зазор.
    private func relayoutCollection() {
        let width = max(10, bounds.width)
        let height = max(10, bounds.height)
        let headerBottom = HubLayout.topBarHeight + headerH
        collection.contentLeft = contentLeft
        collection.contentTop = headerBottom + topFadeIn
        collection.contentBottom = fadeBottomContentInset
        collection.safeTop = headerBottom + topFadeIn
        collection.safeBottom = fadeBottomH
        collection.relayout(width: width, height: height)
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        let h = bounds.height
        let headerY = HubLayout.topBarHeight
        let headerBottom = headerY + headerH
        let left = max(0, contentLeft)
        let contentRight = max(left + 100, w - HubLayout.libraryGutter)

        // Кнопки и нативные вкладки одной толщины (28 pt) и стоят по середине
        // трёхстрочного текстового блока шапки (заголовок + две строки).
        let btnH: CGFloat = 28
        let headerMidY = headerY + 35
        let btnY: CGFloat = headerMidY - btnH / 2
        let addW: CGFloat = 156
        addButton.frame = NSRect(x: contentRight - addW, y: btnY, width: addW, height: btnH)
        refreshButton.frame = NSRect(x: addButton.frame.minX - 8 - btnH, y: btnY, width: btnH, height: btnH)

        let switcherW = styleSwitcher.preferredWidth
        let switcherH = styleSwitcher.preferredHeight
        let switcherX = refreshButton.frame.minX - 8 - switcherW
        styleSwitcher.frame = NSRect(x: switcherX, y: btnY + floor((btnH - switcherH) / 2), width: switcherW, height: switcherH)

        let textRight = max(left + 100, switcherX - 14)
        let textW = max(0, textRight - left)
        titleLabel.frame = NSRect(x: left, y: headerY, width: textW, height: 34)
        subtitleLabel.frame = NSRect(x: left + 1, y: headerY + 35, width: max(0, textW - 1), height: 17)
        selectedLabel.frame = NSRect(x: left + 1, y: headerY + 53, width: max(0, textW - 1), height: 17)

        // Прокрутка и консоль занимают всё окно (под сайдбар и шапку):
        // резких границ контейнера нет, а края маскируются градиентом.
        scrollHost.frame = bounds
        scroll.frame = scrollHost.bounds
        consoleView.frame = bounds
        emptyView.frame = NSRect(x: left, y: headerBottom, width: max(0, contentRight - left), height: max(0, h - headerBottom))
        updateFadeMasks(headerY: headerY, headerBottom: headerBottom, contentLeft: left)
        if style == .console {
            consoleView.contentLeft = left
            consoleView.topInset = headerBottom
            consoleView.relayout(width: w, height: h)
        } else {
            relayoutCollection()
        }
    }

    private func updateFadeMasks(headerY: CGFloat, headerBottom: CGFloat, contentLeft left: CGFloat) {
        let b = bounds
        let w = max(1, b.width)
        let h = max(1, b.height)
        CATransaction.begin()
        CATransaction.setDisableActions(true)

        // Вертикальные fade-края скролла: фиксированная маска на неподвижной
        // обёртке scrollHost. Слой перевёрнут вместе с вью: y=0 — верх, y=1 — низ.
        // Верх полностью скрыт под шапкой, низ плавно уходит у границы окна.
        scrollFadeMask.frame = scrollHost.bounds
        let topStart = max(0, min(h * 0.45, headerBottom)) / h
        let topEnd = max(topStart, min(h * 0.72, headerBottom + topFadeIn)) / h
        let bottom = max(0, min(h * 0.45, fadeBottomH)) / h
        scrollFadeMask.startPoint = CGPoint(x: 0.5, y: 0)
        scrollFadeMask.endPoint = CGPoint(x: 0.5, y: 1)
        scrollFadeMask.colors = [
            NSColor.clear.cgColor,
            NSColor.clear.cgColor,
            NSColor.black.cgColor,
            NSColor.black.cgColor,
            NSColor.clear.cgColor
        ]
        scrollFadeMask.locations = [
            0,
            NSNumber(value: Double(topStart)),
            NSNumber(value: Double(topEnd)),
            NSNumber(value: Double(1 - bottom)),
            1
        ]

        // Горизонтальный fade «Консоли»: иконки плавно уходят под стекло
        // сайдбара слева и мягко растворяются у правого края окна.
        consoleFadeMask.frame = consoleView.bounds
        let leftEnd = max(0, min(w * 0.45, left)) / w
        let rightStart = max(leftEnd + 0.02, 1 - min(w * 0.25, 64) / w)
        consoleFadeMask.startPoint = CGPoint(x: 0, y: 0.5)
        consoleFadeMask.endPoint = CGPoint(x: 1, y: 0.5)
        consoleFadeMask.colors = [
            NSColor.clear.cgColor,
            NSColor.black.cgColor,
            NSColor.black.cgColor,
            NSColor.clear.cgColor
        ]
        consoleFadeMask.locations = [
            0,
            NSNumber(value: Double(leftEnd)),
            NSNumber(value: Double(rightStart)),
            1
        ]
        CATransaction.commit()
    }
}
