import AppKit
import AudioToolbox
import Network

ignoreSIGPIPE()

final class Controller {
    var onLog: ((String) -> Void)?
    var onStatus: ((String) -> Void)?

    private var process: Process?
    private var writerStop = Flag()
    private var cmdPipe: CmdPipe?
    private var tempDir: String?
    private var startSent = false

    private func log(_ message: String) {
        DispatchQueue.main.async { [weak self] in
            self?.onLog?(message)
        }
    }

    private func status(_ value: String) {
        DispatchQueue.main.async { [weak self] in
            self?.onStatus?(value)
        }
    }

    func start(host: String) -> Bool {
        guard process == nil else { return false }
        guard let engine = Bundle.main.url(forResource: "cliairplay", withExtension: nil) else {
            log("error: bundled cliairplay not found; rebuild with spike/build.sh")
            return false
        }
        let ip: String
        switch resolveIPv4(host) {
        case .success(let value):
            ip = value
        case .failure:
            log("error: cannot resolve \(host)")
            return false
        }

        let fifo: (directory: String, fifoPath: String)
        switch prepareEngineFIFO(prefix: "airlift-spikeapp") {
        case .success(let value):
            fifo = value
        case .failure(let error):
            log("error: \(error.message)")
            return false
        }
        let directory = fifo.directory
        let fifoPath = fifo.fifoPath

        tempDir = directory
        startSent = false
        writerStop.reset()

        let arguments = engineArguments(
            fifoPath: fifoPath,
            ip: ip,
            timing: "auto",
            clientName: "AirliftSpike"
        )

        let launch: EngineLaunch
        do {
            launch = try spawnEngine(enginePath: engine.path, arguments: arguments) { [weak self] finished in
                guard let self else { return }
                self.log("cliairplay exited status=\(finished.terminationStatus)")
                DispatchQueue.main.async {
                    self.cleanup()
                    self.process = nil
                    self.status("idle")
                }
            }
        } catch {
            log("error: cannot launch cliairplay: \(error.localizedDescription)")
            try? FileManager.default.removeItem(atPath: directory)
            tempDir = nil
            return false
        }

        let process = launch.process
        let stdinPipe = launch.stdinPipe
        let stdoutPipe = launch.stdoutPipe
        let stderrPipe = launch.stderrPipe
        self.process = process
        status("connecting")
        log("spawned pid=\(process.processIdentifier): cliairplay \(arguments.joined(separator: " "))")

        let cmdPipe = CmdPipe(path: fifoPath) { [weak self] message in
            self?.log(message)
        }
        self.cmdPipe = cmdPipe
        cmdPipe.open()

        let onLine: (String, String) -> Void = { [weak self] tag, line in
            guard let self else { return }
            self.log("\(tag): \(line)")
            if line.contains("[STATUS] audio buffered_ms=") {
                self.sendStartIfNeeded(cmdPipe: cmdPipe)
            }
        }
        pumpLines(stdoutPipe.fileHandleForReading, tag: "stdout", onLine: onLine)
        pumpLines(stderrPipe.fileHandleForReading, tag: "stderr", onLine: onLine)

        let stdinFD = stdinPipe.fileHandleForWriting.fileDescriptor
        let writerStop = self.writerStop
        DispatchQueue.global(qos: .userInitiated).async {
            let tone = makeTone(seconds: 1.0)
            while !writerStop.isSet {
                if !writeAll(stdinFD, tone) {
                    break
                }
            }
            try? stdinPipe.fileHandleForWriting.close()
        }

        return true
    }

