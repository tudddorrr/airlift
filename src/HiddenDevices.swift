import Foundation

enum HiddenDeviceStore {
    static let sourceKey = "hiddenSourceIDs"
    static let speakerKey = "hiddenSpeakerIDs"

    static func load(key: String, defaults: UserDefaults = .standard) -> Set<String> {
        Set(defaults.stringArray(forKey: key) ?? [])
    }

    static func save(_ ids: Set<String>, key: String, defaults: UserDefaults = .standard) {
        defaults.set(ids.sorted(), forKey: key)
    }
}

func visibleDevices<Device>(
    _ devices: [Device],
    hiddenIDs: Set<String>,
    showHidden: Bool,
    id: (Device) -> String
) -> [Device] {
    devices.filter { showHidden || !hiddenIDs.contains(id($0)) }
}

func selectableDevices<Device>(
    _ devices: [Device],
    hiddenIDs: Set<String>,
    id: (Device) -> String
) -> [Device] {
    devices.filter { !hiddenIDs.contains(id($0)) }
}

func toggledHiddenIDs(_ hiddenIDs: Set<String>, id: String, selectedID: String?) -> Set<String>? {
    if hiddenIDs.contains(id) {
        return hiddenIDs.subtracting([id])
    }
    guard id != selectedID else { return nil }
    return hiddenIDs.union([id])
}
