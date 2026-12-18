import Foundation
import AudioToolbox

ignoreSIGPIPE()

let launchTime = Date()

func stamp() -> String {
    let ms = Int(Date().timeIntervalSince(launchTime) * 1000)
    return "[\(ms)ms]"
}

func logLine(_ message: String) {
    FileHandle.standardOutput.write(Data("\(stamp()) \(message)\n".utf8))
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("error: \(message)\n".utf8))
    exit(1)
}

struct Options {
    var host = "Study.local"
    var seconds = 5.0
    var wavPath: String?
    var timing = "auto"
    var ap2Native = false
    var txt: String?
}

func parseOptions() -> Options {
    var options = Options()
    let args = Array(CommandLine.arguments.dropFirst())
    var index = 0

    func nextValue(_ flag: String) -> String {
        index += 1
        guard index < args.count else { fail("\(flag) needs a value") }
        return args[index]
    }

    while index < args.count {
        let arg = args[index]
        switch arg {
        case "--host":
            options.host = nextValue(arg)
        case "--seconds":
            guard let value = Double(nextValue(arg)), value > 0 else { fail("--seconds needs a positive number") }
            options.seconds = value
        case "--wav":
            options.wavPath = nextValue(arg)
        case "--timing":
            let value = nextValue(arg)
            guard ["auto", "ntp", "ptp"].contains(value) else { fail("--timing must be auto, ntp or ptp") }
            options.timing = value
        case "--ap2-native":
            options.ap2Native = true
        case "--txt":
            options.txt = nextValue(arg)
        case "--help", "-h":
            print("""
            usage: tone [--host <ip|host>] [--seconds <n>] [--wav <path>] [--timing auto|ntp|ptp] [--ap2-native] [--txt <records>]
              --host     receiver address or hostname (default Study.local)
              --seconds  tone duration in seconds (default 5)
              --wav      play a WAV file instead of a 440 Hz tone
              --timing   cliairplay timing mode (default auto)
              --ap2-native  force transient paired native AirPlay 2
              --txt      mDNS TXT records passed to cliairplay for route selection
            """)
            exit(0)
        default:
            fail("unknown option \(arg); try --help")
        }
        index += 1
    }
    return options
}

func enginePath() -> String {
    if let env = ProcessInfo.processInfo.environment["CLIAIRPLAY"], !env.isEmpty {
        return env
    }
    let exeDir = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath().deletingLastPathComponent()
    let sibling = exeDir.appendingPathComponent("bin/cliairplay").path
    if FileManager.default.isExecutableFile(atPath: sibling) {
        return sibling
    }
    let cwd = FileManager.default.currentDirectoryPath + "/spike/bin/cliairplay"
    if FileManager.default.isExecutableFile(atPath: cwd) {
        return cwd
    }
    fail("cliairplay not found; run spike/fetch-engine.sh or set CLIAIRPLAY")
}

// ExtAudioFile hands back s16le 44.1 kHz stereo, the cliairplay stdin default.
func loadAudio(path: String) -> Data {
    var fileRef: ExtAudioFileRef?
    let url = URL(fileURLWithPath: path)
    var status = ExtAudioFileOpenURL(url as CFURL, &fileRef)
    guard status == noErr, let file = fileRef else {
        fail("cannot open \(path): \(fourCC(status))")
    }
    defer { ExtAudioFileDispose(file) }

    var format = AudioStreamBasicDescription(
        mSampleRate: 44100,
        mFormatID: kAudioFormatLinearPCM,
        mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
        mBytesPerPacket: 4,
        mFramesPerPacket: 1,
        mBytesPerFrame: 4,
        mChannelsPerFrame: 2,
        mBitsPerChannel: 16,
        mReserved: 0
    )

    status = ExtAudioFileSetProperty(
        file,
        kExtAudioFileProperty_ClientDataFormat,
        UInt32(MemoryLayout<AudioStreamBasicDescription>.size),
        &format
    )
    guard status == noErr else {
        fail("cannot set client format for \(path): \(fourCC(status))")
    }

    let chunkFrames: UInt32 = 4096
    let byteCount = Int(chunkFrames) * 4
    let buffer = UnsafeMutableRawPointer.allocate(byteCount: byteCount, alignment: 16)
    defer { buffer.deallocate() }

    var output = Data()
    while true {
        var list = AudioBufferList(
            mNumberBuffers: 1,
            mBuffers: AudioBuffer(mNumberChannels: 2, mDataByteSize: UInt32(byteCount), mData: buffer)
        )
        var frames = chunkFrames
        status = ExtAudioFileRead(file, &frames, &list)
        guard status == noErr else {
            fail("cannot read \(path): \(fourCC(status))")
        }
        if frames == 0 {
            break
        }
        output.append(buffer.assumingMemoryBound(to: UInt8.self), count: Int(frames) * 4)
    }
    return output
}

final class RunState {
    let lock = NSLock()
    var buffered = false
    var started = false
    var errors: [String] = []
    let bufferedSem = DispatchSemaphore(value: 0)
    let startedSem = DispatchSemaphore(value: 0)
    let exitedSem = DispatchSemaphore(value: 0)
}

var childProcess: Process?

func stopChildProcess() {
    if let child = childProcess, child.isRunning {
        child.terminate()
        usleep(300_000)
        if child.isRunning {
            kill(child.processIdentifier, SIGKILL)
        }
    }
}

