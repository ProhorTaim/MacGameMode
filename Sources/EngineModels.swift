import Foundation

// MARK: - Вид библиотеки игр

enum HubLibraryStyle: String, CaseIterable {
    case console   // горизонтальная лента крупных иконок в духе PS/Xbox (по умолчанию)
    case grid      // сетка квадратных карточек
    case list      // компактный список строками

    static func from(_ raw: String?) -> HubLibraryStyle {
        guard let raw else { return .console }
        return HubLibraryStyle(rawValue: raw.lowercased().trimmingCharacters(in: .whitespaces)) ?? .console
    }

    var title: String {
        switch self {
        case .grid: return "Сетка"
        case .list: return "Список"
        case .console: return "Консоль"
        }
    }

    var symbolName: String {
        switch self {
        case .grid: return "square.grid.2x2.fill"
        case .list: return "list.bullet"
        case .console: return "play.rectangle.on.rectangle.fill"
        }
    }
}

// MARK: - Конфигурация

struct GameModeConfig: Codable {
    var reopenApps: Bool = true          // открывать обратно приложения, закрытые при входе в режим
    var quitApps: Bool = true            // завершать обычные приложения
    var killUIChrome: Bool = true        // скрывать Dock; гасить меню-бар, центр уведомлений, Finder, Siri, виджеты, обои
    var killBackgroundAgents: Bool = true // завершать фоновые демоны (перезапустятся по требованию)
    var killExtensions: Bool = true      // убивать процессы-расширения виджетов/обоев
    var preventSleep: Bool = true        // не давать системе засыпать в игровом режиме
    var displayMode: String = "lowest"   // "lowest" — самый маленький HiDPI-режим; "keep" — не трогать; или "960x600"
    var topHogsCount: Int = 10           // добивать N самых прожорливых по памяти процессов при входе (0 — не трогать)
    var keepBundleIDs: [String] = []     // приложения, которые не трогаем (bundle id)
    var keepAppNames: [String] = []      // приложения/процессы, которые не трогаем (имя, например "OpenCode")
    var gameFolders: [String] = []       // дополнительные папки с играми для лаунчера (сканируются целиком)
    var libraryStyle: String = "console" // вид библиотеки в хабе: "console" | "grid" | "list"

    enum CodingKeys: String, CodingKey {
        case reopenApps, quitApps, killUIChrome, killBackgroundAgents, killExtensions
        case preventSleep, displayMode, topHogsCount, keepBundleIDs, keepAppNames, gameFolders, libraryStyle
    }

    init() {}

    /// Недостающие ключи (например, новые поля в старом config.json) получают значения по умолчанию.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        reopenApps = try c.decodeIfPresent(Bool.self, forKey: .reopenApps) ?? true
        quitApps = try c.decodeIfPresent(Bool.self, forKey: .quitApps) ?? true
        killUIChrome = try c.decodeIfPresent(Bool.self, forKey: .killUIChrome) ?? true
        killBackgroundAgents = try c.decodeIfPresent(Bool.self, forKey: .killBackgroundAgents) ?? true
        killExtensions = try c.decodeIfPresent(Bool.self, forKey: .killExtensions) ?? true
        preventSleep = try c.decodeIfPresent(Bool.self, forKey: .preventSleep) ?? true
        displayMode = try c.decodeIfPresent(String.self, forKey: .displayMode) ?? "lowest"
        topHogsCount = try c.decodeIfPresent(Int.self, forKey: .topHogsCount) ?? 10
        keepBundleIDs = try c.decodeIfPresent([String].self, forKey: .keepBundleIDs) ?? []
        keepAppNames = try c.decodeIfPresent([String].self, forKey: .keepAppNames) ?? []
        gameFolders = try c.decodeIfPresent([String].self, forKey: .gameFolders) ?? []
        libraryStyle = try c.decodeIfPresent(String.self, forKey: .libraryStyle) ?? "console"
    }
}

/// Команда `play` (от CLI в агент через command.txt или как аргументы запуска агента).
struct PlayCommand: Codable {
    var action: String = "play"
    var path: String = ""
    var name: String = ""
    var args: [String]? = nil
    /// Дополнительное значение для команд хаба (настройка, разрешение экрана).
    var value: String? = nil
}

/// Запись о режиме дисплея для восстановления после выхода (в т.ч. аварийного).
struct DisplayModeRecord: Codable {
    var displayID: UInt32
    var width: Int
    var height: Int
    var pixelWidth: Int
    var pixelHeight: Int
    var refreshRate: Double

    var summary: String { "\(width)×\(height) pt (backing \(pixelWidth)×\(pixelHeight) px)" }
}

// MARK: - Состояние (пишется на диск, чтобы восстановиться даже после падения агента)

struct FrozenItem: Codable {
    var label: String
    var title: String
    var pid: Int32
    var program: String
    var plistPath: String
    var rssBeforeKB: Int
    var rssAfterKB: Int
}

struct KilledAgent: Codable {
    var label: String
    var plistPath: String
    var rssKB: Int
    /// Путь к исполняемому файлу. Для XPC-помощников и фоновых демонов без отдельного
    /// plist-файла в LaunchAgents именно он используется watchdog'ом для повторного добивания.
    var program: String? = nil
}

struct QuitCandidate: Codable {
    var bundleID: String
    var name: String
    var path: String
    var pid: Int32
    var rssKB: Int
}

/// Самый прожорливый по памяти процесс, завершённый при входе в режим.
struct KilledHog: Codable {
    var name: String
    var path: String
    var pid: Int32
    var rssKB: Int
}

struct GameModeState: Codable {
    var active: Bool = false
    var phase: String = "starting"
    var startedAt: Date = Date()
    var frozen: [FrozenItem] = []
    var killedAgents: [KilledAgent] = []
    var quitApps: [QuitCandidate] = []
    var reopenApps: Bool = true
    var freedEstimateMB: Int = 0
    var dockBackupPath: String? = nil
    var dockTouched: Bool = false
    var extensionsEnabled: Bool = false
    var extensionsKilled: Int = 0
    var displayModeOriginal: DisplayModeRecord? = nil
    var displaySwitched: Bool = false
    var displayModeApplied: String? = nil
    var topHogs: [KilledHog] = []
    var hogsRekilled: Int = 0
    // Текущая игра (запущена лаунчером или через `gamemode play`).
    // Поля опциональные, чтобы читать state.json от старых версий.
    var gameName: String? = nil
    var gamePath: String? = nil
    var gamePid: Int32? = nil
    var gameAutoExit: Bool? = nil
}

struct EnterResult {
    let ok: Bool
    let state: GameModeState
    let message: String
}

/// Обработка ошибки запуска внешнего процесса.
struct RunResult {
    let status: Int32
    let out: String
    let err: String
}
