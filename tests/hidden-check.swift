// sources: src/HiddenDevices.swift

import Foundation

@main
struct HiddenCheck {
    static func main() {
        let devices = [
            (id: "a", name: "Alpha"),
            (id: "b", name: "Beta"),
            (id: "c", name: "Gamma"),
        ]
        let hidden: Set<String> = ["b"]

        let visible = visibleDevices(devices, hiddenIDs: hidden, showHidden: false) { $0.id }
        expect(visible.map(\.id) == ["a", "c"], "hidden devices stay out of the list by default")

        let shown = visibleDevices(devices, hiddenIDs: hidden, showHidden: true) { $0.id }
        expect(shown.map(\.id) == ["a", "b", "c"], "hidden devices appear inline when shown")

        let selectable = selectableDevices(devices, hiddenIDs: hidden) { $0.id }
        expect(selectable.map(\.id) == ["a", "c"], "hidden devices never become selectable")

        expect(
            toggledHiddenIDs([], id: "a", selectedID: "b") == Set(["a"]),
            "hiding an unselected device records its id"
        )
        expect(
            toggledHiddenIDs([], id: "a", selectedID: "a") == nil,
            "the selected device cannot be hidden"
        )
        expect(
            toggledHiddenIDs(["a"], id: "a", selectedID: nil) == Set<String>(),
            "unhiding removes the id"
        )

        let suite = "airlift.hidden-check.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        expect(HiddenDeviceStore.load(key: HiddenDeviceStore.sourceKey, defaults: defaults).isEmpty, "hidden list starts empty")

        HiddenDeviceStore.save(["z", "a"], key: HiddenDeviceStore.sourceKey, defaults: defaults)
        expect(
            HiddenDeviceStore.load(key: HiddenDeviceStore.sourceKey, defaults: defaults) == ["a", "z"],
            "hidden ids survive save and load"
        )

        HiddenDeviceStore.save([], key: HiddenDeviceStore.sourceKey, defaults: defaults)
        expect(
            HiddenDeviceStore.load(key: HiddenDeviceStore.sourceKey, defaults: defaults).isEmpty,
            "saving an empty set clears stored ids"
        )

        print("hidden checks passed")
    }
}
