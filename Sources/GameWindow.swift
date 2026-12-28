import AppKit
import ApplicationServices

// MARK: - Активация окна запущенной игры и разворот на весь экран

/// Помощник для окна игры:
///  - выводит приложение на передний план (не требует разрешений);
///  - разворачивает его главное окно на весь экран через Accessibility API
///    (требует одноразовое разрешение на управление Mac: на macOS 26 и старше —
///    «Универсальный доступ», на macOS 27+ — «Обход защиты системы и приложений»).
///
/// Сначала пробуем штатный полноэкранный режим (fullScreenAttribute, как зелёная кнопка).
/// Если приложение его не поддерживает — разворачиваем окно по размеру экрана.
/// Если окна ещё нет (приложение стартует медленно) — возвращаем finished=false,
/// и агент повторит попытку на следующем тике мониторинга.
enum GameWindowHelper {

    struct Outcome {
        let finished: Bool
        let changed: Bool
        let message: String
    }

    /// Имя атрибута полноэкранного режима (в SDK нет готовой константы).
    private static let fullScreenAttribute = "AXFullScreen"

    static var isTrusted: Bool { AXIsProcessTrusted() }

    /// На macOS 27 Apple разделила Accessibility на два раздела: «Универсальный
    /// доступ» теперь только для специальных приложений Универсального доступа
    /// (экранные дикторы и т.п.), а обычные приложения добавляются в «Обход
    /// защиты системы и приложений» (там есть кнопка «+»). На более старых
    /// системах используется привычный «Универсальный доступ».
    static var usesSystemProtectionOverridePane: Bool {
        ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27
    }

    /// Названия разделов с английским вариантом в скобках: интерфейс Системных
    /// настроек у пользователя может быть на любом из двух языков.
    static var accessibilityPaneName: String {
        usesSystemProtectionOverridePane
            ? "Обход защиты системы и приложений (System & App Protection Override)"
            : "Универсальный доступ (Accessibility)"
    }

    static var accessibilitySettingsPath: String {
        "Системные настройки → Конфиденциальность и безопасность (Privacy & Security) → \(accessibilityPaneName)"
    }

    /// Подсказка, где именно выдать разрешение (с учётом нового раздела macOS 27+).
    static var accessibilityPermissionHint: String {
        if usesSystemProtectionOverridePane {
            return "\(accessibilitySettingsPath) → «+» → GameMode → включите «Управление всем Mac и всеми приложениями» (Control your entire Mac and all apps) / «Разрешить» и подтвердите паролем или Touch ID. Раздел «Универсальный доступ» (Accessibility) на macOS 27+ показывает только специальные приложения Универсального доступа — GameMode туда не добавляется"
        }
        return "\(accessibilitySettingsPath) → включите GameMode"
    }

