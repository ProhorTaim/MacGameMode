import AppKit

// MARK: - Строка выбора разрешения

final class HubResolutionRow: HubControl {
    let choice: DisplayModeChoice
    private let radio = HubRadioIndicator()
    private let titleLabel: NSTextField

    var isSelectedOption = false {
        didSet { updateAppearance() }
    }
    var isFocusedRow = false {
        didSet { updateAppearance() }
    }

    init(choice: DisplayModeChoice) {
        self.choice = choice
        titleLabel = HubLabelField(labelWithString: choice.title)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.masksToBounds = true

        titleLabel.font = HubTheme.font(12, .medium)
        titleLabel.textColor = HubTheme.textSecondary
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.maximumNumberOfLines = 1
        addSubview(radio)
        addSubview(titleLabel)
        updateAppearance()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        radio.frame = NSRect(x: 8, y: floor((bounds.height - 20) / 2), width: 20, height: 20)
        titleLabel.frame = NSRect(x: 34, y: floor((bounds.height - 18) / 2),
                                  width: max(0, bounds.width - 34 - 10), height: 18)
    }

    private func updateAppearance() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if isSelectedOption {
            layer?.backgroundColor = NSColor(hex: 0x2F6BFF, alpha: hovering ? 0.54 : 0.44).cgColor
        } else if isFocusedRow {
            layer?.backgroundColor = NSColor.white.withAlphaComponent(hovering ? 0.15 : 0.11).cgColor
        } else if hovering {
            layer?.backgroundColor = NSColor.white.withAlphaComponent(0.07).cgColor
        } else {
            layer?.backgroundColor = NSColor.clear.cgColor
        }
        CATransaction.commit()
        radio.selected = isSelectedOption
        radio.focused = isFocusedRow
        titleLabel.font = HubTheme.font(12, isSelectedOption ? .semibold : .medium)
        titleLabel.textColor = (isSelectedOption || isFocusedRow)
            ? NSColor.white.withAlphaComponent(0.97)
            : NSColor.white.withAlphaComponent(0.76)
    }

    override func updateHover() { updateAppearance() }
    override func updatePress() { alphaValue = pressed ? 0.86 : 1.0 }
}

// MARK: - Строка с переключателем

final class HubToggleRow: HubControl {
    let key: String
    private let tile = HubFlippedView()
    private let iconView = NSImageView()
    private let titleLabel: NSTextField
    private let subtitleLabel: NSTextField
    /// Системный переключатель NSSwitch: овальный, стеклянный, с системной анимацией.
    private let toggle = NSSwitch()
    private(set) var value: Bool
    private var tint: NSColor

    var onChange: ((Bool) -> Void)?
    var isFocusedRow = false {
        didSet { updateBackground() }
    }

    init(key: String, symbol: String, tint: NSColor, title: String, subtitle: String, value: Bool) {
        self.key = key
        self.value = value
        self.tint = tint
        titleLabel = HubLabelField(labelWithString: title)
        subtitleLabel = HubLabelField(labelWithString: subtitle)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 14
        layer?.masksToBounds = true

        tile.wantsLayer = true
        tile.layer?.cornerRadius = 10
        tile.layer?.backgroundColor = tint.withAlphaComponent(0.22).cgColor
        addSubview(tile)

        iconView.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 14, weight: .semibold))
        iconView.contentTintColor = tint
        iconView.imageScaling = .scaleProportionallyDown
        tile.addSubview(iconView)

        titleLabel.font = HubTheme.font(13, .semibold)
        titleLabel.textColor = NSColor.white.withAlphaComponent(0.95)
        titleLabel.maximumNumberOfLines = 1
        titleLabel.lineBreakMode = .byTruncatingTail
        addSubview(titleLabel)

        subtitleLabel.font = HubTheme.font(11.5, .regular)
        subtitleLabel.textColor = HubTheme.textSecondary
        subtitleLabel.maximumNumberOfLines = 1
        subtitleLabel.lineBreakMode = .byTruncatingTail
        addSubview(subtitleLabel)

        toggle.state = value ? .on : .off
        toggle.target = self
        toggle.action = #selector(toggleChanged(_:))
        addSubview(toggle)
        onClick = { [weak self] in
            guard let self else { return }
            self.value.toggle()
            self.toggle.state = self.value ? .on : .off
            self.onChange?(self.value)
        }
        updateBackground()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func setValue(_ newValue: Bool) {
        guard value != newValue else { return }
        value = newValue
        toggle.state = newValue ? .on : .off
    }

    @objc private func toggleChanged(_ sender: NSSwitch) {
        let newValue = sender.state == .on
        guard value != newValue else { return }
        value = newValue
        onChange?(newValue)
    }

    override func layout() {
        super.layout()
        let h = bounds.height
        tile.frame = NSRect(x: 12, y: floor((h - 34) / 2), width: 34, height: 34)
        iconView.frame = NSRect(x: 8, y: 8, width: 18, height: 18)
        let toggleSize = toggle.intrinsicContentSize
        let toggleW = toggleSize.width > 0 ? toggleSize.width : 40
        let toggleH = toggleSize.height > 0 ? toggleSize.height : 24
        let toggleX = bounds.width - 14 - toggleW
        toggle.frame = NSRect(x: toggleX, y: floor((h - toggleH) / 2), width: toggleW, height: toggleH)
        let textX: CGFloat = 58
        let textW = max(0, toggleX - 12 - textX)
        titleLabel.frame = NSRect(x: textX, y: floor(h / 2) - 19, width: textW, height: 18)
        subtitleLabel.frame = NSRect(x: textX, y: floor(h / 2) + 2, width: textW, height: 16)
    }

    private func updateBackground() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if isFocusedRow {
            layer?.backgroundColor = NSColor.white.withAlphaComponent(hovering ? 0.12 : 0.09).cgColor
        } else if hovering {
            layer?.backgroundColor = NSColor.white.withAlphaComponent(0.055).cgColor
        } else {
            layer?.backgroundColor = NSColor.clear.cgColor
        }
        CATransaction.commit()
    }

    override func updateHover() { updateBackground() }
}

