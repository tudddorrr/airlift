import Foundation
import Network
import dnssd

func isLocalNetworkDenied(_ error: NWError) -> Bool {
    if case .dns(let code) = error {
        return code == kDNSServiceErr_PolicyDenied
    }
    return false
}

enum SpeakerKind: String, Equatable {
    case airPlay
    case cast

    var label: String {
        switch self {
        case .airPlay:
            return "AirPlay"
        case .cast:
            return "Cast"
        }
    }

    var serviceType: String {
        switch self {
        case .airPlay:
            return "_airplay._tcp."
        case .cast:
            return "_googlecast._tcp."
        }
    }
}

struct SpeakerDevice: Identifiable, Equatable {
    let id: String
    let name: String
    let model: String
    let txt: [String: String]
    let kind: SpeakerKind
    let serviceName: String
    let resolvedIP: String?

    init(
        id: String,
        name: String,
        model: String,
        txt: [String: String],
        kind: SpeakerKind = .airPlay,
        serviceName: String? = nil,
        resolvedIP: String? = nil
    ) {
        self.id = id
        self.name = name
        self.model = model
        self.txt = txt
        self.kind = kind
        self.serviceName = serviceName ?? name
        self.resolvedIP = resolvedIP
    }
}

extension SpeakerDevice {
    var needsNativeAirPlay2: Bool {
        requiresNativeAirPlay2(features: txt["features"], flags: txt["flags"] ?? txt["sf"])
    }

    var txtArgument: String {
        txt.filter { key, value in
            !key.isEmpty
                && !key.contains(where: { $0.isWhitespace })
                && !value.contains(where: { $0.isWhitespace })
        }
        .sorted { $0.key < $1.key }
        .map { "\($0.key)=\($0.value)" }
        .joined(separator: " ")
    }
}

func castSpeaker(from txt: [String: String], serviceName: String, resolvedIP: String? = nil) -> SpeakerDevice {
    let rawID = nonEmptyText(txt["id"]) ?? serviceName
    let name = nonEmptyText(txt["fn"]) ?? serviceName
    let model = nonEmptyText(txt["md"]) ?? ""
    return SpeakerDevice(
        id: "cast:\(rawID)",
        name: name,
        model: model,
        txt: txt,
        kind: .cast,
        serviceName: serviceName,
        resolvedIP: resolvedIP
    )
}

func isLocalSpeaker(
    id: String,
    names: [String],
    localServiceNames: Set<String>,
    localDeviceIDs: inout Set<String>
) -> Bool {
    if names.contains(where: { localServiceNames.contains($0.lowercased()) }) {
        localDeviceIDs.insert(id)
        return true
    }
    return localDeviceIDs.contains(id)
}

func mergedCastDevices(browse: [SpeakerDevice], probe: [SpeakerDevice]) -> [SpeakerDevice] {
    var byID: [String: SpeakerDevice] = [:]
    for device in browse {
        byID[device.id] = device
    }
    for device in probe {
        if let existing = byID[device.id], existing.resolvedIP != nil, device.resolvedIP == nil {
            continue
        }
        byID[device.id] = device
    }
    return Array(byID.values)
}

private func nonEmptyText(_ value: String?) -> String? {
    guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else {
        return nil
    }
    return value
}

struct SpeakerRow: Identifiable {
    let id: String
    let speakers: [SpeakerDevice]

    var primary: SpeakerDevice {
        speakers[0]
    }

    var isPaired: Bool {
        speakers.count > 1
    }
}

func makeSpeakerRows(_ speakers: [SpeakerDevice]) -> [SpeakerRow] {
    let sorted = speakers.sorted(by: speakerOrder)
    var used = Set<String>()
    var rows: [SpeakerRow] = []

    for speaker in sorted where !used.contains(speaker.id) {
        used.insert(speaker.id)
        let name = normalizedSpeakerName(speaker.name)
        if let partner = sorted.first(where: {
            !used.contains($0.id)
                && $0.kind != speaker.kind
                && normalizedSpeakerName($0.name) == name
        }) {
            used.insert(partner.id)
            let pair = [speaker, partner].sorted(by: speakerOrder)
            rows.append(SpeakerRow(id: pair[0].id, speakers: pair))
        } else {
            rows.append(SpeakerRow(id: speaker.id, speakers: [speaker]))
        }
    }

    return rows
}

