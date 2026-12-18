import Foundation
import AppKit
import AVFoundation
import Combine
import SwiftUI
import UniformTypeIdentifiers

enum LiftingState: Equatable {
    case idle
    case lifting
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
    @Published private(set) var state: LiftingState = .idle
    @Published private(set) var level: CGFloat = 0

    private let capture = DeviceCapture()
    private let outputMute = OutputMute()
    private let browser = AirPlayBrowser()
    private var recorder: WAVRecorder?
    private var sourceTimer: Timer?
    private var levelTimer: Timer?
    private var activationObserver: NSObjectProtocol?
    private let peakLock = NSLock()
    private var pendingPeak: Float = 0
    private var started = false

    var isLifting: Bool {
        if case .lifting = state { return true }
        return false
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

    private init() {
        browser.onUpdate = { [weak self] devices, settled in
            self?.applySpeakers(devices, settled: settled)
        }
        browser.onNetworkBlocked = { [weak self] blocked in
            self?.localNetworkBlocked = blocked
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
        stopLevelTimer()
        browser.stop()
        capture.stop()
        outputMute.restore()
        _ = recorder?.finish()
        recorder = nil
    }

    private func handleActivation() {
        if localNetworkBlocked {
            browser.start()
        }
    }

    func selectSource(_ id: String) {
        guard selectedSourceID != id else { return }
        selectedSourceID = id
        if isLifting {
            rebuildCapture()
        }
    }

    func selectSpeaker(_ id: String) {
        selectedSpeakerID = id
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

    func beginLifting() {
        guard !isLifting else { return }
        refreshSources()
        guard let source = selectedSource else { return }

        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType.wav]
        panel.nameFieldStringValue = "\(source.name).wav"
        panel.title = "Save recorded audio"
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        startLifting(source: source, url: url)
    }

    func stopLifting() {
        guard isLifting else { return }
        capture.stop()
        outputMute.restore()
        let result = recorder?.finish()
        recorder = nil
        stopLevelTimer()
        level = 0
        if let result, result.error != 0 {
            state = .failed("The WAV file could not be written.")
        } else {
            state = .idle
        }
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

    private func startLifting(source: SourceItem, url: URL) {
        guard source.inputChannels > 0 else {
            handle(.sourceUnavailable("\(source.name) has no audio input."))
            return
        }

        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            beginRecording(source: source, url: url)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
                DispatchQueue.main.async {
                    guard let self else { return }
                    if granted {
                        self.beginRecording(source: source, url: url)
                    } else {
                        self.handle(.permissionDenied)
                    }
                }
            }
        default:
            handle(.permissionDenied)
        }
    }

    private func beginRecording(source: SourceItem, url: URL) {
        do {
            let format = try capture.prepare(source: source)
            let rec = try WAVRecorder(url: url, captureFormat: format)
            recorder = rec
            try attach(recorder: rec)
            level = 0
            state = .lifting
            startLevelTimer()
            if muteSource {
                outputMute.mute()
            }
        } catch {
            failCapture(recorder: recorder, error: error)
        }
    }

    private func rebuildCapture() {
        guard let source = selectedSource, let rec = recorder else { return }
        do {
            capture.stop()
            _ = try capture.prepare(source: source)
            try attach(recorder: rec)
        } catch {
            failCapture(recorder: rec, error: error)
        }
    }

    private func attach(recorder rec: WAVRecorder) throws {
        capture.onBuffer = { [weak self] data, peak in
            rec.append(data)
            self?.capturePeak(peak)
        }
        try capture.start()
    }

    private func failCapture(recorder rec: WAVRecorder?, error: Error) {
        capture.stop()
        outputMute.restore()
        _ = rec?.finish()
        recorder = nil
        stopLevelTimer()
        level = 0
        if let captureError = error as? CaptureError {
            handle(captureError)
        } else {
            state = .failed(error.localizedDescription)
        }
    }

    private func handle(_ error: CaptureError) {
        if case .permissionDenied = error {
            state = .permissionDenied
        } else {
            state = .failed(error.message)
        }
    }

    private func refreshSources() {
        let current = AudioSourceCatalog.currentSources()
        if sources != current {
            sources = current
        }

        if let selected = selectedSourceID, current.contains(where: { $0.id == selected }) {
            return
        }
        if isLifting { return }

        let firstInput = current.first { $0.inputChannels > 0 }
        selectedSourceID = (firstInput ?? current.first)?.id
    }

    private func applySpeakers(_ devices: [SpeakerDevice], settled: Bool) {
        speakers = devices
        speakersSettled = settled
        if let selected = selectedSpeakerID, devices.contains(where: { $0.id == selected }) {
            return
        }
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
