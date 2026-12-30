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
        SelectionStore.saveSpeaker(SavedSpeaker(id: "cast:tv", kind: .cast), defaults: defaults)
        expect(
            SelectionStore.loadSpeaker(defaults: defaults) == SavedSpeaker(id: "cast:tv", kind: .cast),
            "saved speaker id and kind survive save and load"
        )

        defaults.set("lg", forKey: SelectionStore.speakerKey)
        defaults.removeObject(forKey: SelectionStore.speakerKindKey)
        expect(SelectionStore.loadSpeaker(defaults: defaults) == nil, "saved speaker needs a stored kind")

        let airPlay = SpeakerDevice(id: "lg", name: "LG TV", model: "", txt: [:], kind: .airPlay)
        let cast = SpeakerDevice(id: "cast:lg", name: "LG TV", model: "", txt: [:], kind: .cast)
        let savedCast = SavedSpeaker(id: "cast:lg", kind: .cast)
        let savedAirPlay = SavedSpeaker(id: "cast:lg", kind: .airPlay)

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
