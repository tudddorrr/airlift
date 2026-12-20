import Foundation
import AppKit
import AVFoundation
import Combine

enum LiftingState: Equatable {
    case idle
    case connecting
    case lifting
    case connectionLost
    case permissionDenied
    case failed(String)
}

final class AppModel: ObservableObject {
    static let shared = AppModel()

    @Published private(set) var sources: [SourceItem] = []
    @Published private(set) var selectedSourceID: String?
    @Published private(set) var speakers: [SpeakerDevice] = []
    @Published private(set) var selectedSpeakerID: String?
    @Published private(set) var speakersSettled = false
    @Published private(set) var localNetworkBlocked = false
    @Published private(set) var muteSource = true
    @Published private(set) var startAtLogin = false
    @Published private(set) var speakerVolume: Int = 60
    @Published private(set) var state: LiftingState = .idle
    @Published private(set) var waveform: [CGFloat] = Array(repeating: 0, count: AppModel.waveformPointCount)

    private static let waveformPointCount = 128

    private let capture = DeviceCapture()
    private let outputMute = OutputMute()
    private let loginItem = StartAtLogin()
    private let browser = AirPlayBrowser()
    private let streamer = Streamer()
    private var activeResolver: SpeakerResolver?
    private var activeSpeaker: SpeakerDevice?
    private var retainedSpeaker: SpeakerDevice?
    private var discoveredSpeakers: [SpeakerDevice] = []
    private var captureFormat: AudioStreamBasicDescription?
    private var activeSourceName: String?
    private var startID = 0
    private var sourceTimer: Timer?
    private var waveformTimer: Timer?
    private var activationObserver: NSObjectProtocol?
    private let waveformLock = NSLock()
    private var waveformRing = Array(repeating: Float(0), count: AppModel.waveformPointCount)
    private var started = false

    var isLifting: Bool {
        switch state {
        case .connecting, .lifting:
            return true
        default:
            return false
        }
    }

    var microphonePermissionMissing: Bool {
        state == .permissionDenied
    }

    var permissionsMissing: Bool {
        microphonePermissionMissing || (!isLifting && localNetworkBlocked)
    }

    var selectedSource: SourceItem? {
        sources.first { $0.id == selectedSourceID }
    }

    var selectedSpeaker: SpeakerDevice? {
        speakers.first { $0.id == selectedSpeakerID }
    }

    var canStart: Bool {
        selectedSource != nil && selectedSpeaker != nil
    }

    var showsVolumeControl: Bool {
        selectedSpeaker != nil && !permissionsMissing
    }

    private init() {
        startAtLogin = loginItem.isEnabled
        if let stored = UserDefaults.standard.object(forKey: "speakerVolume") as? Int {
            speakerVolume = min(100, max(0, stored))
        }
        browser.onUpdate = { [weak self] devices, settled in
            self?.applySpeakers(devices, settled: settled)
        }
        browser.onNetworkBlocked = { [weak self] blocked in
            self?.localNetworkBlocked = blocked
        }
        streamer.onEvent = { [weak self] event in
            self?.handleStreamerEvent(event)
        }
    }

    func start() {
        guard !started else { return }
        started = true
        browser.start()
        refreshSources()

        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.refreshSources()
        }
        RunLoop.main.add(timer, forMode: .common)
        sourceTimer = timer

        activationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.handleActivation()
        }
    }

    func shutdown() {
        if let activationObserver {
            NotificationCenter.default.removeObserver(activationObserver)
            self.activationObserver = nil
        }
        sourceTimer?.invalidate()
        sourceTimer = nil
        browser.stop()
        startID += 1
        activeResolver?.cancel()
        activeResolver = nil
        capture.stop()
        capture.onBuffer = nil
        stopWaveformTimer()
        resetWaveform()
        streamer.kill()
        outputMute.restore()
    }

    private func handleActivation() {
        if localNetworkBlocked {
            browser.start()
        }
    }

    func selectSource(_ id: String) {
        guard selectedSourceID != id else { return }
        selectedSourceID = id
        if case .failed = state {
            state = .idle
        }
        guard isLifting, let source = selectedSource else { return }
        if state == .connecting, let speaker = selectedSpeaker {
            startStreaming(source: source, speaker: speaker)
        } else {
            rebuildCapture()
        }
    }

    func selectSpeaker(_ id: String) {
        guard selectedSpeakerID != id else { return }
        selectedSpeakerID = id
        if let retained = retainedSpeaker, retained.id != id {
            retainedSpeaker = nil
            speakers = speakerList(discovered: discoveredSpeakers, active: activeSpeaker, isLifting: isLifting, retained: nil)
        }
        if case .failed = state {
            state = .idle
        }
        if isLifting, let source = selectedSource, let speaker = selectedSpeaker {
            startStreaming(source: source, speaker: speaker)
        }
    }

    func setMute(_ on: Bool) {
        guard muteSource != on else { return }
        muteSource = on
        if isLifting {
            if on {
                outputMute.mute()
            } else {
                outputMute.restore()
            }
        }
    }

    func setStartAtLogin(_ on: Bool) {
        guard startAtLogin != on else { return }
        do {
            try loginItem.set(on)
        } catch {
            let alert = NSAlert()
            alert.messageText = on ? "Couldn't turn on Start at login" : "Couldn't turn off Start at login"
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
        startAtLogin = loginItem.isEnabled
    }

    func setVolume(_ value: Int) {
        let clamped = min(100, max(0, value))
        guard speakerVolume != clamped else { return }
        speakerVolume = clamped
        UserDefaults.standard.set(clamped, forKey: "speakerVolume")
        streamer.setVolume(clamped)
    }

    func beginLifting() {
        guard !isLifting else { return }
        startLiftingFromSelection()
    }

    func reconnect() {
        guard case .connectionLost = state else { return }
        startLiftingFromSelection()
    }

    private func startLiftingFromSelection() {
        refreshSources()
        guard let source = selectedSource, let speaker = selectedSpeaker else { return }
        startStreaming(source: source, speaker: speaker)
    }

    func stopLifting() {
        guard isLifting else { return }
        finishActive(.idle, stopEngine: true)
    }

    func openSystemSettings() {
        openPrivacySettings("Privacy_Microphone")
    }

    private func openPrivacySettings(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?\(pane)") {
            NSWorkspace.shared.open(url)
        }
    }

    func refreshPermissionState() {
        startAtLogin = loginItem.isEnabled
        if !isLifting,
           let selected = selectedSpeakerID,
           !discoveredSpeakers.contains(where: { $0.id == selected }) {
            browser.start()
        }
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            if case .permissionDenied = state {
                state = .idle
            }
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
                DispatchQueue.main.async {
                    guard let self, !self.isLifting else { return }
                    self.state = granted ? .idle : .permissionDenied
                }
            }
        case .denied, .restricted:
            if !isLifting {
                state = .permissionDenied
            }
        @unknown default:
            break
        }
    }

    func openLocalNetworkSettings() {
        openPrivacySettings("Privacy_LocalNetwork")
    }

    private func startStreaming(source: SourceItem, speaker: SpeakerDevice) {
        guard source.inputChannels > 0 else {
            handle(.sourceUnavailable("\(source.name) has no audio input"))
            return
        }

        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            beginStreaming(source: source, speaker: speaker)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
                DispatchQueue.main.async {
                    guard let self else { return }
                    if granted {
                        self.beginStreaming(source: source, speaker: speaker)
                    } else {
                        self.handle(.permissionDenied)
                    }
                }
            }
        default:
            handle(.permissionDenied)
        }
    }

    private func beginStreaming(source: SourceItem, speaker: SpeakerDevice) {
        startID += 1
        let currentID = startID

        activeSpeaker = speaker
        retainedSpeaker = nil
        activeResolver?.cancel()
        streamer.stop()
        stopActiveAudio()

        if muteSource {
            outputMute.mute()
        }
        state = .connecting
        activeSourceName = source.name

        let resolver = SpeakerResolver()
        activeResolver = resolver
        resolver.resolve(name: speaker.name) { [weak self] address in
            guard let self, self.startID == currentID else { return }
            self.activeResolver = nil
            if let ip = address {
                self.launchEngine(source: source, speaker: speaker, ip: ip, startID: currentID)
            } else {
                self.finishActive(.failed("Could not find \(speaker.name) on the network"))
            }
        }
    }

    private func launchEngine(source: SourceItem, speaker: SpeakerDevice, ip: String, startID currentID: Int) {
        guard startID == currentID else { return }
        do {
            try streamer.start(ip: ip, txt: speaker.txtArgument, speakerName: speaker.name, volume: speakerVolume)
            try attachCapture(source: source)
        } catch {
            failActive(error, stopEngine: true)
        }
    }

    private func rebuildCapture() {
        guard isLifting, let source = selectedSource else { return }
        do {
            capture.stop()
            capture.onBuffer = nil
            try attachCapture(source: source)
        } catch {
            failActive(error, stopEngine: true)
        }
    }

    private func attachCapture(source: SourceItem) throws {
        let format = try capture.prepare(source: source)
        let converter = try PCMConverter(
            format: format,
            fadeInFrames: Int(PCMConverter.outputRate * 0.05)
        )
        captureFormat = format
        activeSourceName = source.name
        let sampleRate = format.mSampleRate
        let channels = Int(format.mChannelsPerFrame)
        capture.onBuffer = { [weak self] data in
            guard let self else { return }
            if let pcm = converter.convert(data), !pcm.isEmpty {
                self.streamer.writePCM(pcm)
            }
            self.captureWaveform(data, channels: channels, sampleRate: sampleRate)
        }
        resetWaveform()
        try capture.start()
        startWaveformTimer()
    }

    private func handleStreamerEvent(_ event: StreamerEvent) {
        switch event {
        case .playing:
            if isLifting {
                state = .lifting
            }
        case .receiverClosed:
            if isLifting {
                finishActive(.connectionLost)
            }
        case .failed(let message):
            if isLifting {
                finishActive(.failed(message))
            }
        }
    }

    private func finishActive(_ newState: LiftingState, stopEngine: Bool = false) {
        startID += 1
        activeResolver?.cancel()
        activeResolver = nil
        if stopEngine {
            streamer.stop()
        }
        stopActiveAudio()
        outputMute.restore()
        state = newState
        let previousSpeaker = activeSpeaker
        activeSpeaker = nil
        if let previousSpeaker, !discoveredSpeakers.contains(where: { $0.id == previousSpeaker.id }) {
            retainedSpeaker = previousSpeaker
            browser.start()
        }
        speakers = speakerList(discovered: discoveredSpeakers, active: nil, isLifting: false, retained: retainedSpeaker)
    }

    private func failActive(_ error: Error, stopEngine: Bool) {
        if let captureError = error as? CaptureError, case .permissionDenied = captureError {
            finishActive(.permissionDenied, stopEngine: stopEngine)
        } else {
            let message = (error as? CaptureError)?.message ?? error.localizedDescription
            finishActive(.failed(message), stopEngine: stopEngine)
        }
    }

    private func stopActiveAudio() {
        capture.stop()
        capture.onBuffer = nil
        captureFormat = nil
        activeSourceName = nil
        stopWaveformTimer()
    }

    private func handle(_ error: CaptureError) {
        let newState: LiftingState
        if case .permissionDenied = error {
            newState = .permissionDenied
        } else {
            newState = .failed(error.message)
        }
        if isLifting {
            finishActive(newState, stopEngine: true)
        } else {
            state = newState
        }
    }

    private func refreshSources() {
        let current = AudioSourceCatalog.currentSources()
        if sources != current {
            sources = current
        }

        if let selected = selectedSourceID, let source = current.first(where: { $0.id == selected }) {
            if isLifting {
                ensureFormatUnchanged(source)
            }
            return
        }

        if isLifting {
            let name = activeSourceName ?? "The source"
            finishActive(.failed("\(name) disconnected"), stopEngine: true)
        }

        let firstInput = current.first
        selectedSourceID = firstInput?.id
    }

    private func ensureFormatUnchanged(_ source: SourceItem) {
        guard let active = captureFormat else { return }
        guard let current = DeviceCapture.inputFormat(for: source.deviceID) else {
            rebuildCapture()
            return
        }
        if current.mSampleRate != active.mSampleRate
            || current.mChannelsPerFrame != active.mChannelsPerFrame
            || current.mBitsPerChannel != active.mBitsPerChannel
            || current.mFormatFlags != active.mFormatFlags {
            rebuildCapture()
        }
    }

    private func applySpeakers(_ devices: [SpeakerDevice], settled: Bool) {
        let selected = selectedSpeaker
        let nextRetained = retentionAfterDiscovery(
            selected: selected,
            currentRetained: retainedSpeaker,
            discovered: devices
        )
        if let nextRetained {
            if nextRetained.id != retainedSpeaker?.id {
                retainedSpeaker = nextRetained
                DispatchQueue.main.async { [weak self] in self?.browser.start() }
            }
        } else if retainedSpeaker != nil {
            retainedSpeaker = nil
        }
        discoveredSpeakers = devices
        speakers = speakerList(discovered: discoveredSpeakers, active: activeSpeaker, isLifting: isLifting, retained: retainedSpeaker)
        speakersSettled = settled
        if let selected = selectedSpeakerID, speakers.contains(where: { $0.id == selected }) {
            return
        }
        if isLifting { return }
        selectedSpeakerID = speakers.first?.id
    }

    private func startWaveformTimer() {
        stopWaveformTimer()
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            self?.flushWaveform()
        }
        RunLoop.main.add(timer, forMode: .common)
        waveformTimer = timer
    }

    private func stopWaveformTimer() {
        waveformTimer?.invalidate()
        waveformTimer = nil
    }

    private func resetWaveform() {
        waveformLock.lock()
        waveformRing = Array(repeating: 0, count: Self.waveformPointCount)
        waveformLock.unlock()
        waveform = Array(repeating: 0, count: Self.waveformPointCount)
    }

    private func captureWaveform(_ data: Data, channels: Int, sampleRate: Double) {
        guard channels > 0, sampleRate > 0 else { return }

        let buckets = data.withUnsafeBytes { raw -> [Float] in
            let samples = raw.bindMemory(to: Float.self)
            let frames = samples.count / channels
            guard frames > 0 else { return [] }

            let bucketCount = max(1, Int((Double(frames) / sampleRate / 0.01).rounded()))
            var values: [Float] = []
            values.reserveCapacity(bucketCount)

            for bucket in 0..<bucketCount {
                let start = bucket * frames / bucketCount
                let end = (bucket + 1) * frames / bucketCount
                var sumSquares: Float = 0

                for frame in start..<end {
                    let base = frame * channels
                    var sum: Float = 0
                    for channel in 0..<channels {
                        sum += samples[base + channel]
                    }
                    let value = sum / Float(channels)
                    sumSquares += value * value
                }
                let count = max(1, end - start)
                values.append(sqrt(sumSquares / Float(count)))
            }
            return values
        }

        guard !buckets.isEmpty else { return }
        waveformLock.lock()
        if buckets.count >= waveformRing.count {
            waveformRing = Array(buckets.suffix(waveformRing.count))
        } else {
            waveformRing.removeFirst(buckets.count)
            waveformRing.append(contentsOf: buckets)
        }
        waveformLock.unlock()
    }

    private func flushWaveform() {
        waveformLock.lock()
        let samples = waveformRing
        waveformLock.unlock()

        waveform = samples.map { CGFloat($0) }
    }
}
