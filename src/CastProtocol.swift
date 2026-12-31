import Foundation

enum CastNamespace {
    static let connection = "urn:x-cast:com.google.cast.tp.connection"
    static let heartbeat = "urn:x-cast:com.google.cast.tp.heartbeat"
    static let receiver = "urn:x-cast:com.google.cast.receiver"
    static let media = "urn:x-cast:com.google.cast.media"
    static let defaultMediaReceiver = "CC1AD845"
}

struct CastMessage: Equatable {
    var protocolVersion: Int = 0
    var sourceId: String
    var destinationId: String
    var namespace: String
    var payloadType: Int = 0
    var payloadUtf8: String?
    var payloadBinary: Data?

    func encode() -> Data {
        var writer = ProtoWriter()
        writer.writeVarintField(1, UInt64(protocolVersion))
        writer.writeStringField(2, sourceId)
        writer.writeStringField(3, destinationId)
        writer.writeStringField(4, namespace)
        writer.writeVarintField(5, UInt64(payloadType))

        if payloadType == 1 {
            if let payloadBinary {
                writer.writeBytesField(7, payloadBinary)
            }
        } else if let payloadUtf8 {
            writer.writeStringField(6, payloadUtf8)
        }

        return writer.data
    }

    static func decode(_ data: Data) -> CastMessage? {
        var reader = ProtoReader(bytes: Array(data))
        var message = CastMessage(sourceId: "", destinationId: "", namespace: "")
        var sawSource = false
        var sawDestination = false
        var sawNamespace = false

        while !reader.isAtEnd {
            guard let key = reader.readVarint() else { return nil }
            let field = Int(key >> 3)
            let wireType = Int(key & 0x07)

            switch field {
            case 1:
                guard wireType == 0, let value = reader.readVarint() else { return nil }
                message.protocolVersion = Int(value)
            case 2:
                guard wireType == 2, let value = reader.readString() else { return nil }
                message.sourceId = value
                sawSource = true
            case 3:
                guard wireType == 2, let value = reader.readString() else { return nil }
                message.destinationId = value
                sawDestination = true
            case 4:
                guard wireType == 2, let value = reader.readString() else { return nil }
                message.namespace = value
                sawNamespace = true
            case 5:
                guard wireType == 0, let value = reader.readVarint() else { return nil }
                message.payloadType = Int(value)
            case 6:
                guard wireType == 2, let value = reader.readString() else { return nil }
                message.payloadUtf8 = value
            case 7:
                guard wireType == 2, let value = reader.readBytes() else { return nil }
                message.payloadBinary = Data(value)
            default:
                guard reader.skipField(wireType: wireType) else { return nil }
            }
        }

        guard sawSource, sawDestination, sawNamespace else { return nil }
        return message
    }
}

enum CastFraming {
    static let maxFrameLength = 1024 * 1024

    static func encode(_ message: CastMessage) -> Data {
        let body = message.encode()
        var frame = Data(capacity: 4 + body.count)
        let length = UInt32(body.count).bigEndian
        withUnsafeBytes(of: length) { frame.append(contentsOf: $0) }
        frame.append(body)
        return frame
    }
}

struct CastFrameParser {
    private var buffer: [UInt8] = []

    mutating func feed(_ data: Data) -> [CastMessage] {
        buffer.append(contentsOf: data)
        var messages: [CastMessage] = []

        while buffer.count >= 4 {
            let length = (UInt32(buffer[0]) << 24)
                | (UInt32(buffer[1]) << 16)
                | (UInt32(buffer[2]) << 8)
                | UInt32(buffer[3])
            guard length > 0, Int(length) <= CastFraming.maxFrameLength else {
                buffer.removeAll()
                break
            }

            let total = 4 + Int(length)
            guard buffer.count >= total else { break }

            let body = Data(buffer[4..<total])
            buffer.removeFirst(total)
            if let message = CastMessage.decode(body) {
                messages.append(message)
            }
        }

        return messages
    }
}

