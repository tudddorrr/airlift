import Foundation
import AudioToolbox

enum PCMConversionError: Error, LocalizedError {
    case unsupportedInput
    case converterFailed(OSStatus)

    var errorDescription: String? {
        switch self {
        case .unsupportedInput:
            return "The audio device uses a format Airlift can't convert"
        case .converterFailed(let status):
            return "Could not convert the audio format (\(fourCC(status)))"
        }
    }
}

final class PCMConverter {
    static let outputRate: Double = Double(StreamFormat.sampleRate)

    private let inputChannels: Int
    private let frameRatio: Double
    private let converter: AudioConverterRef?
    private let fadeFrames: Int
    private let silenceRearmFrames: Int
    private var fadePosition = 0
    private var quietFrames = 0

    init(format: AudioStreamBasicDescription, fadeInFrames: Int = 0) throws {
        guard format.mFormatFlags & kAudioFormatFlagIsFloat != 0,
              format.mBitsPerChannel == 32,
              format.mChannelsPerFrame > 0,
              format.mSampleRate > 0 else {
            throw PCMConversionError.unsupportedInput
        }

        inputChannels = Int(format.mChannelsPerFrame)
        frameRatio = PCMConverter.outputRate / format.mSampleRate
        fadeFrames = max(0, fadeInFrames)
        silenceRearmFrames = Int(PCMConverter.outputRate * 0.2)

        if format.mSampleRate != PCMConverter.outputRate {
            var input = AudioStreamBasicDescription(
                mSampleRate: format.mSampleRate,
                mFormatID: kAudioFormatLinearPCM,
                mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
                mBytesPerPacket: 8,
                mFramesPerPacket: 1,
                mBytesPerFrame: 8,
                mChannelsPerFrame: 2,
                mBitsPerChannel: 32,
                mReserved: 0
            )
            var output = AudioStreamBasicDescription(
                mSampleRate: PCMConverter.outputRate,
                mFormatID: kAudioFormatLinearPCM,
                mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
                mBytesPerPacket: 8,
                mFramesPerPacket: 1,
                mBytesPerFrame: 8,
                mChannelsPerFrame: 2,
                mBitsPerChannel: 32,
                mReserved: 0
            )
            var ref: AudioConverterRef?
            let status = AudioConverterNew(&input, &output, &ref)
            guard status == noErr, let ref else {
                throw PCMConversionError.converterFailed(status)
            }
            converter = ref
        } else {
            converter = nil
        }
    }

    deinit {
        if let converter {
            AudioConverterDispose(converter)
        }
    }

    func convert(_ data: Data) -> Data? {
        let frames = data.count / (4 * inputChannels)
        guard frames > 0 else { return nil }

        let stereo = inputChannels == 2 ? data : makeStereo(from: data, frames: frames)

        let resampled: Data
        if let converter {
            guard let output = resample(stereo, frames: frames, converter: converter), !output.isEmpty else {
                return nil
            }
            resampled = output
        } else {
            resampled = stereo
        }

        return toInt16(resampled)
    }

