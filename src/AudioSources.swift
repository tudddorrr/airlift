import Foundation
import CoreAudio

struct SourceItem: Identifiable, Equatable {
    let id: String
    let name: String
    let deviceID: AudioObjectID
    let inputChannels: Int
    let transportType: UInt32
}

enum SourceError: Error, LocalizedError {
    case noDevices
    case deviceNotFound(String)
    case noAudioInput(String)

    var errorDescription: String? {
        switch self {
        case .noDevices:
            return "No audio devices found"
        case .deviceNotFound(let name):
            return "Audio device \(name) was not found"
        case .noAudioInput(let name):
            return "\(name) has no audio input"
        }
    }
}

enum AudioSourceCatalog {
    private static func stringProperty(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var value: CFString?
        var size = UInt32(MemoryLayout<CFString?>.size)
        let status = withUnsafeMutablePointer(to: &value) { pointer in
            AudioObjectGetPropertyData(id, &address, 0, nil, &size, UnsafeMutableRawPointer(pointer))
        }
        guard status == noErr, let value else { return nil }
        return value as String
    }

    private static func channelCount(_ id: AudioObjectID, scope: AudioObjectPropertyScope) -> Int {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: 16)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, raw) == noErr else { return 0 }
        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return list.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    private static func uint32Property(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> UInt32 {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value)
        return status == noErr ? value : 0
    }

    private static func deviceIDs() -> [AudioObjectID] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr, size > 0 else {
            return []
        }
        let count = Int(size) / MemoryLayout<AudioObjectID>.size
        var ids = [AudioObjectID](repeating: 0, count: count)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &ids)
        return status == noErr ? ids : []
    }

    private static func allDevices() -> [SourceItem] {
        let devices = deviceIDs().compactMap { id -> SourceItem? in
            guard let name = stringProperty(id, kAudioObjectPropertyName), !name.isEmpty else { return nil }
            let uid = stringProperty(id, kAudioDevicePropertyDeviceUID) ?? "device-\(id)"
            return SourceItem(
                id: uid,
                name: name,
                deviceID: id,
                inputChannels: channelCount(id, scope: kAudioObjectPropertyScopeInput),
                transportType: uint32Property(id, kAudioDevicePropertyTransportType)
            )
        }
        return sortedByName(devices)
    }

    static func isShown(_ source: SourceItem) -> Bool {
        source.inputChannels > 0 || source.transportType == kAudioDeviceTransportTypeAggregate
    }

    static func sortedByName(_ sources: [SourceItem]) -> [SourceItem] {
        sources.sorted { left, right in
            let order = left.name.localizedCaseInsensitiveCompare(right.name)
            if order == .orderedSame {
                return left.id < right.id
            }
            return order == .orderedAscending
        }
    }

    static func currentSources() -> [SourceItem] {
        allDevices().filter(isShown)
    }

    static func resolveSource(query: String?) -> Result<SourceItem, SourceError> {
        let sources = allDevices()
        guard !sources.isEmpty else { return .failure(.noDevices) }

        let trimmed = query?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let match: SourceItem?
        if trimmed.isEmpty {
            match = sources.first(where: { $0.inputChannels > 0 }) ?? sources.first
        } else {
            match = sources.first { item in
                item.name.caseInsensitiveCompare(trimmed) == .orderedSame
                    || item.id.caseInsensitiveCompare(trimmed) == .orderedSame
            }
        }

        guard let device = match else { return .failure(.deviceNotFound(trimmed)) }
        guard device.inputChannels > 0 else { return .failure(.noAudioInput(device.name)) }
        return .success(device)
    }
}
