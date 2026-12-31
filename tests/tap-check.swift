// sources: src/Support.swift src/AudioSources.swift src/DeviceCapture.swift src/TapCapture.swift src/AudioCapturePermission.swift
// frameworks: CoreAudio AudioToolbox

import Foundation
import CoreAudio

@main
struct TapCheck {
    static func main() {
        let tapFormat = AudioStreamBasicDescription(
            mSampleRate: 48000,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 8,
            mFramesPerPacket: 1,
            mBytesPerFrame: 8,
            mChannelsPerFrame: 2,
            mBitsPerChannel: 32,
            mReserved: 0
        )

        let adjusted = TapCapture.captureFormat(tapFormat: tapFormat, nominalRate: 44100)
        expect(adjusted.mSampleRate == 44100, "tap format follows the aggregate nominal rate")
        expect(adjusted.mChannelsPerFrame == 2 && adjusted.mBitsPerChannel == 32, "tap format keeps its channels and depth")

        let kept = TapCapture.captureFormat(tapFormat: tapFormat, nominalRate: 0)
        expect(kept.mSampleRate == 48000, "missing nominal rate keeps the tap format rate")

        print("tap checks passed")
    }
}