    private func makeStereo(from data: Data, frames: Int) -> Data {
        var out = Data(count: frames * 8)
        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress?.assumingMemoryBound(to: Float.self) else { return }
            out.withUnsafeMutableBytes { outRaw in
                guard let dst = outRaw.baseAddress?.assumingMemoryBound(to: Float.self) else { return }
                for frame in 0..<frames {
                    let left = base[frame * inputChannels]
                    let right = inputChannels >= 2 ? base[frame * inputChannels + 1] : left
                    dst[frame * 2] = left
                    dst[frame * 2 + 1] = right
                }
            }
        }
        return out
    }

    private func resample(_ stereo: Data, frames: Int, converter: AudioConverterRef) -> Data? {
        var output = Data()
        var failed = false

        stereo.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else {
                failed = true
                return
            }

            let state = ConverterInput()
            state.base = base
            state.totalFrames = frames
            let userData = Unmanaged.passUnretained(state).toOpaque()

            var tries = 0
            while state.consumedFrames < frames {
                tries += 1
                guard tries <= 8 else {
                    failed = true
                    return
                }

                let remaining = frames - state.consumedFrames
                let capacity = Int(ceil(Double(max(remaining, 1)) * frameRatio)) + 256
                var outputFloats = [Float](repeating: 0, count: capacity * 2)
                var packetCount = UInt32(capacity)
                let capacityBytes = UInt32(capacity * 8)

                let status = outputFloats.withUnsafeMutableBytes { outRaw -> OSStatus in
                    let buffer = AudioBuffer(
                        mNumberChannels: 2,
                        mDataByteSize: capacityBytes,
                        mData: outRaw.baseAddress
                    )
                    var list = AudioBufferList(mNumberBuffers: 1, mBuffers: buffer)
                    return AudioConverterFillComplexBuffer(
                        converter,
                        converterInputProc,
                        userData,
                        &packetCount,
                        &list,
                        nil
                    )
                }

                guard status == noErr else {
                    failed = true
                    return
                }

                if packetCount > 0 {
                    output.append(contentsOf: outputFloats.withUnsafeBytes { outRaw in
                        UnsafeRawBufferPointer(
                            start: outRaw.baseAddress,
                            count: Int(packetCount) * 8
                        )
                    })
                }
            }
        }

        return failed ? nil : output
    }

    private func toInt16(_ stereo: Data) -> Data {
        let frames = stereo.count / 8
        guard frames > 0 else { return Data() }

        var out = Data(count: frames * 4)
        stereo.withUnsafeBytes { raw in
            guard let src = raw.baseAddress?.assumingMemoryBound(to: Float.self) else { return }
            out.withUnsafeMutableBytes { outRaw in
                guard let dst = outRaw.baseAddress?.assumingMemoryBound(to: Int16.self) else { return }
                for frame in 0..<frames {
                    let index = frame * 2
                    let left = src[index]
                    let right = src[index + 1]
                    if fadeFrames > 0 {
                        if max(abs(left), abs(right)) <= 0.001 {
                            quietFrames = min(quietFrames + 1, silenceRearmFrames)
                        } else {
                            if quietFrames == silenceRearmFrames {
                                fadePosition = 0
                            }
                            quietFrames = 0
                        }
                    }
                    var gain: Float = 1
                    if fadePosition < fadeFrames {
                        fadePosition += 1
                        gain = Float(fadePosition) / Float(fadeFrames)
                    }
                    for channel in 0..<2 {
                        let sample = channel == 0 ? left : right
                        let clamped = max(-1, min(1, sample * gain))
                        dst[index + channel] = Int16((clamped * 32767).rounded())
                    }
                }
            }
        }
        return out
    }
}

private final class ConverterInput {
    var base: UnsafeRawPointer?
    var totalFrames = 0
    var consumedFrames = 0
}

private func converterInputProc(
    _ converter: AudioConverterRef,
    _ ioNumberDataPackets: UnsafeMutablePointer<UInt32>,
    _ ioData: UnsafeMutablePointer<AudioBufferList>,
    _ outDataPacketDescription: UnsafeMutablePointer<UnsafeMutablePointer<AudioStreamPacketDescription>?>?,
    _ inUserData: UnsafeMutableRawPointer?
) -> OSStatus {
    guard let inUserData else { return -1 }
    let state = Unmanaged<ConverterInput>.fromOpaque(inUserData).takeUnretainedValue()
    let buffers = UnsafeMutableAudioBufferListPointer(ioData)
    guard let base = state.base, buffers.count > 0 else { return -1 }

    let remaining = state.totalFrames - state.consumedFrames
    let requested = Int(ioNumberDataPackets.pointee)
    let supply = min(remaining, requested)

    guard supply > 0 else {
        ioNumberDataPackets.pointee = 0
        buffers[0].mDataByteSize = 0
        return noErr
    }

    let offset = state.consumedFrames * 8
    buffers[0].mNumberChannels = 2
    buffers[0].mData = UnsafeMutableRawPointer(mutating: base.advanced(by: offset))
    buffers[0].mDataByteSize = UInt32(supply * 8)
    ioNumberDataPackets.pointee = UInt32(supply)
    state.consumedFrames += supply
    return noErr
}
