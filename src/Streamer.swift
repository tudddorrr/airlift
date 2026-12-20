import Foundation
import Darwin

enum StreamerEvent {
    case connected
    case playing
    case receiverClosed
    case failed(String)
}

enum StreamerError: Error, LocalizedError {
    case engineMissing
    case setupFailed(String)

    var errorDescription: String? {
        switch self {
        case .engineMissing:
            return "The streaming engine is missing"
        case .setupFailed(let message):
            return message
        }
    }
}

final class Streamer {
    var onEvent: ((StreamerEvent) -> Void)?

    private let log = SessionLog()
    private let lock = NSLock()
    private var activeStdin: StdinWriter?
    private var currentRun: EngineRun?

    func start(ip: String, txt: String, speakerName: String, volume: Int) throws {
        signal(SIGPIPE, SIG_IGN)

        if let existing = currentRun {
            abandon(existing)
        }

        guard let engineURL = Bundle.main.url(forResource: "cliairplay", withExtension: nil) else {
            throw StreamerError.engineMissing
        }

        let directory = NSTemporaryDirectory() + "airlift-\(getpid())-\(Int(Date().timeIntervalSince1970 * 1000))"
        do {
            try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        } catch {
            throw StreamerError.setupFailed("Could not prepare the streaming engine")
        }

        let fifoPath = directory + "/cmdpipe"
        unlink(fifoPath)
        guard mkfifo(fifoPath, 0o600) == 0 else {
            try? FileManager.default.removeItem(atPath: directory)
            throw StreamerError.setupFailed("Could not prepare the streaming engine")
        }

        var arguments = [
            "--protocol", "airplay2",
            "--port", "7000",
            "--cmdpipe", fifoPath,
            "--timing", "ntp",
            "--client-name", "Airlift",
            "--samplerate", "\(StreamFormat.sampleRate)",
            "--bitdepth", "16",
            "--channels", "2",
        ]
        if !txt.isEmpty {
            arguments += ["--txt", txt]
        }
        arguments.append(ip)

        let process = Process()
        process.executableURL = engineURL
        process.arguments = arguments

        let stdinPipe = Pipe()
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardInput = stdinPipe
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        let stdinWriter = StdinWriter()
        let cmdPipe = CmdPipe(path: fifoPath) { [weak self] message in
            self?.log.write(message)
        }
        let run = EngineRun(
            speakerName: speakerName,
            process: process,
            tempDir: directory,
            cmdPipe: cmdPipe,
            stdin: stdinWriter,
            volume: volume
        )

        process.terminationHandler = { [weak self, weak run] _ in
            DispatchQueue.main.async {
                guard let self, let run else { return }
                self.processEnded(run)
            }
        }

        do {
            try process.run()
        } catch {
            try? FileManager.default.removeItem(atPath: directory)
            throw StreamerError.setupFailed("Could not launch the streaming engine")
        }

        currentRun = run
        lock.lock()
        activeStdin = stdinWriter
        lock.unlock()

        stdinWriter.setHandle(stdinPipe.fileHandleForWriting)
        cmdPipe.open()
        log.write("spawned pid=\(process.processIdentifier): cliairplay \(arguments.joined(separator: " "))")

        pumpLines(stdoutPipe.fileHandleForReading, tag: "stdout", run: run)
        pumpLines(stderrPipe.fileHandleForReading, tag: "stderr", run: run)
    }

    func writePCM(_ data: Data) {
        lock.lock()
        let stdin = activeStdin
        lock.unlock()
        stdin?.write(data)
    }

    func setVolume(_ volume: Int) {
        guard let run = currentRun, !run.stopRequested, !run.receiverClosed, !run.failureReported else { return }
        run.volume = volume
        sendVolume(run: run)
    }