func run() -> Int32 {
    let signalSources = installTerminationSignals { stopChildProcess() }
    defer { signalSources.forEach { $0.cancel() } }

    let options = parseOptions()
    let engine = enginePath()
    let ip: String
    switch resolveIPv4(options.host) {
    case .success(let value):
        ip = value
    case .failure(let error):
        fail(error.message)
    }
    logLine("engine: \(engine)")

    let pcm: Data
    let audioSeconds: Double
    if let wavPath = options.wavPath {
        pcm = loadAudio(path: wavPath)
        audioSeconds = Double(pcm.count) / (44100.0 * 4.0)
        logLine("wav: \(wavPath) \(String(format: "%.2f", audioSeconds))s")
    } else {
        pcm = makeTone(seconds: options.seconds)
        audioSeconds = options.seconds
        logLine("tone: 440 Hz \(String(format: "%.1f", audioSeconds))s")
    }
    guard !pcm.isEmpty else { fail("audio input is empty") }
    logLine("host: \(options.host) -> \(ip)")

    let fifo: (directory: String, fifoPath: String)
    switch prepareEngineFIFO(prefix: "airlift-tone") {
    case .success(let value):
        fifo = value
    case .failure(let error):
        fail(error.message)
    }
    let tempDir = fifo.directory
    let fifoPath = fifo.fifoPath
    defer { try? FileManager.default.removeItem(atPath: tempDir) }

    var extra: [String] = []
    if options.ap2Native {
        extra.append("--ap2-native")
    }
    if let txt = options.txt, !txt.isEmpty {
        extra += ["--txt", txt]
    }
    let arguments = engineArguments(
        fifoPath: fifoPath,
        ip: ip,
        timing: options.timing,
        clientName: "AirliftTone",
        extra: extra
    )

    let state = RunState()
    let launch: EngineLaunch
    do {
        launch = try spawnEngine(enginePath: engine, arguments: arguments) { finished in
            logLine("cliairplay exited status=\(finished.terminationStatus)")
            state.exitedSem.signal()
            state.bufferedSem.signal()
            state.startedSem.signal()
        }
    } catch {
        fail("cannot launch cliairplay: \(error.localizedDescription)")
    }
    let process = launch.process
    let stdinPipe = launch.stdinPipe
    let stdoutPipe = launch.stdoutPipe
    let stderrPipe = launch.stderrPipe
    childProcess = process
    logLine("spawned pid=\(process.processIdentifier): cliairplay \(arguments.joined(separator: " "))")

    func onLine(_ tag: String, _ line: String) {
        logLine("\(tag): \(line)")

        if line.contains("[STATUS] audio buffered_ms=") {
            var shouldSignal = false
            state.lock.lock()
            if !state.buffered {
                state.buffered = true
                shouldSignal = true
            }
            state.lock.unlock()
            if shouldSignal {
                state.bufferedSem.signal()
            }
        }
        if line.contains("[STATUS] started") {
            var shouldSignal = false
            state.lock.lock()
            if !state.started {
                state.started = true
                shouldSignal = true
            }
            state.lock.unlock()
            if shouldSignal {
                state.startedSem.signal()
            }
        }
        if line.contains("[ERROR]") || line.contains("[STATUS] error") {
            state.lock.lock()
            state.errors.append(line)
            state.lock.unlock()
        }
    }

    pumpLines(stdoutPipe.fileHandleForReading, tag: "stdout") { tag, line in onLine(tag, line) }
    pumpLines(stderrPipe.fileHandleForReading, tag: "stderr") { tag, line in onLine(tag, line) }

    let cmdPipe = CmdPipe(path: fifoPath, log: { logLine($0) })
    cmdPipe.open()

    let writerStop = Flag()
    let stdinFD = stdinPipe.fileHandleForWriting.fileDescriptor
    DispatchQueue.global(qos: .userInitiated).async {
        let wrote = writeAll(stdinFD, pcm)
        logLine("pcm: wrote \(pcm.count) bytes ok=\(wrote)")
        if wrote {
            let silence = Data(count: 4410 * 4)
            while !writerStop.isSet {
                if !writeAll(stdinFD, silence) {
                    break
                }
            }
        }
        try? stdinPipe.fileHandleForWriting.close()
    }

    if state.bufferedSem.wait(timeout: .now() + 20) == .timedOut {
        logLine("warning: no audio buffered_ms line within 20s")
    }
    guard process.isRunning else {
        logLine("cliairplay exited before start")
        writerStop.set()
        return 1
    }

    let startMs = Int64(Date().timeIntervalSince1970 * 1000) + 1000
    cmdPipe.send("START_UNIX_MS=\(startMs)\nACTION=START\n")
    logLine("cmd: START_UNIX_MS=\(startMs) ACTION=START")

    if state.startedSem.wait(timeout: .now() + 20) == .timedOut {
        logLine("warning: no started ack within 20s")
    }

    let deadline = Date().addingTimeInterval(audioSeconds + 2.0)
    while Date() < deadline && process.isRunning {
        usleep(100_000)
    }

    writerStop.set()
    cmdPipe.send("ACTION=STOP\n")
    logLine("cmd: ACTION=STOP")

    if state.exitedSem.wait(timeout: .now() + 5) == .timedOut {
        logLine("stop timed out; terminating cliairplay")
        process.terminate()
        if state.exitedSem.wait(timeout: .now() + 2) == .timedOut {
            kill(process.processIdentifier, SIGKILL)
            _ = state.exitedSem.wait(timeout: .now() + 1)
        }
    }

    cmdPipe.close()

    state.lock.lock()
    let ok = state.started && state.errors.isEmpty
    let errorCount = state.errors.count
    state.lock.unlock()
    logLine("summary: started=\(state.started) errors=\(errorCount)")
    return ok ? 0 : 1
}

exit(run())
