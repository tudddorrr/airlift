import Foundation
import CoreAudio

final class OutputMute {
    private var deviceID: AudioObjectID = 0
    private var previousValue: UInt32 = 0
    private var active = false

    deinit {
        restore()
    }

    func mute() {
        guard !active else { return }

        var deviceAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var device: AudioObjectID = 0
        var deviceSize = UInt32(MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &deviceAddress, 0, nil, &deviceSize, &device) == noErr,
              device != 0 else { return }

        var muteAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var settable: DarwinBoolean = false
        guard AudioObjectIsPropertySettable(device, &muteAddress, &settable) == noErr, settable.boolValue else { return }

        var current: UInt32 = 0
        var valueSize = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(device, &muteAddress, 0, nil, &valueSize, &current) == noErr else { return }

        var muted: UInt32 = 1
        guard AudioObjectSetPropertyData(device, &muteAddress, 0, nil, valueSize, &muted) == noErr else { return }

        deviceID = device
        previousValue = current
        active = true
    }

    func restore() {
        guard active, deviceID != 0 else { return }
        var muteAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var value = previousValue
        AudioObjectSetPropertyData(deviceID, &muteAddress, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value)
        active = false
        deviceID = 0
    }
}
