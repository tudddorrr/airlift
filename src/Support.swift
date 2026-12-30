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
    case audioPermissionDenied
    case sourceUnavailable(String)
    case unsupportedFormat
    case osStatus(String)

    var message: String {
        switch self {
        case .permissionDenied:
            return "Airlift doesn't have permission to capture audio"
        case .audioPermissionDenied:
            return "Airlift doesn't have permission to record system audio"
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
    static let shared = SessionLog(
        url: FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/Airlift")
            .appendingPathComponent("session.log")
    )

    private static let maxBytes = 2_000_000
    private static let keptFiles = 2

    private let queue = DispatchQueue(label: "site.tscu.airlift.session-log")
    private let url: URL
    private let maxBytes: Int
    private let keptFiles: Int
    private let formatter: DateFormatter
    private var handle: FileHandle?
    private var size = 0

    init(url: URL, maxBytes: Int = SessionLog.maxBytes, keptFiles: Int = SessionLog.keptFiles) {
        self.url = url
        self.maxBytes = maxBytes
        self.keptFiles = keptFiles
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
        let line = "[\(formatter.string(from: Date()))] \(text)\n"
        guard let data = line.data(using: .utf8) else { return }

        openIfNeeded()
        if size > 0, size + data.count > maxBytes {
            rotate()
        }

        guard let handle else { return }
        do {
            try handle.write(contentsOf: data)
            size += data.count
        } catch {
            self.handle = nil
        }
    }

    private func openIfNeeded() {
        guard handle == nil else { return }

        let directory = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: nil)
        }
        handle = try? FileHandle(forWritingTo: url)
        _ = try? handle?.seekToEnd()
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        size = (attributes?[.size] as? Int) ?? 0
    }

    private func rotate() {
        let fileManager = FileManager.default
        try? handle?.close()
        handle = nil
        size = 0

        let oldest = url.appendingPathExtension(String(keptFiles))
        try? fileManager.removeItem(at: oldest)
        for index in stride(from: keptFiles - 1, through: 1, by: -1) {
            let source = url.appendingPathExtension(String(index))
            let destination = url.appendingPathExtension(String(index + 1))
            if fileManager.fileExists(atPath: source.path) {
                try? fileManager.moveItem(at: source, to: destination)
            }
        }
        if fileManager.fileExists(atPath: url.path) {
            try? fileManager.moveItem(at: url, to: url.appendingPathExtension("1"))
        }

        openIfNeeded()
    }
}
