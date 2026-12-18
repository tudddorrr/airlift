import Foundation

func parseAirPlayFeatures(_ value: String?) -> UInt64 {
    guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else {
        return 0
    }

    func parsePart(_ part: Substring) -> UInt64? {
        var text = String(part).trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("0x") || text.hasPrefix("0X") {
            text.removeFirst(2)
        }
        return UInt64(text, radix: 16)
    }

    let parts = value.split(separator: ",")
    guard let first = parts.first, let low = parsePart(first) else { return 0 }

    var features = low
    if parts.count > 1, let high = parsePart(parts[1]) {
        features |= high << 32
    }
    return features
}

// Bit 38 or bit 48 marks AirPlay 2, matching cliairplay's route test.
func supportsAirPlay2(features: String?) -> Bool {
    let value = parseAirPlayFeatures(features)
    return ((value >> 38) & 1) == 1 || ((value >> 48) & 1) == 1
}