func normalizedSpeakerName(_ name: String) -> String {
    name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
}

func preferredSpeaker(in row: SpeakerRow, rememberedKind: SpeakerKind?) -> SpeakerDevice {
    if let rememberedKind, let match = row.speakers.first(where: { $0.kind == rememberedKind }) {
        return match
    }
    return row.primary
}

func speakerOrder(_ lhs: SpeakerDevice, _ rhs: SpeakerDevice) -> Bool {
    let nameOrder = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
    if nameOrder != .orderedSame {
        return nameOrder == .orderedAscending
    }
    if lhs.kind != rhs.kind {
        return lhs.kind == .airPlay
    }
    return lhs.id < rhs.id
}

func speakerList(discovered: [SpeakerDevice], active: SpeakerDevice?, isLifting: Bool) -> [SpeakerDevice] {
    guard isLifting, let active, !discovered.contains(where: { $0.id == active.id }) else {
        return discovered
    }
    var merged = discovered
    merged.append(active)
    merged.sort(by: speakerOrder)
    return merged
}

final class SpeakerBrowser {
    var onUpdate: (([SpeakerDevice], Bool) -> Void)?
    var onNetworkBlocked: ((Bool) -> Void)?
    var onPermissionPrompt: ((Bool) -> Void)?

    private var airPlayBrowser: NWBrowser?
    private var castBrowser: NWBrowser?
    private let castProbe = CastProbe()
    private var settleWork: DispatchWorkItem?
    private var settled = false
    private var active = false
    private var airPlayLatest: [SpeakerDevice] = []
    private var castLatest: [SpeakerDevice] = []
    private var castProbeLatest: [SpeakerDevice] = []
    private var latest: [SpeakerDevice] = []
    private var airPlayAwaiting = false
    private var castAwaiting = false
    private var airPlayBlocked = false
    private var castBlocked = false
    private let localServiceNames: Set<String> = {
        var names = Set<String>()
        if let localized = Host.current().localizedName {
            names.insert(localized.lowercased())
        }
        let hostName = ProcessInfo.processInfo.hostName.lowercased()
        names.insert(hostName)
        if hostName.hasSuffix(".local") {
            names.insert(String(hostName.dropLast(6)))
        }
        return names
    }()
    private var localDeviceIDs = Set<String>()