// MARK: - Страница настроек

final class HubSettingsView: HubFlippedView {
    var onSelectResolution: ((String) -> Void)?
    var onToggle: ((String, Bool) -> Void)?

    private let titleLabel = HubTheme.label("Настройки", size: 25, weight: .bold, rounded: true)
    private let subtitleLabel = HubTheme.label("Экран, приложения и поведение игрового режима · изменения сохраняются сразу",
                                               size: 12.5, weight: .medium, color: HubTheme.textSecondary)
    private let scroll = HubScroll.make()
    /// Неподвижная обёртка скролла с маской Fade Edges (верх под шапкой, низ у края окна).
    private let scrollHost = HubFlippedView()
    private let fadeMask = CAGradientLayer()
    private let doc = HubFlippedView()

    private let headerH: CGFloat = 64
    /// Fade-in ниже шапки: текст заголовка остаётся читаемым поверх скролла.
    private let topFadeIn: CGFloat = 24
    /// Нижний fade-out у самой границы окна.
    private let fadeBottomH: CGFloat = 56
    /// Левый отступ контентной области (правее сайдбара); страница занимает всё окно.
    var contentLeft: CGFloat = 0 {
        didSet {
            if abs(oldValue - contentLeft) > 0.5 {
                needsLayout = true
                if window != nil { layoutSubtreeIfNeeded() }
            }
        }
    }

    private let screenGlass = HubGlassPanel(cornerRadius: 24, tint: NSColor(white: 1, alpha: 0.04))
    private let screenTitle = HubTheme.label("Разрешение экрана", size: 15, weight: .semibold, rounded: true)
    private let currentLabel = HubTheme.label("", size: 11.5, weight: .medium, color: HubTheme.blueLight)
    private let screenSubtitle = HubTheme.wrappingLabel(
        "В каком разрешении работает хаб и запускаются игры. Выбор применяется сразу и запоминается для следующих запусков.",
        size: 11.5, weight: .regular, color: HubTheme.textSecondary
    )

    private let behaviorGlass = HubGlassPanel(cornerRadius: 24, tint: NSColor(white: 1, alpha: 0.04))
    private let behaviorTitle = HubTheme.label("Поведение", size: 15, weight: .semibold, rounded: true)
    private let behaviorSubtitle = HubTheme.label("Изменения закрытия приложений и сна применятся при следующем входе в режим.",
                                                  size: 11.5, weight: .regular, color: HubTheme.textSecondary)
    private let footerHint = HubTheme.label("↑ ↓ ← → — выбрать  ·  ↵ — изменить  ·  Esc — назад к играм",
                                            size: 10.5, weight: .medium, color: HubTheme.textTertiary)

