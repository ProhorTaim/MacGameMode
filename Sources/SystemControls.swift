import Foundation
import CoreGraphics
import CoreAudio
import AudioToolbox

/// Яркость и громкость напрямую, без Control Center / SystemUIServer:
/// в игровом режиме они заморожены, а эти регуляторы работают.
enum SystemControls {

    // MARK: Яркость (DisplayServices подгружается динамически, без линковки с private framework)

    private typealias BrightnessGetFn = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias BrightnessSetFn = @convention(c) (CGDirectDisplayID, Float) -> Int32

    private static let displayServices: (get: BrightnessGetFn, set: BrightnessSetFn)? = {
        let path = "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices"
        guard let handle = dlopen(path, RTLD_NOW),
              let getSym = dlsym(handle, "DisplayServicesGetBrightness"),
              let setSym = dlsym(handle, "DisplayServicesSetBrightness")
        else { return nil }
        return (unsafeBitCast(getSym, to: BrightnessGetFn.self), unsafeBitCast(setSym, to: BrightnessSetFn.self))
    }()

    static func currentBrightness() -> Float? {
        guard let ds = displayServices else { return nil }
        var value: Float = 0
        let r = ds.get(CGMainDisplayID(), &value)
        guard r == 0, value.isFinite else { return nil }
        return min(1, max(0, value))
    }

    /// Возвращает false, если яркость на этом дисплее программно не регулируется.
    @discardableResult
    static func setBrightness(_ value: Float) -> Bool {
        guard let ds = displayServices else { return false }
        let clamped = min(1, max(0, value))
        return ds.set(CGMainDisplayID(), clamped) == 0
    }

    // MARK: Громкость (CoreAudio: виртуальная общая громкость устройства вывода)

    private static func defaultOutputDevice() -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var device = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
        guard status == noErr, device != kAudioObjectUnknown else { return nil }
        return device
    }

    private static func outputAddress(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
    }

    static func currentVolume() -> Float? {
        guard let device = defaultOutputDevice() else { return nil }
        var address = outputAddress(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
        guard AudioObjectHasProperty(device, &address) else { return nil }
        var volume: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        let status = AudioObjectGetPropertyData(device, &address, 0, nil, &size, &volume)
        guard status == noErr, volume.isFinite else { return nil }
        return min(1, max(0, volume))
    }

    /// Возвращает false, если у текущего устройства вывода нет программной регулировки громкости.
    @discardableResult
    static func setVolume(_ value: Float) -> Bool {
        guard let device = defaultOutputDevice() else { return false }
        var address = outputAddress(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
        guard AudioObjectHasProperty(device, &address) else { return false }
        var settable = DarwinBoolean(false)
        guard AudioObjectIsPropertySettable(device, &address, &settable) == noErr, settable.boolValue else { return false }
        var volume = Float32(min(1, max(0, value)))
        let status = AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<Float32>.size), &volume)
        guard status == noErr else { return false }
        // Как системные клавиши громкости: прибавление звука снимает mute.
        if volume > 0.001 {
            _ = setMuted(false)
        }
        return true
    }

    // MARK: Mute (клавиша mute и кнопка в HUD)

    static func isMuted() -> Bool? {
        guard let device = defaultOutputDevice() else { return nil }
        var address = outputAddress(kAudioDevicePropertyMute)
        guard AudioObjectHasProperty(device, &address) else { return nil }
        var muted: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(device, &address, 0, nil, &size, &muted)
        guard status == noErr else { return nil }
        return muted != 0
    }

    /// Возвращает false, если у текущего устройства вывода нет программного mute.
    @discardableResult
    static func setMuted(_ muted: Bool) -> Bool {
        guard let device = defaultOutputDevice() else { return false }
        var address = outputAddress(kAudioDevicePropertyMute)
        guard AudioObjectHasProperty(device, &address) else { return false }
        var settable = DarwinBoolean(false)
        guard AudioObjectIsPropertySettable(device, &address, &settable) == noErr, settable.boolValue else { return false }
        var value: UInt32 = muted ? 1 : 0
        return AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value) == noErr
    }
}
