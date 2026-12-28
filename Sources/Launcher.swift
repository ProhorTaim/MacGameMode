import AppKit
import UniformTypeIdentifiers

// MARK: - Окно-лаунчер: выбор установленной игры

final class GameCellView: NSTableCellView {
    private let iconView = NSImageView()
    private let nameLabel = NSTextField(labelWithString: "")
    private let pathLabel = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.translatesAutoresizingMaskIntoConstraints = false

        nameLabel.font = NSFont.systemFont(ofSize: 13, weight: .medium)
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.maximumNumberOfLines = 1
        nameLabel.translatesAutoresizingMaskIntoConstraints = false

        pathLabel.font = NSFont.systemFont(ofSize: 10.5)
        pathLabel.textColor = .secondaryLabelColor
        pathLabel.lineBreakMode = .byTruncatingMiddle
        pathLabel.maximumNumberOfLines = 1
        pathLabel.translatesAutoresizingMaskIntoConstraints = false

        addSubview(iconView)
        addSubview(nameLabel)
        addSubview(pathLabel)
        imageView = iconView
        textField = nameLabel

        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 32),
            iconView.heightAnchor.constraint(equalToConstant: 32),
            nameLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 10),
            nameLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -10),
            nameLabel.topAnchor.constraint(equalTo: topAnchor, constant: 5),
            pathLabel.leadingAnchor.constraint(equalTo: nameLabel.leadingAnchor),
            pathLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -10),
            pathLabel.topAnchor.constraint(equalTo: nameLabel.bottomAnchor, constant: 1),
            pathLabel.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -5)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(name: String, path: String, icon: NSImage) {
        iconView.image = icon
        nameLabel.stringValue = name
        pathLabel.stringValue = path
    }
}

final class LauncherWindowController: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSWindowDelegate {
    private var window: NSWindow?
    private let tableView = NSTableView()
    private let subtitleLabel = NSTextField(wrappingLabelWithString: "")
    private let launchButton = NSButton(title: "Запустить игру", target: nil, action: nil)
    private let browseButton = NSButton(title: "Выбрать другую игру…", target: nil, action: nil)
    private let refreshButton = NSButton(title: "Обновить", target: nil, action: nil)
    private let cancelButton = NSButton(title: "Отмена", target: nil, action: nil)
    private let resolutionLabel = NSTextField(labelWithString: "Разрешение экрана:")
    private let resolutionPopup = NSPopUpButton()
    private var displayChoices: [DisplayModeChoice] = []
    private var games: [GameEntry] = []
    private var iconCache: [String: NSImage] = [:]
    private var loading = false

    /// Дополнительные папки с играми из конфига.
    var extraFolders: () -> [String] = { [] }
    /// Доступные разрешения экрана для выпадающего списка.
    var displayModeChoices: () -> [DisplayModeChoice] = { [] }
    /// Текущее выбранное разрешение (значение `displayMode` из config.json).
    var currentDisplayMode: () -> String = { "lowest" }
    /// Пользователь выбрал разрешение в списке.
    var onDisplayModeChange: ((String) -> Void)?
    /// Пользователь выбрал игру.
    var onLaunch: ((PlayCommand) -> Void)?

    // MARK: Показ / закрытие

    func show() {
        if window == nil { window = buildWindow() }
        guard let w = window else { return }
        reloadResolutionPopup()
        refreshGames()
        w.center()
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func close() {
        window?.close()
    }

    // MARK: Построение окна

    private func buildWindow() -> NSWindow {
        let w = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 580, height: 505),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        w.title = "GameMode — запуск игры"
        w.minSize = NSSize(width: 480, height: 360)
        w.isReleasedWhenClosed = false
        w.delegate = self

        let content = NSView(frame: NSRect(x: 0, y: 0, width: 580, height: 505))
        w.contentView = content

        let titleLabel = NSTextField(labelWithString: "Выберите игру")
        titleLabel.font = NSFont.systemFont(ofSize: 17, weight: .semibold)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        subtitleLabel.font = NSFont.systemFont(ofSize: 12)
        subtitleLabel.textColor = .secondaryLabelColor
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        subtitleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("game"))
        column.resizingMask = .autoresizingMask
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.rowHeight = 46
        tableView.intercellSpacing = NSSize(width: 0, height: 2)
        tableView.backgroundColor = .clear
        tableView.allowsEmptySelection = true
        tableView.allowsMultipleSelection = false
        tableView.selectionHighlightStyle = .regular
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.doubleAction = #selector(rowDoubleClicked)

