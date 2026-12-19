import CoreAudio
import Foundation

struct AudioOutputDevice: Identifiable, Hashable {
    let id: AudioDeviceID
    let name: String
    let transportType: UInt32

    var symbol: String {
        // Transport type alone cannot tell AirPods Pro from regular AirPods:
        // both are Bluetooth. Match on the device name first.
        let lowered = name.lowercased()
        if lowered.contains("airpods pro") || lowered.contains("airpodspro") {
            return "airpodspro"
        }
        if lowered.contains("airpods max") || lowered.contains("airpodsmax") {
            return "airpodsmax"
        }
        if lowered.contains("airpods") {
            return "airpods"
        }
        if lowered.contains("beats") {
            return "beats.headphones"
        }
        if lowered.contains("homepod") {
            return "homepod"
        }
        if lowered.contains("headphone") || lowered.contains("headset") || lowered.contains("buds") {
            return "headphones"
        }
        if lowered.contains("macbook") {
            return "laptopcomputer"
        }
        if lowered.contains("imac") {
            return "desktopcomputer"
        }
        if lowered.contains("mac mini") || lowered.contains("macmini") {
            return "macmini"
        }
        if lowered.contains("mac studio") || lowered.contains("mac pro") {
            return "pc"
        }
        switch transportType {
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE:
            return "headphones"
        case kAudioDeviceTransportTypeBuiltIn:
            return "hifispeaker.fill"
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort:
            return "tv"
        default:
            return "speaker.fill"
        }
    }
}

/// Enumerates output devices and switches the system default output,
/// the same change the Control Center sound picker makes.
enum AudioOutputDevices {
    static let didChangeNotification = Notification.Name("MenuBarPlayerAudioOutputDevicesDidChange")

    private final class ChangeObserver {
        private var listeners: [(AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []

        init() {
            let selectors = [
                kAudioHardwarePropertyDevices,
                kAudioHardwarePropertyDefaultOutputDevice,
            ]
            for selector in selectors {
                var address = AudioObjectPropertyAddress(
                    mSelector: selector,
                    mScope: kAudioObjectPropertyScopeGlobal,
                    mElement: kAudioObjectPropertyElementMain
                )
                let block: AudioObjectPropertyListenerBlock = { _, _ in
                    NotificationCenter.default.post(name: AudioOutputDevices.didChangeNotification, object: nil)
                }
                let status = AudioObjectAddPropertyListenerBlock(
                    AudioObjectID(kAudioObjectSystemObject), &address, DispatchQueue.main, block
                )
                if status == noErr {
                    listeners.append((address, block))
                }
            }
        }

        deinit {
            for (storedAddress, block) in listeners {
                var address = storedAddress
                AudioObjectRemovePropertyListenerBlock(
                    AudioObjectID(kAudioObjectSystemObject), &address, DispatchQueue.main, block
                )
            }
        }
    }

    private static let changeObserver = ChangeObserver()

    static func observeChanges() {
        _ = changeObserver
    }

    static func outputs() -> [AudioOutputDevice] {
        let systemObject = AudioObjectID(kAudioObjectSystemObject)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(systemObject, &address, 0, nil, &size) == noErr, size >= UInt32(MemoryLayout<AudioDeviceID>.size) else {
            return []
        }
        var devices = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        let status = devices.withUnsafeMutableBufferPointer { buffer in
            AudioObjectGetPropertyData(systemObject, &address, 0, nil, &size, buffer.baseAddress!)
        }
        guard status == noErr else { return [] }
        return devices.compactMap { device in
            // Private aggregates are ours (the spectrum tap) or other
            // apps' capture devices: never offer them as outputs.
            guard hasOutputStreams(device), !isPrivate(device), name(of: device) != "MenuBarPlayer Spectrum" else { return nil }
            return AudioOutputDevice(id: device, name: name(of: device), transportType: transportType(of: device))
        }
    }

    static var currentID: AudioDeviceID? {
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device
        ) == noErr, device != 0 else { return nil }
        return device
    }

    static func setDefault(_ id: AudioDeviceID) {
        let systemObject = AudioObjectID(kAudioObjectSystemObject)
        var device = id
        let size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        _ = AudioObjectSetPropertyData(systemObject, &address, 0, nil, size, &device)
    }

    private static func isPrivate(_ device: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioEndPointDevicePropertyIsPrivate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr, size == UInt32(MemoryLayout<UInt32>.size) else { return false }
        return value != 0
    }

    private static func hasOutputStreams(_ device: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreams,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        return AudioObjectGetPropertyDataSize(device, &address, 0, nil, &size) == noErr && size > 0
    }

    private static func name(of device: AudioDeviceID) -> String {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceNameCFString,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var name: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &name) == noErr,
              let name else { return "Unknown device" }
        return name.takeRetainedValue() as String
    }

    private static func transportType(of device: AudioDeviceID) -> UInt32 {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyTransportType,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        _ = AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value)
        return value
    }
}