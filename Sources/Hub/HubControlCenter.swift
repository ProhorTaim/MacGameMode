import AppKit
import QuartzCore
import CoreWLAN
import CoreBluetooth
import Darwin

// MARK: - Wi‑Fi и Bluetooth (системные переключатели)

enum HubWiFiControl {
    static var currentPower: Bool? {
        guard let iface = CWWiFiClient.shared().interface() else { return nil }
        return iface.powerOn()
    }

    static func setPower(_ on: Bool) -> Bool {
        guard let iface = CWWiFiClient.shared().interface() else { return false }
        do {
            try iface.setPower(on)
            return true
        } catch {
            return false
        }
    }
}

enum HubBluetoothControl {
    private typealias GetFn = @convention(c) () -> Int32
    private typealias SetFn = @convention(c) (Int32) -> Void

    /// IOBluetooth при первой инициализации может ждать ответа TCC/Bluetooth-демона,
    /// поэтому все вызовы уводим с главного потока, чтобы интерфейс не зависал.
    private static let queue = DispatchQueue(label: "local.gamemode.hub.bluetooth", qos: .userInitiated)

    private static let symbols: (get: GetFn, set: SetFn)? = {
        guard let handle = dlopen("/System/Library/Frameworks/IOBluetooth.framework/IOBluetooth", RTLD_LAZY)
                ?? dlopen("/System/Library/Frameworks/IOBluetooth.framework/Versions/A/IOBluetooth", RTLD_LAZY)
        else { return nil }
        guard let getSym = dlsym(handle, "IOBluetoothPreferenceGetControllerPowerState"),
              let setSym = dlsym(handle, "IOBluetoothPreferenceSetControllerPowerState")
        else { return nil }
        return (unsafeBitCast(getSym, to: GetFn.self), unsafeBitCast(setSym, to: SetFn.self))
    }()

    static var authorization: CBManagerAuthorization { CBManager.authorization }

    static var authorizationDenied: Bool {
        authorization == .denied || authorization == .restricted
    }

    /// Асинхронно узнаёт состояние адаптера Bluetooth; nil — API недоступен.
    static func fetchPower(_ completion: @escaping (Bool?) -> Void) {
        queue.async {
            let value: Bool? = symbols.map { $0.get() != 0 }
            DispatchQueue.main.async { completion(value) }
        }
    }

    /// Асинхронно включает/выключает адаптер; completion вызывается на главном потоке.
    static func setPower(_ on: Bool, completion: @escaping (Bool) -> Void) {
        queue.async {
            guard let symbols else {
                DispatchQueue.main.async { completion(false) }
                return
            }
            symbols.set(on ? 1 : 0)
            DispatchQueue.main.async { completion(true) }
        }
    }
}

// MARK: - Строка ползунка (яркость / громкость)

final class HubCCSliderRow: HubFlippedView {
    var onChange: ((Float) -> Void)?

    private let iconView: NSImageView
    private let titleLabel: NSTextField
    private let valueLabel = HubTheme.label("—", size: 11.5, weight: .semibold, color: HubTheme.textSecondary)
    private let slider = NSSlider()

