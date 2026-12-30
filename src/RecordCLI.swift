import Foundation
import AudioToolbox
import AVFoundation

private struct CLIOptions {
    var recordPath: String?
    var source: String?
    var seconds: Double = 10
    var mute = false
}

private let usage = """
usage: Airlift --record <out.wav> [--source <device name>] [--seconds <n>] [--mute]
  --record   write captured audio to a 16-bit PCM WAV at the capture rate
  --source   audio device or System audio to capture (default first input device)
  --seconds  capture duration in seconds (default 10)
  --mute     mute the default output while capturing
  --help     show this message
"""

private func printError(_ message: String) {
    FileHandle.standardError.write(Data("error: \(message)\n".utf8))
}

private func reportError(_ error: Error) {
    if let captureError = error as? CaptureError {
        printError(captureError.message)
        if case .permissionDenied = captureError {
            printError("Allow Terminal or Airlift microphone access in System Settings > Privacy & Security > Microphone.")
        }
        if case .audioPermissionDenied = captureError {
            printError("Allow Terminal or Airlift system audio recording in System Settings > Privacy & Security > System Audio Recording.")
        }
    } else {
        printError(error.localizedDescription)
    }
}

private func ensureMicrophoneAccess() -> Bool {
    switch AVCaptureDevice.authorizationStatus(for: .audio) {
    case .authorized:
        return true
    case .notDetermined:
        let semaphore = DispatchSemaphore(value: 0)
        var granted = false
        AVCaptureDevice.requestAccess(for: .audio) { ok in
            granted = ok
            semaphore.signal()
        }
        _ = semaphore.wait(timeout: .now() + 60)
        return granted
    default:
        return false
    }
}

private func ensureAudioCaptureAccess() -> Bool {
    switch AudioCapturePermission.status {
    case .authorized:
        return true
    case .denied:
        return false
    case .unknown:
        var granted = false
        var done = false
        AudioCapturePermission.requestAccess { ok in
            granted = ok
            done = true
        }
        let deadline = Date().addingTimeInterval(60)
        while !done && Date() < deadline {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05))
        }
        return granted
    }
}

func runRecordCLI(_ args: [String]) -> Int32 {
    var options = CLIOptions()
    var index = 0

    func nextValue() -> String? {
        index += 1
        guard index < args.count else { return nil }
        return args[index]
    }

    while index < args.count {
        let arg = args[index]
        switch arg {
        case "--record":
            guard let value = nextValue() else {
                printError("--record needs a path")
                return 64
            }
            options.recordPath = value
        case "--source":
            guard let value = nextValue() else {
                printError("--source needs a device name")
                return 64
            }
            options.source = value
        case "--seconds":
            guard let value = nextValue(), let seconds = Double(value), seconds > 0 else {
                printError("--seconds needs a positive number")
                return 64
            }
            options.seconds = seconds
        case "--mute":
            options.mute = true
        case "--help", "-h":
            print(usage)
            return 0
        default:
            printError("unknown option \(arg)")
            FileHandle.standardError.write(Data((usage + "\n").utf8))
            return 64
        }
        index += 1
    }

    guard let recordPath = options.recordPath else {
        printError("--record needs a path")
        FileHandle.standardError.write(Data((usage + "\n").utf8))
        return 64
    }

    let path = recordPath.hasPrefix("/")
        ? recordPath
        : FileManager.default.currentDirectoryPath + "/" + recordPath

    let source: SourceItem
    switch AudioSourceCatalog.resolveSource(query: options.source) {
    case .success(let item):
        source = item
    case .failure(let error):
        printError(error.localizedDescription)
        return 1
    }

    if source.isTap {
        guard ensureAudioCaptureAccess() else {
            printError("System Audio Recording access is required.")
            printError("Allow Terminal or Airlift system audio recording in System Settings > Privacy & Security > System Audio Recording.")
            return 1
        }
    } else {
        guard ensureMicrophoneAccess() else {
            printError("Microphone access is required.")
            printError("Allow Terminal or Airlift microphone access in System Settings > Privacy & Security > Microphone.")
            return 1
        }
    }

    let capture: AudioCapture = source.isTap ? TapCapture() : DeviceCapture()
    var recorder: WAVRecorder?

    do {
        let format = try capture.prepare(source: source)
        let rec = try WAVRecorder(url: URL(fileURLWithPath: path), captureFormat: format)
        recorder = rec
        capture.onBuffer = { data in
            rec.append(data)
        }
        var startError: CaptureError?
        var started = false
        capture.start { error in
            startError = error
            started = true
        }
        while !started {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05))
        }
        if let startError {
            throw startError
        }

        let outputMute = OutputMute()
        if options.mute {
            outputMute.mute()
        }
        defer { outputMute.restore() }

        let stopFlag = Flag()
        var signalSources: [DispatchSourceSignal] = []
        for sig in [SIGINT, SIGTERM] {
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .global())
            source.setEventHandler { stopFlag.set() }
            source.resume()
            signalSources.append(source)
        }
        defer { signalSources.forEach { $0.cancel() } }

        print("recording \(source.name) at \(Int(format.mSampleRate)) Hz, \(Int(format.mChannelsPerFrame)) ch -> \(path) for \(String(format: "%.1f", options.seconds))s")

        let deadline = Date().addingTimeInterval(options.seconds)
        while Date() < deadline && !stopFlag.isSet {
            usleep(50_000)
        }

        capture.stop()
        let result = rec.finish()
        guard result.error == noErr else {
            printError("Could not write \(path) (\(fourCC(result.error))).")
            return 1
        }

        let duration = format.mSampleRate > 0 ? Double(result.frames) / format.mSampleRate : 0
        print("wrote \(path): \(result.frames) frames (\(String(format: "%.2f", duration))s)")
        return 0
    } catch {
        capture.stop()
        _ = recorder?.finish()
        reportError(error)
        return 1
    }
}
