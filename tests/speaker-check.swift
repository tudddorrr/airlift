import Foundation
import Network
import dnssd

@main
struct SpeakerCheck {
    static func main() {
        let study = SpeakerDevice(id: "study", name: "Study", model: "AudioAccessory5,1", txt: [:])
        let mac = SpeakerDevice(id: "mac", name: "MacBook Pro", model: "MacBookPro18,3", txt: [:])

        let lifted = speakerList(discovered: [mac], active: study, isLifting: true)
        expect(lifted.map(\.id) == ["mac", "study"], "active speaker stays listed while lifting")

        let idle = speakerList(discovered: [mac], active: study, isLifting: false)
        expect(idle.map(\.id) == ["mac"], "discovered list stands alone when idle")

        let present = speakerList(discovered: [study, mac], active: study, isLifting: true)
        expect(present.map(\.id) == ["study", "mac"], "active speaker is not duplicated")

        let empty = speakerList(discovered: [], active: study, isLifting: true)
        expect(empty.map(\.id) == ["study"], "active speaker remains listed when mDNS drops")

        let retained = speakerList(discovered: [], active: nil, isLifting: false, retained: study)
        expect(retained.map(\.id) == ["study"], "retained speaker stays after stop")

        let returned = speakerList(discovered: [study], active: nil, isLifting: false, retained: study)
        expect(returned.map(\.id) == ["study"], "returned speaker is not duplicated")

        let retainedAfterDrop = retentionAfterDiscovery(
            selected: study,
            currentRetained: nil,
            discovered: [mac]
        )
        expect(retainedAfterDrop?.id == "study", "selected speaker stays retained when discovery drops it")

        let clearedAfterReturn = retentionAfterDiscovery(
            selected: study,
            currentRetained: study,
            discovered: [study, mac]
        )
        expect(clearedAfterReturn == nil, "retained speaker clears when discovery returns")

        expect(isLocalNetworkDenied(.dns(DNSServiceErrorType(kDNSServiceErr_PolicyDenied))), "policy denied maps to local network denial")
        expect(!isLocalNetworkDenied(.dns(DNSServiceErrorType(kDNSServiceErr_DefunctConnection))), "other DNS errors do not map to local network denial")
        expect(!isLocalNetworkDenied(.posix(.EPERM)), "posix errors do not map to local network denial")

        print("speaker checks passed")
    }
}
