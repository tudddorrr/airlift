import Foundation
import Darwin

struct MDNSRecord {
    let name: String
    let type: UInt16
    let ptrName: String?
    let srvTarget: String?
    let srvPort: UInt16?
    let txt: [String: String]?
    let ipv4: String?
}

enum MDNS {
    static func query(name: String) -> Data {
        var data = Data()
        appendUInt16(0, to: &data)
        appendUInt16(0, to: &data)
        appendUInt16(1, to: &data)
        appendUInt16(0, to: &data)
        appendUInt16(0, to: &data)
        appendUInt16(0, to: &data)

        for label in name.split(separator: ".") {
            let bytes = Array(label.utf8)
            data.append(UInt8(bytes.count))
            data.append(contentsOf: bytes)
        }
        data.append(0)
        appendUInt16(12, to: &data)
        appendUInt16(0x8001, to: &data)
        return data
    }

    static func parse(_ data: Data) -> [MDNSRecord] {
        let bytes = Array(data)
        guard bytes.count >= 12 else { return [] }

        let questionCount = Int(readUInt16(bytes, at: 4))
        let answerCount = Int(readUInt16(bytes, at: 6))
        let authorityCount = Int(readUInt16(bytes, at: 8))
        let additionalCount = Int(readUInt16(bytes, at: 10))
        var offset = 12

        for _ in 0..<questionCount {
            guard let next = skipName(bytes, at: offset) else { return [] }
            offset = next + 4
            guard offset <= bytes.count else { return [] }
        }

        var records: [MDNSRecord] = []
        let total = answerCount + authorityCount + additionalCount
        for _ in 0..<total {
            guard let (name, afterName) = readName(bytes, at: offset) else { break }
            guard afterName + 10 <= bytes.count else { break }
            let type = readUInt16(bytes, at: afterName)
            let length = Int(readUInt16(bytes, at: afterName + 8))
            let rdataStart = afterName + 10
            let rdataEnd = rdataStart + length
            guard rdataEnd <= bytes.count else { break }

            var ptrName: String?
            var srvTarget: String?
            var srvPort: UInt16?
            var txt: [String: String]?
            var ipv4: String?

            switch type {
            case 12:
                ptrName = readName(bytes, at: rdataStart)?.name
            case 33:
                if rdataEnd - rdataStart >= 6, let (target, _) = readName(bytes, at: rdataStart + 6) {
                    srvTarget = target
                    srvPort = readUInt16(bytes, at: rdataStart + 4)
                }
            case 16:
                txt = parseTXT(bytes, start: rdataStart, end: rdataEnd)
            case 1:
                if length == 4 {
                    ipv4 = "\(bytes[rdataStart]).\(bytes[rdataStart + 1]).\(bytes[rdataStart + 2]).\(bytes[rdataStart + 3])"
                }
            default:
                break
            }

            records.append(
                MDNSRecord(
                    name: name,
                    type: type,
                    ptrName: ptrName,
                    srvTarget: srvTarget,
                    srvPort: srvPort,
                    txt: txt,
                    ipv4: ipv4
                )
            )
            offset = rdataEnd
        }
        return records
    }

    private static func appendUInt16(_ value: UInt16, to data: inout Data) {
        var big = value.bigEndian
        withUnsafeBytes(of: &big) { data.append(contentsOf: $0) }
    }

    private static func readUInt16(_ bytes: [UInt8], at offset: Int) -> UInt16 {
        guard offset + 2 <= bytes.count else { return 0 }
        return (UInt16(bytes[offset]) << 8) | UInt16(bytes[offset + 1])
    }

    private static func skipName(_ bytes: [UInt8], at offset: Int) -> Int? {
        readName(bytes, at: offset)?.next
    }

    private static func readName(_ bytes: [UInt8], at start: Int) -> (name: String, next: Int)? {
        var labels: [String] = []
        var offset = start
        var next: Int?
        var jumps = 0

        while offset < bytes.count {
            let length = bytes[offset]
            if length == 0 {
                offset += 1
                break
            }
            if length & 0xC0 == 0xC0 {
                guard offset + 1 < bytes.count else { return nil }
                let pointer = (Int(length & 0x3F) << 8) | Int(bytes[offset + 1])
                if next == nil {
                    next = offset + 2
                }
                offset = pointer
                jumps += 1
                if jumps > 16 {
                    return nil
                }
                continue
            }
            guard length < 0x40 else { return nil }
            let labelStart = offset + 1
            let labelEnd = labelStart + Int(length)
            guard labelEnd <= bytes.count else { return nil }
            labels.append(String(decoding: bytes[labelStart..<labelEnd], as: UTF8.self))
            offset = labelEnd
        }

        return (labels.joined(separator: "."), next ?? offset)
    }

    private static func parseTXT(_ bytes: [UInt8], start: Int, end: Int) -> [String: String] {
        var values: [String: String] = [:]
        var offset = start
        while offset < end {
            let length = Int(bytes[offset])
            offset += 1
            guard offset + length <= end else { break }
            let entry = String(decoding: bytes[offset..<(offset + length)], as: UTF8.self)
            offset += length
            if let equals = entry.firstIndex(of: "=") {
                let key = String(entry[..<equals])
                let value = String(entry[entry.index(after: equals)...])
                if !key.isEmpty {
                    values[key] = value
                }
            }
        }
        return values
    }
}