    private var choices: [DisplayModeChoice] = []
    private var resolutionRows: [HubResolutionRow] = []
    private var toggleRows: [HubToggleRow] = []
    private var selectedSpec: String = "lowest"
    private var focusedIndex: Int = 0
    private var resColumns: Int = 2

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        // Сначала прокручиваемый контент (под шапкой и на всё окно), затем шапка.
        scrollHost.wantsLayer = true
        scroll.documentView = doc
        scrollHost.addSubview(scroll)
        addSubview(scrollHost)
        addSubview(titleLabel)
        addSubview(subtitleLabel)
        scrollHost.layer?.masksToBounds = true
        scrollHost.layer?.mask = fadeMask
        subtitleLabel.lineBreakMode = .byTruncatingTail

        currentLabel.alignment = .right
        screenSubtitle.maximumNumberOfLines = 2
        behaviorSubtitle.lineBreakMode = .byTruncatingTail
        footerHint.alignment = .center

        doc.addSubview(screenGlass)
        doc.addSubview(screenTitle)
        doc.addSubview(currentLabel)
        doc.addSubview(screenSubtitle)
        doc.addSubview(behaviorGlass)
        doc.addSubview(behaviorTitle)
        doc.addSubview(behaviorSubtitle)
        doc.addSubview(footerHint)

        let quit = HubToggleRow(
            key: "quitApps",
            symbol: "rectangle.stack.fill",
            tint: HubTheme.red,
            title: "Закрывать приложения при входе",
            subtitle: "Завершать обычные приложения, чтобы освободить память",
            value: true
        )
        quit.onChange = { [weak self] newValue in self?.handleToggleChange(key: "quitApps", value: newValue) }
        let reopen = HubToggleRow(
            key: "reopenApps",
            symbol: "arrow.uturn.backward.circle.fill",
            tint: HubTheme.blue,
            title: "Открывать приложения после выхода",
            subtitle: "Возвращать закрытые приложения при выключении режима",
            value: true
        )
        reopen.onChange = { [weak self] newValue in self?.handleToggleChange(key: "reopenApps", value: newValue) }
        let sleep = HubToggleRow(
            key: "preventSleep",
            symbol: "moon.fill",
            tint: HubTheme.indigo,
            title: "Не давать Mac засыпать",
            subtitle: "Система не уходит в сон, пока идёт игра или открыт хаб",
            value: true
        )
        sleep.onChange = { [weak self] newValue in self?.handleToggleChange(key: "preventSleep", value: newValue) }
        toggleRows = [quit, reopen, sleep]
        for row in toggleRows { doc.addSubview(row) }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    // MARK: Данные

    func setData(choices newChoices: [DisplayModeChoice], selectedSpec: String, quitApps: Bool,
                 reopenApps: Bool, preventSleep: Bool, currentDisplay: String) {
        let sameChoices = choices.count == newChoices.count &&
            zip(choices, newChoices).allSatisfy { $0.spec == $1.spec && $0.title == $1.title }
        if !sameChoices {
            choices = newChoices
            for row in resolutionRows { row.removeFromSuperview() }
            resolutionRows = []
            for (i, choice) in choices.enumerated() {
                let row = HubResolutionRow(choice: choice)
                row.onClick = { [weak self] in self?.resolutionClicked(i) }
                resolutionRows.append(row)
                doc.addSubview(row)
            }
            focusedIndex = max(0, min(focusedIndex, max(0, totalFocusCount - 1)))
        }
        self.selectedSpec = selectedSpec
        refreshSelection()
        toggleRows.first { $0.key == "quitApps" }?.setValue(quitApps)
        toggleRows.first { $0.key == "reopenApps" }?.setValue(reopenApps)
        toggleRows.first { $0.key == "preventSleep" }?.setValue(preventSleep)
        setCurrentDisplay(currentDisplay)
        updateFocusAppearance()
        needsLayout = true
    }

    func setSelectedSpec(_ spec: String) {
        selectedSpec = spec
        refreshSelection()
    }

    func setCurrentDisplay(_ text: String) {
        let value = text.isEmpty ? "" : "Сейчас: \(text)"
        if currentLabel.stringValue != value { currentLabel.stringValue = value }
        needsLayout = true
    }

    private var totalFocusCount: Int { resolutionRows.count + toggleRows.count }

    private func refreshSelection() {
        for row in resolutionRows {
            row.isSelectedOption = row.choice.spec == selectedSpec
        }
    }

    // MARK: Фокус и клавиатура

    func focusFirst() {
        guard totalFocusCount > 0 else { return }
        setFocus(0, scroll: false)
    }

    private func setFocus(_ index: Int, scroll: Bool) {
        guard totalFocusCount > 0 else { return }
        let clamped = max(0, min(index, totalFocusCount - 1))
        focusedIndex = clamped
        updateFocusAppearance()
        if scroll {
            let view: NSView? = clamped < resolutionRows.count
                ? resolutionRows[clamped]
                : toggleRows[max(0, min(clamped - resolutionRows.count, toggleRows.count - 1))]
            if let view {
                revealRow(view)
            }
        }
    }

