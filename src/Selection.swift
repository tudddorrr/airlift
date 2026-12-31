import Foundation

struct SavedSpeaker: Equatable {
    let id: String
    let kind: SpeakerKind
    let name: String
}

enum SelectionStore {
    static let sourceKey = "selectedSourceID"
    static let speakerKey = "selectedSpeakerID"
    static let speakerKindKey = "selectedSpeakerKind"
    static let speakerNameKey = "selectedSpeakerName"
    static let speakerKindsKey = "speakerKinds"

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
        return SavedSpeaker(id: id, kind: kind, name: defaults.string(forKey: speakerNameKey) ?? "")
    }

    static func saveSpeaker(_ speaker: SavedSpeaker, defaults: UserDefaults = .standard) {
        defaults.set(speaker.id, forKey: speakerKey)
        defaults.set(speaker.kind.rawValue, forKey: speakerKindKey)
        defaults.set(speaker.name, forKey: speakerNameKey)
    }

    static func rememberedSpeakerKind(named name: String, defaults: UserDefaults = .standard) -> SpeakerKind? {
        let kinds = defaults.dictionary(forKey: speakerKindsKey) as? [String: String] ?? [:]
        return kinds[normalizedSpeakerName(name)].flatMap(SpeakerKind.init(rawValue:))
    }

    static func rememberSpeakerKind(_ kind: SpeakerKind, named name: String, defaults: UserDefaults = .standard) {
        var kinds = defaults.dictionary(forKey: speakerKindsKey) as? [String: String] ?? [:]
        kinds[normalizedSpeakerName(name)] = kind.rawValue
        defaults.set(kinds, forKey: speakerKindsKey)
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
    let name = normalizedSpeakerName(saved.name)
    if !name.isEmpty {
        let sameName = selectable.filter { normalizedSpeakerName($0.name) == name }
        if let partner = sameName.first(where: { $0.kind == saved.kind }) ?? sameName.first {
            return .fallback(partner.id)
        }
    }
    return .fallback(selectable.first?.id)
}