    init(symbol: String, title: String) {
        iconView = HubTheme.symbolView(symbol, pointSize: 14, weight: .semibold, tint: NSColor.white.withAlphaComponent(0.86))
        titleLabel = HubTheme.label(title, size: 12, weight: .semibold, color: NSColor.white.withAlphaComponent(0.90))
        super.init(frame: .zero)
        wantsLayer = true
        addSubview(iconView)
        addSubview(titleLabel)
        valueLabel.alignment = .right
        addSubview(valueLabel)

        slider.minValue = 0
        slider.maxValue = 1
        slider.isContinuous = true
        slider.controlSize = .small
        slider.sliderType = .linear
        slider.appearance = NSAppearance(named: .darkAqua)
        slider.trackFillColor = NSColor(white: 1, alpha: 0.88)
        slider.target = self
        slider.action = #selector(sliderChanged(_:))
        slider.setAccessibilityLabel(title)
        addSubview(slider)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func sliderChanged(_ sender: NSSlider) {
        let value = Float(sender.doubleValue)
        valueLabel.stringValue = "\(Int((value * 100).rounded()))%"
        onChange?(value)
    }

    func setValue(_ value: Float?, enabled: Bool) {
        guard let value else {
            slider.isEnabled = false
            slider.alphaValue = 0.35
            slider.doubleValue = 0
            valueLabel.stringValue = "—"
            iconView.alphaValue = 0.5
            titleLabel.alphaValue = 0.6
            return
        }
        slider.isEnabled = enabled
        slider.alphaValue = enabled ? 1 : 0.35
        iconView.alphaValue = enabled ? 1 : 0.5
        titleLabel.alphaValue = enabled ? 1 : 0.6
        let clamped = min(1, max(0, value))
        if abs(slider.doubleValue - Double(clamped)) > 0.002 {
            slider.doubleValue = Double(clamped)
        }
        valueLabel.stringValue = "\(Int((clamped * 100).rounded()))%"
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        iconView.frame = NSRect(x: 2, y: 3, width: 18, height: 18)
        valueLabel.frame = NSRect(x: max(0, w - 58), y: 2, width: 56, height: 17)
        titleLabel.frame = NSRect(x: 28, y: 2, width: max(0, w - 28 - 64), height: 17)
        slider.frame = NSRect(x: 24, y: 27, width: max(20, w - 26), height: 24)
    }
}

// MARK: - Строка переключателя (Wi‑Fi / Bluetooth)

final class HubCCToggleRow: HubControl {
    var onRequestToggle: ((Bool) -> Void)?

    private let tile = HubFlippedView()
    private let iconView: NSView
    private let titleLabel: NSTextField
    private let statusLabel = HubTheme.label("", size: 10.5, weight: .medium, color: HubTheme.textSecondary)
    /// Системный переключатель NSSwitch.
    private let toggle = NSSwitch()

    convenience init(symbol: String, title: String) {
        let icon = HubTheme.symbolView(symbol, pointSize: 14, weight: .semibold, tint: NSColor.white.withAlphaComponent(0.92))
        self.init(icon: icon, title: title)
    }

    init(icon: NSView, title: String) {
        iconView = icon
        titleLabel = HubTheme.label(title, size: 12.5, weight: .semibold, color: NSColor.white.withAlphaComponent(0.94))
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.masksToBounds = true

        tile.wantsLayer = true
        tile.layer?.cornerRadius = 9
        tile.layer?.backgroundColor = NSColor(white: 1, alpha: 0.10).cgColor
        addSubview(tile)
        tile.addSubview(iconView)
        addSubview(titleLabel)
        addSubview(statusLabel)
        addSubview(toggle)

        toggle.target = self
        toggle.action = #selector(toggleChanged(_:))
        onClick = { [weak self] in
            guard let self, self.toggle.isEnabled else { return }
            self.onRequestToggle?(self.toggle.state != .on)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(on: Bool?, status: String, enabled: Bool) {
        statusLabel.stringValue = status
        toggle.isEnabled = enabled
        if let on { toggle.state = on ? .on : .off }
        toggle.alphaValue = enabled ? 1 : 0.55
        tile.alphaValue = enabled ? 1 : 0.5
        titleLabel.alphaValue = enabled ? 1 : 0.65
        statusLabel.alphaValue = enabled ? 1 : 0.7
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        let h = bounds.height
        tile.frame = NSRect(x: 8, y: floor((h - 34) / 2), width: 34, height: 34)
        iconView.frame = NSRect(
            x: floor((tile.bounds.width - 18) / 2),
            y: floor((tile.bounds.height - 20) / 2),
            width: 18,
            height: 20
        )
        let toggleSize = toggle.intrinsicContentSize
        let toggleW = toggleSize.width > 0 ? toggleSize.width : 40
        let toggleH = toggleSize.height > 0 ? toggleSize.height : 24
        let toggleX = w - 10 - toggleW
        toggle.frame = NSRect(x: toggleX, y: floor((h - toggleH) / 2), width: toggleW, height: toggleH)
        let textX: CGFloat = 52
        let textW = max(0, toggleX - 10 - textX)
        titleLabel.frame = NSRect(x: textX, y: floor(h / 2) - 17, width: textW, height: 17)
        statusLabel.frame = NSRect(x: textX, y: floor(h / 2) + 2, width: textW, height: 14)
    }

    @objc private func toggleChanged(_ sender: NSSwitch) {
        onRequestToggle?(sender.state == .on)
    }

    private func updateBackground() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.backgroundColor = (hovering && isEnabled)
            ? NSColor(white: 1, alpha: pressed ? 0.11 : 0.07).cgColor
            : NSColor.clear.cgColor
        CATransaction.commit()
    }

    override func updateHover() { updateBackground() }
    override func updatePress() { updateBackground() }
}

// MARK: - Пункт управления хабом (открывается кнопкой рядом с батареей)

final class HubControlCenterPanel: HubFlippedView {
    static let preferredWidth: CGFloat = 304
    static let preferredHeight: CGFloat = 304