    private func updateFocusAppearance() {
        for (i, row) in resolutionRows.enumerated() { row.isFocusedRow = i == focusedIndex }
        for (j, row) in toggleRows.enumerated() { row.isFocusedRow = resolutionRows.count + j == focusedIndex }
    }

    private func resolutionClicked(_ index: Int) {
        guard index >= 0, index < resolutionRows.count else { return }
        setFocus(index, scroll: false)
        applyResolution(index)
    }

    private func handleToggleChange(key: String, value: Bool) {
        if let j = toggleRows.firstIndex(where: { $0.key == key }) {
            setFocus(resolutionRows.count + j, scroll: false)
        }
        onToggle?(key, value)
    }

    private func applyResolution(_ index: Int) {
        guard index >= 0, index < resolutionRows.count else { return }
        let spec = resolutionRows[index].choice.spec
        selectedSpec = spec
        refreshSelection()
        onSelectResolution?(spec)
    }

    private func activateFocused() {
        guard totalFocusCount > 0 else { return }
        if focusedIndex < resolutionRows.count {
            applyResolution(focusedIndex)
        } else {
            let j = focusedIndex - resolutionRows.count
            guard j >= 0, j < toggleRows.count else { return }
            let row = toggleRows[j]
            let newValue = !row.value
            row.setValue(newValue)
            row.onChange?(newValue)
        }
    }

    func handle(_ action: HubAction) {
        let resCount = resolutionRows.count
        let total = totalFocusCount
        guard total > 0 else { return }
        switch action {
        case .up:
            if focusedIndex < resCount {
                if focusedIndex - resColumns >= 0 {
                    setFocus(focusedIndex - resColumns, scroll: true)
                }
            } else if focusedIndex == resCount {
                if resCount > 0 { setFocus(resCount - 1, scroll: true) }
            } else {
                setFocus(focusedIndex - 1, scroll: true)
            }
        case .down:
            if focusedIndex < resCount {
                if focusedIndex + resColumns < resCount {
                    setFocus(focusedIndex + resColumns, scroll: true)
                } else if resCount < total {
                    setFocus(resCount, scroll: true)
                }
            } else if focusedIndex + 1 < total {
                setFocus(focusedIndex + 1, scroll: true)
            }
        case .left:
            if focusedIndex < resCount, focusedIndex % resColumns > 0 {
                setFocus(focusedIndex - 1, scroll: true)
            }
        case .right:
            if focusedIndex < resCount, focusedIndex % resColumns < resColumns - 1, focusedIndex + 1 < resCount {
                setFocus(focusedIndex + 1, scroll: true)
            }
        case .confirm:
            activateFocused()
        case .back, .toggleSection:
            break
        }
    }

    // MARK: Раскладка

    /// Прокручивает документ так, чтобы выбранная строка не уезжала под шапку
    /// и не тонула в нижнем fade-крае.
    private func revealRow(_ target: NSView) {
        let clip = scroll.contentView
        let viewportH = clip.bounds.height
        guard viewportH > 1 else { return }
        let top = HubLayout.topBarHeight + headerH
        let bottom = fadeBottomH
        let rect = target.frame.insetBy(dx: 0, dy: -8)
        var offset = clip.bounds.origin.y
        if rect.minY < offset + top {
            offset = rect.minY - top
        } else if rect.maxY > offset + viewportH - bottom {
            offset = rect.maxY - (viewportH - bottom)
        }
        let maxOffset = max(0, doc.frame.height - viewportH)
        offset = max(0, min(offset, maxOffset))
        if abs(offset - clip.bounds.origin.y) > 0.5 {
            clip.scroll(to: NSPoint(x: 0, y: floor(offset)))
            scroll.reflectScrolledClipView(clip)
        }
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        let h = bounds.height
        let headerY = HubLayout.topBarHeight
        let headerBottom = headerY + headerH
        let left = max(0, contentLeft)
        let contentRight = max(left + 200, w - HubLayout.libraryGutter)

        titleLabel.frame = NSRect(x: left + 4, y: headerY + 2, width: max(0, contentRight - left - 8), height: 32)
        subtitleLabel.frame = NSRect(x: left + 5, y: headerY + 37, width: max(0, contentRight - left - 10), height: 18)
        scrollHost.frame = bounds
        scroll.frame = scrollHost.bounds
        updateFadeMask(headerY: headerY, headerBottom: headerBottom, height: h)
        layoutDocument(width: scroll.contentSize.width, contentLeft: left, contentRight: contentRight,
                       contentTop: headerBottom + topFadeIn)
    }

