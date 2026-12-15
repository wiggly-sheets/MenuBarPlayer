import CoreAudio
import Foundation

/// Default output device volume (0...1), the same volume the Apple Music
/// popup slider drives. Works for every source, including Now Playing apps
/// that expose no volume of their own. Most devices expose the scalar per
/// channel (elements 1, 2), not on the main element; built-in speakers are
/// the reverse (main element 0 only), so all three are tried.
enum SystemVolume {
    static var current: Double? {
        guard let device = outputDevice() else { return nil }
        for element in [1, 2, 0] {
            var value: Float = 0
            var size = UInt32(MemoryLayout<Float>.size)
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioObjectPropertyScopeOutput,
                mElement: UInt32(element)
            )
            if AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr,
               value >= 0, value <= 1 {
                return Double(value)
            }
        }
        return nil
    }

    static func set(_ value: Double) {
        guard let device = outputDevice() else { return }
        var level = Float(max(0, min(1, value)))
        let size = UInt32(MemoryLayout<Float>.size)
        for element in [1, 2, 0] {
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioObjectPropertyScopeOutput,
                mElement: UInt32(element)
            )
            _ = AudioObjectSetPropertyData(device, &address, 0, nil, size, &level)
        }
    }

    private static func outputDevice() -> AudioDeviceID? {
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
}