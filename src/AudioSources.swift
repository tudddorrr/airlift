import Foundation
import CoreAudio

enum SourceKind: Equatable {
    case input
    case systemTap
    case deviceTap
}

struct SourceItem: Identifiable, Equatable {
    let id: String
    let name: String
    let deviceID: AudioObjectID
    let inputChannels: Int
    let transportType: UInt32
    let kind: SourceKind

    init(
        id: String,
        name: String,
        deviceID: AudioObjectID,
        inputChannels: Int,
        transportType: UInt32,
        kind: SourceKind = .input
    ) {
        self.id = id
        self.name = name
        self.deviceID = deviceID
        self.inputChannels = inputChannels
        self.transportType = transportType
        self.kind = kind
    }

    var isTap: Bool {
        kind != .input
    }

    var needsInputChannels: Bool {
        !isTap && inputChannels == 0
    }
}

enum SourceError: Error, LocalizedError {
    case noInputDevice
    case deviceNotFound(String)
    case noAudioInput(String)

    var errorDescription: String? {
        switch self {
        case .noInputDevice:
            return "No audio input device found"
        case .deviceNotFound(let name):
            return "Audio device \(name) was not found"
        case .noAudioInput(let name):
            return "\(name) has no audio input"
        }
    }
}

enum AudioSourceCatalog {
    static let tapAggregateUIDPrefix = "site.tscu.airlift.tap."

    static func isInternalDevice(uid: String) -> Bool {
        uid.hasPrefix(tapAggregateUIDPrefix)
    }

    static func stringProperty(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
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

    static func defaultOutputDevice() -> AudioObjectID? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var device: AudioObjectID = 0
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
        return status == noErr && device != 0 ? device : nil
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

    static let systemAudioSource = SourceItem(
        id: "system-audio",
        name: "System audio",
        deviceID: 0,
        inputChannels: 0,
        transportType: 0,
        kind: .systemTap
    )

    static func sourceKind(inputChannels: Int, outputChannels: Int, transportType: UInt32) -> SourceKind {
        if inputChannels == 0,
           outputChannels > 0,
           transportType != kAudioDeviceTransportTypeAggregate {
            return .deviceTap
        }
        return .input
    }

    private static func allDevices() -> [SourceItem] {
        let devices = deviceIDs().compactMap { id -> SourceItem? in
            guard let name = stringProperty(id, kAudioObjectPropertyName), !name.isEmpty else { return nil }
            let uid = stringProperty(id, kAudioDevicePropertyDeviceUID) ?? "device-\(id)"
            guard !isInternalDevice(uid: uid) else { return nil }
            let inputs = channelCount(id, scope: kAudioObjectPropertyScopeInput)
            let outputs = channelCount(id, scope: kAudioObjectPropertyScopeOutput)
            let transport = uint32Property(id, kAudioDevicePropertyTransportType)
            let kind = sourceKind(inputChannels: inputs, outputChannels: outputs, transportType: transport)
            return SourceItem(
                id: uid,
                name: name,
                deviceID: id,
                inputChannels: inputs,
                transportType: transport,
                kind: kind
            )
        }
        return sortedByName(devices)
    }

    static func isShown(_ source: SourceItem) -> Bool {
        source.isTap || source.inputChannels > 0 || source.transportType == kAudioDeviceTransportTypeAggregate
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
        sortedByName(allDevices().filter(isShown) + [systemAudioSource])
    }

    static func outputDeviceID(uid: String) -> AudioObjectID? {
        deviceIDs().first { id in
            channelCount(id, scope: kAudioObjectPropertyScopeOutput) > 0
                && stringProperty(id, kAudioDevicePropertyDeviceUID) == uid
        }
    }

    static func defaultOutputUID() -> String? {
        guard let device = defaultOutputDevice() else { return nil }
        return stringProperty(device, kAudioDevicePropertyDeviceUID)
    }

    static func tappedOutputUID(for source: SourceItem, defaultOutputUID: String?) -> String? {
        guard source.isTap else { return nil }
        switch source.kind {
        case .deviceTap:
            return source.id
        case .systemTap:
            return defaultOutputUID
        case .input:
            return nil
        }
    }

    static func matchSource(query: String?, in sources: [SourceItem]) -> Result<SourceItem, SourceError> {
        let trimmed = query?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmed.isEmpty {
            guard let input = sources.first(where: { !$0.isTap && $0.inputChannels > 0 }) else {
                return .failure(.noInputDevice)
            }
            return .success(input)
        }
        guard let device = sources.first(where: { item in
            item.name.caseInsensitiveCompare(trimmed) == .orderedSame
                || item.id.caseInsensitiveCompare(trimmed) == .orderedSame
        }) else {
            return .failure(.deviceNotFound(trimmed))
        }
        guard device.isTap || device.inputChannels > 0 else {
            return .failure(.noAudioInput(device.name))
        }
        return .success(device)
    }

    static func resolveSource(query: String?) -> Result<SourceItem, SourceError> {
        matchSource(query: query, in: currentSources())
    }
}