    func stop() {
        guard let run = currentRun else { return }
        run.stopRequested = true
        clearActiveStdin(run)

        run.cmdPipe.send("ACTION=STOP\n")
        log.write("cmd: ACTION=STOP")
        run.stdin.close()

        let process = run.process
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self, weak run] in
            guard let self, let run, self.currentRun === run, process.isRunning else { return }
            self.log.write("stop timed out; terminating cliairplay")
            process.terminate()
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self, weak run] in
                guard let self, let run, self.currentRun === run, process.isRunning else { return }
                self.log.write("stop timed out; killing cliairplay")
                Darwin.kill(process.processIdentifier, SIGKILL)
            }
        }
    }

    func kill() {
        guard let run = currentRun else { return }
        run.stopRequested = true
        currentRun = nil
        clearActiveStdin(run)
        run.stdin.close()
        run.cmdPipe.close()

        let process = run.process
        if process.isRunning {
            process.terminate()
            Streamer.waitForTermination(process)
        }
        log.write("cliairplay exited status=\(process.isRunning ? "killed" : "\(process.terminationStatus)")")
        try? FileManager.default.removeItem(atPath: run.tempDir)
    }

    private func abandon(_ run: EngineRun) {
        run.stopRequested = true
        if currentRun === run {
            currentRun = nil
            clearActiveStdin(run)
        }
        run.stdin.close()
        run.cmdPipe.close()

        let process = run.process
        if process.isRunning {
            process.terminate()
        }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            if process.isRunning {
                Streamer.waitForTermination(process)
            }
            self?.log.write("cliairplay exited status=\(process.isRunning ? "killed" : "\(process.terminationStatus)")")
            try? FileManager.default.removeItem(atPath: run.tempDir)
        }
    }

    private static func waitForExit(_ process: Process, seconds: TimeInterval) {
        let deadline = Date().addingTimeInterval(seconds)
        while process.isRunning, Date() < deadline {
            usleep(50_000)
        }
    }

    private static func waitForTermination(_ process: Process) {
        waitForExit(process, seconds: 2.0)
        if process.isRunning {
            Darwin.kill(process.processIdentifier, SIGKILL)
            waitForExit(process, seconds: 1.0)
        }
    }

    private func processEnded(_ run: EngineRun) {
        run.stdin.close()
        run.cmdPipe.close()
        try? FileManager.default.removeItem(atPath: run.tempDir)
        clearActiveStdin(run)

        guard currentRun === run else { return }
        currentRun = nil
        log.write("cliairplay exited status=\(run.process.terminationStatus)")

        if run.stopRequested || run.receiverClosed || run.failureReported {
            return
        }

        let message = Streamer.exitMessage(
            status: run.process.terminationStatus,
            speakerName: run.speakerName,
            networkFailure: run.networkFailure.isSet
        )
        onEvent?(.failed(message))
    }

    private func clearActiveStdin(_ run: EngineRun) {
        lock.lock()
        if activeStdin === run.stdin {
            activeStdin = nil
        }
        lock.unlock()
    }

    private func pumpLines(_ handle: FileHandle, tag: String, run: EngineRun) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var pending = Data()
            while true {
                let data = handle.availableData
                if data.isEmpty {
                    break
                }
                pending.append(data)
                while let newline = pending.firstIndex(of: 0x0a) {
                    let lineData = pending.subdata(in: pending.startIndex..<newline)
                    pending.removeSubrange(pending.startIndex...newline)
                    if let line = String(data: lineData, encoding: .utf8) {
                        self?.receiveLine(tag: tag, line: line, run: run)
                    }
                }
            }
            if !pending.isEmpty, let line = String(data: pending, encoding: .utf8) {
                self?.receiveLine(tag: tag, line: line, run: run)
            }
        }
    }

    private func receiveLine(tag: String, line: String, run: EngineRun) {
        let clean = line.hasSuffix("\r") ? String(line.dropLast()) : line
        if Streamer.isNetworkFailure(clean) {
            run.networkFailure.set()
        }
        log.write("\(tag): \(clean)")
        DispatchQueue.main.async { [weak self] in
            self?.handleLine(clean, run: run)
        }
    }

    private func handleLine(_ line: String, run: EngineRun) {
        guard currentRun === run, !run.stopRequested else { return }

        if line.contains("[STATUS] audio buffered_ms=") {
            run.audioBuffered = true
            startIfReady(run)
        } else if line.contains("[STATUS] connected") {
            let firstConnect = Streamer.isFirstConnectLine(line, alreadyConnected: run.connected)
            run.connected = true
            if !run.volumeSent {
                run.volumeSent = true
                sendVolume(run: run)
            }
            if firstConnect {
                onEvent?(.connected)
            }
            startIfReady(run)
        } else if line.contains("[STATUS] playing") {
            if !run.playingReported {
                run.playingReported = true
                onEvent?(.playing)
            }
        } else if line.contains("[STATUS] receiver_closed") {
            guard !run.receiverClosed else { return }
            run.receiverClosed = true
            clearActiveStdin(run)
            onEvent?(.receiverClosed)
        } else if line.contains("[STATUS] error") {
            guard !run.failureReported else { return }
            run.failureReported = true
            clearActiveStdin(run)
            let message = Streamer.failureMessage(for: line, speakerName: run.speakerName)
            onEvent?(.failed(message))
            if run.process.isRunning {
                run.process.terminate()
            }
        }
    }

    private func startIfReady(_ run: EngineRun) {
        guard run.audioBuffered, run.connected else { return }
        sendStart(run: run)
    }

    private func sendStart(run: EngineRun) {
        guard !run.startSent else { return }
        run.startSent = true
        let startMs = Int64((Date().timeIntervalSince1970 * 1000).rounded()) + 500
        run.cmdPipe.send("START_UNIX_MS=\(startMs)\nACTION=START\n")
        log.write("cmd: START_UNIX_MS=\(startMs) ACTION=START")
    }

    private func sendVolume(run: EngineRun) {
        run.cmdPipe.send("VOLUME=\(run.volume)\n")
        log.write("cmd: VOLUME=\(run.volume)")
    }

    static func isNetworkGuidance(_ message: String) -> Bool {
        message.hasSuffix("is on the same network")
    }

    static func isFirstConnectLine(_ line: String, alreadyConnected: Bool) -> Bool {
        line.contains("[STATUS] connected") && !alreadyConnected
    }

    static func isNetworkFailure(_ line: String) -> Bool {
        let lower = line.lowercased()
        return lower.contains("no route to host")
            || lower.contains("network is unreachable")
            || lower.contains("host is down")
    }

    static func exitMessage(status: Int32, speakerName: String, networkFailure: Bool) -> String {
        if networkFailure {
            return "Check that \(speakerName) is on the same network"
        }
        return status == 0
            ? "The stream ended unexpectedly"
            : "The stream ended unexpectedly (status \(status))"
    }

    static func failureMessage(for line: String, speakerName: String) -> String {
        var code: String?
        if let range = line.range(of: "code=") {
            let rest = line[range.upperBound...]
            code = String(rest.prefix { !$0.isWhitespace })
        }
        if code == "connect_failed" {
            return "Check that \(speakerName) is on the same network"
        }
        if let start = line.range(of: "detail=\"") {
            let rest = line[start.upperBound...]
            if let end = rest.firstIndex(of: "\"") {
                let detail = String(rest[..<end])
                if !detail.isEmpty {
                    return detail
                }
            }
        }
        return "The stream failed"
    }
}

