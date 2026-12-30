import Foundation

struct SavedSpeaker: Equatable {
    let id: String
    let kind: SpeakerKind
}

enum SelectionStore {
    static let sourceKey = "selectedSourceID"
    static let speakerKey = "selectedSpeakerID"
    static let speakerKindKey = "selectedSpeakerKind"

    static func loadSource(defaults: UserDefaults = .standard) -> String? {
        defaults.string(forKey: sourceKey)
    }

    static func saveSource(_ id: String, defaults: UserDefaults = .standard) {
        defaults.set(id, forKey: sourceKey)
    }

    static func loadSpeaker(defaults: UserDefaults = .standard) -> SavedSpeaker? {
        guard let id = defaults.string(forKey: speakerKey),
              let rawKind = defaults.string(forKey: speakerKindKey),
              let kind = SpeakerKind(rawValue: rawKind) else { return nil }
        return SavedSpeaker(id: id, kind: kind)
    }

    static func saveSpeaker(_ speaker: SavedSpeaker, defaults: UserDefaults = .standard) {
        defaults.set(speaker.id, forKey: speakerKey)
        defaults.set(speaker.kind.rawValue, forKey: speakerKindKey)
    }
}

enum PendingSpeakerOutcome: Equatable {
    case inactive
    case wait
    case restored
    case fallback(String?)
}

func pendingSpeakerOutcome(
    saved: SavedSpeaker,
    selectedID: String?,
    selectable: [SpeakerDevice],
    settled: Bool
) -> PendingSpeakerOutcome {
    guard selectedID == saved.id else { return .inactive }
    if selectable.contains(where: { $0.id == saved.id && $0.kind == saved.kind }) {
        return .restored
    }
    guard settled else { return .wait }
    return .fallback(selectable.first?.id)
}
