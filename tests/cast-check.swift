// sources: src/Support.swift src/CastProtocol.swift src/WAVStream.swift
// frameworks: Network

import Foundation
import Network

@main
struct CastCheck {
    static func main() throws {
        checkFraming()
        checkWAVHeader()
        try checkWAVServer()
        try checkPeerRefusal()
        print("cast checks passed")
    }

    private static func checkFraming() {
        let launch = CastMessage(
            sourceId: "sender-0",
            destinationId: "receiver-0",
            namespace: CastNamespace.receiver,
            payloadUtf8: "{\"type\":\"LAUNCH\"}"
        )
        let frame = CastFraming.encode(launch)
        let length = (UInt32(frame[frame.startIndex]) << 24)
            | (UInt32(frame[frame.startIndex + 1]) << 16)
            | (UInt32(frame[frame.startIndex + 2]) << 8)
            | UInt32(frame[frame.startIndex + 3])
        expect(Int(length) == frame.count - 4, "frame length prefix matches body")

        var partialParser = CastFrameParser()
        expect(partialParser.feed(frame.prefix(2)).isEmpty, "partial length prefix waits")
        expect(partialParser.feed(frame.dropFirst(2).prefix(4)).isEmpty, "partial body waits")
        let parsed = partialParser.feed(frame.dropFirst(6))
        expect(parsed == [launch], "split frame decodes")

        let binary = CastMessage(
            sourceId: "a",
            destinationId: "b",
            namespace: "urn:test",
            payloadType: 1,
            payloadBinary: Data([1, 2, 3, 4])
        )
        var binaryParser = CastFrameParser()
        let binaryParsed = binaryParser.feed(CastFraming.encode(binary))
        expect(binaryParsed == [binary], "binary payload round trips")

        let second = CastMessage(
            sourceId: "sender-0",
            destinationId: "receiver-0",
            namespace: CastNamespace.heartbeat,
            payloadUtf8: "{\"type\":\"PING\"}"
        )
        var combinedParser = CastFrameParser()
        var combined = CastFraming.encode(launch)
        combined.append(CastFraming.encode(second))
        expect(combinedParser.feed(combined) == [launch, second], "two frames decode in order")

        let payload = CastJSON.decode(CastJSON.encode(["type": "STOP", "requestId": 7]))
        expect(payload?["type"] as? String == "STOP", "json payload round trips")
        expect((payload?["requestId"] as? NSNumber)?.intValue == 7, "json number survives")

        expect(CastReceiverVolume.level(from: ["volume": ["level": 0.6]]) == 60, "receiver volume maps to percent")
        expect(CastReceiverVolume.level(from: ["volume": ["level": 0.6, "muted": true]]) == 0, "muted receiver volume reads as zero")
        expect(CastReceiverVolume.level(from: ["volume": ["level": 1.5]]) == 100, "receiver volume clamps high")
        expect(CastReceiverVolume.level(from: [:]) == nil, "missing volume stays nil")

        let deadline = Date(timeIntervalSince1970: 100)
        let late = receiverVolumeUpdate(incoming: 40, current: 60, reported: nil, ready: false, adopt: false, syncDeadline: deadline, now: deadline)
        expect(late == ReceiverVolumeUpdate(ready: true, reported: 40, volume: 40, emit: true), "sync deadline adopts a mismatched receiver volume and reports it")
        let echo = receiverVolumeUpdate(incoming: 60, current: 60, reported: nil, ready: false, adopt: false, syncDeadline: deadline, now: deadline)
        expect(echo.emit == false && echo.ready == true, "a receiver volume that echoes ours settles without reporting")
        let pending = receiverVolumeUpdate(incoming: 40, current: 60, reported: nil, ready: false, adopt: false, syncDeadline: deadline, now: deadline.addingTimeInterval(-1))
        expect(pending == ReceiverVolumeUpdate(ready: false, reported: nil, volume: 60, emit: false), "a mismatched volume before the deadline keeps waiting")
        let adopted = receiverVolumeUpdate(incoming: 40, current: 60, reported: 60, ready: true, adopt: true, syncDeadline: nil, now: Date())
        expect(adopted == ReceiverVolumeUpdate(ready: true, reported: 40, volume: 40, emit: true), "an adopting receiver reports its volume changes")
        let steady = receiverVolumeUpdate(incoming: 40, current: 60, reported: 40, ready: true, adopt: true, syncDeadline: nil, now: Date())
        expect(steady.emit == false && steady.volume == 60, "an unchanged receiver volume reports nothing")
    }