enum CastReceiverVolume {
    static func level(from status: [String: Any]) -> Int? {
        guard let volume = status["volume"] as? [String: Any],
              let level = (volume["level"] as? NSNumber)?.doubleValue else { return nil }
        if (volume["muted"] as? Bool) == true {
            return 0
        }
        return min(100, max(0, Int((level * 100).rounded())))
    }
}

struct ReceiverVolumeUpdate: Equatable {
    var ready: Bool
    var reported: Int?
    var volume: Int
    var emit: Bool
}

func receiverVolumeUpdate(
    incoming: Int,
    current: Int,
    reported: Int?,
    ready: Bool,
    adopt: Bool,
    syncDeadline: Date?,
    now: Date
) -> ReceiverVolumeUpdate {
    if !adopt, !ready {
        if abs(incoming - current) <= 1 {
            return ReceiverVolumeUpdate(ready: true, reported: incoming, volume: incoming, emit: false)
        }
        if let syncDeadline, now >= syncDeadline {
            return ReceiverVolumeUpdate(ready: true, reported: incoming, volume: incoming, emit: true)
        }
        return ReceiverVolumeUpdate(ready: false, reported: reported, volume: current, emit: false)
    }
    guard reported != incoming else {
        return ReceiverVolumeUpdate(ready: ready, reported: reported, volume: current, emit: false)
    }
    return ReceiverVolumeUpdate(ready: ready, reported: incoming, volume: incoming, emit: true)
}

enum CastJSON {
    static func encode(_ object: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object),
              let text = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return text
    }

    static func decode(_ text: String?) -> [String: Any]? {
        guard let data = text?.data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }
}

private struct ProtoWriter {
    var data = Data()

    mutating func writeVarintField(_ field: Int, _ value: UInt64) {
        writeTag(field, wireType: 0)
        writeVarint(value)
    }

    mutating func writeStringField(_ field: Int, _ value: String) {
        writeTag(field, wireType: 2)
        let bytes = Array(value.utf8)
        writeVarint(UInt64(bytes.count))
        data.append(contentsOf: bytes)
    }

    mutating func writeBytesField(_ field: Int, _ value: Data) {
        writeTag(field, wireType: 2)
        writeVarint(UInt64(value.count))
        data.append(value)
    }

    private mutating func writeTag(_ field: Int, wireType: Int) {
        writeVarint(UInt64((field << 3) | wireType))
    }

    private mutating func writeVarint(_ value: UInt64) {
        var remaining = value
        while true {
            var byte = UInt8(remaining & 0x7F)
            remaining >>= 7
            if remaining != 0 {
                byte |= 0x80
            }
            data.append(byte)
            if remaining == 0 {
                break
            }
        }
    }
}

private struct ProtoReader {
    let bytes: [UInt8]
    private var index = 0

    init(bytes: [UInt8]) {
        self.bytes = bytes
    }

    var isAtEnd: Bool {
        index >= bytes.count
    }

    mutating func readVarint() -> UInt64? {
        var result: UInt64 = 0
        var shift = 0
        while index < bytes.count, shift < 64 {
            let byte = bytes[index]
            index += 1
            result |= UInt64(byte & 0x7F) << shift
            if byte & 0x80 == 0 {
                return result
            }
            shift += 7
        }
        return nil
    }

    mutating func readString() -> String? {
        guard let bytes = readBytes() else { return nil }
        return String(bytes: bytes, encoding: .utf8)
    }

    mutating func readBytes() -> [UInt8]? {
        guard let length = readVarint(), length <= UInt64(bytes.count - index) else { return nil }
        let count = Int(length)
        let slice = Array(bytes[index..<(index + count)])
        index += count
        return slice
    }

    mutating func skipField(wireType: Int) -> Bool {
        switch wireType {
        case 0:
            return readVarint() != nil
        case 1:
            guard bytes.count - index >= 8 else { return false }
            index += 8
            return true
        case 2:
            return readBytes() != nil
        case 5:
            guard bytes.count - index >= 4 else { return false }
            index += 4
            return true
        default:
            return false
        }
    }
}