        let scroll = NSScrollView()
        scroll.documentView = tableView
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .bezelBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false

        browseButton.target = self
        browseButton.action = #selector(browsePressed)
        refreshButton.target = self
        refreshButton.action = #selector(refreshPressed)
        cancelButton.target = self
        cancelButton.action = #selector(cancelPressed)
        cancelButton.keyEquivalent = "\u{1b}"
        launchButton.target = self
        launchButton.action = #selector(launchPressed)
        launchButton.keyEquivalent = "\r"
        launchButton.isEnabled = false

        resolutionLabel.font = NSFont.systemFont(ofSize: 12)
        resolutionLabel.textColor = .secondaryLabelColor
        resolutionLabel.translatesAutoresizingMaskIntoConstraints = false
        resolutionLabel.setContentHuggingPriority(.required, for: .horizontal)
        resolutionLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        resolutionPopup.target = self
        resolutionPopup.action = #selector(resolutionChanged)
        resolutionPopup.translatesAutoresizingMaskIntoConstraints = false
        resolutionPopup.setContentHuggingPriority(.defaultLow, for: .horizontal)
        resolutionPopup.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        resolutionPopup.toolTip = "Разрешение дисплея, в котором откроется игра. После выхода из режима вернётся текущее разрешение системы."

        let spacer = NSView()
        spacer.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        spacer.setContentCompressionResistancePriority(NSLayoutConstraint.Priority(1), for: .horizontal)
        let buttons = NSStackView(views: [browseButton, refreshButton, spacer, cancelButton, launchButton])
        buttons.orientation = .horizontal
        buttons.spacing = 8
        buttons.translatesAutoresizingMaskIntoConstraints = false

        content.addSubview(titleLabel)
        content.addSubview(subtitleLabel)
        content.addSubview(scroll)
        content.addSubview(resolutionLabel)
        content.addSubview(resolutionPopup)
        content.addSubview(buttons)

        NSLayoutConstraint.activate([
            titleLabel.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: content.trailingAnchor, constant: -20),
            titleLabel.topAnchor.constraint(equalTo: content.topAnchor, constant: 18),

            subtitleLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            subtitleLabel.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 4),

            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            scroll.topAnchor.constraint(equalTo: subtitleLabel.bottomAnchor, constant: 12),
            scroll.bottomAnchor.constraint(equalTo: resolutionPopup.topAnchor, constant: -12),

            resolutionLabel.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            resolutionLabel.centerYAnchor.constraint(equalTo: resolutionPopup.centerYAnchor),
            resolutionPopup.leadingAnchor.constraint(equalTo: resolutionLabel.trailingAnchor, constant: 8),
            resolutionPopup.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            resolutionPopup.bottomAnchor.constraint(equalTo: buttons.topAnchor, constant: -12),

