import AppKit
import QuartzCore

// MARK: - Общая база для всех видов библиотеки (консоль / сетка / список)

class HubLibraryCollection: HubFlippedView {
    var onSelect: ((Int) -> Void)?
    var onLaunch: ((Int) -> Void)?

    var items: [HubGameItem] = []
    var selectedIndex = 0
    var columns = 1

    /// Карточки выровнены по левому краю контентной области (правее сайдбара).
    var insetX: CGFloat = 0
    var insetY: CGFloat = 0
    /// Левый отступ контента (ширина сайдбара + зазор): библиотека единая,
    /// но карточки не заезжают под стекло сайдбара.
    var contentLeft: CGFloat = 0
    /// Верхний и нижний отступы документа: дают место fade-краям у шапки и низа окна.
    var contentTop: CGFloat = 0
    var contentBottom: CGFloat = 0
    /// Безопасная зона видимости для прокрутки к выбранной карточке (в координатах окна).
    var safeTop: CGFloat = 0
    var safeBottom: CGFloat = 0
    /// Правый желоб под вертикальный скроллбар: карточки и шапка заканчиваются до него.
    var trailingGutter: CGFloat = HubLayout.libraryGutter

    func availableWidth(for width: CGFloat) -> CGFloat {
        max(100, width - contentLeft - trailingGutter)
    }

    func setItems(_ items: [HubGameItem], selected: Int) {
        self.items = items
        rebuild()
        selectedIndex = max(0, min(selected, max(0, items.count - 1)))
        applySelection()
    }

    func rebuild() {}
    func applySelection() {}
    func relayout(width: CGFloat, height: CGFloat) {}
    func cell(at index: Int) -> HubControl? { nil }

    func select(index: Int, notify: Bool, scroll: Bool) {
        guard !items.isEmpty else { return }
        let clamped = max(0, min(index, items.count - 1))
        if clamped != selectedIndex {
            selectedIndex = clamped
            applySelection()
            if notify { onSelect?(selectedIndex) }
        }
        if scroll { reveal(selectedIndex) }
    }

    /// Прокручивает документ так, чтобы выбранная карточка целиком оказалась
    /// в безопасной зоне (ниже шапки и выше нижнего fade-края).
    private func reveal(_ index: Int) {
        guard let target = cell(at: index), let scroll = enclosingScrollView else { return }
        let clip = scroll.contentView
        let viewportH = clip.bounds.height
        guard viewportH > 1 else { return }
        let top = max(0, safeTop)
        let bottom = max(0, safeBottom)
        let cellRect = target.frame
        var offset = clip.bounds.origin.y
        if cellRect.minY < offset + top {
            offset = cellRect.minY - top
        } else if cellRect.maxY > offset + viewportH - bottom {
            offset = cellRect.maxY - (viewportH - bottom)
        }
        let maxOffset = max(0, frame.height - viewportH)
        offset = max(0, min(offset, maxOffset))
        if abs(offset - clip.bounds.origin.y) > 0.5 {
            clip.scroll(to: NSPoint(x: 0, y: floor(offset)))
            scroll.reflectScrolledClipView(clip)
        }
    }

    func move(_ action: HubAction) {
        guard !items.isEmpty else { return }
        let idx = selectedIndex
        let cols = max(1, columns)
        switch action {
        case .left:
            if idx % cols > 0 { select(index: idx - 1, notify: true, scroll: true) }
        case .right:
            if idx % cols < cols - 1 && idx + 1 < items.count {
                select(index: idx + 1, notify: true, scroll: true)
            }
        case .up:
            if idx - cols >= 0 { select(index: idx - cols, notify: true, scroll: true) }
        case .down:
            if idx + cols < items.count { select(index: idx + cols, notify: true, scroll: true) }
        default:
            break
        }
    }

    func clamped(_ index: Int) -> Int {
        max(0, min(index, max(0, items.count - 1)))
    }
}

// MARK: - Строка списка

final class HubGameListRow: HubControl {
    let entry: GameEntry
    private let glass = HubGlassPanel(cornerRadius: 20, tint: NSColor(hex: 0x0D162B, alpha: 0.22), interactive: true)
    private let ring = HubFlippedView()
    private let iconView = NSImageView()
    private let nameLabel = HubLabelField(labelWithString: "")
    private let pathLabel = HubLabelField(labelWithString: "")
    private let playCircle = HubFlippedView()
    private let playIcon = NSImageView()