    private static func checkWAVHeader() {
        let header = WAVStream.header()
        expect(header.count == 44, "wav header is 44 bytes")
        expect(String(data: header[0..<4], encoding: .utf8) == "RIFF", "wav starts with RIFF")
        expect(String(data: header[8..<12], encoding: .utf8) == "WAVE", "wav names WAVE")
        expect(String(data: header[12..<16], encoding: .utf8) == "fmt ", "wav has fmt chunk")
        expect(String(data: header[36..<40], encoding: .utf8) == "data", "wav has data chunk")
        expect(readLE(UInt32.self, from: header, at: 4) == WAVStream.unknownSize, "unknown riff size")
        expect(readLE(UInt16.self, from: header, at: 22) == 2, "wav is stereo")
        expect(readLE(UInt32.self, from: header, at: 24) == 44100, "wav sample rate")
        expect(readLE(UInt32.self, from: header, at: 28) == 176400, "wav byte rate")
        expect(readLE(UInt16.self, from: header, at: 32) == 4, "wav block align")
        expect(readLE(UInt16.self, from: header, at: 34) == 16, "wav is 16 bit")
        expect(readLE(UInt32.self, from: header, at: 40) == WAVStream.unknownSize, "unknown data size")

        let response = String(data: WAVStream.responseHeader(), encoding: .utf8) ?? ""
        expect(response.contains("Content-Type: audio/wav"), "response names audio/wav")
    }

    private static func checkWAVServer() throws {
        let server = WAVStreamServer(localIP: "127.0.0.1", allowedClient: "127.0.0.1")
        let ready = DispatchSemaphore(value: 0)
        var port: UInt16 = 0
        server.onReady = { value in
            port = value
            ready.signal()
        }
        server.onError = { _ in
            ready.signal()
        }

        try server.start()
        expect(ready.wait(timeout: .now() + 3) == .success && port != 0, "wav server starts")

        guard let first = connect(port: port) else {
            expect(false, "wav client connects")
            return
        }
        defer { first.cancel() }

        let request = Data("GET /stream.wav HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n".utf8)
        expect(sendAll(request, on: first), "wav request sends")

        guard let firstResponse = receiveUntil(first, timeout: 3, predicate: { data in
            guard let end = data.range(of: Data("\r\n\r\n".utf8)) else { return false }
            return data.count >= end.upperBound + WAVStream.headerSize
        }) else {
            expect(false, "wav response arrives")
            return
        }

        guard let headerEnd = firstResponse.range(of: Data("\r\n\r\n".utf8)) else {
            expect(false, "wav response has headers")
            return
        }
        let responseText = String(data: firstResponse[..<headerEnd.lowerBound], encoding: .utf8) ?? ""
        expect(responseText.contains("Content-Type: audio/wav"), "wav response content type")
        let wavHeader = firstResponse.subdata(in: headerEnd.upperBound..<(headerEnd.upperBound + WAVStream.headerSize))
        expect(wavHeader == WAVStream.header(), "wav response carries the stream header")

        let firstPCM = Data([1, 2, 3, 4, 5, 6, 7, 8])
        server.append(firstPCM)
        let firstAudio = receiveUntil(first, timeout: 3, predicate: { $0.count >= firstPCM.count })
        expect(firstAudio?.prefix(firstPCM.count) == firstPCM, "wav server streams pcm")
        first.cancel()

        guard let second = connect(port: port) else {
            expect(false, "wav client reconnects")
            return
        }
        defer { second.cancel() }

        expect(sendAll(request, on: second), "wav reconnect request sends")
        guard let secondResponse = receiveUntil(second, timeout: 3, predicate: { data in
            guard let end = data.range(of: Data("\r\n\r\n".utf8)) else { return false }
            return data.count >= end.upperBound + WAVStream.headerSize
        }) else {
            expect(false, "wav reconnect response arrives")
            return
        }
        expect(secondResponse.count >= WAVStream.headerSize, "wav reconnect gets a fresh header")

        let secondPCM = Data([9, 10, 11, 12])
        server.append(secondPCM)
        let secondAudio = receiveUntil(second, timeout: 3, predicate: { $0.count >= secondPCM.count })
        expect(secondAudio?.prefix(secondPCM.count) == secondPCM, "wav server streams after reconnect")

        server.stop()
        second.cancel()
    }

