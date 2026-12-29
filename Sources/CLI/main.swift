import AppKit

let engine = GameModeEngine.shared
let agentBundleID = "local.gamemode.agent"

func appBundleURL() -> URL? {
    let exe = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
    let up3 = exe.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    var candidates: [URL] = []
    if up3.pathExtension == "app" { candidates.append(up3) }
    let home = URL(fileURLWithPath: NSHomeDirectory())
    candidates.append(home.appendingPathComponent("Applications/GameMode.app"))
    candidates.append(URL(fileURLWithPath: "/Applications/GameMode.app"))
    for candidate in candidates where FileManager.default.fileExists(atPath: candidate.appendingPathComponent("Contents/Info.plist").path) {
        return candidate
    }
    return nil
}

func runningApp() -> NSRunningApplication? {
    NSRunningApplication.runningApplications(withBundleIdentifier: agentBundleID).first { !$0.isTerminated }
}

func waitUntil(_ timeout: TimeInterval, _ condition: () -> Bool) -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if condition() { return true }
        usleep(80_000)
    }
    return condition()
}

func launchApp(arguments: [String]) -> Bool {
    guard let app = appBundleURL() else {
        print("Ошибка: не найден GameMode.app. Переустановите проект через install.sh.")
        return false
    }
    let r = engine.run("/usr/bin/open", ["-n", app.path, "--args"] + arguments)
    if r.status != 0 {
        print("Не удалось запустить \(app.path): \(r.err)")
        return false
    }
    return true
}

func isEntered() -> Bool {
    guard let state = engine.loadState() else { return false }
    return state.active && state.phase == "active"
}

func normalizePath(_ p: String) -> String {
    URL(fileURLWithPath: (p as NSString).expandingTildeInPath).standardizedFileURL.resolvingSymlinksInPath().path
}

func writeJSON<T: Encodable>(_ value: T) {
    let encoder = JSONEncoder()
    if let data = try? encoder.encode(value), let text = String(data: data, encoding: .utf8) {
        engine.writeCommand(text)
    }
}

func printEnterSummary(_ state: GameModeState) {
    print("  Освобождено (оценка): ~\(state.freedEstimateMB) МБ")
    if state.displaySwitched {
        print("  Дисплей: \(state.displayModeApplied ?? "понижен") (исходный: \(state.displayModeOriginal?.summary ?? "?"))")
    }
    print("  Заморожено агентов: \(state.frozen.count) · убито расширений: \(state.extensionsKilled) · фоновых агентов и XPC-помощников: \(state.killedAgents.count) · закрыто приложений: \(state.quitApps.count) · прожорливых: \(state.topHogs.count)")
}

// MARK: Команды

func cmdOn() -> Int32 {
    if let state = engine.loadState(), isEntered() {
        print("Игровой режим уже включён (освобождено ~\(state.freedEstimateMB) МБ).")
        return 0
    }
    if runningApp() != nil {
        engine.writeCommand("enter")
    } else if !launchApp(arguments: ["--enter"]) {
        return 1
    }
    guard waitUntil(30, isEntered), let state = engine.loadState() else {
        print("Не удалось дождаться включения игрового режима.")
        print("Лог: \(engine.logURL.path)")
        return 1
    }
    print("Игровой режим включён.")
    printEnterSummary(state)
    print("  Выход: ⌃⌥⌘G, кнопка «Выйти» в хабе или команда `gamemode off`.")
    return 0
}

func cmdGames() -> Int32 {
    let config = engine.loadConfig()
    let games = GameLibrary.discoveredGames(extraFolders: config.gameFolders)
    if games.isEmpty {
        print("Игры не найдены. Добавьте папки с играми в gameFolders в config.json или запустите `gamemode launcher` и укажите .app вручную.")
        return 1
    }
    print("Найденные игры (\(games.count)):")
    for g in games {
        print("  • \(g.name) — \(g.path)\(g.isLauncher ? "  [лаунчер/обёртка]" : "")")
    }
    print("\nЗапуск: gamemode play \"<название или путь к .app>\" [-- аргументы игры]")
    return 0
}