    func start() {
        stop()
        active = true
        settled = false
        airPlayLatest = []
        castLatest = []
        castProbeLatest = []
        latest = []
        airPlayBlocked = false
        castBlocked = false
        airPlayAwaiting = true
        castAwaiting = true
        onPermissionPrompt?(true)

        airPlayBrowser = makeBrowser(serviceType: "_airplay._tcp", kind: .airPlay)
        castBrowser = makeBrowser(serviceType: "_googlecast._tcp", kind: .cast)
        castProbe.onUpdate = { [weak self] devices in
            self?.handleCastProbe(devices)
        }
        castProbe.start()

        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.settled else { return }
            self.settled = true
            self.emit()
        }
        settleWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: work)
    }

    func stop() {
        active = false
        castProbe.stop()
        castProbeLatest = []
        settleWork?.cancel()
        settleWork = nil
        airPlayBrowser?.cancel()
        airPlayBrowser = nil
        castBrowser?.cancel()
        castBrowser = nil
        airPlayAwaiting = false
        castAwaiting = false
        onPermissionPrompt?(false)
    }

    private func makeBrowser(serviceType: String, kind: SpeakerKind) -> NWBrowser {
        let parameters = NWParameters()
        parameters.includePeerToPeer = false

        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: serviceType, domain: "local."), using: parameters)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            guard let self else { return }
            if kind == .airPlay {
                self.handleAirPlay(results)
            } else {
                self.handleCast(results)
            }
        }
        browser.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                self.setBlocked(false, kind: kind)
                self.setAwaiting(false, kind: kind)
            case .waiting(let error), .failed(let error):
                if isLocalNetworkDenied(error) {
                    self.setBlocked(true, kind: kind)
                }
                self.setAwaiting(false, kind: kind)
            case .cancelled:
                self.setAwaiting(false, kind: kind)
            default:
                break
            }
        }
        browser.start(queue: .main)
        return browser
    }

    private func setAwaiting(_ awaiting: Bool, kind: SpeakerKind) {
        if kind == .airPlay {
            airPlayAwaiting = awaiting
        } else {
            castAwaiting = awaiting
        }
        onPermissionPrompt?(airPlayAwaiting || castAwaiting)
    }

    private func setBlocked(_ blocked: Bool, kind: SpeakerKind) {
        if kind == .airPlay {
            airPlayBlocked = blocked
        } else {
            castBlocked = blocked
        }
        onNetworkBlocked?(airPlayBlocked || castBlocked)
    }

    private func handleAirPlay(_ results: Set<NWBrowser.Result>) {
        var devices: [SpeakerDevice] = []
        var seen = Set<String>()

        for result in results {
            guard case .bonjour(let txtRecord) = result.metadata else { continue }
            let txt = txtRecord.dictionary
            guard supportsAirPlay2(features: txt["features"]) else { continue }

            let name: String
            if case .service(let serviceName, _, _, _) = result.endpoint {
                name = serviceName
            } else {
                name = txt["name"] ?? "AirPlay speaker"
            }

            let id = txt["deviceid"] ?? name
            if isLocalSpeaker(id: id, names: [name], localServiceNames: localServiceNames, localDeviceIDs: &localDeviceIDs) {
                continue
            }
            guard seen.insert(id).inserted else { continue }

            devices.append(
                SpeakerDevice(
                    id: id,
                    name: name,
                    model: txt["model"] ?? "",
                    txt: txt,
                    kind: .airPlay,
                    serviceName: name
                )
            )
        }

        devices.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        airPlayLatest = devices
        finishUpdate()
    }

    private func handleCast(_ results: Set<NWBrowser.Result>) {
        var devices: [SpeakerDevice] = []
        var seen = Set<String>()

        for result in results {
            guard case .bonjour(let txtRecord) = result.metadata else { continue }
            let txt = txtRecord.dictionary
            let serviceName: String
            if case .service(let name, _, _, _) = result.endpoint {
                serviceName = name
            } else {
                serviceName = txt["fn"] ?? "Cast speaker"
            }

            let device = castSpeaker(from: txt, serviceName: serviceName)
            if isLocalSpeaker(
                id: device.id,
                names: [serviceName, device.name],
                localServiceNames: localServiceNames,
                localDeviceIDs: &localDeviceIDs
            ) {
                continue
            }
            guard seen.insert(device.id).inserted else { continue }

            devices.append(device)
        }

        devices.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        castLatest = devices
        finishUpdate()
    }

    private func handleCastProbe(_ devices: [SpeakerDevice]) {
        guard active else { return }
        var filtered: [SpeakerDevice] = []
        for device in devices {
            if isLocalSpeaker(
                id: device.id,
                names: [device.serviceName, device.name],
                localServiceNames: localServiceNames,
                localDeviceIDs: &localDeviceIDs
            ) {
                continue
            }
            filtered.append(device)
        }
        castProbeLatest = filtered
        finishUpdate()
    }

    private func mergedCast() -> [SpeakerDevice] {
        mergedCastDevices(browse: castLatest, probe: castProbeLatest)
    }

    private func finishUpdate() {
        let devices = (airPlayLatest + mergedCast()).sorted(by: speakerOrder)
        latest = devices
        emit()
    }

    private func emit() {
        onUpdate?(latest, settled)
    }
}