    var selected = false {
        didSet { updateAppearance() }
    }

    init(entry: GameEntry, icon: NSImage) {
        self.entry = entry
        super.init(frame: .zero)
        wantsLayer = true

        addSubview(glass)

        ring.wantsLayer = true
        ring.layer?.cornerRadius = 20
        ring.layer?.borderWidth = 1.5
        ring.layer?.borderColor = NSColor.white.withAlphaComponent(0.72).cgColor
        ring.layer?.shadowColor = HubTheme.blue.cgColor
        ring.layer?.shadowOpacity = 0.80
        ring.layer?.shadowRadius = 14
        ring.layer?.shadowOffset = .zero
        ring.isHidden = true
        addSubview(ring)

        iconView.image = icon
        iconView.imageScaling = .scaleProportionallyUpOrDown
        addSubview(iconView)

        nameLabel.stringValue = entry.name
        nameLabel.font = HubTheme.font(15, .semibold, rounded: true)
        nameLabel.textColor = NSColor.white.withAlphaComponent(0.94)
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.maximumNumberOfLines = 1
        addSubview(nameLabel)

        pathLabel.stringValue = entry.path
        pathLabel.font = HubTheme.font(11, .regular)
        pathLabel.textColor = HubTheme.textSecondary
        pathLabel.lineBreakMode = .byTruncatingMiddle
        pathLabel.maximumNumberOfLines = 1
        addSubview(pathLabel)

        playCircle.wantsLayer = true
        playCircle.layer?.cornerRadius = 17
        playCircle.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.10).cgColor
        playCircle.layer?.borderWidth = 1
        playCircle.layer?.borderColor = NSColor.white.withAlphaComponent(0.22).cgColor
        addSubview(playCircle)

        playIcon.image = NSImage(systemSymbolName: "play.fill", accessibilityDescription: "Запустить")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 12.5, weight: .bold))
        playIcon.contentTintColor = NSColor.white.withAlphaComponent(0.94)
        playIcon.imageScaling = .scaleProportionallyDown
        playCircle.addSubview(playIcon)

        updateAppearance()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        glass.frame = bounds
        ring.frame = bounds
        let h = bounds.height
        let iconSide: CGFloat = 56
        iconView.frame = NSRect(x: 14, y: floor((h - iconSide) / 2), width: iconSide, height: iconSide)

        let circleSide: CGFloat = 34
        let circleX = bounds.width - 16 - circleSide
        playCircle.frame = NSRect(x: circleX, y: floor((h - circleSide) / 2), width: circleSide, height: circleSide)
        playIcon.frame = NSRect(x: floor((circleSide - 13) / 2) + 1, y: floor((circleSide - 13) / 2), width: 13, height: 13)

        let textX = iconView.frame.maxX + 16
        let textW = max(0, circleX - 14 - textX)
        nameLabel.frame = NSRect(x: textX, y: floor(h / 2) - 21, width: textW, height: 21)
        pathLabel.frame = NSRect(x: textX, y: floor(h / 2) + 3, width: textW, height: 16)
    }

    private func updateAppearance() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if selected {
            glass.setTint(NSColor(hex: 0x2F6BFF, alpha: 0.42))
            glass.setHighlight(accent: HubTheme.blue, intensity: 1.0, accentStrength: 1.0)
            ring.isHidden = false
            playCircle.layer?.backgroundColor = HubTheme.blue.withAlphaComponent(0.95).cgColor
            playCircle.layer?.borderColor = NSColor.white.withAlphaComponent(0.55).cgColor
            playIcon.contentTintColor = .white
            nameLabel.textColor = NSColor.white.withAlphaComponent(0.99)
            pathLabel.textColor = NSColor.white.withAlphaComponent(0.76)
        } else if hovering && isEnabled {
            glass.setTint(NSColor(hex: 0x2F6BFF, alpha: 0.15))
            glass.setHighlight(accent: nil, intensity: 0.84)
            ring.isHidden = true
            playCircle.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.18).cgColor
            playCircle.layer?.borderColor = NSColor.white.withAlphaComponent(0.34).cgColor
            playIcon.contentTintColor = NSColor.white.withAlphaComponent(0.98)
            nameLabel.textColor = NSColor.white.withAlphaComponent(0.98)
            pathLabel.textColor = HubTheme.textSecondary
        } else {
            glass.setTint(NSColor(hex: 0x0D162B, alpha: 0.20))
            glass.setHighlight(accent: nil, intensity: 0.60)
            ring.isHidden = true
            playCircle.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.10).cgColor
            playCircle.layer?.borderColor = NSColor.white.withAlphaComponent(0.22).cgColor
            playIcon.contentTintColor = NSColor.white.withAlphaComponent(0.90)
            nameLabel.textColor = NSColor.white.withAlphaComponent(0.92)
            pathLabel.textColor = HubTheme.textSecondary
        }
        CATransaction.commit()
    }

    override func updateHover() { updateAppearance() }
    override func updatePress() { alphaValue = pressed ? 0.86 : 1.0 }
}

