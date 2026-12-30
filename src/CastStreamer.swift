import Foundation
import Darwin
import Network
import Security

// Cast v2 flow written with OpenCastSwift as a reference: https://github.com/mhmiles/OpenCastSwift (MIT). See THIRD_PARTY_NOTICES.md.
final class CastStreamer: StreamOutput {
    var onEvent: ((StreamerEvent) -> Void)?

    private let queue = DispatchQueue(label: "site.tscu.airlift.cast")
    private let log = SessionLog.shared
    private var run: CastRun?

    func start(ip: String, txt: String, speakerName: String, volume: Int, native: Bool) throws {
        log.write("cast: start requested for \(speakerName) at \(ip)")

        guard let localIP = CastStreamer.localIPv4Address(toward: ip) else {
            log.write("cast: could not determine local IP")
            throw StreamerError.setupFailed("Could not prepare the local stream")
        }

        try queue.sync {
            teardownCurrent(immediate: true)

            let run = CastRun(ip: ip, localIP: localIP, speakerName: speakerName, volume: volume)
            self.run = run

            let server = WAVStreamServer()
            run.server = server
            server.onReady = { [weak self, weak run] port in
                guard let self, let run else { return }
                self.queue.async {
                    guard self.run === run, !run.stopRequested else { return }
                    run.serverPort = port
                    self.connect(run: run)
                }
            }
            server.onError = { [weak self, weak run] _ in
                guard let self, let run else { return }
                self.queue.async {
                    self.fail(run, message: "Could not prepare the local stream")
                }
            }

            do {
                try server.start()
            } catch {
                log.write("cast: local stream server failed: \(error)")
                self.run = nil
                run.server = nil
                throw StreamerError.setupFailed("Could not prepare the local stream")
            }

            log.write("cast: starting for \(speakerName) at \(ip), local \(localIP)")
        }
    }

    func writePCM(_ data: Data) {
        queue.async { [weak self] in
            guard let self, let run = self.run, !run.stopRequested else { return }
            run.server?.append(data)
        }
    }

    func setVolume(_ volume: Int) {
        let clamped = min(100, max(0, volume))
        queue.async { [weak self] in
            guard let self, let run = self.run, !run.stopRequested else { return }
            run.volume = clamped
            if run.connectionReady {
                self.sendVolume(run: run)
            }
        }
    }

    func stop() {
        queue.sync {
            teardownCurrent(immediate: false)
        }
    }

    func kill() {
        queue.sync {
            teardownCurrent(immediate: true)
        }
    }

    private func teardownCurrent(immediate: Bool) {
        guard let run = self.run else { return }

        if !run.stopRequested {
            run.stopRequested = true
            if !immediate, run.connectionReady, let connection = run.connection {
                stopHeartbeat(run)
                run.server?.stop()
                run.server = nil
                run.connection = nil
                connection.stateUpdateHandler = nil
                sendStopMessages(run: run, connection: connection)
                queue.asyncAfter(deadline: .now() + 0.2) {
                    connection.cancel()
                }
                self.run = nil
                log.write("cast: stopped")
                return
            }
            cleanup(run)
        } else {
            cleanup(run)
        }

        self.run = nil
    }

    private func cleanup(_ run: CastRun) {
        stopHeartbeat(run)
        run.server?.stop()
        run.server = nil

        let connection = run.connection
        run.connection = nil
        connection?.stateUpdateHandler = nil
        connection?.cancel()
        run.connectionReady = false
    }

    private func connect(run: CastRun) {
        guard !run.stopRequested else { return }

        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_verify_block(tls.securityProtocolOptions, { _, _, complete in
            complete(true)
        }, queue)

        let parameters = NWParameters(tls: tls, tcp: NWProtocolTCP.Options())
        parameters.includePeerToPeer = false

        guard let port = NWEndpoint.Port(rawValue: 8009) else {
            fail(run, message: "The stream failed")
            return
        }

        let connection = NWConnection(host: NWEndpoint.Host(run.ip), port: port, using: parameters)
        run.connection = connection
        connection.stateUpdateHandler = { [weak self, weak run] state in
            guard let self, let run else { return }
            self.queue.async {
                self.handleState(state, run: run)
            }
        }
        connection.start(queue: queue)
    }

