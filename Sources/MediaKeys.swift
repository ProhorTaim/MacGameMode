import AppKit
import ApplicationServices
import CoreGraphics

/// Перехват аппаратных клавиш яркости, громкости и mute в игровом режиме.
///
/// Control Center в режиме заморожен (SystemUIServer оставлен запущенным ради
/// системных скриншотов), поэтому системные клавиши могут «молчать». Контроллер
/// ловит события NX_SYSDEFINED (subtype 8), которые WindowServer
/// рассылает для медиа-клавиш, сам меняет яркость/громкость через SystemControls и
/// показывает собственный OSD (OSDController) поверх игры.
///
/// Основной путь — активный CGEvent tap на `.cgSessionEventTap`: он и получает
/// события, и подавляет их (чтобы не было двойной обработки, если Control Center
/// когда-нибудь проснётся). Для него нужно разрешение на управление Mac
/// (Accessibility: на macOS 26 и старше — «Универсальный доступ», на macOS 27+ —
/// «Обход защиты системы и приложений»). Если разрешён только «Мониторинг ввода»,
/// ставится пассивный listen-only tap
/// (события видны, но система их не подавляется); если нет ни того ни другого —
/// глобальный монитор NSEvent (на современных macOS без разрешений события обычно
/// не приходят, но вреда от него нет). Раз в тик агент проверяет, не выдано ли
/// разрешение, и сам переходит на лучший доступный режим. Пока игровой режим
/// выключен, перехват снят — обычные клавиши работают как всегда.
final class MediaKeyController {
    /// Шаг как у системных клавиш: 16 ступеней на всю шкалу.
    static let step: Float = 1.0 / 16.0

    enum Key {
        static let soundUp: Int32 = 0
        static let soundDown: Int32 = 1
        static let brightnessUp: Int32 = 2
        static let brightnessDown: Int32 = 3
        static let mute: Int32 = 7
    }

    private enum Mode {
        case inactive
        case activeTap
        case listenTap
        case monitor
        case unavailable
    }

    private enum Capability: Equatable {
        case none
        case inputMonitoring
        case accessibility
    }

    private let osd: OSDController
    private let log: (String) -> Void
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var globalMonitor: Any?
    private var enabled = false
    private var mode: Mode = .inactive
    private var installedCapability: Capability = .none
    private var lastInstallAttempt = Date.distantPast
    private var lastReenableLog = Date.distantPast
    private var lastHint: String?
    private var lastKeyLogKey: Int32 = -1
    private var lastKeyLogAt = Date.distantPast

    /// Вызывается после изменения яркости/громкости клавишами — чтобы HUD обновил
    /// открытые ползунки, если они видны.
    var onChange: (() -> Void)?

    init(osd: OSDController, log: @escaping (String) -> Void) {
        self.osd = osd
        self.log = log
    }

    deinit {
        teardown()
    }

    // MARK: Включение/выключение

    func enable() {
        guard !enabled else { return }
        enabled = true
        lastHint = nil
        install()
    }

    func disable() {
        enabled = false
        teardown()
        installedCapability = .none
        osd.hideImmediately()
    }

    /// Вызывается на каждом тике активного режима. Если разрешение выдали уже после
    /// входа в режим, переходим с монитора/listen-only на полноценный event tap.
    func retryIfNeeded() {
        guard enabled, mode != .activeTap else { return }
        let now = Date()
        let capability = currentCapability()
        if capability == installedCapability {
            switch (capability, mode) {
            case (.none, .monitor), (.none, .unavailable),
                 (.inputMonitoring, .listenTap), (.accessibility, .activeTap):
                return
            default:
                // Разрешение то же, но лучший режим не установился — изредка пробуем снова.
                guard now.timeIntervalSince(lastInstallAttempt) >= 5 else { return }
            }
        } else {
            guard now.timeIntervalSince(lastInstallAttempt) >= 1 else { return }
        }
        install()
    }

    private func currentCapability() -> Capability {
        if AXIsProcessTrusted() { return .accessibility }
        if CGPreflightListenEventAccess() { return .inputMonitoring }
        return .none
    }

    // MARK: Разбор событий медиа-клавиш

