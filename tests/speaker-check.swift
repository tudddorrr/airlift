// sources: src/Support.swift src/AirPlayFeatures.swift src/SpeakerBrowser.swift src/MDNS.swift src/CastProbe.swift
// frameworks: Network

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

        let stopped = speakerList(discovered: [], active: study, isLifting: false)
        expect(stopped.isEmpty, "speaker is dropped after stop when discovery drops it")

        let cast = castSpeaker(from: ["id": "abc", "fn": "Kitchen", "md": "Chromecast Audio"], serviceName: "Chromecast-abc")
        expect(cast.id == "cast:abc", "cast id is namespaced")
        expect(cast.name == "Kitchen", "cast uses the friendly name")
        expect(cast.serviceName == "Chromecast-abc", "cast keeps the service name for resolution")
        expect(cast.model == "Chromecast Audio", "cast keeps the model")
        expect(cast.kind == .cast, "cast kind is marked")
        expect(cast.kind.label == "Cast", "cast kind has a label")
        expect(study.kind == .airPlay, "airplay is the default kind")
        expect(study.kind.label == "AirPlay", "airplay kind has a label")

        let fallbackCast = castSpeaker(from: ["fn": "Bedroom"], serviceName: "Chromecast-bedroom")
        expect(fallbackCast.id == "cast:Chromecast-bedroom", "cast falls back to the service name")

        let lgAirPlay = SpeakerDevice(id: "air:lg", name: "LG TV", model: "", txt: [:], kind: .airPlay)
        let lgCast = SpeakerDevice(id: "cast:lg", name: "LG TV", model: "", txt: [:], kind: .cast)
        let pairedRows = makeSpeakerRows([lgCast, lgAirPlay])
        expect(pairedRows.count == 1, "same-name airplay and cast collapse into one row")
        expect(pairedRows[0].speakers.map(\.kind) == [.airPlay, .cast], "paired row orders airplay first")
        expect(preferredSpeaker(in: pairedRows[0], rememberedKind: .cast).id == "cast:lg", "paired row picks the remembered cast protocol")
        expect(preferredSpeaker(in: pairedRows[0], rememberedKind: .airPlay).id == "air:lg", "paired row picks the remembered airplay protocol")
        expect(preferredSpeaker(in: pairedRows[0], rememberedKind: nil).id == "air:lg", "paired row picks airplay when no protocol is remembered")

        let airPlaySpeaker = SpeakerDevice(id: "air", name: "Zed", model: "", txt: [:], kind: .airPlay)
        let singleRows = makeSpeakerRows([airPlaySpeaker])
        expect(singleRows.count == 1 && !singleRows[0].isPaired, "single device row is not paired")

        let otherAirPlay = SpeakerDevice(id: "air:other", name: "Kitchen", model: "", txt: [:], kind: .airPlay)
        let mixedRows = makeSpeakerRows([lgCast, otherAirPlay, lgAirPlay])
        expect(mixedRows.count == 2, "other devices stay separate")
        expect(mixedRows.map(\.id) == ["air:other", "air:lg"], "paired row sorts by name")

        let secondAirPlay = SpeakerDevice(id: "air:lg2", name: "LG TV", model: "", txt: [:], kind: .airPlay)
        expect(makeSpeakerRows([lgAirPlay, secondAirPlay]).count == 2, "same-kind duplicates stay separate")

        let castA = SpeakerDevice(id: "cast:a", name: "Alpha", model: "", txt: [:], kind: .cast)
        let castZ = SpeakerDevice(id: "cast:z", name: "Zeta", model: "", txt: [:], kind: .cast)
        let castOrdered = [castZ, castA].sorted(by: speakerOrder)
        expect(castOrdered.map(\.id) == ["cast:a", "cast:z"], "cast speakers sort by name")

        expect(isLocalNetworkDenied(.dns(DNSServiceErrorType(kDNSServiceErr_PolicyDenied))), "policy denied maps to local network denial")
        expect(!isLocalNetworkDenied(.dns(DNSServiceErrorType(kDNSServiceErr_DefunctConnection))), "other DNS errors do not map to local network denial")
        expect(!isLocalNetworkDenied(.posix(.EPERM)), "posix errors do not map to local network denial")

        var localIDs: Set<String> = []
        expect(isLocalSpeaker(id: "mine", names: ["MacBook Pro"], localServiceNames: ["macbook pro"], localDeviceIDs: &localIDs), "local service name filters the device")
        expect(localIDs == ["mine"], "local device id is remembered")
        expect(isLocalSpeaker(id: "mine", names: ["Other"], localServiceNames: [], localDeviceIDs: &localIDs), "remembered id stays filtered")
        expect(!isLocalSpeaker(id: "other", names: ["Kitchen"], localServiceNames: ["macbook pro"], localDeviceIDs: &localIDs), "foreign device passes the filter")

        let browseOnly = SpeakerDevice(id: "cast:1", name: "A", model: "", txt: [:], kind: .cast)
        let probeOnly = SpeakerDevice(id: "cast:2", name: "B", model: "", txt: [:], kind: .cast, resolvedIP: "10.0.0.2")
        let browseWithIP = SpeakerDevice(id: "cast:3", name: "C", model: "", txt: [:], kind: .cast, resolvedIP: "10.0.0.3")
        let probeNoIP = SpeakerDevice(id: "cast:3", name: "C", model: "", txt: [:], kind: .cast)
        let merged = mergedCastDevices(browse: [browseOnly, browseWithIP], probe: [probeOnly, probeNoIP])
        expect(merged.count == 3, "probe merge keeps every device id")
        expect(merged.first(where: { $0.id == "cast:3" })?.resolvedIP == "10.0.0.3", "merge keeps the browse entry that has an IP")
        expect(merged.first(where: { $0.id == "cast:2" })?.resolvedIP == "10.0.0.2", "probe entry without a browse match joins the list")

        print("speaker checks passed")
    }
}
