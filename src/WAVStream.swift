import Foundation
import Network

enum WAVStream {
    static let headerSize = 44
    static let unknownSize: UInt32 = 0xFFFFFFFF

    static func header(
        sampleRate: Int = StreamFormat.sampleRate,
        channels: Int = 2,
        bitsPerSample: Int = 16,
        dataSize: UInt32 = unknownSize
    ) -> Data {
        let blockAlign = channels * bitsPerSample / 8
        let byteRate = sampleRate * blockAlign
        let riffSize = dataSize == unknownSize ? unknownSize : dataSize + 36

        var data = Data(capacity: headerSize)
        data.append(contentsOf: Array("RIFF".utf8))
        appendLE(UInt32(riffSize), to: &data)
        data.append(contentsOf: Array("WAVE".utf8))
        data.append(contentsOf: Array("fmt ".utf8))
        appendLE(UInt32(16), to: &data)
        appendLE(UInt16(1), to: &data)
        appendLE(UInt16(channels), to: &data)
        appendLE(UInt32(sampleRate), to: &data)
        appendLE(UInt32(byteRate), to: &data)
        appendLE(UInt16(blockAlign), to: &data)
        appendLE(UInt16(bitsPerSample), to: &data)
        data.append(contentsOf: Array("data".utf8))
        appendLE(UInt32(dataSize), to: &data)
        return data
    }

    static func responseHeader() -> Data {
        Data(
            "HTTP/1.1 200 OK\r\nContent-Type: audio/wav\r\nCache-Control: no-cache\r\nAccept-Ranges: none\r\nConnection: close\r\n\r\n".utf8
        )
    }

    private static func appendLE<T: FixedWidthInteger>(_ value: T, to data: inout Data) {
        var little = value.littleEndian
        withUnsafeBytes(of: &little) { data.append(contentsOf: $0) }
    }
}

final class WAVStreamServer {
    var onReady: ((UInt16) -> Void)?
    var onError: ((String) -> Void)?

    private let queue = DispatchQueue(label: "site.tscu.airlift.wav-stream")
    private let queueKey = DispatchSpecificKey<Bool>()
    private var listener: NWListener?
    private var clients: [ObjectIdentifier: StreamClient] = [:]
    private var stopped = false
    private let sampleRate: Int
    private let channels: Int
    private let bitsPerSample: Int
    private let localIP: String
    private let allowedClient: String
    private let maxClients = 4

    init(
        localIP: String,
        allowedClient: String,
        sampleRate: Int = StreamFormat.sampleRate,
        channels: Int = 2,
        bitsPerSample: Int = 16
    ) {
        self.localIP = localIP
        self.allowedClient = allowedClient
        self.sampleRate = sampleRate
        self.channels = channels
        self.bitsPerSample = bitsPerSample
        queue.setSpecific(key: queueKey, value: true)
    }

    deinit {
        stop()
    }