private final class EngineRun {
    let speakerName: String
    let process: Process
    let tempDir: String
    let cmdPipe: CmdPipe
    let stdin: StdinWriter
    var volume: Int
    var audioBuffered = false
    var connected = false
    var volumeSent = false
    var startSent = false
    var playingReported = false
    var stopRequested = false
    var receiverClosed = false
    var failureReported = false
    let networkFailure = Flag()

    init(
        speakerName: String,
        process: Process,
        tempDir: String,
        cmdPipe: CmdPipe,
        stdin: StdinWriter,
        volume: Int
    ) {
        self.speakerName = speakerName
        self.process = process
        self.tempDir = tempDir
        self.cmdPipe = cmdPipe
        self.stdin = stdin
        self.volume = volume
    }
}

private final class StdinWriter {
    private let queue = DispatchQueue(label: "com.tudor.airlift.engine-stdin")
    private let closed = Flag()
    private var handle: FileHandle?

    func setHandle(_ handle: FileHandle) {
        queue.async { [weak self] in
            guard let self, !self.closed.isSet else { return }
            self.handle = handle
        }
    }

    func write(_ data: Data) {
        queue.async { [weak self] in
            guard let self, !self.closed.isSet, let handle = self.handle else { return }
            do {
                try handle.write(contentsOf: data)
            } catch {
                self.closed.set()
            }
        }
    }

    func close() {
        closed.set()
        queue.async { [weak self] in
            try? self?.handle?.close()
            self?.handle = nil
        }
    }
}

private final class CmdPipe {
    private let path: String
    private let queue = DispatchQueue(label: "com.tudor.airlift.cmdpipe")
    private let closed = Flag()
    private let log: (String) -> Void
    private var handle: FileHandle?

    init(path: String, log: @escaping (String) -> Void) {
        self.path = path
        self.log = log
    }

    func open() {
        queue.async { [weak self] in
            guard let self, !self.closed.isSet else { return }
            while !self.closed.isSet {
                let fd = Darwin.open(self.path, O_WRONLY | O_NONBLOCK)
                if fd >= 0 {
                    self.handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
                    return
                }
                if errno != ENXIO {
                    self.log("cmdpipe: could not open \(self.path)")
                    return
                }
                usleep(20_000)
            }
        }
    }

    func send(_ text: String) {
        queue.async { [weak self] in
            guard let self, !self.closed.isSet, let handle = self.handle else { return }
            do {
                try handle.write(contentsOf: Data(text.utf8))
            } catch {
                self.log("cmdpipe: write failed")
            }
        }
    }

    func close() {
        closed.set()
        queue.async { [weak self] in
            try? self?.handle?.close()
            self?.handle = nil
        }
    }
}

private final class SessionLog {
    private let queue = DispatchQueue(label: "com.tudor.airlift.session-log")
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
