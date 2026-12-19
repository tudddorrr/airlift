import Foundation
import AudioToolbox

func expect(_ condition: Bool, _ message: String) {
    if !condition {
        FileHandle.standardError.write(Data("pcm check failed: \(message)\n".utf8))
        exit(1)
    }
}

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
        let mono48 = try PCMConverter(format: format(rate: 48000, channels: 1))
        let monoOut = mono48.convert(floatData([0.5, -0.5, 1.0, -1.0]))
        expect(monoOut != nil, "mono 48k produces output")
        let mono = int16Samples(monoOut!)
        expect(mono.count == 8, "mono 48k duplicates each frame to stereo")
        expect(mono[0] == 16384 && mono[1] == 16384, "positive sample duplicates")
        expect(mono[2] == -16384 && mono[3] == -16384, "negative sample duplicates")
        expect(mono[4] == 32767 && mono[5] == 32767, "full scale positive")
        expect(mono[6] == -32767 && mono[7] == -32767, "full scale negative")

        let clipped = int16Samples(mono48.convert(floatData([2.0, -2.0]))!)
        expect(clipped == [32767, 32767, -32767, -32767], "samples clamp to int16 range")

        let stereo48 = try PCMConverter(format: format(rate: 48000, channels: 2))
        let stereoOut = stereo48.convert(floatData([0.25, -0.25]))!
        let stereo = int16Samples(stereoOut)
        expect(stereo[0] == 8192 && stereo[1] == -8192, "stereo channels stay separate")

        let quad48 = try PCMConverter(format: format(rate: 48000, channels: 4))
        let quadOut = quad48.convert(floatData([0.25, -0.25, 0.9, -0.9, 0.5, -0.5, 0.1, -0.1]))!
        let quad = int16Samples(quadOut)
        expect(quad.count == 4, "four channels produce one stereo frame")
        expect(quad[0] == 8192 && quad[1] == -8192, "four channels keep the first two")
        expect(quad[2] == 16384 && quad[3] == -16384, "four channels keep the first two on the next frame")

        let stereo441 = try PCMConverter(format: format(rate: 44100, channels: 2))
        let frames = 44100
        var input = [Float](repeating: 0, count: frames * 2)
        for frame in 0..<frames {
            let value = Float(sin(2 * Double.pi * 440 * Double(frame) / 44100)) * 0.5
            input[frame * 2] = value
            input[frame * 2 + 1] = value
        }
        let resampled = stereo441.convert(floatData(input))
        expect(resampled != nil, "44.1k input resamples")
        let outFrames = resampled!.count / 4
        expect(outFrames > 47000 && outFrames < 48500, "44.1k one second becomes about 48000 frames, got \(outFrames)")

        print("pcm checks passed")
    }
}