    static func isHandledKey(_ key: Int32) -> Bool {
        key == Key.soundUp || key == Key.soundDown
            || key == Key.brightnessUp || key == Key.brightnessDown
            || key == Key.mute
    }

    /// data1 события NX_SYSDEFINED: старшие 16 бит — тип клавиши, биты 8–15 — флаги
    /// (0x0A — нажатие, 0x0B — отпускание). Для прочих событий возвращает nil.
    static func decode(data1: Int) -> (key: Int32, isDown: Bool)? {
        let flags = (data1 >> 8) & 0xFF
        guard flags == 0x0A || flags == 0x0B else { return nil }
        let key = Int32((data1 >> 16) & 0xFFFF)
        return (key, flags == 0x0A)
    }

    // MARK: Установка перехвата

    private func install() {
        lastInstallAttempt = Date()
        teardown()
        guard enabled else { return }

        let capability = currentCapability()
        installedCapability = capability

        if capability == .accessibility, let tap = makeTap(options: .defaultTap) {
            activate(tap: tap, mode: .activeTap)
            setHint("клавиши яркости/громкости: перехват активен (event tap)")
            return
        }

        // Без разрешения на управление Mac (Accessibility) активный tap недоступен. Если разрешён
        // «Мониторинг ввода» (или активный tap не создался, а пассивный создался),
        // наблюдаем за клавишами: яркость/громкость и OSD работают, но событие
        // не подавляется. В игровом режиме Control Center заморожен, так что
        // системной обработки и системного OSD при этом всё равно нет.
        if capability != .none, let tap = makeTap(options: .listenOnly) {
            activate(tap: tap, mode: .listenTap)
            if capability == .accessibility {
                setHint("клавиши яркости/громкости: активный event tap не создался — включён режим наблюдения (listen-only). Проверьте разрешение «Мониторинг ввода» для GameMode")
            } else {
                setHint("клавиши яркости/громкости: включён режим наблюдения (listen-only, разрешён «Мониторинг ввода»). Для полного перехвата разрешите GameMode: \(GameWindowHelper.accessibilityPermissionHint)")
            }
            return
        }

        // Последний резерв — глобальный монитор NSEvent.
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .systemDefined) { [weak self] event in
            self?.handleNSEvent(event)
        }
        mode = globalMonitor != nil ? .monitor : .unavailable
        switch capability {
        case .none:
            setHint("клавиши яркости/громкости: нет разрешения на управление Mac (Accessibility) — аппаратные клавиши в игровом режиме не перехватываются. Включите GameMode: \(GameWindowHelper.accessibilityPermissionHint). Раздел настроек также открывается из меню значка геймпада → «Разрешить управление Mac…». Пока яркость и громкость можно менять ползунками в HUD")
        case .inputMonitoring:
            setHint("клавиши яркости/громкости: не удалось создать event tap — перезапустите GameMode или разрешите его: \(GameWindowHelper.accessibilitySettingsPath)")
        case .accessibility:
            setHint("клавиши яркости/громкости: event tap не создался — перезапустите GameMode; при необходимости проверьте разрешение в разделе «\(GameWindowHelper.accessibilityPaneName)»")
        }
    }

    private func makeTap(options: CGEventTapOptions) -> CFMachPort? {
        let mask = CGEventMask(1 << NSEvent.EventType.systemDefined.rawValue)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        let callback: CGEventTapCallBack = { _, type, event, refcon in
            guard let refcon else { return Unmanaged.passUnretained(event) }
            let controller = Unmanaged<MediaKeyController>.fromOpaque(refcon).takeUnretainedValue()
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                controller.tapWasDisabled()
                return Unmanaged.passUnretained(event)
            }
            return controller.handleTapEvent(event)
        }
        return CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: options,
            eventsOfInterest: mask,
            callback: callback,
            userInfo: refcon
        )
    }

    private func activate(tap: CFMachPort, mode: Mode) {
        eventTap = tap
        self.mode = mode
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        runLoopSource = source
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    private func teardown() {
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            if let source = runLoopSource {
                CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            }
            CFMachPortInvalidate(tap)
            runLoopSource = nil
            eventTap = nil
        }
        if let globalMonitor {
            NSEvent.removeMonitor(globalMonitor)
            self.globalMonitor = nil
        }
        mode = .inactive
    }

    private func setHint(_ text: String) {
        guard lastHint != text else { return }
        lastHint = text
        log(text)
    }

    private func tapWasDisabled() {
        guard let tap = eventTap, enabled else { return }
        // Система могла временно отключить tap (таймаут/ввод) — включаем обратно.
        CGEvent.tapEnable(tap: tap, enable: true)
        let now = Date()
        if now.timeIntervalSince(lastReenableLog) > 5 {
            lastReenableLog = now
            log("клавиши яркости/громкости: event tap был отключён системой — включаю снова")
        }
    }

    private func handleTapEvent(_ event: CGEvent) -> Unmanaged<CGEvent>? {
        guard enabled, let ns = NSEvent(cgEvent: event), ns.subtype.rawValue == 8 else {
            return Unmanaged.passUnretained(event)
        }
        guard let decoded = Self.decode(data1: ns.data1), Self.isHandledKey(decoded.key) else {
            return Unmanaged.passUnretained(event)
        }
        // Обработку делаем в main queue, чтобы не задерживать callback event tap.
        if decoded.isDown {
            DispatchQueue.main.async { [weak self] in self?.handleKey(decoded.key) }
        }
        // Активный tap подавляет и нажатие, и отпускание; пассивный — обязан вернуть событие.
        return mode == .activeTap ? nil : Unmanaged.passUnretained(event)
    }

    private func handleNSEvent(_ event: NSEvent) {
        guard enabled, event.subtype.rawValue == 8 else { return }
        guard let decoded = Self.decode(data1: event.data1), Self.isHandledKey(decoded.key), decoded.isDown else {
            return
        }
        handleKey(decoded.key)
    }

    // MARK: Обработка нажатий

    func handleKey(_ key: Int32) {
        switch key {
        case Key.brightnessUp: adjustBrightness(up: true)
        case Key.brightnessDown: adjustBrightness(up: false)
        case Key.soundUp: adjustVolume(up: true)
        case Key.soundDown: adjustVolume(up: false)
        case Key.mute: toggleMute()
        default: break
        }
    }

    private func adjustBrightness(up: Bool) {
        guard let current = SystemControls.currentBrightness() else { return }
        let next = min(1, max(0, current + (up ? Self.step : -Self.step)))
        guard SystemControls.setBrightness(next) else { return }
        let shown = SystemControls.currentBrightness() ?? next
        osd.showBrightness(level: shown)
        onChange?()
        logKey(Key.brightnessUp, "клавиша яркости: \(up ? "+" : "−") → \(Int((shown * 100).rounded()))%")
    }

    private func adjustVolume(up: Bool) {
        guard let current = SystemControls.currentVolume() else { return }
        let wasMuted = SystemControls.isMuted() ?? false
        let next = min(1, max(0, current + (up ? Self.step : -Self.step)))
        guard SystemControls.setVolume(next) else { return }
        let shown = SystemControls.currentVolume() ?? next
        let muted = SystemControls.isMuted() ?? false
        osd.showVolume(level: shown, muted: muted)
        onChange?()
        let suffix = wasMuted && !muted ? " (звук включён)" : ""
        logKey(Key.soundUp, "клавиша громкости: \(up ? "+" : "−") → \(Int((shown * 100).rounded()))%\(suffix)")
    }

    private func toggleMute() {
        guard let muted = SystemControls.isMuted() else { return }
        let target = !muted
        guard SystemControls.setMuted(target) else { return }
        let volume = SystemControls.currentVolume() ?? 0
        osd.showVolume(level: volume, muted: target)
        onChange?()
        logKey(Key.mute, "клавиша mute: \(target ? "без звука" : "звук включён")")
    }

    /// Не засоряем лог: удержание клавиши шлёт повторные нажатия, пишем не чаще 2 раз в секунду.
    private func logKey(_ key: Int32, _ text: String) {
        let now = Date()
        if key == lastKeyLogKey, now.timeIntervalSince(lastKeyLogAt) < 0.5 { return }
        lastKeyLogKey = key
        lastKeyLogAt = now
        log(text)
    }
}
