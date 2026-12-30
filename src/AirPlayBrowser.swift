import Foundation
import Network
import dnssd

func isLocalNetworkDenied(_ error: NWError) -> Bool {
    if case .dns(let code) = error {
        return code == kDNSServiceErr_PolicyDenied
    }
    return false
}

struct SpeakerDevice: Identifiable, Equatable {
    let id: String
    let name: String
    let model: String
    let txt: [String: String]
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

func speakerList(discovered: [SpeakerDevice], active: SpeakerDevice?, isLifting: Bool, retained: SpeakerDevice? = nil) -> [SpeakerDevice] {
    let extra = isLifting ? active : retained
    guard let extra, !discovered.contains(where: { $0.id == extra.id }) else {
        return discovered
    }
    var merged = discovered
    merged.append(extra)
    merged.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    return merged
}

func retentionAfterDiscovery(
    selected: SpeakerDevice?,
    currentRetained: SpeakerDevice?,
    discovered: [SpeakerDevice]
) -> SpeakerDevice? {
    if let selected, !discovered.contains(where: { $0.id == selected.id }) {
        return selected
    }
    if let currentRetained, !discovered.contains(where: { $0.id == currentRetained.id }) {
        return currentRetained
    }
    return nil
}

final class AirPlayBrowser {
    var onUpdate: (([SpeakerDevice], Bool) -> Void)?
    var onNetworkBlocked: ((Bool) -> Void)?
    var onPermissionPrompt: ((Bool) -> Void)?

    private var browser: NWBrowser?
    private var settleWork: DispatchWorkItem?
    private var settled = false
    private var latest: [SpeakerDevice] = []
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
        settled = false
        latest = []
        onPermissionPrompt?(true)

        let parameters = NWParameters()
        parameters.includePeerToPeer = false

        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: "_airplay._tcp", domain: "local."), using: parameters)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            self?.handle(results)
        }
        browser.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready:
                self?.onNetworkBlocked?(false)
                self?.onPermissionPrompt?(false)
            case .waiting(let error), .failed(let error):
                if isLocalNetworkDenied(error) {
                    self?.onNetworkBlocked?(true)
                }
                self?.onPermissionPrompt?(false)
            case .cancelled:
                self?.onPermissionPrompt?(false)
            default:
                break
            }
        }
        self.browser = browser
        browser.start(queue: .main)

        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.settled else { return }
            self.settled = true
            self.emit()
        }
        settleWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: work)
    }

    func stop() {
        settleWork?.cancel()
        settleWork = nil
        browser?.cancel()
        browser = nil
        onPermissionPrompt?(false)
    }

    private func handle(_ results: Set<NWBrowser.Result>) {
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
            if localServiceNames.contains(name.lowercased()) {
                localDeviceIDs.insert(id)
                continue
            }
            if localDeviceIDs.contains(id) {
                continue
            }
            guard seen.insert(id).inserted else { continue }

            devices.append(SpeakerDevice(id: id, name: name, model: txt["model"] ?? "", txt: txt))
        }

        devices.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        latest = devices
        if !devices.isEmpty {
            settled = true
            settleWork?.cancel()
            settleWork = nil
        }
        emit()
    }

    private func emit() {
        onUpdate?(latest, settled)
    }
}
