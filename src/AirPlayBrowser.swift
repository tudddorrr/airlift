import Foundation
import Network

struct SpeakerDevice: Identifiable, Equatable {
    let id: String
    let name: String
    let model: String
    let txt: [String: String]
}

extension SpeakerDevice {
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

final class AirPlayBrowser {
    var onUpdate: (([SpeakerDevice], Bool) -> Void)?
    var onNetworkBlocked: ((Bool) -> Void)?

    private var browser: NWBrowser?
    private var settleWork: DispatchWorkItem?
    private var settled = false
    private var latest: [SpeakerDevice] = []
    private let localServiceName = Host.current().localizedName

    func start() {
        stop()
        settled = false
        latest = []
        onNetworkBlocked?(false)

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
            case .waiting(_), .failed(_):
                self?.onNetworkBlocked?(true)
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

            if let localServiceName,
               name.localizedCaseInsensitiveCompare(localServiceName) == .orderedSame {
                continue
            }

            let id = txt["deviceid"] ?? name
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