func cmdLauncher() -> Int32 {
    if runningApp() != nil {
        writeJSON(PlayCommand(action: "launcher"))
    } else if !launchApp(arguments: ["--launcher"]) {
        return 1
    }
    print("Окно выбора игры открыто (значок GameMode в строке меню → «Запустить игру…»).")
    return 0
}

func cmdPlay(_ argv: [String]) -> Int32 {
    guard let first = argv.first, !first.isEmpty, first != "--" else {
        print("Использование: gamemode play <название игры | путь к .app> [-- аргументы игры]")
        print("Список найденных игр: gamemode games")
        return 2
    }
    var gameArgs: [String] = []
    if let sep = argv.firstIndex(of: "--") {
        gameArgs = Array(argv[(sep + 1)...])
    }

    let config = engine.loadConfig()
    let found = GameLibrary.findGame(first, extraFolders: config.gameFolders)
    guard let entry = found.entry else {
        if found.ambiguous.count > 1 {
            print("Найдено несколько игр по запросу «\(first)»:")
            for g in found.ambiguous { print("  • \(g.name) — \(g.path)") }
            print("Уточните название или укажите путь к .app.")
            return 2
        }
        print("Игра «\(first)» не найдена. Список найденных: gamemode games (или укажите путь к .app).")
        return 1
    }

    let req = PlayCommand(action: "play", path: entry.path, name: entry.name, args: gameArgs.isEmpty ? nil : gameArgs)
    let agentWasRunning = runningApp() != nil
    if agentWasRunning {
        writeJSON(req)
    } else {
        let args = ["--play", entry.path] + (gameArgs.isEmpty ? [] : ["--"] + gameArgs)
        print("Запускаю агент GameMode и игру «\(entry.name)»…")
        if !launchApp(arguments: args) { return 1 }
    }

    let start = Date()
    let deadline = start.addingTimeInterval(40)
    while Date() < deadline {
        if let state = engine.loadState() {
            if state.active && state.phase == "active" {
                if state.gamePath == entry.path, let pid = state.gamePid {
                    print("Игровой режим включён, игра запущена: \(entry.name)")
                    printEnterSummary(state)
                    if pid > 0 {
                        print("  Игра: \(entry.name) (pid \(pid))")
                        print("  После выхода из игры откроется игровой хаб — режим останется включённым. Выйти: ⌃⌥⌘G, кнопка «Выйти» в хабе или `gamemode off`.")
                    } else {
                        print("  Обёртка/лаунчер «\(entry.name)» уже завершилась (pid неизвестен).")
                        print("  Если игра запустилась через неё — режим останется включённым с игровым хабом; выйти: ⌃⌥⌘G, кнопка «Выйти» в хабе или `gamemode off`.")
                    }
                    return 0
                }
            } else if !state.active {
                break
            }
        } else if Date().timeIntervalSince(start) > 4.0 {
            break
        }
        usleep(100_000)
    }
    print("Не удалось запустить игру «\(entry.name)» в игровом режиме.")
    print("Последние строки лога: \(engine.logURL.path) (gamemode log)")
    return 1
}

func cmdOff() -> Int32 {
    guard let state = engine.loadState(), state.active else {
        print("Игровой режим уже выключен.")
        return 0
    }
    if runningApp() != nil {
        engine.writeCommand("exit")
        let done = waitUntil(45) { engine.loadState()?.active != true }
        if done {
            print("Игровой режим выключен, система восстановлена.")
            return 0
        }
        print("Агент GameMode запущен, но не ответил за 45 с.")
        print("Состояние сохранено: \(engine.stateURL.path)")
        print("Можно завершить агент (pkill -9 -x GameMode) и повторить `gamemode off` — тогда CLI восстановит систему сам.")
        return 1
    }
    let ok = engine.exit(reason: "cli")
    if ok {
        print("Игровой режим выключен, система восстановлена (агент не был запущен — восстановил CLI).")
        return 0
    }
    print("Нечего восстанавливать.")
    return 0
}

