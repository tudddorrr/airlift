import Foundation
import AppKit
import CoreAudio
import AudioToolbox

struct Options {
    var app = "Music"
    var secondsPerMode = 4.0
    var mode = "both"
}

func parseOptions() -> Options {
    var options = Options()
    let args = Array(CommandLine.arguments.dropFirst())
    var index = 0

    func nextValue(_ flag: String) -> String {
        index += 1
        guard index < args.count else {
            FileHandle.standardError.write(Data("error: \(flag) needs a value\n".utf8))
            exit(1)
        }
        return args[index]
    }

    while index < args.count {
        let arg = args[index]
        switch arg {
        case "--app":
            options.app = nextValue(arg)
        case "--seconds":
            guard let value = Double(nextValue(arg)), value > 0 else {
                FileHandle.standardError.write(Data("error: --seconds needs a positive number\n".utf8))
                exit(1)
            }
            options.secondsPerMode = value
        case "--mode":
            let value = nextValue(arg)
            guard ["both", "tap", "tap+output"].contains(value) else {
                FileHandle.standardError.write(Data("error: --mode must be both, tap or tap+output\n".utf8))
                exit(1)
            }
            options.mode = value
        case "--help", "-h":
            print("""
            usage: tap-test [--app <name|bundle-id>] [--seconds <n>] [--mode both|tap|tap+output]
              --app      running app to tap (default Music)
              --seconds  seconds per aggregate setup (default 4)
              --mode     which aggregate setups to run (default both)
            """)
            exit(0)
        default:
            FileHandle.standardError.write(Data("error: unknown option \(arg)\n".utf8))
            exit(1)
        }
        index += 1
    }
    return options
}

func getPIDProperty(_ objectID: AudioObjectID, _ selector: AudioObjectPropertySelector) -> pid_t {
    var address = AudioObjectPropertyAddress(
        mSelector: selector,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )
    var value = pid_t(0)
    var size = UInt32(MemoryLayout<pid_t>.size)
    AudioObjectGetPropertyData(objectID, &address, 0, nil, &size, &value)
    return value
}

func getObjectIDProperty(_ objectID: AudioObjectID, _ selector: AudioObjectPropertySelector) -> (OSStatus, AudioObjectID) {
    var address = AudioObjectPropertyAddress(
        mSelector: selector,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )
    var value = AudioObjectID(0)
    var size = UInt32(MemoryLayout<AudioObjectID>.size)
    let status = AudioObjectGetPropertyData(objectID, &address, 0, nil, &size, &value)
    return (status, value)
}

func processObjectIDs() -> [AudioObjectID] {
    var address = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyProcessObjectList,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )
    var size: UInt32 = 0
    let sizeStatus = AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size)
    guard sizeStatus == noErr else {
        print("process list size failed: \(fourCC(sizeStatus))")
        return []
    }
    let count = Int(size) / MemoryLayout<AudioObjectID>.size
    var ids = [AudioObjectID](repeating: 0, count: count)
    let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &ids)
    guard status == noErr else {
        print("process list failed: \(fourCC(status))")
        return []
    }
    return ids
}

func processPID(_ objectID: AudioObjectID) -> pid_t {
    getPIDProperty(objectID, kAudioProcessPropertyPID)
}

func defaultOutputDeviceUID() -> String? {
    let (deviceStatus, deviceID) = getObjectIDProperty(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice)
    guard deviceStatus == noErr, deviceID != 0 else {
        return nil
    }

    var address = AudioObjectPropertyAddress(
        mSelector: kAudioDevicePropertyDeviceUID,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )
    var uid: CFString?
    var size = UInt32(MemoryLayout<CFString?>.size)
    let status = withUnsafeMutablePointer(to: &uid) { pointer in
        AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, UnsafeMutableRawPointer(pointer))
    }
    guard status == noErr, let uid else {
        return nil
    }
    return uid as String
}

func inputFormat(_ deviceID: AudioObjectID) -> AudioStreamBasicDescription? {
    var address = AudioObjectPropertyAddress(
        mSelector: kAudioDevicePropertyStreamFormat,
        mScope: kAudioDevicePropertyScopeInput,
        mElement: 0
    )
    var format = AudioStreamBasicDescription()
    var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
    let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &format)
    return status == noErr ? format : nil
}

func describe(_ format: AudioStreamBasicDescription) -> String {
    var parts = [
        "rate=\(format.mSampleRate)",
        "channels=\(format.mChannelsPerFrame)",
        "bits=\(format.mBitsPerChannel)",
        "bytesPerFrame=\(format.mBytesPerFrame)",
    ]
    if format.mFormatFlags & kAudioFormatFlagIsFloat != 0 {
        parts.append("format=float")
    } else if format.mFormatFlags & kAudioFormatFlagIsSignedInteger != 0 {
        parts.append("format=int")
    } else {
        parts.append("format=flags:\(format.mFormatFlags)")
    }
    return parts.joined(separator: " ")
}

