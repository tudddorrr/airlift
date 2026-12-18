import Foundation
import CoreAudio
import AudioToolbox

final class DeviceCapture {
    var onBuffer: ((Data, Float) -> Void)?

    private(set) var format: AudioStreamBasicDescription?
    private var deviceID: AudioObjectID = 0
    private var ioProcID: AudioDeviceIOProcID?
    private let queue = DispatchQueue(label: "com.tudor.airlift.device")

    func prepare(source: SourceItem) throws -> AudioStreamBasicDescription {
        stop()

        guard source.inputChannels > 0 else {
            throw CaptureError.sourceUnavailable("\(source.name) has no audio input.")
        }
        guard let streamFormat = DeviceCapture.inputFormat(source.deviceID) else {
            throw CaptureError.osStatus("Could not read \(source.name)'s input format.")
        }
        guard streamFormat.mFormatFlags & kAudioFormatFlagIsFloat != 0,
              streamFormat.mBitsPerChannel == 32,
              streamFormat.mChannelsPerFrame > 0 else {
            throw CaptureError.unsupportedFormat
        }

        deviceID = source.deviceID
        format = streamFormat

        var proc: AudioDeviceIOProcID?
        let status = AudioDeviceCreateIOProcIDWithBlock(&proc, source.deviceID, queue) { [weak self] _, inputData, _, _, _ in
            self?.handleInput(inputData)
        }
        guard status == noErr, let proc else {
            deviceID = 0
            format = nil
            if status == kAudioHardwareIllegalOperationError {
                throw CaptureError.permissionDenied
            }
            throw CaptureError.osStatus("Could not open \(source.name) (\(fourCC(status))).")
        }
        ioProcID = proc
        return streamFormat
    }

    func start() throws {
        guard let proc = ioProcID, deviceID != 0 else {
            throw CaptureError.osStatus("The audio device is not prepared.")
        }
        let status = AudioDeviceStart(deviceID, proc)
        guard status == noErr else {
            stop()
            if status == kAudioHardwareIllegalOperationError {
                throw CaptureError.permissionDenied
            }
            throw CaptureError.osStatus("Could not start capture (\(fourCC(status))).")
        }
    }

    func stop() {
        if deviceID != 0, let proc = ioProcID {
            AudioDeviceStop(deviceID, proc)
            AudioDeviceDestroyIOProcID(deviceID, proc)
        }
        ioProcID = nil
        deviceID = 0
        format = nil
    }

    private func handleInput(_ inputData: UnsafePointer<AudioBufferList>) {
        guard let format, let (data, peak) = DeviceCapture.canonical(inputData, format: format) else { return }
        onBuffer?(data, peak)
    }

    private static func inputFormat(_ deviceID: AudioObjectID) -> AudioStreamBasicDescription? {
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

    private static func canonical(_ inputData: UnsafePointer<AudioBufferList>, format: AudioStreamBasicDescription) -> (Data, Float)? {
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

        let peak: Float = data.withUnsafeBytes { raw in
            let samples = raw.bindMemory(to: Float.self)
            var maximum: Float = 0
            for sample in samples {
                let value = abs(sample)
                if value > maximum { maximum = value }
            }
            return maximum
        }
        return (data, peak)
    }
}
