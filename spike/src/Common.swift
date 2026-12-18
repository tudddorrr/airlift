import Foundation
import AudioToolbox

func ignoreSIGPIPE() {
    signal(SIGPIPE, SIG_IGN)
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

struct SpikeError: Error {
    let message: String
}

func resolveIPv4(_ host: String) -> Result<String, SpikeError> {
    var addr = in_addr()
    if inet_pton(AF_INET, host, &addr) == 1 {
        return .success(host)
    }

    var hints = addrinfo()
    hints.ai_family = AF_INET
    hints.ai_socktype = SOCK_STREAM

    var result: UnsafeMutablePointer<addrinfo>?
    let rc = getaddrinfo(host, nil, &hints, &result)
    guard rc == 0, let first = result else {
        return .failure(SpikeError(message: "cannot resolve \(host): \(String(cString: gai_strerror(rc)))"))
    }
    defer { freeaddrinfo(result) }

    var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
    let nameRC = getnameinfo(first.pointee.ai_addr, first.pointee.ai_addrlen, &buffer, socklen_t(buffer.count), nil, 0, NI_NUMERICHOST)
    guard nameRC == 0 else {
        return .failure(SpikeError(message: "cannot format \(host): \(String(cString: gai_strerror(nameRC)))"))
    }
    return .success(String(cString: buffer))
}

final class Flag {
    private let lock = NSLock()
    private var value = false

    func set() {
        lock.lock()
        value = true
        lock.unlock()
    }

    func reset() {
        lock.lock()
        value = false
        lock.unlock()
    }

    var isSet: Bool {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}

func writeAll(_ fd: Int32, _ data: Data) -> Bool {
    data.withUnsafeBytes { raw -> Bool in
        guard let base = raw.baseAddress else { return true }
        var offset = 0
        while offset < raw.count {
            let written = write(fd, base + offset, raw.count - offset)
            if written < 0 {
                if errno == EINTR {
                    continue
                }
                return false
            }
            if written == 0 {
                return false
            }
            offset += written
        }
        return true
    }
}

func pumpLines(_ handle: FileHandle, tag: String, onLine: @escaping (String, String) -> Void) {
    DispatchQueue.global(qos: .userInitiated).async {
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
                    onLine(tag, line)
                }
            }
        }
        if !pending.isEmpty, let line = String(data: pending, encoding: .utf8) {
            onLine(tag, line)
        }
    }
}

func makeTone(seconds: Double) -> Data {
    let rate = 44100.0
    let frames = Int(seconds * rate)
    var samples = [Int16](repeating: 0, count: frames * 2)
    let amplitude = 0.25 * 32767.0

    for frame in 0..<frames {
        let sample = Int16(sin(2.0 * Double.pi * 440.0 * Double(frame) / rate) * amplitude)
        samples[frame * 2] = sample
        samples[frame * 2 + 1] = sample
    }

    return samples.withUnsafeBufferPointer { buffer in
        Data(bytes: buffer.baseAddress!, count: buffer.count * MemoryLayout<Int16>.size)
    }
}

func prepareEngineFIFO(prefix: String) -> Result<(directory: String, fifoPath: String), SpikeError> {
    let directory = NSTemporaryDirectory() + "\(prefix)-\(getpid())-\(Int(Date().timeIntervalSince1970 * 1000))"

    do {
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
    } catch {
        return .failure(SpikeError(message: "cannot create \(directory): \(error.localizedDescription)"))
    }

    let fifoPath = directory + "/cmdpipe"
    unlink(fifoPath)
    guard mkfifo(fifoPath, 0o600) == 0 else {
        try? FileManager.default.removeItem(atPath: directory)
        return .failure(SpikeError(message: "mkfifo failed: \(String(cString: strerror(errno)))"))
    }
    return .success((directory, fifoPath))
}

func engineArguments(fifoPath: String, ip: String, timing: String, clientName: String, extra: [String] = []) -> [String] {
    var arguments = [
        "--protocol", "airplay2",
        "--port", "7000",
        "--cmdpipe", fifoPath,
        "--timing", timing,
        "--client-name", clientName,
    ]
    arguments += extra
    arguments.append(ip)
    return arguments
}

struct EngineLaunch {
    let process: Process
    let stdinPipe: Pipe
    let stdoutPipe: Pipe
    let stderrPipe: Pipe
}

func spawnEngine(enginePath: String, arguments: [String], onExit: @escaping (Process) -> Void) throws -> EngineLaunch {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: enginePath)
    process.arguments = arguments

    let stdinPipe = Pipe()
    let stdoutPipe = Pipe()
    let stderrPipe = Pipe()
    process.standardInput = stdinPipe
    process.standardOutput = stdoutPipe
    process.standardError = stderrPipe

    process.terminationHandler = onExit
    try process.run()

    return EngineLaunch(process: process, stdinPipe: stdinPipe, stdoutPipe: stdoutPipe, stderrPipe: stderrPipe)
}

func installTerminationSignals(_ handler: @escaping () -> Void) -> [DispatchSourceSignal] {
    var sources: [DispatchSourceSignal] = []
    let queue = DispatchQueue(label: "airlift.signals")

    for sig in [SIGINT, SIGTERM] {
        signal(sig, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: sig, queue: queue)
        source.setEventHandler {
            handler()
            exit(sig == SIGINT ? 130 : 143)
        }
        source.resume()
        sources.append(source)
    }
    return sources
}

final class CmdPipe {
    private let path: String
    private let queue = DispatchQueue(label: "airlift.cmdpipe")
    private var handle: FileHandle?
    private let log: (String) -> Void

    init(path: String, log: @escaping (String) -> Void) {
        self.path = path
        self.log = log
    }

    func open() {
        queue.async { [weak self] in
            guard let self else { return }
            // Blocks until cliairplay opens the read end.
            self.handle = FileHandle(forWritingAtPath: self.path)
            if self.handle == nil {
                self.log("cmdpipe: could not open \(self.path)")
            }
        }
    }

    func send(_ text: String) {
        queue.async { [weak self] in
            guard let self, let handle = self.handle else { return }
            do {
                try handle.write(contentsOf: Data(text.utf8))
            } catch {
                self.log("cmdpipe write failed: \(error.localizedDescription)")
            }
        }
    }

    func close() {
        queue.async { [weak self] in
            try? self?.handle?.close()
            self?.handle = nil
        }
    }
}
