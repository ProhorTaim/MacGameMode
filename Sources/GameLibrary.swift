import Foundation

// MARK: - Каталог игр: поиск установленных игр и разбор запроса «какую игру запустить»

struct GameEntry: Codable, Hashable {
    var name: String
    var path: String
    var bundleID: String
    var isLauncher: Bool
}

enum GameLibrary {

    // MARK: Info.plist и признаки игры

    static func infoPlist(atApp url: URL) -> [String: Any]? {
        let p = url.appendingPathComponent("Contents/Info.plist").path
        guard let data = FileManager.default.contents(atPath: p),
              let obj = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)
        else { return nil }
        return obj as? [String: Any]
    }

    private static func exists(_ url: URL, _ sub: String) -> Bool {
        FileManager.default.fileExists(atPath: url.appendingPathComponent(sub).path)
    }

    /// CFBundleExecutable — скрипт-обёртка (Heroic, steam://, CrossOver и т.п.), а не бинарник.
    static func isExecutableScript(atApp url: URL, info: [String: Any]? = nil) -> Bool {
        let info = info ?? infoPlist(atApp: url) ?? [:]
        guard let exec = info["CFBundleExecutable"] as? String, !exec.isEmpty else { return false }
        let execURL = url.appendingPathComponent("Contents/MacOS/\(exec)")
        guard let fh = try? FileHandle(forReadingFrom: execURL) else { return false }
        defer { try? fh.close() }
        let data = (try? fh.read(upToCount: 2)) ?? nil
        return data == Data([0x23, 0x21]) // "#!"
    }

    static let launcherBundlePrefixes = [
        "com.valvesoftware.steam",
        "com.epicgames",
        "io.playcover.playcover",
        "com.codeweavers.crossover",
        "com.heroicgameslauncher",
        "ru.turikhay.tlauncher"
    ]

    static let launcherNameHints = ["steam", "epic games", "playcover", "crossover", "heroic", "legacy launcher", "launcher"]

    static func looksLikeLauncher(bundleID: String, name: String, isScript: Bool) -> Bool {
        if isScript { return true }
        let id = bundleID.lowercased()
        if launcherBundlePrefixes.contains(where: { id.hasPrefix($0) }) { return true }
        let n = name.lowercased()
        return launcherNameHints.contains { n.contains($0) }
    }

    /// Эвристика «это игра» для приложений из /Applications и ~/Applications.
    static func isGameBundle(_ url: URL) -> Bool {
        guard let info = infoPlist(atApp: url) else { return false }
        let bundleID = (info["CFBundleIdentifier"] as? String) ?? ""
        let lowerID = bundleID.lowercased()
        if lowerID == "local.gamemode.agent" || lowerID == "com.apple.finder" { return false }
        // Не игры, хотя и обёрнуты в скрипты/лаунчеры.
        if lowerID == "com.codeweavers.crossover" || lowerID.contains("ungoogled-chromium") { return false }

        // 1. Категория App Store.
        let category = ((info["LSApplicationCategoryType"] as? String) ?? "").lowercased()
        if category.contains("games") { return true }
        // 2. Идентификатор пакета: com.egregoria.game, unity.Spiderling Games.Besiege и т.п.
        if lowerID.contains("game") { return true }
        // 3. Wineskin / Kegworks-порты (Little Kitty, Teardown и т.п.).
        if exists(url, "Contents/Wineskin.app") || exists(url, "Contents/SharedSupport/wine") || exists(url, "Contents/Resources/Wineskin.app") { return true }
        if let exec = info["CFBundleExecutable"] as? String, exec == "wineskinlauncher" { return true }
        // 4. Unity-игры.
        if exists(url, "Contents/Frameworks/UnityPlayer.dylib")
            || exists(url, "Contents/Frameworks/UnityFramework.framework")
            || exists(url, "Contents/Frameworks/MonoEmbedRuntime") { return true }
        // 5. Steam-игры (steam_appid.txt рядом с бинарником).
        if exists(url, "Contents/MacOS/steam_appid.txt") || exists(url, "Contents/Resources/steam_appid.txt") { return true }
        // 6. Веб-обёртки игр (Resources/game/index.html и т.п.).
        if exists(url, "Contents/Resources/game") { return true }
        // 7. Скриптовые обёртки-ярлыки (Heroic, steam://, CrossOver).
        if isExecutableScript(atApp: url, info: info) { return true }
        // 8. Известные лаунчеры.
        let name = url.deletingPathExtension().lastPathComponent
        if looksLikeLauncher(bundleID: bundleID, name: name, isScript: false) { return true }
        return false
    }

    static func displayName(forApp url: URL, info: [String: Any]? = nil) -> String {
        let info = info ?? infoPlist(atApp: url) ?? [:]
        if let n = info["CFBundleDisplayName"] as? String, !n.isEmpty { return n }
        // Как в Finder: имя файла .app (CFBundleName часто совпадает с именем бинарника вроде build_osx).
        let base = url.deletingPathExtension().lastPathComponent
        if !base.isEmpty { return base }
        if let n = info["CFBundleName"] as? String, !n.isEmpty { return n }
        return url.lastPathComponent
    }

    static func isLauncherApp(path: String) -> Bool {
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath).standardizedFileURL
        let info = infoPlist(atApp: url)
        let bid = (info?["CFBundleIdentifier"] as? String) ?? ""
        let script = isExecutableScript(atApp: url, info: info)
        let name = displayName(forApp: url, info: info)
        return looksLikeLauncher(bundleID: bid, name: name, isScript: script)
    }

    // MARK: Запись о найденной игре

    static func makeEntry(url: URL, forced: Bool, nameOverride: String? = nil) -> GameEntry? {
        let fm = FileManager.default
        let std = url.standardizedFileURL.resolvingSymlinksInPath()
        let path = std.path
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else { return nil }
        guard let info = infoPlist(atApp: std) else { return nil }
        let bid = (info["CFBundleIdentifier"] as? String) ?? ""
        if bid == "local.gamemode.agent" { return nil }
        if !forced && !isGameBundle(std) { return nil }

        let name = nameOverride ?? displayName(forApp: std, info: info)
        let lower = name.lowercased()
        for bad in ["удалить", "uninstall", "деинстал", "support center", "remove "] where lower.contains(bad) {
            return nil
        }
        let script = isExecutableScript(atApp: std, info: info)
        let launcher = looksLikeLauncher(bundleID: bid, name: name, isScript: script)
        return GameEntry(name: name, path: path, bundleID: bid, isLauncher: launcher)
    }

    // MARK: Сканирование

    static func scanApps(in root: URL, maxDepth: Int, force: Bool, depth: Int = 0, into found: inout [String: GameEntry]) {
        guard depth <= maxDepth else { return }
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) else { return }

        for item in items {
            let name = item.lastPathComponent
            if name.hasPrefix(".") { continue }
            if name.lowercased().hasSuffix(".app") {
                if item.path.contains("DoNotShip") || item.path.contains("DebugInformation") { continue }
                if let entry = makeEntry(url: item, forced: force) {
                    found[entry.path] = entry
                }
                continue
            }
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: item.path, isDirectory: &isDir) else { continue }
            if !isDir.boolValue {
                // Алиас на приложение в корне папки (например, /Applications/Cyberpunk2077 → /Volumes/…/Cyberpunk2077.app).
                if depth == 0, let target = try? URL(resolvingAliasFileAt: item, options: [.withoutUI]) {
                    let t = target.standardizedFileURL
                    if t.pathExtension.lowercased() == "app", let entry = makeEntry(url: t, forced: true, nameOverride: name) {
                        found[entry.path] = entry
                    }
                }
                continue
            }
            let values = try? item.resourceValues(forKeys: [.isSymbolicLinkKey])
            if values?.isSymbolicLink == true { continue }
            scanApps(in: item, maxDepth: maxDepth, force: force, depth: depth + 1, into: &found)
        }
    }

    private static func steamLibraryPaths() -> [String] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let steamRoot = home.appendingPathComponent("Library/Application Support/Steam")
        var libs = [steamRoot.appendingPathComponent("steamapps/common").path]
        let vdf = steamRoot.appendingPathComponent("steamapps/libraryfolders.vdf").path
        if let text = try? String(contentsOfFile: vdf, encoding: .utf8) {
            for line in text.split(separator: "\n") {
                let t = line.trimmingCharacters(in: .whitespaces)
                let parts = t.components(separatedBy: "\"")
                if parts.count >= 4, parts[1].lowercased() == "path", !parts[3].isEmpty {
                    libs.append(parts[3] + "/steamapps/common")
                }
            }
        }
        return libs
    }

    /// Все найденные игры: /Applications и ~/Applications (по эвристике), Steam,
    /// Epic, CrossOver-ярлыки, внешние тома, PlayCover-контейнер и доп. папки из конфига.
    static func discoveredGames(extraFolders: [String] = []) -> [GameEntry] {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        var found: [String: GameEntry] = [:]

        scanApps(in: URL(fileURLWithPath: "/Applications"), maxDepth: 1, force: false, into: &found)
        scanApps(in: home.appendingPathComponent("Applications"), maxDepth: 1, force: false, into: &found)
        // CrossOver-ярлыки игр (папка содержит только игры/обёртки).
        scanApps(in: home.appendingPathComponent("Applications/CrossOver"), maxDepth: 2, force: true, into: &found)
        // Steam.
        for lib in steamLibraryPaths() {
            scanApps(in: URL(fileURLWithPath: lib), maxDepth: 3, force: true, into: &found)
        }
        // Epic Games.
        scanApps(in: URL(fileURLWithPath: "/Users/Shared/Epic Games"), maxDepth: 3, force: true, into: &found)
        // Внешние тома (/Volumes/...) автоматически не сканируем: первое обращение к съёмному
        // тому вызывает системный запрос «доступ к файлам на съёмном томе» и вешает лаунчер.
        // Нужные папки на внешних дисках пользователь добавляет в gameFolders в config.json
        // (или выбирает .app вручную кнопкой «Выбрать другую игру…»).
        for folder in extraFolders where !folder.isEmpty {
            let expanded = (folder as NSString).expandingTildeInPath
            scanApps(in: URL(fileURLWithPath: expanded), maxDepth: 2, force: true, into: &found)
        }
        return found.values.sorted {
            let r = $0.name.localizedCaseInsensitiveCompare($1.name)
            return r == .orderedSame ? $0.path < $1.path : r == .orderedAscending
        }
    }

    /// Находит игру по пути к .app или по названию / bundle id.
    /// Возвращает либо единственное совпадение, либо список неоднозначных вариантов.
    static func findGame(_ query: String, extraFolders: [String] = []) -> (entry: GameEntry?, ambiguous: [GameEntry]) {
        let fm = FileManager.default
        let expanded = (query as NSString).expandingTildeInPath
        var isDir: ObjCBool = false
        if fm.fileExists(atPath: expanded, isDirectory: &isDir), isDir.boolValue, expanded.lowercased().hasSuffix(".app") {
            if let e = makeEntry(url: URL(fileURLWithPath: expanded), forced: true) { return (e, []) }
        }

        let all = discoveredGames(extraFolders: extraFolders)
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let qBase = q.hasSuffix(".app") ? String(q.dropLast(4)) : q

        func exact(_ e: GameEntry) -> Bool {
            let base = URL(fileURLWithPath: e.path).deletingPathExtension().lastPathComponent.lowercased()
            return e.name.lowercased() == q || e.name.lowercased() == qBase
                || base == qBase
                || (!e.bundleID.isEmpty && e.bundleID.lowercased() == q)
                || e.path.lowercased() == q
        }
        let exactMatches = all.filter(exact)
        if exactMatches.count == 1 { return (exactMatches[0], []) }
        if exactMatches.count > 1 { return (nil, exactMatches) }

        let partial = all.filter {
            $0.name.lowercased().contains(qBase)
                || (!$0.bundleID.isEmpty && $0.bundleID.lowercased().contains(qBase))
        }
        if partial.count == 1 { return (partial[0], []) }
        return (nil, partial)
    }
}