            buttons.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            buttons.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            buttons.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -16)
        ])
        return w
    }

    // MARK: Разрешение экрана

    private func reloadResolutionPopup() {
        var choices = displayModeChoices()
        let current = currentDisplayMode()
        if !current.isEmpty, !choices.contains(where: { $0.spec == current }) {
            choices.append(DisplayModeChoice(spec: current, title: "\(current) — недоступно на этом дисплее"))
        }
        displayChoices = choices
        resolutionPopup.removeAllItems()
        for choice in choices {
            resolutionPopup.addItem(withTitle: choice.title)
        }
        if let index = choices.firstIndex(where: { $0.spec == current }) {
            resolutionPopup.selectItem(at: index)
        } else if !choices.isEmpty {
            resolutionPopup.selectItem(at: 0)
        }
        resolutionPopup.isEnabled = !choices.isEmpty
    }

    @objc private func resolutionChanged() {
        let index = resolutionPopup.indexOfSelectedItem
        guard index >= 0, index < displayChoices.count else { return }
        onDisplayModeChange?(displayChoices[index].spec)
    }

    // MARK: Список игр

    @objc private func refreshPressed() { refreshGames() }

    private func refreshGames() {
        if loading { return }
        loading = true
        refreshButton.isEnabled = false
        subtitleLabel.stringValue = "Ищу установленные игры…"
        let folders = extraFolders()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let found = GameLibrary.discoveredGames(extraFolders: folders)
            DispatchQueue.main.async {
                guard let self else { return }
                self.loading = false
                self.refreshButton.isEnabled = true
                self.games = found
                self.tableView.reloadData()
                self.tableView.deselectAll(nil)
                self.launchButton.isEnabled = false
                self.updateSubtitle()
            }
        }
    }

    private func updateSubtitle() {
        if games.isEmpty {
            subtitleLabel.stringValue = "Игры не найдены. Нажмите «Выбрать другую игру…» и укажите .app вручную."
        } else {
            subtitleLabel.stringValue = "Игровой режим включится сам, а после выхода из игры откроется игровой хаб. Найдено игр: \(games.count)."
        }
    }

    private func icon(for entry: GameEntry) -> NSImage {
        if let cached = iconCache[entry.path] { return cached }
        let img = NSWorkspace.shared.icon(forFile: entry.path)
        img.size = NSSize(width: 32, height: 32)
        iconCache[entry.path] = img
        return img
    }

    // MARK: NSTableViewDataSource / NSTableViewDelegate

    func numberOfRows(in tableView: NSTableView) -> Int { games.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row >= 0, row < games.count else { return nil }
        let entry = games[row]
        let id = NSUserInterfaceItemIdentifier("GameCell")
        let cell: GameCellView
        if let reused = tableView.makeView(withIdentifier: id, owner: self) as? GameCellView {
            cell = reused
        } else {
            cell = GameCellView()
            cell.identifier = id
        }
        cell.configure(name: entry.name, path: entry.path, icon: icon(for: entry))
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        let row = tableView.selectedRow
        launchButton.isEnabled = row >= 0 && row < games.count
    }

    // MARK: Действия

    @objc private func launchPressed() {
        let row = tableView.selectedRow
        guard row >= 0, row < games.count else { return }
        launch(games[row])
    }

    @objc private func rowDoubleClicked() {
        let row = tableView.clickedRow
        guard row >= 0, row < games.count else { return }
        launch(games[row])
    }

    private func launch(_ entry: GameEntry) {
        let cmd = PlayCommand(action: "play", path: entry.path, name: entry.name, args: nil)
        close()
        onLaunch?(cmd)
    }

    @objc private func cancelPressed() { close() }

    @objc private func browsePressed() {
        guard let w = window else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.treatsFilePackagesAsDirectories = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = "Выбрать"
        panel.message = "Выберите приложение игры (.app)"
        panel.beginSheetModal(for: w) { [weak self] response in
            guard let self, response == .OK, let url = panel.url else { return }
            let std = url.standardizedFileURL.resolvingSymlinksInPath()
            let name = GameLibrary.displayName(forApp: std)
            let entry = GameLibrary.makeEntry(url: std, forced: true)
                ?? GameEntry(name: name, path: std.path, bundleID: "", isLauncher: GameLibrary.isLauncherApp(path: std.path))
            self.launch(entry)
        }
    }
}