    private func sendStartIfNeeded(cmdPipe: CmdPipe) {
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.startSent else { return }
            self.startSent = true
            self.status("streaming")
            let startMs = Int64(Date().timeIntervalSince1970 * 1000) + 1000
            cmdPipe.send("START_UNIX_MS=\(startMs)\nACTION=START\n")
            self.log("cmd: START_UNIX_MS=\(startMs) ACTION=START")
        }
    }

    func stop() {
        guard let process, process.isRunning else { return }
        let stoppingProcess = process
        status("stopping")
        writerStop.set()
        cmdPipe?.send("ACTION=STOP\n")
        log("cmd: ACTION=STOP")

        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { [weak self, weak stoppingProcess] in
            guard let self, let stoppingProcess, stoppingProcess.isRunning, self.process === stoppingProcess else { return }
            self.log("stop timed out; terminating cliairplay")
            stoppingProcess.terminate()
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self, weak stoppingProcess] in
                guard let self, let stoppingProcess, self.process === stoppingProcess, stoppingProcess.isRunning else { return }
                kill(stoppingProcess.processIdentifier, SIGKILL)
            }
        }
    }

    func stopImmediate() {
        writerStop.set()
        if let process {
            if process.isRunning {
                process.terminate()
                for _ in 0..<20 {
                    if !process.isRunning { break }
                    usleep(100_000)
                }
                if process.isRunning {
                    kill(process.processIdentifier, SIGKILL)
                }
            }
        }
        cleanup()
    }

    private func cleanup() {
        writerStop.set()
        cmdPipe?.close()
        cmdPipe = nil
        if let tempDir {
            try? FileManager.default.removeItem(atPath: tempDir)
        }
        tempDir = nil
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let controller = Controller()
    private var window: NSWindow!
    private var hostField: NSTextField!
    private var startButton: NSButton!
    private var stopButton: NSButton!
    private var statusLabel: NSTextField!
    private var logView: NSTextView!
    private var browser: NWBrowser?
    private var signalSources: [DispatchSourceSignal] = []

    private let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss.SSS"
        return formatter
    }()

    private let logFileURL: URL = {
        let directory = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Airlift")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent("spike-app.log")
    }()

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildWindow()
        FileManager.default.createFile(atPath: logFileURL.path, contents: nil)

        controller.onLog = { [weak self] message in
            self?.appendLog(message)
        }
        controller.onStatus = { [weak self] value in
            self?.applyStatus(value)
        }

        installSignalHandlers()

        let args = CommandLine.arguments
        if let hostIndex = args.firstIndex(of: "--host"), hostIndex + 1 < args.count {
            hostField.stringValue = args[hostIndex + 1]
        }

        appendLog("ready. speaker: \(hostField.stringValue)")
        if args.contains("--check-network") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                self?.checkLocalNetwork()
            }
        }
        if args.contains("--autostart") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                self?.startStream()
            }
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        controller.stopImmediate()
        return .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        controller.stopImmediate()
    }

    private func buildWindow() {
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 700, height: 460),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Airlift Spike"
        window.center()

        let content = NSView()
        window.contentView = content

        let hostLabel = NSTextField(labelWithString: "Speaker")
        hostField = NSTextField(string: "Study.local")
        hostField.placeholderString = "hostname or IP"
        let browseButton = NSButton(title: "Check Local Network", target: self, action: #selector(checkLocalNetwork))

        startButton = NSButton(title: "Start", target: self, action: #selector(startStream))
        stopButton = NSButton(title: "Stop", target: self, action: #selector(stopStream))
        stopButton.isEnabled = false
        statusLabel = NSTextField(labelWithString: "idle")

        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .bezelBorder

        let textView = NSTextView()
        textView.isEditable = false
        textView.isSelectable = true
        textView.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        textView.textContainerInset = NSSize(width: 6, height: 6)
        textView.autoresizingMask = [.width]
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.textContainer?.widthTracksTextView = true
        scroll.documentView = textView
        logView = textView

        let views: [NSView] = [hostLabel, hostField, browseButton, startButton, stopButton, statusLabel, scroll]
        views.forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview($0)
        }

        NSLayoutConstraint.activate([
            hostLabel.topAnchor.constraint(equalTo: content.topAnchor, constant: 14),
            hostLabel.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 14),

            hostField.centerYAnchor.constraint(equalTo: hostLabel.centerYAnchor),
            hostField.leadingAnchor.constraint(equalTo: hostLabel.trailingAnchor, constant: 8),
            hostField.widthAnchor.constraint(equalToConstant: 240),

            browseButton.centerYAnchor.constraint(equalTo: hostLabel.centerYAnchor),
            browseButton.leadingAnchor.constraint(equalTo: hostField.trailingAnchor, constant: 8),

            startButton.topAnchor.constraint(equalTo: hostLabel.bottomAnchor, constant: 12),
            startButton.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 14),

            stopButton.centerYAnchor.constraint(equalTo: startButton.centerYAnchor),
            stopButton.leadingAnchor.constraint(equalTo: startButton.trailingAnchor, constant: 8),

            statusLabel.centerYAnchor.constraint(equalTo: startButton.centerYAnchor),
            statusLabel.leadingAnchor.constraint(equalTo: stopButton.trailingAnchor, constant: 12),

            scroll.topAnchor.constraint(equalTo: startButton.bottomAnchor, constant: 12),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 14),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -14),
            scroll.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -14),
        ])

        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func installSignalHandlers() {
        signalSources = installTerminationSignals { [weak self] in
            guard let self else { return }
            if Thread.isMainThread {
                self.controller.stopImmediate()
            } else {
                DispatchQueue.main.sync { self.controller.stopImmediate() }
            }
        }
    }

    private func appendLog(_ message: String) {
        DispatchQueue.main.async { [weak self] in
            guard let self, let storage = self.logView.textStorage else { return }
            let line = "[\(self.timeFormatter.string(from: Date()))] \(message)\n"
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .regular),
                .foregroundColor: NSColor.labelColor,
            ]
            storage.append(NSAttributedString(string: line, attributes: attributes))
            self.logView.scrollToEndOfDocument(nil)
            self.writeLogFile(line)
        }
    }

    private func writeLogFile(_ line: String) {
        guard let data = line.data(using: .utf8), let handle = try? FileHandle(forWritingTo: logFileURL) else { return }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: data)
    }

    private func applyStatus(_ value: String) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.statusLabel.stringValue = value
            self.startButton.isEnabled = (value == "idle")
            self.stopButton.isEnabled = (value == "connecting" || value == "streaming")
        }
    }

    @objc private func startStream() {
        let host = hostField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !host.isEmpty else {
            appendLog("enter a speaker host")
            return
        }
        if !controller.start(host: host) {
            appendLog("start failed")
        }
    }

    @objc private func stopStream() {
        controller.stop()
    }

    @objc private func checkLocalNetwork() {
        browser?.cancel()
        appendLog("checking local network: browsing _airplay._tcp")
        let parameters = NWParameters()
        let browser = NWBrowser(for: .bonjour(type: "_airplay._tcp", domain: "local."), using: parameters)
        browser.stateUpdateHandler = { [weak self] state in
            self?.appendLog("browser state: \(state)")
        }
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            for result in results {
                self?.appendLog("browse: \(result.endpoint)")
            }
        }
        self.browser = browser
        browser.start(queue: .main)

        DispatchQueue.main.asyncAfter(deadline: .now() + 4.0) { [weak self, weak browser] in
            browser?.cancel()
            self?.appendLog("browser stopped")
        }
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