    private func handleState(_ state: NWConnection.State, run: CastRun) {
        guard self.run === run, !run.stopRequested else { return }

        switch state {
        case .ready:
            run.connectionReady = true
            run.lastMessageAt = Date()
            sendConnect(run: run, destination: "receiver-0")
            sendVolume(run: run)
            sendLaunch(run: run)
            startHeartbeat(run: run)
            receive(run: run)
            log.write("cast: connected to \(run.ip):8009")
        case .waiting(let error), .failed(let error):
            log.write("cast: connection failed: \(error)")
            if run.connectedReported {
                receiverClosed(run)
            } else {
                fail(run, message: "Check that \(run.speakerName) is on the same network")
            }
        case .cancelled:
            if run.connectedReported {
                receiverClosed(run)
            } else {
                fail(run, message: "Check that \(run.speakerName) is on the same network")
            }
        default:
            break
        }
    }

    private func receive(run: CastRun) {
        guard let connection = run.connection, !run.stopRequested else { return }

        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self, weak run] data, _, isComplete, error in
            guard let self, let run else { return }
            self.queue.async {
                guard self.run === run, !run.stopRequested else { return }

                if let data, !data.isEmpty {
                    for message in run.parser.feed(data) {
                        self.handleMessage(message, run: run)
                        if run.stopRequested { return }
                    }
                }

                if error != nil || isComplete {
                    if run.connectedReported {
                        self.receiverClosed(run)
                    } else {
                        self.fail(run, message: "Check that \(run.speakerName) is on the same network")
                    }
                    return
                }

                self.receive(run: run)
            }
        }
    }

    private func handleMessage(_ message: CastMessage, run: CastRun) {
        run.lastMessageAt = Date()

        switch message.namespace {
        case CastNamespace.heartbeat:
            handleHeartbeat(message, run: run)
        case CastNamespace.connection:
            if let payload = CastJSON.decode(message.payloadUtf8),
               let type = payload["type"] as? String,
               type == "CLOSE" {
                if run.connectedReported {
                    receiverClosed(run)
                } else {
                    fail(run, message: "The stream failed")
                }
            }
        case CastNamespace.receiver:
            handleReceiverMessage(message, run: run)
        case CastNamespace.media:
            handleMediaMessage(message, run: run)
        default:
            break
        }
    }

    private func handleHeartbeat(_ message: CastMessage, run: CastRun) {
        guard let payload = CastJSON.decode(message.payloadUtf8),
              let type = payload["type"] as? String else { return }

        if type == "PING" {
            let reply = CastMessage(
                sourceId: message.destinationId,
                destinationId: message.sourceId,
                namespace: CastNamespace.heartbeat,
                payloadUtf8: CastJSON.encode(["type": "PONG"])
            )
            send(reply, run: run)
        }
    }

    private func handleReceiverMessage(_ message: CastMessage, run: CastRun) {
        guard let payload = CastJSON.decode(message.payloadUtf8),
              let type = payload["type"] as? String else { return }

        switch type {
        case "RECEIVER_STATUS":
            handleReceiverStatus(payload, run: run)
        case "LAUNCH_STATUS":
            handleLaunchStatus(payload, run: run)
        case "LAUNCH_ERROR":
            let reason = payload["reason"] as? String ?? ""
            log.write("cast: launch error \(reason)")
            fail(run, message: "The stream failed")
        case "INVALID_REQUEST":
            log.write("cast: receiver rejected a request")
        default:
            break
        }
    }

    private func handleLaunchStatus(_ payload: [String: Any], run: CastRun) {
        guard let status = payload["status"] as? String else { return }
        log.write("cast: launch status \(status)")

        switch status {
        case "USER_PENDING_AUTHORIZATION":
            run.authorizationPending = true
            if run.authorizationDeadline == nil {
                run.authorizationDeadline = Date().addingTimeInterval(90)
            }
        case "USER_DENIED", "CANCELLED", "SYSTEM_ERROR":
            fail(run, message: "Approve the cast request on the speaker")
        default:
            break
        }
    }

    private func handleReceiverStatus(_ payload: [String: Any], run: CastRun) {
        guard let status = payload["status"] as? [String: Any] else { return }
        let apps = status["applications"] as? [[String: Any]] ?? []

        if run.connectedReported {
            let stillRunning = apps.contains { app in
                if let sessionId = run.sessionId {
                    return (app["sessionId"] as? String) == sessionId
                }
                return (app["appId"] as? String) == CastNamespace.defaultMediaReceiver
            }
            if !stillRunning {
                receiverClosed(run)
            }
            return
        }

        guard let app = apps.first(where: {
            ($0["appId"] as? String) == CastNamespace.defaultMediaReceiver
                && ($0["transportId"] as? String) != nil
        }),
        let transportId = app["transportId"] as? String else {
            return
        }

        run.sessionId = app["sessionId"] as? String
        run.transportId = transportId
        run.authorizationPending = false
        run.authorizationDeadline = nil
        sendConnect(run: run, destination: transportId)
        run.connectedReported = true
        log.write("cast: receiver launched transport=\(transportId)")
        emitProgress(.connected, run: run)
        sendLoad(run: run)
    }

    private func handleMediaMessage(_ message: CastMessage, run: CastRun) {
        guard let payload = CastJSON.decode(message.payloadUtf8),
              let type = payload["type"] as? String else { return }

        switch type {
        case "MEDIA_STATUS":
            handleMediaStatus(payload, run: run)
        case "LOAD_FAILED":
            fail(run, message: "The stream failed")
        case "INVALID_REQUEST":
            log.write("cast: media rejected a request")
        default:
            break
        }
    }

    private func sendPlay(run: CastRun, mediaSessionId: Int) {
        guard let transportId = run.transportId else { return }
        let payload = CastJSON.encode([
            "type": "PLAY",
            "requestId": nextRequestId(run),
            "mediaSessionId": mediaSessionId,
        ])
        send(
            CastMessage(
                sourceId: "sender-0",
                destinationId: transportId,
                namespace: CastNamespace.media,
                payloadUtf8: payload
            ),
            run: run
        )
        log.write("cast: media play nudge")
    }

    private func handleMediaStatus(_ payload: [String: Any], run: CastRun) {
        guard let statuses = payload["status"] as? [[String: Any]] else { return }

        if let status = statuses.first {
            if let mediaSessionId = (status["mediaSessionId"] as? NSNumber)?.intValue {
                run.mediaSessionId = mediaSessionId
                if !run.playNudgeScheduled {
                    run.playNudgeScheduled = true
                    queue.asyncAfter(deadline: .now() + 1.5) { [weak self, weak run] in
                        guard let self, let run, self.run === run, !run.stopRequested,
                              let id = run.mediaSessionId else { return }
                        self.sendPlay(run: run, mediaSessionId: id)
                    }
                }
            }

            let state = status["playerState"] as? String
            if state == "PLAYING" {
                if !run.playingReported {
                    run.playingReported = true
                    log.write("cast: media playing")
                    emitProgress(.playing, run: run)
                }
            } else if state == "IDLE" {
                if let reason = status["idleReason"] as? String {
                    if reason == "INTERRUPTED" || reason == "CANCELLED" || reason == "ERROR" || reason == "FINISHED" {
                        receiverClosed(run)
                    }
                } else if run.playingReported {
                    receiverClosed(run)
                }
            }
        } else if run.playingReported {
            receiverClosed(run)
        }
    }

    private func startHeartbeat(run: CastRun) {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 5, repeating: 5)
        timer.setEventHandler { [weak self, weak run] in
            guard let self, let run, self.run === run, !run.stopRequested else { return }
            if run.authorizationPending {
                if let deadline = run.authorizationDeadline, Date() >= deadline {
                    self.fail(run, message: "Approve the cast request on the speaker")
                    return
                }
            } else if Date().timeIntervalSince(run.lastMessageAt) > 20 {
                if run.connectedReported {
                    self.receiverClosed(run)
                } else {
                    self.fail(run, message: "Check that \(run.speakerName) is on the same network")
                }
                return
            }
            self.sendHeartbeat(run: run)
        }
        timer.resume()
        run.heartbeatTimer = timer
    }

    private func stopHeartbeat(_ run: CastRun) {
        run.heartbeatTimer?.cancel()
        run.heartbeatTimer = nil
    }

    private func sendHeartbeat(run: CastRun) {
        let payload = CastJSON.encode(["type": "PING"])
        send(
            CastMessage(
                sourceId: "sender-0",
                destinationId: "receiver-0",
                namespace: CastNamespace.heartbeat,
                payloadUtf8: payload
            ),
            run: run
        )
        if let transportId = run.transportId {
            send(
                CastMessage(
                    sourceId: "sender-0",
                    destinationId: transportId,
                    namespace: CastNamespace.heartbeat,
                    payloadUtf8: payload
                ),
                run: run
            )
        }
    }

    private func sendConnect(run: CastRun, destination: String) {
        let payload = CastJSON.encode(["type": "CONNECT", "origin": [:]])
        send(
            CastMessage(
                sourceId: "sender-0",
                destinationId: destination,
                namespace: CastNamespace.connection,
                payloadUtf8: payload
            ),
            run: run
        )
    }

    private func sendLaunch(run: CastRun) {
        let payload = CastJSON.encode([
            "type": "LAUNCH",
            "requestId": nextRequestId(run),
            "appId": CastNamespace.defaultMediaReceiver,
        ])
        send(
            CastMessage(
                sourceId: "sender-0",
                destinationId: "receiver-0",
                namespace: CastNamespace.receiver,
                payloadUtf8: payload
            ),
            run: run
        )
    }

    private func sendVolume(run: CastRun) {
        let payload = CastJSON.encode([
            "type": "SET_VOLUME",
            "requestId": nextRequestId(run),
            "volume": ["level": Double(run.volume) / 100.0],
        ])
        send(
            CastMessage(
                sourceId: "sender-0",
                destinationId: "receiver-0",
                namespace: CastNamespace.receiver,
                payloadUtf8: payload
            ),
            run: run
        )
    }

    private func sendLoad(run: CastRun) {
        guard let port = run.serverPort, let transportId = run.transportId else { return }

        let url = "http://\(run.localIP):\(port)/stream.wav"
        let payload = CastJSON.encode([
            "type": "LOAD",
            "requestId": nextRequestId(run),
            "autoplay": true,
            "currentTime": 0,
            "media": [
                "contentId": url,
                "contentType": "audio/wav",
                "streamType": "LIVE",
            ],
        ])
        send(
            CastMessage(
                sourceId: "sender-0",
                destinationId: transportId,
                namespace: CastNamespace.media,
                payloadUtf8: payload
            ),
            run: run
        )
        log.write("cast: media load \(url)")
    }

    private func sendStopMessages(run: CastRun, connection: NWConnection) {
        if let transportId = run.transportId, let mediaSessionId = run.mediaSessionId {
            let payload = CastJSON.encode([
                "type": "STOP",
                "requestId": nextRequestId(run),
                "mediaSessionId": mediaSessionId,
            ])
            let message = CastMessage(
                sourceId: "sender-0",
                destinationId: transportId,
                namespace: CastNamespace.media,
                payloadUtf8: payload
            )
            connection.send(content: CastFraming.encode(message), completion: .contentProcessed { _ in })
        }

        if let sessionId = run.sessionId {
            let payload = CastJSON.encode([
                "type": "STOP",
                "requestId": nextRequestId(run),
                "sessionId": sessionId,
            ])
            let message = CastMessage(
                sourceId: "sender-0",
                destinationId: "receiver-0",
                namespace: CastNamespace.receiver,
                payloadUtf8: payload
            )
            connection.send(content: CastFraming.encode(message), completion: .contentProcessed { _ in })
        }
    }

    private func send(_ message: CastMessage, run: CastRun, completion: (() -> Void)? = nil) {
        guard let connection = run.connection, !run.stopRequested else { return }

        let data = CastFraming.encode(message)
        connection.send(content: data, completion: .contentProcessed { [weak self, weak run] error in
            guard let self, let run else { return }
            self.queue.async {
                guard self.run === run, !run.stopRequested else { return }
                if error != nil {
                    if run.connectedReported {
                        self.receiverClosed(run)
                    } else {
                        self.fail(run, message: "Check that \(run.speakerName) is on the same network")
                    }
                    return
                }
                completion?()
            }
        })
    }

    private func nextRequestId(_ run: CastRun) -> Int {
        run.requestId += 1
        return run.requestId
    }

    private func emitProgress(_ event: StreamerEvent, run: CastRun) {
        DispatchQueue.main.async { [weak self, weak run] in
            guard let self, let run, self.run === run, !run.stopRequested else { return }
            self.onEvent?(event)
        }
    }

    private func emitTerminal(_ event: StreamerEvent, run: CastRun) {
        guard !run.terminalEmitted else { return }
        run.terminalEmitted = true

        DispatchQueue.main.async { [weak self, weak run] in
            guard let self, let run, self.run === run else { return }
            self.onEvent?(event)
        }
    }

    private func receiverClosed(_ run: CastRun) {
        guard self.run === run, !run.stopRequested, !run.terminalEmitted else { return }
        run.stopRequested = true
        cleanup(run)
        log.write("cast: receiver closed")
        emitTerminal(.receiverClosed, run: run)
    }

    private func fail(_ run: CastRun, message: String) {
        guard self.run === run, !run.stopRequested, !run.terminalEmitted else { return }
        run.stopRequested = true
        cleanup(run)
        log.write("cast: failed: \(message)")
        emitTerminal(.failed(message), run: run)
    }

    static func localIPv4Address(toward remoteIP: String) -> String? {
        let fd = socket(AF_INET, SOCK_DGRAM, 0)
        guard fd >= 0 else { return nil }
        defer { Darwin.close(fd) }

        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = in_port_t(8009).bigEndian
        guard inet_pton(AF_INET, remoteIP, &address.sin_addr) == 1 else { return nil }

        let connectResult = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard connectResult == 0 else { return nil }

        var local = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let nameResult = withUnsafeMutablePointer(to: &local) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(fd, $0, &length)
            }
        }
        guard nameResult == 0 else { return nil }

        var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
        guard inet_ntop(AF_INET, &local.sin_addr, &buffer, socklen_t(buffer.count)) != nil else {
            return nil
        }
        return String(cString: buffer)
    }
}

private final class CastRun {
    let ip: String
    let localIP: String
    let speakerName: String
    var volume: Int
    var server: WAVStreamServer?
    var connection: NWConnection?
    var parser = CastFrameParser()
    var serverPort: UInt16?
    var sessionId: String?
    var transportId: String?
    var mediaSessionId: Int?
    var playNudgeScheduled = false
    var requestId = 0
    var heartbeatTimer: DispatchSourceTimer?
    var lastMessageAt = Date()
    var authorizationPending = false
    var authorizationDeadline: Date?
    var connectionReady = false
    var connectedReported = false
    var playingReported = false
    var stopRequested = false
    var terminalEmitted = false

    init(ip: String, localIP: String, speakerName: String, volume: Int) {
        self.ip = ip
        self.localIP = localIP
        self.speakerName = speakerName
        self.volume = volume
    }
}
