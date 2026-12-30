// sources: src/Support.swift src/PCMConverter.swift
// frameworks: AudioToolbox

import Foundation
import AudioToolbox

func format(rate: Double, channels: Int) -> AudioStreamBasicDescription {
    AudioStreamBasicDescription(
        mSampleRate: rate,
        mFormatID: kAudioFormatLinearPCM,
        mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
        mBytesPerPacket: UInt32(4 * channels),
        mFramesPerPacket: 1,
        mBytesPerFrame: UInt32(4 * channels),
        mChannelsPerFrame: UInt32(channels),
        mBitsPerChannel: 32,
        mReserved: 0
    )
}

func floatData(_ samples: [Float]) -> Data {
    samples.withUnsafeBufferPointer { Data(bytes: $0.baseAddress!, count: $0.count * MemoryLayout<Float>.size) }
}

func int16Samples(_ data: Data) -> [Int16] {
    data.withUnsafeBytes { raw in
        Array(raw.bindMemory(to: Int16.self))
    }
}

@main
struct PCMCheck {
    static func main() throws {
        let monoDirect = try PCMConverter(format: format(rate: 44100, channels: 1))
        let monoOut = monoDirect.convert(floatData([0.5, -0.5, 1.0, -1.0]))
        expect(monoOut != nil, "mono 44.1k produces output")
        let mono = int16Samples(monoOut!)
        expect(mono.count == 8, "mono 44.1k duplicates each frame to stereo")
        expect(mono[0] == 16384 && mono[1] == 16384, "positive sample duplicates")
        expect(mono[2] == -16384 && mono[3] == -16384, "negative sample duplicates")
        expect(mono[4] == 32767 && mono[5] == 32767, "full scale positive")
        expect(mono[6] == -32767 && mono[7] == -32767, "full scale negative")

        let clipped = int16Samples(monoDirect.convert(floatData([2.0, -2.0]))!)
        expect(clipped == [32767, 32767, -32767, -32767], "samples clamp to int16 range")

        let stereoDirect = try PCMConverter(format: format(rate: 44100, channels: 2))
        let stereoOut = stereoDirect.convert(floatData([0.25, -0.25]))!
        let stereo = int16Samples(stereoOut)
        expect(stereo[0] == 8192 && stereo[1] == -8192, "stereo channels stay separate")

        let quadDirect = try PCMConverter(format: format(rate: 44100, channels: 4))
        let quadOut = quadDirect.convert(floatData([0.25, -0.25, 0.9, -0.9, 0.5, -0.5, 0.1, -0.1]))!
        let quad = int16Samples(quadOut)
        expect(quad.count == 4, "four channels produce one stereo frame")
        expect(quad[0] == 8192 && quad[1] == -8192, "four channels keep the first two")
        expect(quad[2] == 16384 && quad[3] == -16384, "four channels keep the first two on the next frame")

        let stereo48 = try PCMConverter(format: format(rate: 48000, channels: 2))
        let frames = 48000
        var input = [Float](repeating: 0, count: frames * 2)
        for frame in 0..<frames {
            let value = Float(sin(2 * Double.pi * 440 * Double(frame) / 48000)) * 0.5
            input[frame * 2] = value
            input[frame * 2 + 1] = value
        }
        let resampled = stereo48.convert(floatData(input))
        expect(resampled != nil, "48k input resamples")
        let outFrames = resampled!.count / 4
        expect(outFrames > 43000 && outFrames < 44500, "48k one second becomes about 44100 frames, got \(outFrames)")

        let faded = try PCMConverter(format: format(rate: 44100, channels: 1), fadeInFrames: 4)
        let fadedOut = int16Samples(faded.convert(floatData([1, 1, 1, 1, 1]))!)
        expect(fadedOut.count == 10, "faded output keeps stereo frames")
        expect(fadedOut[0] == 8192 && fadedOut[1] == 8192, "fade starts at a quarter")
        expect(fadedOut[2] == 16384 && fadedOut[3] == 16384, "fade steps to half")
        expect(fadedOut[4] == 24575 && fadedOut[5] == 24575, "fade steps to three quarters")
        expect(fadedOut[6] == 32767 && fadedOut[7] == 32767, "fade reaches full scale")
        expect(fadedOut[8] == 32767 && fadedOut[9] == 32767, "fade stays at full gain")

        let resumed = try PCMConverter(format: format(rate: 44100, channels: 1), fadeInFrames: 4)
        let resumeInput = [Float](repeating: 0, count: 9000) + [1, 1, 1, 1, 1]
        let resumedOut = int16Samples(resumed.convert(floatData(resumeInput))!)
        let resumeTail = Array(resumedOut.suffix(10))
        expect(resumeTail[0] == 8192 && resumeTail[1] == 8192, "fade re-arms after silence")
        expect(resumeTail[2] == 16384 && resumeTail[3] == 16384, "re-armed fade steps to half")
        expect(resumeTail[4] == 24575 && resumeTail[5] == 24575, "re-armed fade steps to three quarters")
        expect(resumeTail[6] == 32767 && resumeTail[7] == 32767, "re-armed fade reaches full scale")
        expect(resumeTail[8] == 32767 && resumeTail[9] == 32767, "re-armed fade stays at full gain")

        print("pcm checks passed")
    }
}
