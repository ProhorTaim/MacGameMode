import Foundation

/// Имена распределённых уведомлений между агентом и процессом игрового хаба
/// (GameModeHub). Общие для обоих исполняемых файлов.
///
/// Команды от хаба к агенту идут через command.txt (JSON PlayCommand):
///   hubPlay — запустить игру из хаба;
///   exit    — выйти из игрового режима;
///   setting — изменить настройку (path — ключ, value — значение);
///   display — сменить разрешение экрана (value — spec из config.json).
/// А агент уведомляет хаб распределёнными уведомлениями (они не требуют прав).
enum HubNotify {
    /// Запуск игры не удался — скрыть экран загрузки, показать сообщение.
    /// userInfo["message"] — текст ошибки.
    static let cancelLoading = Notification.Name("local.gamemode.hub.cancelLoading")
    /// Показать экран загрузки поверх хаба: userInfo["name"], userInfo["path"].
    static let showLoading = Notification.Name("local.gamemode.hub.showLoading")
    /// Показать экран выключения режима (агент начал выход по горячей клавише/CLI).
    static let showShutdown = Notification.Name("local.gamemode.hub.showShutdown")
    /// Вход в режим завершён: экран «Включаю игровой режим…» уступает место хабу.
    static let enterFinished = Notification.Name("local.gamemode.hub.enterFinished")
    /// Поднять окно хаба на передний план.
    static let show = Notification.Name("local.gamemode.hub.show")
}

enum HubLaunchMode: String {
    /// Полноценный игровой хаб: библиотека, настройки, часы, батарея.
    case hub
    /// Только экран загрузки (прямой запуск `gamemode play` без активного хаба).
    case loading
    /// Экран входа в режим: показывается, пока агент закрывает лишние приложения
    /// и освобождает память, затем превращается в интерактивный хаб.
    case enter
}

/// Аргументы запуска GameModeHub, которые передаёт агент.
struct HubLaunchOptions {
    var mode: HubLaunchMode = .hub
    var gameName: String = ""
    var gamePath: String = ""
    var parentPID: pid_t = 0

    static func parse(_ args: [String]) -> HubLaunchOptions {
        var o = HubLaunchOptions()
        var i = 0
        while i < args.count {
            switch args[i] {
            case "--hub":
                o.mode = .hub
            case "--loading":
                o.mode = .loading
                if i + 1 < args.count { o.gameName = args[i + 1]; i += 1 }
                if i + 1 < args.count { o.gamePath = args[i + 1]; i += 1 }
            case "--enter":
                o.mode = .enter
            case "--parent":
                if i + 1 < args.count { o.parentPID = pid_t(args[i + 1]) ?? 0; i += 1 }
            default:
                break
            }
            i += 1
        }
        return o
    }
}