    private static func checkPeerRefusal() throws {
        let server = WAVStreamServer(localIP: "127.0.0.1", allowedClient: "192.0.2.1")
        let ready = DispatchSemaphore(value: 0)
        var port: UInt16 = 0
        server.onReady = { value in
            port = value
            ready.signal()
        }
        server.onError = { _ in
            ready.signal()
        }

        try server.start()
        expect(ready.wait(timeout: .now() + 3) == .success && port != 0, "wav server starts for refusal check")

        guard let connection = connect(port: port) else {
            expect(false, "refused client connects")
            server.stop()
            return
        }
        defer { connection.cancel() }

        _ = sendAll(Data("GET /stream.wav HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n".utf8), on: connection)
        expect(connectionCloses(connection, timeout: 2), "wav server drops peers other than the speaker")
        server.stop()
    }

    private static func connectionCloses(_ connection: NWConnection, timeout: TimeInterval) -> Bool {
        let done = DispatchSemaphore(value: 0)
        var closed = false
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1024) { data, _, isComplete, error in
            closed = error != nil || isComplete || (data?.isEmpty ?? true)
            done.signal()
        }
        guard done.wait(timeout: .now() + timeout) == .success else { return false }
        return closed
    }

    private static func connect(port: UInt16) -> NWConnection? {
        guard let endpointPort = NWEndpoint.Port(rawValue: port) else { return nil }
        let connection = NWConnection(host: "127.0.0.1", port: endpointPort, using: .tcp)
        let ready = DispatchSemaphore(value: 0)
        var isReady = false
        var signaled = false
        let queue = DispatchQueue(label: "site.tscu.airlift.cast-check.client")
        connection.stateUpdateHandler = { state in
            switch state {
            case .ready:
                isReady = true
                if !signaled {
                    signaled = true
                    ready.signal()
                }
            case .failed, .cancelled:
                if !signaled {
                    signaled = true
                    ready.signal()
                }
            default:
                break
            }
        }
        connection.start(queue: queue)
        guard ready.wait(timeout: .now() + 3) == .success, isReady else {
            connection.cancel()
            return nil
        }
        return connection
    }

    private static func sendAll(_ data: Data, on connection: NWConnection) -> Bool {
        let done = DispatchSemaphore(value: 0)
        var ok = false
        connection.send(content: data, completion: .contentProcessed { error in
            ok = error == nil
            done.signal()
        })
        guard done.wait(timeout: .now() + 3) == .success else { return false }
        return ok
    }

    private static func receiveUntil(
        _ connection: NWConnection,
        timeout: TimeInterval,
        predicate: (Data) -> Bool
    ) -> Data? {
        var buffer = Data()
        let deadline = Date().addingTimeInterval(timeout)

        while !predicate(buffer) {
            let remaining = deadline.timeIntervalSinceNow
            if remaining <= 0 {
                return nil
            }

            let done = DispatchSemaphore(value: 0)
            var chunk: Data?
            var complete = false
            var failed = false
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, isComplete, error in
                chunk = data
                complete = isComplete
                failed = error != nil
                done.signal()
            }
            guard done.wait(timeout: .now() + remaining) == .success else { return nil }
            if let chunk, !chunk.isEmpty {
                buffer.append(chunk)
            }
            if failed || complete {
                break
            }
        }

        return predicate(buffer) ? buffer : nil
    }

    private static func readLE<T: FixedWidthInteger>(_ type: T.Type, from data: Data, at offset: Int) -> T {
        var value: T = 0
        _ = withUnsafeMutableBytes(of: &value) { target in
            data.copyBytes(to: target, from: offset..<(offset + MemoryLayout<T>.size))
        }
        return T(littleEndian: value)
    }
}
