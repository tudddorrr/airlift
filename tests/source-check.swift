// sources: src/AudioSources.swift
// frameworks: CoreAudio

import Foundation
import CoreAudio

@main
struct SourceCheck {
    static func main() {
        let aggregate = SourceItem(id: "agg", name: "Turntable", deviceID: 3, inputChannels: 0, transportType: kAudioDeviceTransportTypeAggregate)
        let microphone = SourceItem(id: "mic", name: "MacBook Pro Microphone", deviceID: 1, inputChannels: 1, transportType: kAudioDeviceTransportTypeBuiltIn)
        let speakers = SourceItem(
            id: "spk",
            name: "MacBook Pro Speakers",
            deviceID: 2,
            inputChannels: 0,
            transportType: kAudioDeviceTransportTypeBuiltIn,
            kind: .deviceTap
        )
        let interface = SourceItem(id: "usb", name: "realtek USB Audio", deviceID: 4, inputChannels: 2, transportType: kAudioDeviceTransportTypeUSB)
        let systemAudio = AudioSourceCatalog.systemAudioSource

        expect(AudioSourceCatalog.isShown(aggregate), "aggregate with no inputs stays visible")
        expect(AudioSourceCatalog.isShown(microphone), "input device stays visible")
        expect(AudioSourceCatalog.isShown(speakers), "output device stays visible as a tap source")
        expect(AudioSourceCatalog.isShown(systemAudio), "system audio stays visible")
        expect(
            AudioSourceCatalog.sourceKind(inputChannels: 0, outputChannels: 2, transportType: kAudioDeviceTransportTypeBuiltIn) == .deviceTap,
            "output-only device becomes a tap source"
        )
        expect(
            AudioSourceCatalog.sourceKind(inputChannels: 2, outputChannels: 2, transportType: kAudioDeviceTransportTypeUSB) == .input,
            "duplex device stays an input source"
        )
        expect(
            AudioSourceCatalog.sourceKind(inputChannels: 0, outputChannels: 2, transportType: kAudioDeviceTransportTypeAggregate) == .input,
            "aggregate with outputs stays an input source"
        )
        expect(systemAudio.isTap, "system audio is a tap source")
        expect(
            AudioSourceCatalog.isInternalDevice(uid: "site.tscu.airlift.tap.abc"),
            "tap aggregate devices stay out of the source list"
        )
        expect(
            !AudioSourceCatalog.isInternalDevice(uid: "BuiltInSpeakerDevice"),
            "real devices stay in the source list"
        )

        let ordered = AudioSourceCatalog.sortedByName([aggregate, microphone, interface, systemAudio])
        expect(
            ordered.map(\.name) == ["MacBook Pro Microphone", "realtek USB Audio", "System audio", "Turntable"],
            "sources sort by name case-insensitively"
        )

        let defaultSource = AudioSourceCatalog.matchSource(query: nil, in: [systemAudio, microphone, speakers])
        expect((try? defaultSource.get())?.id == "mic", "empty query picks the first input source")

        let tapOnly = AudioSourceCatalog.matchSource(query: nil, in: [systemAudio, speakers])
        if case .failure(.noInputDevice) = tapOnly {
        } else {
            expect(false, "empty query does not fall back to a tap source")
        }

        let namedTap = AudioSourceCatalog.matchSource(query: "System audio", in: [systemAudio, microphone])
        expect((try? namedTap.get())?.id == systemAudio.id, "query by name picks a tap source")

        let aggregateQuery = AudioSourceCatalog.matchSource(query: "Turntable", in: [systemAudio, aggregate])
        if case .failure(.noAudioInput("Turntable")) = aggregateQuery {
        } else {
            expect(false, "aggregate with no input channels reports no audio input")
        }

        print("source checks passed")
    }
}