// MARK: - Вид «Список»

final class HubLibraryList: HubLibraryCollection {
    private var rows: [HubGameListRow] = []
    private let rowHeight: CGFloat = 70
    private let gap: CGFloat = 10

    override func rebuild() {
        for row in rows { row.removeFromSuperview() }
        rows = []
        columns = 1
        for (i, item) in items.enumerated() {
            let row = HubGameListRow(entry: item.entry, icon: item.icon)
            row.onClick = { [weak self] in self?.select(index: i, notify: true, scroll: false) }
            row.onDoubleClick = { [weak self] in
                guard let self else { return }
                self.select(index: i, notify: true, scroll: false)
                self.onLaunch?(i)
            }
            rows.append(row)
            addSubview(row)
        }
    }

    override func applySelection() {
        for (i, row) in rows.enumerated() { row.selected = i == selectedIndex }
    }

    override func cell(at index: Int) -> HubControl? {
        guard index >= 0, index < rows.count else { return nil }
        return rows[index]
    }

    override func relayout(width: CGFloat, height: CGFloat) {
        let avail = availableWidth(for: width)
        let count = rows.count
        let contentH = contentTop + CGFloat(count) * rowHeight + CGFloat(max(0, count - 1)) * gap + contentBottom
        let newSize = NSSize(width: max(10, width), height: max(contentH, 10))
        if abs(frame.width - newSize.width) > 0.5 || abs(frame.height - newSize.height) > 0.5 {
            setFrameSize(newSize)
        }
        for (i, row) in rows.enumerated() {
            let y = contentTop + CGFloat(i) * (rowHeight + gap)
            row.frame = NSRect(x: contentLeft + insetX, y: floor(y), width: floor(avail), height: rowHeight)
        }
    }
}

// MARK: - Плитка игры для горизонтальной ленты «Консоль»

final class HubConsoleTile: HubControl {
    let entry: GameEntry
    private let iconView = NSImageView()
    private var selectedAmount: CGFloat = 0
    private var hoverAmount: CGFloat = 0

    init(entry: GameEntry, icon: NSImage) {
        self.entry = entry
        super.init(frame: .zero)
        wantsLayer = true

        // В «Консоли» нет никаких контейнеров и рамок: только сама иконка,
        // целиком вписанная в квадрат плитки. Выделение — масштабом (выбранная
        // заметно крупнее). Слой/тень на NSImageView здесь не используем: на
        // macOS 27 layer-backed NSImageView с тенью может рисовать одну тень
        // без самой иконки.
        iconView.image = icon
        iconView.imageScaling = .scaleProportionallyUpOrDown
        addSubview(iconView)

        toolTip = entry.name
        setAccessibilityLabel(entry.name)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// progress: 0 — обычная иконка, 1 — выбранная (крупнее).
    func apply(progress: CGFloat) {
        selectedAmount = max(0, min(1, progress))
        alphaValue = 1
    }

    override func layout() {
        super.layout()
        iconView.frame = bounds
    }

    override func updateHover() {
        hoverAmount = (hovering && isEnabled) ? 1 : 0
        apply(progress: selectedAmount)
    }

    override func updatePress() {
        alphaValue = max(0.55, alphaValue - (pressed ? 0.10 : 0))
    }
}

// MARK: - Вид «Консоль»: горизонтальная лента крупных иконок как на PS / Xbox

final class HubLibraryConsole: HubLibraryCollection {
    private var tiles: [HubConsoleTile] = []
    private let titleLabel = HubTheme.wrappingLabel("", size: 32, weight: .bold, color: .white, rounded: true)
    private let pathLabel = HubTheme.label("", size: 12.5, weight: .medium, color: HubTheme.textSecondary)
    private let hintLabel = HubTheme.label("↵ — запустить · ← → — выбирать", size: 11, weight: .medium, color: HubTheme.textTertiary)
    private let playButton = HubPillButton(symbol: "play.fill", title: "ИГРАТЬ", style: .primary, fontSize: 14)

