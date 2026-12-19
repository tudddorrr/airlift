import Foundation
import AppKit
import AVFoundation
import Combine
import SwiftUI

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
    @Published private(set) var speakerVolume: Int = 60
    @Published private(set) var state: LiftingState = .idle
    @Published private(set) var level: CGFloat = 0

    private let capture = DeviceCapture()
    private let outputMute = OutputMute()
    private let browser = AirPlayBrowser()
    private let streamer = Streamer()
    private var activeResolver: SpeakerResolver?
    private var captureFormat: AudioStreamBasicDescription?
    private var activeSourceName: String?
    private var startID = 0
    private var sourceTimer: Timer?
    private var levelTimer: Timer?
    private var activationObserver: NSObjectProtocol?
    private let peakLock = NSLock()
    private var pendingPeak: Float = 0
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
        if case .permissionDenied = state { return true }
        return false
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
        stopLevelTimer()
        level = 0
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

    func setVolume(_ value: Int) {
        let clamped = min(100, max(0, value))
        guard speakerVolume != clamped else { return }
        speakerVolume = clamped
        UserDefaults.standard.set(clamped, forKey: "speakerVolume")
        streamer.setVolume(clamped)
    }

    func beginLifting() {
        guard !isLifting else { return }
        refreshSources()
        guard let source = selectedSource, let speaker = selectedSpeaker else { return }
        startStreaming(source: source, speaker: speaker)
    }

    func reconnect() {
        guard case .connectionLost = state else { return }
        refreshSources()
        guard let source = selectedSource, let speaker = selectedSpeaker else { return }
        startStreaming(source: source, speaker: speaker)
    }

    func stopLifting() {
        guard isLifting else { return }
        finishActive(.idle, stopEngine: true)
    }

    func openSystemSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Microphone") {
            NSWorkspace.shared.open(url)
        }
    }

    func refreshPermissionState() {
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
        if let url = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_LocalNetwork") {
            NSWorkspace.shared.open(url)
        }
    }

    private func startStreaming(source: SourceItem, speaker: SpeakerDevice) {
        guard source.inputChannels > 0 else {
            handle(.sourceUnavailable("\(source.name) has no audio input."))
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
        resolver.resolve(name: speaker.name) { [weak self] result in
            guard let self, self.startID == currentID else { return }
            self.activeResolver = nil
            switch result {
            case .success(let ip):
                self.launchEngine(source: source, speaker: speaker, ip: ip, startID: currentID)
            case .failure:
                self.finishActive(.failed("Could not find \(speaker.name) on the network."))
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
        let converter = try PCMConverter(format: format)
        captureFormat = format
        activeSourceName = source.name
        capture.onBuffer = { [weak self] data, peak in
            guard let self else { return }
            if let pcm = converter.convert(data), !pcm.isEmpty {
                self.streamer.writePCM(pcm)
            }
            self.capturePeak(peak)
        }
        try capture.start()
        startLevelTimer()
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
        stopLevelTimer()
        level = 0
        peakLock.lock()
        pendingPeak = 0
        peakLock.unlock()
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
            finishActive(.failed("\(name) disconnected."), stopEngine: true)
        }

        let firstInput = current.first { $0.inputChannels > 0 }
        selectedSourceID = (firstInput ?? current.first)?.id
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
        speakers = devices
        speakersSettled = settled
        if let selected = selectedSpeakerID, devices.contains(where: { $0.id == selected }) {
            return
        }
        if isLifting { return }
        selectedSpeakerID = devices.first?.id
    }

    private func startLevelTimer() {
        stopLevelTimer()
        let timer = Timer(timeInterval: 0.06, repeats: true) { [weak self] _ in
            self?.flushLevel()
        }
        RunLoop.main.add(timer, forMode: .common)
        levelTimer = timer
    }

    private func stopLevelTimer() {
        levelTimer?.invalidate()
        levelTimer = nil
    }

    private func capturePeak(_ peak: Float) {
        peakLock.lock()
        if peak > pendingPeak {
            pendingPeak = peak
        }
        peakLock.unlock()
    }

    private func flushLevel() {
        peakLock.lock()
        let peak = pendingPeak
        pendingPeak = 0
        peakLock.unlock()

        level = CGFloat(sqrt(min(1.0, max(0.0, Double(peak)))))
    }
}
