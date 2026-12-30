// sources: src/AudioSources.swift
// frameworks: CoreAudio

import Foundation
import CoreAudio

@main
struct SourceCheck {
    static func main() {
        let aggregate = SourceItem(id: "agg", name: "Turntable", deviceID: 3, inputChannels: 0, transportType: kAudioDeviceTransportTypeAggregate)
        let microphone = SourceItem(id: "mic", name: "MacBook Pro Microphone", deviceID: 1, inputChannels: 1, transportType: kAudioDeviceTransportTypeBuiltIn)
        let speakers = SourceItem(id: "spk", name: "MacBook Pro Speakers", deviceID: 2, inputChannels: 0, transportType: kAudioDeviceTransportTypeBuiltIn)
        let interface = SourceItem(id: "usb", name: "realtek USB Audio", deviceID: 4, inputChannels: 2, transportType: kAudioDeviceTransportTypeUSB)

        expect(AudioSourceCatalog.isShown(aggregate), "aggregate with no inputs stays visible")
        expect(AudioSourceCatalog.isShown(microphone), "input device stays visible")
        expect(!AudioSourceCatalog.isShown(speakers), "output device stays hidden")

        let ordered = AudioSourceCatalog.sortedByName([aggregate, microphone, interface])
        expect(ordered.map(\.name) == ["MacBook Pro Microphone", "realtek USB Audio", "Turntable"], "sources sort by name case-insensitively")
        print("source checks passed")
    }
}