func cmdToggle() -> Int32 {
    if isEntered() { return cmdOff() } else { return cmdOn() }
}

func cmdHud() -> Int32 {
    guard let state = engine.loadState(), state.active, runningApp() != nil else {
        print("HUD доступен только в активном игровом режиме (сначала `gamemode on`).")
        return 1
    }
    engine.writeCommand("hud")
    print("HUD показан (как по ⌃⌥⌘H). Повторно — свернуть пилюлю и вернуть фокус игре.")
    return 0
}

func cmdStatus() -> Int32 {
    guard let state = engine.loadState(), state.active else {
        print("Игровой режим: выключен")
        return 0
    }
    print("Игровой режим: ВКЛЮЧЁН (фаза: \(state.phase))")
    print("  Освобождено (оценка): ~\(state.freedEstimateMB) МБ")
    if state.displaySwitched {
        print("  Дисплей: \(state.displayModeApplied ?? "понижен") (исходный: \(state.displayModeOriginal?.summary ?? "?"))")
    }
    if let gameName = state.gameName {
        var line = "  Игра: \(gameName)"
        if let pid = state.gamePid, pid > 0 { line += " (pid \(pid))" }
        if state.gameAutoExit == true {
            line += " — после завершения игры откроется игровой хаб"
        } else if state.gameAutoExit == false {
            line += " — процесс игры завершился, ожидается возврат в хаб"
        }
        print(line)
    }
    print("  Замороженные агенты (\(state.frozen.count)):")
    for item in state.frozen {
        print("    • \(item.title) [\(item.label)] — pid \(item.pid), \(item.rssAfterKB / 1024) МБ (было \(item.rssBeforeKB / 1024) МБ)")
    }
    print("  Убито расширений виджетов/обоев: \(state.extensionsKilled)")
    print("  Убито фоновых агентов и XPC-помощников: \(state.killedAgents.count)")
    if !state.topHogs.isEmpty {
        let hogMB = state.topHogs.reduce(0) { $0 + $1.rssKB } / 1024
        print("  Добито самых прожорливых (\(state.topHogs.count), ~\(hogMB) МБ): " + state.topHogs.map { "\($0.name) (~\($0.rssKB / 1024) МБ)" }.joined(separator: ", "))
        if state.hogsRekilled > 0 {
            print("  Повторно добито watchdog'ом (вернулись и снова набрали память): \(state.hogsRekilled)")
        }
    }
    if !state.quitApps.isEmpty {
        print("  Закрытые приложения (\(state.quitApps.count)): \(state.quitApps.map { $0.name }.joined(separator: ", "))")
        print("  Открыть их обратно при выходе: \(state.reopenApps ? "да" : "нет")")
    }
    if runningApp() == nil {
        print("  ⚠️ Агент GameMode не запущен, но состояние активно. Выполните `gamemode off`, чтобы восстановить систему.")
    }
    return 0
}

func cmdLog() -> Int32 {
    guard let text = try? String(contentsOf: engine.logURL, encoding: .utf8) else {
        print("Лог пока пуст: \(engine.logURL.path)")
        return 0
    }
    let lines = text.split(separator: "\n", omittingEmptySubsequences: true)
    print(lines.suffix(40).joined(separator: "\n"))
    print("\nПолный лог: \(engine.logURL.path)")
    return 0
}