    private var scrollPos: CGFloat = 0
    private var targetScroll: CGFloat = 0
    private var animFrom: CGFloat = 0
    private var animStart: CFTimeInterval = 0
    private var animDuration: CFTimeInterval = 0.30
    private var animTimer: Timer?
    private var metricsValid = false

    // Геометрия, посчитанная в relayout.
    private var tileSelected: CGFloat = 200
    private var tileBase: CGFloat = 140
    private var tileStep: CGFloat = 170
    private var blockTop: CGFloat = 80
    private var compactMode = false
    /// Верхний отступ под шапку (contentLeft наследуется от HubLibraryCollection).
    var topInset: CGFloat = 0
    private var centerX: CGFloat = 0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = true
        isHidden = true
        addSubview(titleLabel)
        addSubview(pathLabel)
        addSubview(hintLabel)
        addSubview(playButton)
        titleLabel.alignment = .center
        titleLabel.maximumNumberOfLines = 2
        titleLabel.lineBreakMode = .byTruncatingTail
        pathLabel.alignment = .center
        pathLabel.lineBreakMode = .byTruncatingMiddle
        hintLabel.alignment = .center
        playButton.toolTip = "Запустить выбранную игру"
        playButton.setAccessibilityLabel("Играть")
        playButton.onClick = { [weak self] in
            guard let self, !self.items.isEmpty else { return }
            self.onLaunch?(self.selectedIndex)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit { animTimer?.invalidate() }

    // MARK: Данные

    override func rebuild() {
        for tile in tiles { tile.removeFromSuperview() }
        tiles = []
        for (i, item) in items.enumerated() {
            let tile = HubConsoleTile(entry: item.entry, icon: item.icon)
            tile.onClick = { [weak self] in self?.select(index: i, notify: true, scroll: true) }
            tile.onDoubleClick = { [weak self] in
                guard let self else { return }
                self.select(index: i, notify: true, scroll: true)
                self.onLaunch?(i)
            }
            tiles.append(tile)
            addSubview(tile, positioned: .below, relativeTo: titleLabel)
        }
    }

    override func setItems(_ items: [HubGameItem], selected: Int) {
        stopAnimation()
        self.items = items
        rebuild()
        selectedIndex = max(0, min(selected, max(0, items.count - 1)))
        scrollPos = CGFloat(selectedIndex)
        targetScroll = scrollPos
        applySelection(animated: false)
    }

    override func applySelection() {
        applySelection(animated: true)
    }

    private func applySelection(animated: Bool) {
        targetScroll = CGFloat(selectedIndex)
        updateHero(animated: animated)
        if animated, metricsValid, window != nil,
           !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            startAnimation(to: targetScroll)
        } else {
            stopAnimation()
            scrollPos = targetScroll
            layoutTiles()
        }
    }

    override func cell(at index: Int) -> HubControl? {
        guard index >= 0, index < tiles.count else { return nil }
        return tiles[index]
    }

    override func select(index: Int, notify: Bool, scroll: Bool) {
        guard !items.isEmpty else { return }
        let clamped = max(0, min(index, items.count - 1))
        guard clamped != selectedIndex else { return }
        selectedIndex = clamped
        applySelection(animated: true)
        if notify { onSelect?(selectedIndex) }
    }

    override func move(_ action: HubAction) {
        guard !items.isEmpty else { return }
        switch action {
        case .left, .up:
            select(index: selectedIndex - 1, notify: true, scroll: true)
        case .right, .down:
            select(index: selectedIndex + 1, notify: true, scroll: true)
        default:
            break
        }
    }

    // MARK: Анимация сдвига ленты

    private func startAnimation(to target: CGFloat) {
        stopAnimation()
        animFrom = scrollPos
        animStart = CACurrentMediaTime()
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            self?.tickAnimation()
        }
        RunLoop.main.add(timer, forMode: .common)
        animTimer = timer
        tickAnimation()
    }

    private func stopAnimation() {
        animTimer?.invalidate()
        animTimer = nil
    }

    private func tickAnimation() {
        let elapsed = CACurrentMediaTime() - animStart
        let t = animDuration > 0 ? max(0, min(1, elapsed / animDuration)) : 1
        let eased = 1 - pow(1 - t, 3)
        scrollPos = animFrom + (targetScroll - animFrom) * eased
        layoutTiles()
        if t >= 1 {
            scrollPos = targetScroll
            stopAnimation()
            layoutTiles()
        }
    }