    var onFeedback: ((String) -> Void)?

    // Матовое системное стекло с лёгким блюром фона под панелью.
    private let glass = HubGlassPanel(cornerRadius: 26, tint: NSColor(hex: 0x0B1224, alpha: 0.42), style: .regular)
    private let titleLabel = HubTheme.label("Пункт управления", size: 15, weight: .bold, rounded: true)
    private let brightnessRow = HubCCSliderRow(symbol: "sun.max.fill", title: "Яркость")
    private let volumeRow = HubCCSliderRow(symbol: "speaker.wave.2.fill", title: "Громкость")
    private let separator = HubHairline()
    private let wifiRow = HubCCToggleRow(symbol: "wifi", title: "Wi‑Fi")
    private let bluetoothRow: HubCCToggleRow = {
        let icon = NSImageView()
        let cfg = NSImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
        icon.image = NSImage(named: NSImage.bluetoothTemplateName)?.withSymbolConfiguration(cfg)
        icon.contentTintColor = NSColor.white.withAlphaComponent(0.92)
        icon.imageScaling = .scaleProportionallyDown
        return HubCCToggleRow(icon: icon, title: "Bluetooth")
    }()

    private var bluetoothBusy = false
    private var bluetoothRefreshing = false
    private var bluetoothHasValue = false
    private var wifiBusy = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        addSubview(glass)
        addSubview(titleLabel)
        addSubview(brightnessRow)
        addSubview(volumeRow)
        addSubview(separator)
        addSubview(wifiRow)
        addSubview(bluetoothRow)

        brightnessRow.onChange = { value in
            _ = SystemControls.setBrightness(value)
        }
        volumeRow.onChange = { value in
            _ = SystemControls.setVolume(value)
        }
        wifiRow.onRequestToggle = { [weak self] desired in self?.applyWiFi(desired) }
        bluetoothRow.onRequestToggle = { [weak self] desired in self?.applyBluetooth(desired) }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    // MARK: Обновление значений

    func refreshAll() {
        refreshBrightness()
        refreshVolume()
        refreshWiFi()
        refreshBluetooth()
    }

    func refreshValues() {
        refreshBrightness()
        refreshVolume()
        refreshWiFi()
        refreshBluetooth()
    }

    private func refreshBrightness() {
        if let value = SystemControls.currentBrightness() {
            brightnessRow.setValue(value, enabled: true)
        } else {
            brightnessRow.setValue(nil, enabled: false)
        }
    }

    private func refreshVolume() {
        if let value = SystemControls.currentVolume() {
            volumeRow.setValue(value, enabled: true)
        } else {
            volumeRow.setValue(nil, enabled: false)
        }
    }