    private func updateFadeMask(headerY: CGFloat, headerBottom: CGFloat, height: CGFloat) {
        let h = max(1, height)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fadeMask.frame = scrollHost.bounds
        // Слой перевёрнут вместе с вью: y=0 — верх, y=1 — низ.
        fadeMask.startPoint = CGPoint(x: 0.5, y: 0)
        fadeMask.endPoint = CGPoint(x: 0.5, y: 1)
        let topStart = max(0, min(h * 0.45, headerBottom)) / h
        let topEnd = max(topStart, min(h * 0.72, headerBottom + topFadeIn)) / h
        let bottom = max(0, min(h * 0.45, fadeBottomH)) / h
        fadeMask.colors = [
            NSColor.clear.cgColor,
            NSColor.clear.cgColor,
            NSColor.black.cgColor,
            NSColor.black.cgColor,
            NSColor.clear.cgColor
        ]
        fadeMask.locations = [
            0,
            NSNumber(value: Double(topStart)),
            NSNumber(value: Double(topEnd)),
            NSNumber(value: Double(1 - bottom)),
            1
        ]
        CATransaction.commit()
    }

    private func layoutDocument(width: CGFloat, contentLeft: CGFloat, contentRight: CGFloat, contentTop: CGFloat) {
        guard width > 10 else { return }
        let innerX: CGFloat = 4
        let panelX = contentLeft + innerX
        let panelW = max(200, contentRight - contentLeft - innerX * 2)
        let padX: CGFloat = 20
        let resCount = resolutionRows.count
        let top = contentTop

        // Панель «Разрешение экрана».
        resColumns = panelW >= 900 ? 3 : 2
        let rowH: CGFloat = 38
        let rowGap: CGFloat = 8
        let resRows = max(1, Int(ceil(Double(max(1, resCount)) / Double(resColumns))))
        let optionsY: CGFloat = 84
        let screenH = optionsY + CGFloat(resRows) * rowH + CGFloat(max(0, resRows - 1)) * rowGap + 16
        screenGlass.frame = NSRect(x: panelX, y: top, width: panelW, height: screenH)
        screenTitle.frame = NSRect(x: panelX + padX, y: top + 16, width: 240, height: 20)
        currentLabel.frame = NSRect(x: panelX + panelW - padX - 260, y: top + 17, width: 260, height: 18)
        screenSubtitle.frame = NSRect(x: panelX + padX, y: top + 40, width: panelW - padX * 2, height: 34)

        let rowW = floor((panelW - padX * 2 - rowGap * CGFloat(resColumns - 1)) / CGFloat(resColumns))
        for (i, row) in resolutionRows.enumerated() {
            let r = i / resColumns
            let c = i % resColumns
            row.frame = NSRect(x: panelX + padX + CGFloat(c) * (rowW + rowGap),
                               y: top + optionsY + CGFloat(r) * (rowH + rowGap),
                               width: rowW, height: rowH)
        }

        // Панель «Поведение».
        let behaviorY = top + screenH + 16
        let toggleH: CGFloat = 58
        let toggleGap: CGFloat = 6
        let toggleTop: CGFloat = 76
        let n = toggleRows.count
        let behaviorH = toggleTop + CGFloat(n) * toggleH + CGFloat(max(0, n - 1)) * toggleGap + 14
        behaviorGlass.frame = NSRect(x: panelX, y: behaviorY, width: panelW, height: behaviorH)
        behaviorTitle.frame = NSRect(x: panelX + padX, y: behaviorY + 16, width: 240, height: 20)
        behaviorSubtitle.frame = NSRect(x: panelX + padX, y: behaviorY + 40, width: panelW - padX * 2, height: 18)
        for (j, row) in toggleRows.enumerated() {
            row.frame = NSRect(x: panelX + padX,
                               y: behaviorY + toggleTop + CGFloat(j) * (toggleH + toggleGap),
                               width: panelW - padX * 2, height: toggleH)
        }

        let footerY = behaviorY + behaviorH + 12
        footerHint.frame = NSRect(x: panelX + padX, y: footerY, width: panelW - padX * 2, height: 18)
        let docH = max(scroll.contentSize.height, footerY + 18 + fadeBottomH)
        if abs(doc.frame.height - docH) > 0.5 || abs(doc.frame.width - width) > 0.5 {
            doc.frame = NSRect(x: 0, y: 0, width: width, height: docH)
        }
    }
}