    // MARK: Раскладка

    override func relayout(width: CGFloat, height: CGFloat) {
        let newSize = NSSize(width: max(10, width), height: max(10, height))
        if abs(frame.width - newSize.width) > 0.5 || abs(frame.height - newSize.height) > 0.5 {
            setFrameSize(newSize)
        }
        recomputeMetrics()
        metricsValid = true
        layoutHero()
        layoutTiles()
    }

    private func recomputeMetrics() {
        let contentH = max(1, bounds.height - topInset)
        compactMode = contentH < 540
        // Иконки без контейнеров: выбранная занимает до ~36% высоты области,
        // соседние — примерно в 1.38 раза меньше. На 960×600 это ~172 pt.
        tileSelected = HubTheme.clamp(floor(contentH * (compactMode ? 0.36 : 0.34)),
                                      compactMode ? 164 : 200, 292)
        tileBase = max(96, floor(tileSelected / 1.38))
        let gap = floor(tileBase * (compactMode ? 0.13 : 0.14))
        tileStep = (tileSelected + tileBase) / 2 + gap

        let infoGap: CGFloat = compactMode ? 14 : 26
        let titleH: CGFloat = compactMode ? 58 : 78
        let pathH: CGFloat = compactMode ? 16 : 19
        let pathGap: CGFloat = compactMode ? 10 : 18
        let buttonH: CGFloat = compactMode ? 42 : 48
        let hintGap: CGFloat = compactMode ? 6 : 10
        let hintH: CGFloat = compactMode ? 14 : 16
        let infoH = titleH + 3 + pathH + pathGap + buttonH + hintGap + hintH
        let total = tileSelected + infoGap + infoH
        blockTop = topInset + max(8, floor((contentH - total) / 2) - (compactMode ? 0 : 4))

        let contentRight = max(contentLeft + 120, bounds.width - HubLayout.libraryGutter)
        centerX = contentLeft + (contentRight - contentLeft) / 2
    }

    private func layoutHero() {
        let contentRight = max(contentLeft + 120, bounds.width - HubLayout.libraryGutter)
        let contentW = max(120, contentRight - contentLeft)
        let cx = floor(centerX)
        let infoGap: CGFloat = compactMode ? 14 : 26
        let titleH: CGFloat = compactMode ? 58 : 78
        let pathH: CGFloat = compactMode ? 16 : 19
        let pathGap: CGFloat = compactMode ? 10 : 18
        let buttonH: CGFloat = compactMode ? 42 : 48
        let hintGap: CGFloat = compactMode ? 6 : 10
        let hintH: CGFloat = compactMode ? 14 : 16
        let buttonW: CGFloat = compactMode ? 164 : 196
        let maxTextW = min(contentW - 40, 760)
        let textX = floor(cx - maxTextW / 2)

        let titleY = blockTop + tileSelected + infoGap
        titleLabel.font = HubTheme.font(compactMode ? 23 : 32, .bold, rounded: true)
        titleLabel.frame = NSRect(x: textX, y: titleY, width: maxTextW, height: titleH)

        let pathY = titleY + titleH + 3
        pathLabel.font = HubTheme.font(compactMode ? 11 : 12.5, .medium)
        pathLabel.frame = NSRect(x: textX, y: pathY, width: maxTextW, height: pathH)

        let buttonY = pathY + pathH + pathGap
        playButton.frame = NSRect(x: floor(cx - buttonW / 2), y: buttonY, width: buttonW, height: buttonH)

        let hintY = buttonY + buttonH + hintGap
        hintLabel.frame = NSRect(x: contentLeft + 20, y: hintY, width: max(0, contentW - 40), height: hintH)
    }

    private func layoutTiles() {
        guard metricsValid else { return }
        let cx = centerX
        for (i, tile) in tiles.enumerated() {
            let d = CGFloat(i) - scrollPos
            let progress = max(0, min(1, 1 - abs(d)))
            let eased = progress * progress * (3 - 2 * progress)
            let side = tileBase + (tileSelected - tileBase) * eased
            let centerX = cx + d * tileStep
            let centerY = blockTop + tileSelected / 2
            tile.frame = NSRect(x: floor(centerX - side / 2), y: floor(centerY - side / 2), width: floor(side), height: floor(side))
            tile.apply(progress: eased)
        }
    }

