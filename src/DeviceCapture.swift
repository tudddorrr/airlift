import Foundation
import CoreAudio
import AudioToolbox

protocol AudioCapture: AnyObject {
    var onBuffer: ((Data) -> Void)? { get set }

    func prepare(source: SourceItem) throws -> AudioStreamBasicDescription
    func start(completion: @escaping (CaptureError?) -> Void)
    func stop()
    func currentFormat(for source: SourceItem) -> AudioStreamBasicDescription?
}

final class DeviceCapture: AudioCapture {
    var onBuffer: ((Data) -> Void)?

    private var deviceID: AudioObjectID = 0
    private var ioProcID: AudioDeviceIOProcID?
    private let queue = DispatchQueue(label: "site.tscu.airlift.device")
    private let controlQueue = DispatchQueue(label: "site.tscu.airlift.device-control")
    private var startToken = 0
    private var ioProcStartToken: Int?

    func prepare(source: SourceItem) throws -> AudioStreamBasicDescription {
        stop()

        guard source.inputChannels > 0 else {
            throw CaptureError.sourceUnavailable("\(source.name) has no audio input")
        }
        guard let streamFormat = DeviceCapture.inputFormat(for: source.deviceID) else {
            throw CaptureError.osStatus("Could not read \(source.name)'s input format")
        }
        guard streamFormat.mFormatFlags & kAudioFormatFlagIsFloat != 0,
              streamFormat.mBitsPerChannel == 32,
              streamFormat.mChannelsPerFrame > 0 else {
            throw CaptureError.unsupportedFormat
        }

        deviceID = source.deviceID

        var proc: AudioDeviceIOProcID?
        let status = AudioDeviceCreateIOProcIDWithBlock(&proc, source.deviceID, queue) { [weak self] _, inputData, _, _, _ in
            guard let self, let data = DeviceCapture.canonical(inputData, format: streamFormat) else { return }
            self.onBuffer?(data)
        }
        guard status == noErr, let proc else {
            deviceID = 0
            if status == kAudioHardwareIllegalOperationError {
                throw CaptureError.permissionDenied
            }
            throw CaptureError.osStatus("Could not open \(source.name) (\(fourCC(status)))")
        }
        ioProcID = proc
        return streamFormat
    }

    func start(completion: @escaping (CaptureError?) -> Void) {
        guard let proc = ioProcID, deviceID != 0 else {
            completion(.osStatus("The audio device is not prepared"))
            return
        }
        guard ioProcStartToken == nil else {
            completion(.osStatus("Capture is already starting"))
            return
        }
        let device = deviceID
        startToken += 1
        let token = startToken
        ioProcStartToken = token
        controlQueue.async { [weak self] in
            let status = AudioDeviceStart(device, proc)
            DispatchQueue.main.async {
                self?.finishStart(
                    token: token,
                    device: device,
                    proc: proc,
                    status: status,
                    completion: completion
                )
            }
        }
    }

    private func finishStart(
        token: Int,
        device: AudioObjectID,
        proc: AudioDeviceIOProcID,
        status: OSStatus,
        completion: (CaptureError?) -> Void
    ) {
        if ioProcStartToken == token {
            ioProcStartToken = nil
        }
        guard startToken == token else {
            AudioDeviceStop(device, proc)
            AudioDeviceDestroyIOProcID(device, proc)
            return
        }
        guard status == noErr else {
            stop()
            if status == kAudioHardwareIllegalOperationError {
                completion(.permissionDenied)
            } else {
                completion(.osStatus("Could not start capture (\(fourCC(status)))"))
            }
            return
        }
        completion(nil)
    }

    func stop() {
        startToken += 1
        if deviceID != 0, let proc = ioProcID, ioProcStartToken == nil {
            AudioDeviceStop(deviceID, proc)
            AudioDeviceDestroyIOProcID(deviceID, proc)
        }
        ioProcID = nil
        deviceID = 0
        ioProcStartToken = nil
    }

    func currentFormat(for source: SourceItem) -> AudioStreamBasicDescription? {
        DeviceCapture.inputFormat(for: source.deviceID)
    }

    static func inputFormat(for deviceID: AudioObjectID) -> AudioStreamBasicDescription? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamFormat,
            mScope: kAudioDevicePropertyScopeInput,
            mElement: 0
        )
        var streamFormat = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &streamFormat)
        return status == noErr ? streamFormat : nil
    }

    static func canonical(_ inputData: UnsafePointer<AudioBufferList>, format: AudioStreamBasicDescription) -> Data? {
        let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inputData))
        let channels = Int(format.mChannelsPerFrame)
        let bytesPerSample = 4
        var data = Data()

        if buffers.count == 1,
           let base = buffers[0].mData,
           Int(buffers[0].mNumberChannels) == channels {
            let frames = Int(buffers[0].mDataByteSize) / (channels * bytesPerSample)
            guard frames > 0 else { return nil }
            data = Data(bytes: base, count: frames * channels * bytesPerSample)
        } else {
            let planes: [(pointer: UnsafeRawPointer, channels: Int, bytes: Int)] = buffers.compactMap { buffer in
                guard let base = buffer.mData else { return nil }
                return (UnsafeRawPointer(base), Int(buffer.mNumberChannels), Int(buffer.mDataByteSize))
            }
            guard !planes.isEmpty else { return nil }
            let frames = planes[0].bytes / (max(1, planes[0].channels) * bytesPerSample)
            guard frames > 0 else { return nil }
            guard planes.allSatisfy({ $0.bytes / (max(1, $0.channels) * bytesPerSample) == frames }) else { return nil }
            guard planes.reduce(0, { $0 + $1.channels }) == channels else { return nil }

            data.reserveCapacity(frames * channels * bytesPerSample)
            for frame in 0..<frames {
                for plane in planes {
                    let offset = frame * plane.channels * bytesPerSample
                    data.append(plane.pointer.advanced(by: offset).assumingMemoryBound(to: UInt8.self), count: plane.channels * bytesPerSample)
                }
            }
        }

        return data
    }
}
