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

final class SessionLog {
    private let queue = DispatchQueue(label: "site.tscu.airlift.session-log")
    private let url: URL
    private let formatter: DateFormatter
    private var handle: FileHandle?

    init() {
        let directory = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Airlift")
        url = directory.appendingPathComponent("session.log")
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        self.formatter = formatter
    }

    func write(_ text: String) {
        queue.async { [weak self] in
            self?.append(text)
        }
    }

    private func append(_ text: String) {
        if handle == nil {
            let directory = url.deletingLastPathComponent()
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            if !FileManager.default.fileExists(atPath: url.path) {
                FileManager.default.createFile(atPath: url.path, contents: nil)
            }
            handle = try? FileHandle(forWritingTo: url)
            _ = try? handle?.seekToEnd()
        }
        let line = "[\(formatter.string(from: Date()))] \(text)\n"
        if let data = line.data(using: .utf8) {
            try? handle?.write(contentsOf: data)
        }
    }
}
