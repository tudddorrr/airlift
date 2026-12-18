import Foundation
import AudioToolbox
import CoreAudio

struct WAVWriteResult {
    let frames: Int64
    let error: OSStatus
}

final class WAVRecorder {
    private let queue = DispatchQueue(label: "com.tudor.airlift.recorder")
    private let lock = NSLock()
    private var pending = Data()
    private var fileRef: ExtAudioFileRef?
    private var timer: DispatchSourceTimer?
    private var closed = false
    private let channels: Int
    private let bytesPerFrame: Int
    private var written: Int64 = 0
    private var writeError: OSStatus = 0

    init(url: URL, captureFormat: AudioStreamBasicDescription) throws {
        let channelCount = Int(captureFormat.mChannelsPerFrame)
        guard channelCount > 0 else {
            throw CaptureError.unsupportedFormat
        }
        channels = channelCount
        bytesPerFrame = 4 * channelCount

        var fileFormat = AudioStreamBasicDescription(
            mSampleRate: captureFormat.mSampleRate,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
            mBytesPerPacket: UInt32(2 * channelCount),
            mFramesPerPacket: 1,
            mBytesPerFrame: UInt32(2 * channelCount),
            mChannelsPerFrame: UInt32(channelCount),
            mBitsPerChannel: 16,
            mReserved: 0
        )

        var ref: ExtAudioFileRef?
        let createStatus = ExtAudioFileCreateWithURL(
            url as CFURL,
            kAudioFileWAVEType,
            &fileFormat,
            nil,
            // kAudioFileFlags_EraseFile is not exposed to Swift.
            1,
            &ref
        )
        guard createStatus == noErr, let file = ref else {
            throw CaptureError.osStatus("Could not create \(url.path) (\(fourCC(createStatus))).")
        }

        var clientFormat = AudioStreamBasicDescription(
            mSampleRate: captureFormat.mSampleRate,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
            mBytesPerPacket: UInt32(4 * channelCount),
            mFramesPerPacket: 1,
            mBytesPerFrame: UInt32(4 * channelCount),
            mChannelsPerFrame: UInt32(channelCount),
            mBitsPerChannel: 32,
            mReserved: 0
        )
        let setStatus = ExtAudioFileSetProperty(
            file,
            kExtAudioFileProperty_ClientDataFormat,
            UInt32(MemoryLayout<AudioStreamBasicDescription>.size),
            &clientFormat
        )
        guard setStatus == noErr else {
            ExtAudioFileDispose(file)
            throw CaptureError.osStatus("Could not set the WAV format (\(fourCC(setStatus))).")
        }

        fileRef = file

        let source = DispatchSource.makeTimerSource(queue: queue)
        source.schedule(deadline: .now() + .milliseconds(80), repeating: .milliseconds(80), leeway: .milliseconds(20))
        source.setEventHandler { [weak self] in
            self?.drain()
        }
        source.resume()
        timer = source
    }

    func append(_ data: Data) {
        lock.lock()
        if !closed {
            pending.append(data)
        }
        lock.unlock()
    }

    func finish() -> WAVWriteResult {
        timer?.cancel()
        timer = nil

        lock.lock()
        closed = true
        let remaining = pending
        pending.removeAll()
        lock.unlock()

        queue.sync {
            self.write(remaining)
            if let file = self.fileRef {
                ExtAudioFileDispose(file)
                self.fileRef = nil
            }
        }
        return WAVWriteResult(frames: written, error: writeError)
    }

    private func drain() {
        lock.lock()
        let data = pending
        pending.removeAll(keepingCapacity: true)
        lock.unlock()
        write(data)
    }

    private func write(_ data: Data) {
        guard !data.isEmpty, let file = fileRef else { return }
        let frames = data.count / bytesPerFrame
        guard frames > 0 else { return }

        var status: OSStatus = 0
        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            let buffer = AudioBuffer(
                mNumberChannels: UInt32(channels),
                mDataByteSize: UInt32(frames * bytesPerFrame),
                mData: UnsafeMutableRawPointer(mutating: base)
            )
            var list = AudioBufferList(mNumberBuffers: 1, mBuffers: buffer)
            status = ExtAudioFileWrite(file, UInt32(frames), &list)
        }
        guard status == noErr else {
            writeError = status
            return
        }
        written += Int64(frames)
    }
}
