// sources: src/Support.swift src/AirPlayFeatures.swift src/SpeakerBrowser.swift src/Selection.swift src/MDNS.swift src/CastProbe.swift
// frameworks: Network

import Foundation
import Network
import dnssd

@main
struct SelectionCheck {
    static func main() {
        let suite = "airlift.selection-check.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        expect(SelectionStore.loadSource(defaults: defaults) == nil, "saved source starts empty")
        SelectionStore.saveSource("usb-mic", defaults: defaults)
        expect(SelectionStore.loadSource(defaults: defaults) == "usb-mic", "saved source survives save and load")

        expect(SelectionStore.loadSpeaker(defaults: defaults) == nil, "saved speaker starts empty")
        SelectionStore.saveSpeaker(SavedSpeaker(id: "cast:tv", kind: .cast, name: "LG TV"), defaults: defaults)
        expect(
            SelectionStore.loadSpeaker(defaults: defaults) == SavedSpeaker(id: "cast:tv", kind: .cast, name: "LG TV"),
            "saved speaker id, kind and name survive save and load"
        )

        defaults.set("lg", forKey: SelectionStore.speakerKey)
        defaults.removeObject(forKey: SelectionStore.speakerKindKey)
        expect(SelectionStore.loadSpeaker(defaults: defaults) == nil, "saved speaker needs a stored kind")

        defaults.set("cast:tv", forKey: SelectionStore.speakerKey)
        defaults.set("cast", forKey: SelectionStore.speakerKindKey)
        defaults.removeObject(forKey: SelectionStore.speakerNameKey)
        expect(SelectionStore.loadSpeaker(defaults: defaults) == SavedSpeaker(id: "cast:tv", kind: .cast, name: ""), "saved speaker without a name still loads")

        expect(SelectionStore.rememberedSpeakerKind(named: "LG TV", defaults: defaults) == nil, "remembered protocol starts empty")
        SelectionStore.rememberSpeakerKind(.cast, named: "LG TV", defaults: defaults)
        expect(SelectionStore.rememberedSpeakerKind(named: "lg tv", defaults: defaults) == .cast, "remembered protocol matches the name ignoring case")
        SelectionStore.rememberSpeakerKind(.airPlay, named: "LG TV", defaults: defaults)
        expect(SelectionStore.rememberedSpeakerKind(named: "LG TV", defaults: defaults) == .airPlay, "a later pick replaces the remembered protocol")

        let airPlay = SpeakerDevice(id: "lg", name: "LG TV", model: "", txt: [:], kind: .airPlay)
        let cast = SpeakerDevice(id: "cast:lg", name: "LG TV", model: "", txt: [:], kind: .cast)
        let other = SpeakerDevice(id: "air:other", name: "Kitchen", model: "", txt: [:], kind: .airPlay)
        let savedCast = SavedSpeaker(id: "cast:lg", kind: .cast, name: "LG TV")
        let savedAirPlay = SavedSpeaker(id: "cast:lg", kind: .airPlay, name: "LG TV")

        expect(
            pendingSpeakerOutcome(saved: savedCast, selectedID: "cast:lg", selectable: [airPlay, cast], settled: false) == .restored,
            "saved speaker restores as soon as discovery matches it"
        )
        expect(
            pendingSpeakerOutcome(saved: savedAirPlay, selectedID: "cast:lg", selectable: [airPlay, cast], settled: false) == .wait,
            "saved speaker does not restore on a kind mismatch before discovery settles"
        )
        expect(
            pendingSpeakerOutcome(saved: savedCast, selectedID: "cast:lg", selectable: [airPlay], settled: false) == .wait,
            "missing saved speaker waits for discovery to settle"
        )
        expect(
            pendingSpeakerOutcome(saved: savedCast, selectedID: "cast:lg", selectable: [airPlay], settled: true) == .fallback("lg"),
            "saved speaker falls back to the same speaker's other protocol after settle"
        )
        expect(
            pendingSpeakerOutcome(saved: savedCast, selectedID: "cast:lg", selectable: [other, airPlay], settled: true) == .fallback("lg"),
            "the same speaker's other protocol wins over the first speaker in the list"
        )
        expect(
            pendingSpeakerOutcome(saved: savedCast, selectedID: "cast:lg", selectable: [other], settled: true) == .fallback("air:other"),
            "missing saved speaker falls back to the first speaker after settle"
        )
        expect(
            pendingSpeakerOutcome(saved: savedCast, selectedID: "cast:lg", selectable: [], settled: true) == .fallback(nil),
            "missing saved speaker falls back to no selection when none are listed"
        )
        expect(
            pendingSpeakerOutcome(saved: savedCast, selectedID: "lg", selectable: [airPlay], settled: true) == .inactive,
            "a manual pick clears the saved speaker"
        )

        print("selection checks passed")
    }
}