    func start() throws {
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        parameters.includePeerToPeer = false
        parameters.requiredLocalEndpoint = .hostPort(host: NWEndpoint.Host(localIP), port: .any)

        let listener = try NWListener(using: parameters)
        listener.stateUpdateHandler = { [weak self, weak listener] state in
            guard let self, !self.stopped else { return }
            switch state {
            case .ready:
                if let port = listener?.port?.rawValue {
                    self.onReady?(port)
                }
            case .failed:
                self.onError?("Could not start the local stream")
            default:
                break
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            guard let self, !self.stopped else {
                connection.cancel()
                return
            }
            self.accept(connection)
        }
        self.listener = listener
        listener.start(queue: queue)
    }

    func append(_ data: Data) {
        guard !data.isEmpty else { return }
        queue.async { [weak self] in
            guard let self, !self.stopped else { return }
            for client in Array(self.clients.values) {
                guard !client.closed else { continue }
                if client.ready {
                    self.send(data, to: client)
                } else {
                    client.pending.append(data)
                    if client.pending.count > client.pendingLimit {
                        client.pending.removeFirst(client.pending.count - client.pendingLimit)
                    }
                }
            }
        }
    }

    func stop() {
        if DispatchQueue.getSpecific(key: queueKey) == true {
            stopLocked()
        } else {
            queue.sync {
                stopLocked()
            }
        }
    }

    private func stopLocked() {
        guard !stopped else { return }
        stopped = true
        listener?.stateUpdateHandler = nil
        listener?.newConnectionHandler = nil
        listener?.cancel()
        listener = nil

        let current = Array(clients.values)
        clients.removeAll()
        for client in current {
            client.closed = true
            client.connection.stateUpdateHandler = nil
            client.connection.cancel()
        }
    }

    private func accept(_ connection: NWConnection) {
        guard isAllowedPeer(connection), clients.count < maxClients else {
            connection.cancel()
            return
        }

        let client = StreamClient(connection: connection)
        clients[ObjectIdentifier(client)] = client

        connection.stateUpdateHandler = { [weak self, weak client] state in
            guard let self, let client else { return }
            switch state {
            case .failed, .cancelled:
                self.close(client)
            default:
                break
            }
        }
        connection.start(queue: queue)
        receiveRequest(client)
    }

    private func receiveRequest(_ client: StreamClient) {
        guard !client.closed else { return }
        client.connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self, weak client] data, _, isComplete, error in
            guard let self, let client else { return }
            if let data, !data.isEmpty {
                client.request.append(data)
            }
            if error != nil {
                self.close(client)
                return
            }
            if self.requestComplete(client.request) || client.request.count > 8192 {
                self.processRequest(client)
                return
            }
            if isComplete {
                self.close(client)
                return
            }
            self.receiveRequest(client)
        }
    }

    private func requestComplete(_ data: Data) -> Bool {
        data.range(of: Data("\r\n\r\n".utf8)) != nil || data.range(of: Data("\n\n".utf8)) != nil
    }

    private func processRequest(_ client: StreamClient) {
        let text = String(data: client.request, encoding: .utf8) ?? ""
        let firstLine = text.split(whereSeparator: { $0 == "\r" || $0 == "\n" }).first.map(String.init) ?? ""
        let parts = firstLine.split(separator: " ")

        guard parts.count >= 2, parts[0] == "GET" else {
            sendError("HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n", to: client)
            return
        }

        let path = parts[1].split(separator: "?", maxSplits: 1).first.map(String.init) ?? String(parts[1])
        guard path == "/stream.wav" else {
            sendError("HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n", to: client)
            return
        }

        var response = WAVStream.responseHeader()
        response.append(WAVStream.header(sampleRate: sampleRate, channels: channels, bitsPerSample: bitsPerSample))
        client.ready = true
        send(response, to: client)

        if !client.pending.isEmpty {
            let pending = client.pending
            client.pending.removeAll()
            send(pending, to: client)
        }
    }

    private func sendError(_ response: String, to client: StreamClient) {
        guard !client.closed else { return }
        client.connection.send(content: Data(response.utf8), completion: .contentProcessed { [weak self, weak client] _ in
            guard let self, let client else { return }
            self.close(client)
        })
    }

    private func send(_ data: Data, to client: StreamClient) {
        guard !client.closed, !data.isEmpty else { return }
        if client.inFlight > client.inFlightLimit {
            close(client)
            return
        }

        client.inFlight += data.count
        let size = data.count
        client.connection.send(content: data, completion: .contentProcessed { [weak self, weak client] error in
            guard let self, let client else { return }
            client.inFlight -= size
            if error != nil {
                self.close(client)
            }
        })
    }

    private func isAllowedPeer(_ connection: NWConnection) -> Bool {
        guard case .hostPort(let host, _) = connection.endpoint else { return false }
        return "\(host)" == allowedClient
    }

    private func close(_ client: StreamClient) {
        guard !client.closed else { return }
        client.closed = true
        client.connection.stateUpdateHandler = nil
        client.connection.cancel()
        clients.removeValue(forKey: ObjectIdentifier(client))
    }
}

private final class StreamClient {
    let connection: NWConnection
    let pendingLimit = 2 * 1024 * 1024
    let inFlightLimit = 4 * 1024 * 1024
    var request = Data()
    var pending = Data()
    var inFlight = 0
    var ready = false
    var closed = false

    init(connection: NWConnection) {
        self.connection = connection
    }
}