final class TapState {
    let lock = NSLock()
    var callbacks = 0
    var frames = 0
    var maxPeak: Float = 0
}

func peakOf(_ inputData: UnsafePointer<AudioBufferList>, format: AudioStreamBasicDescription, state: TapState) {
    let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inputData))
    let isFloat = format.mFormatFlags & kAudioFormatFlagIsFloat != 0
    let isSignedInt = format.mFormatFlags & kAudioFormatFlagIsSignedInteger != 0
    let bits = Int(format.mBitsPerChannel)
    var totalFrames = 0
    var peak: Float = 0

    for buffer in buffers {
        guard let data = buffer.mData else { continue }
        let byteCount = Int(buffer.mDataByteSize)
        let channels = Int(buffer.mNumberChannels)
        let frameBytes = max(1, channels * (bits / 8))
        totalFrames += byteCount / frameBytes

        if isFloat && bits == 32 {
            let samples = data.assumingMemoryBound(to: Float.self)
            let count = byteCount / MemoryLayout<Float>.size
            for index in 0..<count {
                let value = abs(samples[index])
                if value > peak { peak = value }
            }
        } else if isSignedInt && bits == 16 {
            let samples = data.assumingMemoryBound(to: Int16.self)
            let count = byteCount / MemoryLayout<Int16>.size
            for index in 0..<count {
                let value = abs(Float(samples[index]) / 32768.0)
                if value > peak { peak = value }
            }
        } else if isSignedInt && bits == 32 {
            let samples = data.assumingMemoryBound(to: Int32.self)
            let count = byteCount / MemoryLayout<Int32>.size
            for index in 0..<count {
                let value = abs(Float(samples[index]) / 2147483648.0)
                if value > peak { peak = value }
            }
        }
    }

    state.lock.lock()
    state.callbacks += 1
    state.frames += totalFrames
    if peak > state.maxPeak { state.maxPeak = peak }
    state.lock.unlock()
}

struct ModeResult {
    let mode: String
    let created: Bool
    let callbacks: Int
    let frames: Int
    let maxPeak: Float
}

func runMode(mode: String, processIDs: [AudioObjectID], outputUID: String?, seconds: Double) -> ModeResult {
    print("=== mode=\(mode) ===")

    let description = CATapDescription(stereoMixdownOfProcesses: processIDs)
    description.name = "Airlift Tap Test \(mode)"
    description.uuid = UUID()
    description.isPrivate = true
    description.muteBehavior = CATapMuteBehavior(rawValue: 0)!
    description.isProcessRestoreEnabled = true

    var tapID: AudioObjectID = 0
    let tapStatus = AudioHardwareCreateProcessTap(description, &tapID)
    guard tapStatus == noErr else {
        print("mode=\(mode) create tap failed: \(fourCC(tapStatus))")
        return ModeResult(mode: mode, created: false, callbacks: 0, frames: 0, maxPeak: 0)
    }

    defer { AudioHardwareDestroyProcessTap(tapID) }

    var composition: [String: Any] = [
        kAudioAggregateDeviceUIDKey: "com.tudor.airlift.spiketest.\(UUID().uuidString)",
        kAudioAggregateDeviceNameKey: "Airlift Tap Test \(mode)",
        kAudioAggregateDeviceIsPrivateKey: 1,
        kAudioAggregateDeviceTapAutoStartKey: 1,
        kAudioAggregateDeviceTapListKey: [
            [
                kAudioSubTapUIDKey: description.uuid.uuidString,
                kAudioSubTapDriftCompensationKey: 1,
                kAudioSubTapDriftCompensationQualityKey: kAudioAggregateDriftCompensationHighQuality,
            ]
        ],
    ]

    if mode == "tap+output" {
        guard let outputUID else {
            print("mode=\(mode) skipped: no default output device UID")
            return ModeResult(mode: mode, created: false, callbacks: 0, frames: 0, maxPeak: 0)
        }
        composition[kAudioAggregateDeviceSubDeviceListKey] = [
            [
                kAudioSubDeviceUIDKey: outputUID,
                kAudioSubDeviceDriftCompensationKey: 1,
                kAudioSubDeviceDriftCompensationQualityKey: kAudioAggregateDriftCompensationHighQuality,
            ]
        ]
        composition[kAudioAggregateDeviceMainSubDeviceKey] = outputUID
        composition[kAudioAggregateDeviceClockDeviceKey] = outputUID
    }

    var aggregateID: AudioObjectID = 0
    let aggregateStatus = AudioHardwareCreateAggregateDevice(composition as CFDictionary, &aggregateID)
    guard aggregateStatus == noErr else {
        print("mode=\(mode) create aggregate failed: \(fourCC(aggregateStatus))")
        return ModeResult(mode: mode, created: false, callbacks: 0, frames: 0, maxPeak: 0)
    }
    defer { AudioHardwareDestroyAggregateDevice(aggregateID) }

    print("mode=\(mode) tap=\(tapID) aggregate=\(aggregateID)")

    guard let format = inputFormat(aggregateID) else {
        print("mode=\(mode) no input stream format on aggregate")
        return ModeResult(mode: mode, created: false, callbacks: 0, frames: 0, maxPeak: 0)
    }
    print("mode=\(mode) input format: \(describe(format))")

    let state = TapState()
    var ioProcID: AudioDeviceIOProcID?
    let queue = DispatchQueue(label: "airlift.tap-test.ioproc")
    let ioStatus = AudioDeviceCreateIOProcIDWithBlock(&ioProcID, aggregateID, queue) { _, inputData, _, _, _ in
        peakOf(inputData, format: format, state: state)
    }
    guard ioStatus == noErr, let ioProcID else {
        print("mode=\(mode) create IOProc failed: \(fourCC(ioStatus))")
        return ModeResult(mode: mode, created: false, callbacks: 0, frames: 0, maxPeak: 0)
    }
    defer { AudioDeviceDestroyIOProcID(aggregateID, ioProcID) }

    let startStatus = AudioDeviceStart(aggregateID, ioProcID)
    guard startStatus == noErr else {
        print("mode=\(mode) AudioDeviceStart failed: \(fourCC(startStatus))")
        return ModeResult(mode: mode, created: false, callbacks: 0, frames: 0, maxPeak: 0)
    }

    var lastCallbacks = 0
    var lastFrames = 0
    var overallPeak: Float = 0
    let totalSeconds = Int(ceil(seconds))
    for second in 1...max(1, totalSeconds) {
        usleep(1_000_000)
        state.lock.lock()
        let callbacks = state.callbacks
        let frames = state.frames
        let peak = state.maxPeak
        state.maxPeak = 0
        state.lock.unlock()
        if peak > overallPeak { overallPeak = peak }

        print(String(
            format: "mode=%@ t=%ds callbacks=+%d frames=+%d peak=%.4f",
            mode, second, callbacks - lastCallbacks, frames - lastFrames, peak
        ))
        lastCallbacks = callbacks
        lastFrames = frames
    }

    AudioDeviceStop(aggregateID, ioProcID)

    state.lock.lock()
    let finalCallbacks = state.callbacks
    let finalFrames = state.frames
    state.lock.unlock()

    print("mode=\(mode) result: callbacks=\(finalCallbacks) frames=\(finalFrames) peak=\(String(format: "%.4f", overallPeak))")
    return ModeResult(mode: mode, created: true, callbacks: finalCallbacks, frames: finalFrames, maxPeak: overallPeak)
}

