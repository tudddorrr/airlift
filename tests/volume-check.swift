// sources: src/Support.swift src/AudioSources.swift src/OutputVolume.swift
// frameworks: CoreAudio

import Foundation
import CoreAudio

@main
struct VolumeCheck {
    static func main() {
        expect(OutputVolume.percent(from: 0.25) == 25, "volume scalar maps to percent")
        expect(OutputVolume.percent(from: 1.5) == 100, "volume percent clamps high")
        expect(OutputVolume.percent(from: -0.2) == 0, "volume percent clamps low")

        let deviceTap = SourceItem(
            id: "spk",
            name: "MacBook Pro Speakers",
            deviceID: 2,
            inputChannels: 0,
            transportType: kAudioDeviceTransportTypeBuiltIn,
            kind: .deviceTap
        )
        expect(
            AudioSourceCatalog.tappedOutputUID(for: deviceTap, defaultOutputUID: "def") == "spk",
            "device tap syncs the tapped device"
        )
        expect(
            AudioSourceCatalog.tappedOutputUID(for: AudioSourceCatalog.systemAudioSource, defaultOutputUID: "def") == "def",
            "system audio syncs the default output device"
        )
        let microphone = SourceItem(id: "mic", name: "Mic", deviceID: 1, inputChannels: 1, transportType: kAudioDeviceTransportTypeBuiltIn)
        expect(
            AudioSourceCatalog.tappedOutputUID(for: microphone, defaultOutputUID: "def") == nil,
            "input source has no tapped output device"
        )

        print("volume checks passed")
    }
}