    private func updateHero(animated: Bool) {
        guard selectedIndex >= 0, selectedIndex < items.count else {
            titleLabel.stringValue = ""
            pathLabel.stringValue = ""
            playButton.isHidden = true
            return
        }
        let entry = items[selectedIndex].entry
        playButton.isHidden = false
        let apply = {
            self.titleLabel.stringValue = entry.name
            self.pathLabel.stringValue = entry.path
            self.titleLabel.alphaValue = 1
            self.pathLabel.alphaValue = 1
        }
        if animated, window != nil, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            titleLabel.alphaValue = 0.35
            pathLabel.alphaValue = 0.35
            apply()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.20
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                self.titleLabel.animator().alphaValue = 1
                self.pathLabel.animator().alphaValue = 1
            }
        } else {
            apply()
        }
    }
}

// MARK: - Пустое состояние / загрузка списка игр

final class HubEmptyStateView: HubFlippedView {
    private let glass = HubGlassPanel(cornerRadius: 28, tint: NSColor(hex: 0x0C1428, alpha: 0.28))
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

// MARK: - Переключатель вида библиотеки (сегменты в стекле)

final class HubStyleSegment: HubControl {
    let styleValue: HubLibraryStyle
    private let iconView = NSImageView()

    var selected = false {
        didSet { updateAppearance() }
    }

    init(style: HubLibraryStyle) {
        self.styleValue = style
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 13
        layer?.masksToBounds = true

        iconView.image = NSImage(systemSymbolName: style.symbolName, accessibilityDescription: style.title)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 13.5, weight: .semibold))
        iconView.imageScaling = .scaleProportionallyDown
        iconView.contentTintColor = HubTheme.textSecondary
        addSubview(iconView)
        toolTip = style.title
        setAccessibilityLabel(style.title)
        updateAppearance()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        let side: CGFloat = 16
        iconView.frame = NSRect(x: floor((bounds.width - side) / 2), y: floor((bounds.height - side) / 2),
                                width: side, height: side)
    }

    private func updateAppearance() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if selected {
            layer?.backgroundColor = NSColor(hex: 0x2F6BFF, alpha: pressed ? 0.86 : 0.66).cgColor
            iconView.contentTintColor = NSColor.white.withAlphaComponent(0.99)
        } else if hovering && isEnabled {
            layer?.backgroundColor = NSColor.white.withAlphaComponent(pressed ? 0.18 : 0.11).cgColor
            iconView.contentTintColor = NSColor.white.withAlphaComponent(0.94)
        } else {
            layer?.backgroundColor = NSColor.clear.cgColor
            iconView.contentTintColor = HubTheme.textSecondary
        }
        CATransaction.commit()
    }

    override func updateHover() { updateAppearance() }
    override func updatePress() {
        alphaValue = isEnabled ? (pressed ? 0.86 : 1.0) : 0.45
        updateAppearance()
    }
}

final class HubStyleSwitcher: HubFlippedView {
    var onSelect: ((HubLibraryStyle) -> Void)?

    private let glass = HubGlassPanel(cornerRadius: 18, tint: NSColor(hex: 0x0D162B, alpha: 0.30))
    private var segments: [HubStyleSegment] = []
    private(set) var style: HubLibraryStyle = .console

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        addSubview(glass)
        for libStyle in HubLibraryStyle.allCases {
            let segment = HubStyleSegment(style: libStyle)
            segment.onClick = { [weak self] in self?.onSelect?(libStyle) }
            segments.append(segment)
            addSubview(segment)
        }
        setStyle(.console)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func setStyle(_ newStyle: HubLibraryStyle) {
        style = newStyle
        for segment in segments { segment.selected = segment.styleValue == newStyle }
    }

    override func layout() {
        super.layout()
        glass.frame = bounds
        glass.setCornerRadius(bounds.height / 2)
        let pad: CGFloat = 3
        let gap: CGFloat = 3
        let n = max(1, segments.count)
        let segW = floor((bounds.width - pad * 2 - gap * CGFloat(n - 1)) / CGFloat(n))
        let segH = max(0, bounds.height - pad * 2)
        for (i, segment) in segments.enumerated() {
            segment.frame = NSRect(x: pad + CGFloat(i) * (segW + gap), y: pad, width: segW, height: segH)
            segment.layer?.cornerRadius = segH / 2
        }
    }
}