    private func refreshWiFi() {
        guard !wifiBusy else { return }
        if let on = HubWiFiControl.currentPower {
            wifiRow.configure(on: on, status: on ? "Включён" : "Выключен", enabled: true)
        } else {
            wifiRow.configure(on: false, status: "Недоступен", enabled: false)
        }
    }

    private func refreshBluetooth() {
        guard !bluetoothBusy, !bluetoothRefreshing else { return }
        let auth = HubBluetoothControl.authorization
        if auth == .denied || auth == .restricted {
            bluetoothRow.configure(on: false, status: "Нет доступа", enabled: false)
            return
        }
        // Не показываем системный запрос при простом открытии панели:
        // разрешение запрашивается только когда пользователь сам включает Bluetooth.
        if auth == .notDetermined {
            bluetoothRow.configure(on: false, status: "Нужно разрешение", enabled: true)
            return
        }
        bluetoothRefreshing = true
        // Не блокируем главный поток: первый запрос может ждать системного разрешения Bluetooth.
        if !bluetoothHasValue {
            bluetoothRow.configure(on: nil, status: "Проверяю…", enabled: false)
        }
        HubBluetoothControl.fetchPower { [weak self] value in
            guard let self else { return }
            self.bluetoothRefreshing = false
            guard !self.bluetoothBusy else { return }
            if HubBluetoothControl.authorizationDenied {
                self.bluetoothRow.configure(on: false, status: "Нет доступа", enabled: false)
                return
            }
            self.bluetoothHasValue = true
            if let on = value {
                self.bluetoothRow.configure(on: on, status: on ? "Включён" : "Выключен", enabled: true)
            } else {
                self.bluetoothRow.configure(on: false, status: "Недоступен", enabled: false)
            }
        }
    }

    // MARK: Переключение

    private func applyWiFi(_ desired: Bool) {
        guard !wifiBusy else { return }
        wifiBusy = true
        wifiRow.configure(on: desired, status: desired ? "Включён" : "Выключен", enabled: true)
        if !HubWiFiControl.setPower(desired) {
            onFeedback?("Не удалось переключить Wi‑Fi")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            self?.wifiBusy = false
            self?.refreshWiFi()
        }
    }

    private func applyBluetooth(_ desired: Bool) {
        guard !bluetoothBusy else { return }
        bluetoothBusy = true
        bluetoothRow.configure(on: desired, status: desired ? "Включаю…" : "Выключаю…", enabled: false)
        HubBluetoothControl.setPower(desired) { [weak self] ok in
            guard let self else { return }
            self.bluetoothBusy = false
            if HubBluetoothControl.authorizationDenied {
                self.bluetoothRow.configure(on: false, status: "Нет доступа", enabled: false)
                return
            }
            if !ok {
                self.onFeedback?("Не удалось переключить Bluetooth")
                self.refreshBluetooth()
                return
            }
            self.bluetoothRow.configure(on: desired, status: desired ? "Включён" : "Выключен", enabled: true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                self?.refreshBluetooth()
            }
        }
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        glass.frame = bounds
        titleLabel.frame = NSRect(x: 18, y: 16, width: max(0, w - 36), height: 20)
        brightnessRow.frame = NSRect(x: 16, y: 46, width: max(0, w - 32), height: 62)
        volumeRow.frame = NSRect(x: 16, y: 110, width: max(0, w - 32), height: 62)
        separator.frame = NSRect(x: 20, y: 180, width: max(0, w - 40), height: 1)
        wifiRow.frame = NSRect(x: 12, y: 190, width: max(0, w - 24), height: 48)
        bluetoothRow.frame = NSRect(x: 12, y: 240, width: max(0, w - 24), height: 48)
    }
}

// MARK: - Затемняющий/поглощающий слой для закрытия панели кликом мимо

final class HubDismissLayer: HubFlippedView {
    var onDismiss: (() -> Void)?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        onDismiss?()
    }

    override func rightMouseDown(with event: NSEvent) {
        onDismiss?()
    }
}