    /// Открывает нужный раздел Системных настроек (на macOS 27+ — «Обход защиты
    /// системы и приложений», на более старых — «Универсальный доступ»).
    @discardableResult
    static func openAccessibilitySettings() -> Bool {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") else {
            return false
        }
        return NSWorkspace.shared.open(url)
    }

    /// Показывает системный запрос разрешения (один раз вызывает согласие пользователя).
    @discardableResult
    static func requestTrust() -> Bool {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        return AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    /// Выводит приложение на передний план, не разворачивая и не меняя его окон.
    static func activate(_ app: NSRunningApplication) {
        if app.isHidden { app.unhide() }
        _ = app.activate(options: [.activateAllWindows, .activateIgnoringOtherApps])
    }

    // MARK: Чтение/запись атрибутов AX

    private static func copyAttribute(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
        return err == .success ? value : nil
    }

    private static func elementAttribute(_ element: AXUIElement, _ attribute: String) -> AXUIElement? {
        guard let value = copyAttribute(element, attribute),
              CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private static func boolAttribute(_ element: AXUIElement, _ attribute: String) -> Bool? {
        guard let value = copyAttribute(element, attribute),
              CFGetTypeID(value) == CFBooleanGetTypeID() else { return nil }
        return CFBooleanGetValue((value as! CFBoolean))
    }

    private static func pointAttribute(_ element: AXUIElement, _ attribute: String) -> CGPoint? {
        guard let value = copyAttribute(element, attribute),
              CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero
        guard AXValueGetValue((value as! AXValue), .cgPoint, &point) else { return nil }
        return point
    }

    private static func sizeAttribute(_ element: AXUIElement, _ attribute: String) -> CGSize? {
        guard let value = copyAttribute(element, attribute),
              CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var size = CGSize.zero
        guard AXValueGetValue((value as! AXValue), .cgSize, &size) else { return nil }
        return size
    }

    private static func isSettable(_ element: AXUIElement, _ attribute: String) -> Bool {
        var settable = DarwinBoolean(false)
        let err = AXUIElementIsAttributeSettable(element, attribute as CFString, &settable)
        return err == .success && settable.boolValue
    }

    /// Главное окно приложения; если его нет — самое крупное из обычных окон.
    private static func mainWindow(of appElement: AXUIElement) -> AXUIElement? {
        if let win = elementAttribute(appElement, kAXMainWindowAttribute) { return win }
        if let win = elementAttribute(appElement, kAXFocusedWindowAttribute) { return win }
        guard let raw = copyAttribute(appElement, kAXWindowsAttribute),
              let windows = raw as? [AXUIElement] else { return nil }
        var best: AXUIElement?
        var bestArea: CGFloat = 0
        for win in windows {
            guard let size = sizeAttribute(win, kAXSizeAttribute) else { continue }
            let area = size.width * size.height
            if size.width >= 200, size.height >= 150, area > bestArea {
                bestArea = area
                best = win
            }
        }
        return best
    }

    // MARK: Разворот окна

    /// Одна попытка развернуть главное окно приложения на весь экран.
    /// Может блокироваться на короткий таймаут AX — вызывать только из фоновой очереди.
    static func makeFullScreen(pid: pid_t, target: CGRect, bringToFront: Bool) -> Outcome {
        guard pid > 0 else { return Outcome(finished: true, changed: false, message: "нет pid приложения") }
        guard isTrusted else {
            return Outcome(finished: false, changed: false, message: "нет разрешения на управление Mac (Accessibility)")
        }
        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, 0.35)

        // На случай, если обычная активация не сработала (приложение могло само
        // «спрятаться» или не стать активным при старте из фонового агента).
        // Делаем это только на первой попытке, чтобы не воровать фокус у пользователя.
        if bringToFront {
            _ = AXUIElementSetAttributeValue(appElement, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        }

        guard let window = mainWindow(of: appElement) else {
            return Outcome(finished: false, changed: false, message: "окно ещё не появилось")
        }
        guard let size = sizeAttribute(window, kAXSizeAttribute), size.width >= 200, size.height >= 150 else {
            return Outcome(finished: false, changed: false, message: "окно ещё не готово")
        }

        if boolAttribute(window, fullScreenAttribute) == true {
            return Outcome(finished: true, changed: false, message: "уже в полноэкранном режиме")
        }

        let pos = pointAttribute(window, kAXPositionAttribute) ?? CGPoint(x: -9999, y: -9999)
        if abs(pos.x - target.minX) <= 4, abs(pos.y - target.minY) <= 4,
           size.width >= target.width - 4, size.height >= target.height - 4 {
            return Outcome(finished: true, changed: false, message: "окно уже занимает весь экран")
        }

        // 1. Штатный полноэкранный режим (отдельный Space, как по зелёной кнопке).
        if isSettable(window, fullScreenAttribute) {
            let err = AXUIElementSetAttributeValue(window, fullScreenAttribute as CFString, kCFBooleanTrue)
            if err == .success {
                // Даём оконному серверу и Dock завершить переход. Если он ещё идёт,
                // следующий тик мониторинга просто увидит fullScreenAttribute == true.
                usleep(600_000)
                if boolAttribute(window, fullScreenAttribute) == true {
                    return Outcome(finished: true, changed: true, message: "развёрнуто на весь экран")
                }
                return Outcome(finished: false, changed: false, message: "переход в полноэкранный режим ещё идёт")
            }
        }

        // 2. Фолбэк для окон без поддержки полноэкранного Space — растягиваем на весь экран.
        if isSettable(window, kAXSizeAttribute) {
            var newSize = target.size
            var newPos = target.origin
            if let sizeValue = AXValueCreate(.cgSize, &newSize) {
                _ = AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, sizeValue)
            }
            if let posValue = AXValueCreate(.cgPoint, &newPos) {
                _ = AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, posValue)
            }
            usleep(80_000)
            let nowSize = sizeAttribute(window, kAXSizeAttribute) ?? .zero
            let nowPos = pointAttribute(window, kAXPositionAttribute) ?? CGPoint(x: -9999, y: -9999)
            if abs(nowPos.x - target.minX) <= 4, abs(nowPos.y - target.minY) <= 4,
               nowSize.width >= target.width - 4, nowSize.height >= target.height - 4 {
                return Outcome(finished: true, changed: true, message: "развёрнуто на весь экран (по размеру экрана)")
            }
            return Outcome(finished: false, changed: false, message: "окно не удалось растянуть на весь экран")
        }

        return Outcome(finished: true, changed: false, message: "приложение не поддерживает полноэкранный режим")
    }
}