func main() -> Int32 {
    let options = parseOptions()

    let runningApps = NSWorkspace.shared.runningApplications.filter { app in
        let name = app.localizedName ?? ""
        let bundle = app.bundleIdentifier ?? ""
        return name.caseInsensitiveCompare(options.app) == .orderedSame || bundle.caseInsensitiveCompare(options.app) == .orderedSame
    }

    let targetPIDs = Set(runningApps.map { $0.processIdentifier })
    if targetPIDs.isEmpty {
        print("error: app '\(options.app)' is not running")
        return 2
    }
    print("target app: \(options.app) pids=\(targetPIDs.map(String.init).joined(separator: ","))")

    let objects = processObjectIDs()
    let matched = objects.filter { targetPIDs.contains(processPID($0)) }
    if matched.isEmpty {
        print("error: no Core Audio process object for \(options.app) yet; start playback and retry")
        let described = objects.map { object -> String in
            let pid = processPID(object)
            let name = NSRunningApplication(processIdentifier: pid)?.localizedName ?? "?"
            return "\(object)(pid=\(pid) \(name))"
        }
        print("available process objects: \(described.joined(separator: ", "))")
        return 2
    }
    print("matched process objects: \(matched.map(String.init).joined(separator: ","))")

    let outputUID = defaultOutputDeviceUID()
    print("default output device UID: \(outputUID ?? "none")")

    var modes: [String]
    switch options.mode {
    case "tap": modes = ["tap"]
    case "tap+output": modes = ["tap+output"]
    default: modes = ["tap", "tap+output"]
    }

    var results: [ModeResult] = []
    for mode in modes {
        results.append(runMode(mode: mode, processIDs: matched, outputUID: outputUID, seconds: options.secondsPerMode))
    }

    print("=== summary ===")
    for result in results {
        print(String(
            format: "mode=%@ created=%@ callbacks=%d frames=%d peak=%.4f",
            result.mode, result.created ? "yes" : "no", result.callbacks, result.frames, result.maxPeak
        ))
    }

    let delivered = results.contains { $0.callbacks > 0 && $0.maxPeak > 0.0001 }
    return delivered ? 0 : 1
}

exit(main())
