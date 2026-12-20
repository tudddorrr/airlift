import Foundation

enum StreamFormat {
    static let sampleRate = 44100
}

func fourCC(_ status: OSStatus) -> String {
    let value = UInt32(bitPattern: status)
    let bytes = [
        UInt8((value >> 24) & 0xff),
        UInt8((value >> 16) & 0xff),
        UInt8((value >> 8) & 0xff),
        UInt8(value & 0xff),
    ]
    if bytes.allSatisfy({ $0 >= 32 && $0 < 127 }), let text = String(bytes: bytes, encoding: .ascii) {
        return "'\(text)' (\(status))"
    }
    return "\(status)"
}

enum CaptureError: Error {
    case permissionDenied
    case sourceUnavailable(String)
    case unsupportedFormat
    case osStatus(String)

    var message: String {
        switch self {
        case .permissionDenied:
            return "Airlift doesn't have permission to capture audio"
        case .sourceUnavailable(let message):
            return message
        case .unsupportedFormat:
            return "The audio device uses a format Airlift can't read"
        case .osStatus(let message):
            return message
        }
    }
}

final class Flag {
    private let lock = NSLock()
    private var value = false

    func set() {
        lock.lock()
        value = true
        lock.unlock()
    }

    var isSet: Bool {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}

func normalizedAudioLevel(_ level: Double, floorDecibels: Double = -55, rangeDecibels: Double = 50) -> Double {
    let decibels = 20 * log10(max(0.00001, level))
    return max(0, min(1, (decibels - floorDecibels) / rangeDecibels))
}

struct ToggleGate {
    private var lastAccepted: TimeInterval?

    mutating func shouldAccept(at time: TimeInterval, interval: TimeInterval) -> Bool {
        if let lastAccepted, time - lastAccepted < interval {
            return false
        }
        lastAccepted = time
        return true
    }
}
