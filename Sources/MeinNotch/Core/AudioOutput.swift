import AudioToolbox
import CoreAudio
import Foundation

/// Kleine Hilfen für das Standard-Ausgabegerät. Nur öffentliche CoreAudio-Funktionen.
enum AudioOutput {
    static let system = AudioObjectID(kAudioObjectSystemObject)

    static func address(_ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    static func value<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal, default value: T) -> T? {
        var address = address(selector, scope), result = value, size = UInt32(MemoryLayout<T>.size)
        guard AudioObjectHasProperty(object, &address) else { return nil }
        return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &result) == noErr ? result : nil
    }

    static var defaultDevice: AudioObjectID { value(system, kAudioHardwarePropertyDefaultOutputDevice, default: AudioObjectID(0)) ?? 0 }

    static func isBluetooth(_ device: AudioObjectID) -> Bool {
        let type = value(device, kAudioDevicePropertyTransportType, default: UInt32(0)) ?? 0
        return type == kAudioDeviceTransportTypeBluetooth || type == kAudioDeviceTransportTypeBluetoothLE
    }

    /// Bluetooth-Kopfhörer oder Kopfhörer an der Buchse des Macs.
    static func isHeadphones(_ device: AudioObjectID) -> Bool {
        if isBluetooth(device) { return true }
        let source = value(device, kAudioDevicePropertyDataSource, kAudioDevicePropertyScopeOutput, default: UInt32(0)) ?? 0
        return source == 0x6864_706E // 'hdpn'
    }

    static func name(_ device: AudioObjectID) -> String {
        var address = address(kAudioObjectPropertyName)
        var name: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &name) == noErr, let name else { return "" }
        return name.takeRetainedValue() as String
    }

    /// 0…1, nil wenn das Gerät keine Lautstärke hat (z. B. HDMI).
    static func volume(_ device: AudioObjectID) -> Float? {
        value(device, kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyScopeOutput, default: Float32(0))
    }

    static func isMuted(_ device: AudioObjectID) -> Bool {
        (value(device, kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput, default: UInt32(0)) ?? 0) != 0
    }

    /// Meldet Änderungen auf dem Main-Thread. Rückgabe entfernt den Beobachter wieder.
    @discardableResult
    static func observe(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
                        _ handler: @escaping @MainActor () -> Void) -> () -> Void {
        var address = address(selector, scope)
        let block: AudioObjectPropertyListenerBlock = { _, _ in MainActor.assumeIsolated { handler() } }
        guard AudioObjectAddPropertyListenerBlock(object, &address, .main, block) == noErr else { return {} }
        return { var address = address; AudioObjectRemovePropertyListenerBlock(object, &address, .main, block) }
    }
}