func printHelp() {
    print("""
    gamemode — игровой режим для macOS (GameMode.app)

    Использование:
      gamemode play <игра>   включить режим, запустить игру; после её выхода откроется игровой хаб
      gamemode games         список найденных игр (Steam, Epic, CrossOver, /Applications, ~/Applications…)
      gamemode launcher      открыть окно выбора игры
      gamemode on            включить игровой режим (запустит агент, если нужно)
      gamemode off           выключить и всё вернуть (работает, даже если агент упал)
      gamemode toggle        переключить
      gamemode hud           показать/свернуть пилюлю HUD и освободить курсор (как ⌃⌥⌘H)
      gamemode status        что сейчас заморожено/закрыто и сколько освобождено
      gamemode log           последние строки лога
      gamemode help          эта справка

    Запуск игры:
      gamemode play "GTA V"            по названию из `gamemode games`
      gamemode play "/Applications/GTA V.app"
      gamemode play "Игра" -- -windowed  передать аргументы игре
      Можно запускать и уже открытую игру — режим не закроет её и останется включённым
      после её завершения, вернувшись в игровой хаб.
      В строке меню: значок геймпада → «Запустить игру…».

    Игровой хаб MacGameMode:
      В активном режиме вместо рабочего стола открывается полноэкранный хаб: библиотека игр
      (стрелки и Enter, мышь или геймпад), настройки (разрешение экрана, поведение режима)
      и кнопка «Выйти». При запуске игры из хаба показывается экран загрузки, затем хаб
      уступает место игре; после её выхода снова открывается хаб. Режим при этом остаётся
      включённым — выйти можно кнопкой «Выйти», клавишами ⌃⌥⌘G / ⌘Q в хабе или `gamemode off`.

    Горячие клавиши:
      ⌃⌥⌘G (Control + Option + Command + G) — вход/выход;
      ⌃⌥⌘H (Control + Option + Command + H) — развернуть пилюлю HUD поверх всех окон
             (включая полноэкранную игру) и освободить захваченный курсор; повторное
             нажатие сворачивает пилюлю и возвращает фокус игре.
    В активном режиме HUD сворачивается в индикатор справа сверху: клик по нему открывает
    меню с кнопкой «Выйти» и стрелкой — по ней раскрываются регуляторы яркости и громкости.
    Аппаратные клавиши яркости, громкости и Mute (F1–F3, медиа-клавиши) в игровом режиме
    перехватываются GameMode: меняют уровень и показывают свой OSD внизу экрана. Для этого
    нужно разрешение на управление Mac (Accessibility):
      • macOS 27 и новее: Системные настройки → Конфиденциальность и безопасность →
        Обход защиты системы и приложений (System & App Protection Override) → «+» → GameMode →
        включите «Управление всем Mac и всеми приложениями» (Control your entire Mac and all apps)
        / «Разрешить» и подтвердите паролем или Touch ID;
        раздел «Универсальный доступ» (Accessibility) там только для специальных приложений
        Универсального доступа;
      • macOS 26 и старше: Системные настройки → Конфиденциальность и безопасность →
        Универсальный доступ (Accessibility) → включите GameMode.
    Без него работают ползунки яркости/громкости в HUD. Разрешение можно выдать на лету,
    перезапуск не нужен.

    Настройки:  \(engine.configURL.path)
    Состояние:  \(engine.stateURL.path)
    Лог:        \(engine.logURL.path)
    """)
}

let args = Array(CommandLine.arguments.dropFirst())
guard let command = args.first?.lowercased() else {
    printHelp()
    exit(0)
}

switch command {
case "play", "launch":
    exit(cmdPlay(Array(args.dropFirst())))
case "games", "list":
    exit(cmdGames())
case "launcher":
    exit(cmdLauncher())
case "on", "enter", "start":
    exit(cmdOn())
case "off", "exit", "stop":
    exit(cmdOff())
case "toggle":
    exit(cmdToggle())
case "hud", "pill":
    exit(cmdHud())
case "status":
    exit(cmdStatus())
case "log", "logs":
    exit(cmdLog())
case "help", "-h", "--help":
    printHelp()
    exit(0)
case "version", "--version":
    let exe = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
    let bundlePath = exe.deletingLastPathComponent().deletingLastPathComponent().path
    let version = Bundle(path: bundlePath)?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.2.3"
    print("GameMode \(version)")
    exit(0)
default:
    print("Неизвестная команда: \(command)\n")
    printHelp()
    exit(2)
}
