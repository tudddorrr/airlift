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
    case audioPermissionDenied
    case failed(String)
}

final class AppModel: ObservableObject {
    static let shared = AppModel()

    @Published private(set) var sources: [SourceItem] = []
    @Published private(set) var selectedSourceID: String? {
        didSet {
            guard let id = selectedSourceID, id != oldValue else { return }
            SelectionStore.saveSource(id)
        }
    }
    @Published private(set) var speakers: [SpeakerDevice] = []
    @Published private(set) var selectedSpeakerID: String? {
        didSet {
            guard let id = selectedSpeakerID, id != oldValue,
                  let speaker = speakers.first(where: { $0.id == id }) else { return }
            SelectionStore.saveSpeaker(SavedSpeaker(id: id, kind: speaker.kind, name: speaker.name))
        }
    }
    @Published private(set) var hiddenSourceIDs: Set<String>
    @Published private(set) var hiddenSpeakerIDs: Set<String>
    @Published private(set) var showHiddenDevices = false
    @Published private(set) var popoverVisible = false
    @Published private(set) var speakersSettled = false
    @Published private(set) var localNetworkBlocked = false

    @Published private(set) var startAtLogin = false
    @Published private(set) var speakerVolume: Int = 60
    @Published private(set) var state: LiftingState = .idle
    private(set) var isRequestingPermission = false
    private(set) var isOpeningSystemSettings = false
    private var browserAwaitingLocalNetwork = false
    private var engineAwaitingLocalNetwork = false
    private(set) var waveform: [CGFloat] = Array(repeating: 0, count: AppModel.waveformPointCount)

    private static let waveformPointCount = 128
    private static let maxConnectRetries = 5
    private static let maxAirPlayReconnectRetries = 120

    private let log = SessionLog.shared
    private let deviceCapture = DeviceCapture()
    private let tapCapture = TapCapture()
    private let loginItem = StartAtLogin()
    private let browser = SpeakerBrowser()
    private let airPlay = Streamer()
    private let cast = CastStreamer()
    private let outputVolume = OutputVolume()
    private var syncedOutputUID: String?
    private var activeOutput: StreamOutput?
    private var activeResolver: SpeakerResolver?
    private var allSources: [SourceItem] = []
    private var waitingForInput = false
    private var activeSpeaker: SpeakerDevice?
    private var discoveredSpeakers: [SpeakerDevice] = []
    private var captureFormat: AudioStreamBasicDescription?
    private var captureSourceID: String?
    private var activeSourceName: String?
    private var pendingSource: SourceItem?
    private var pendingSavedSpeaker: SavedSpeaker?
    private var permissionWaiters: [(Bool) -> Void] = []
    private var startID = 0
    private var connectRetryCount = 0
    private var connectRetryTask: DispatchWorkItem?
    private var sourceTimer: Timer?
    private var waveformTimer: Timer?
    private var activationObserver: NSObjectProtocol?
    private let waveformLock = NSLock()
    private var waveformRing = Array(repeating: Float(0), count: AppModel.waveformPointCount)
    private var started = false

    var isRequestingLocalNetwork: Bool {
        browserAwaitingLocalNetwork || engineAwaitingLocalNetwork
    }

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

    var audioRecordingPermissionMissing: Bool {
        state == .audioPermissionDenied
    }

    var permissionsMissing: Bool {
        microphonePermissionMissing || audioRecordingPermissionMissing || (!isLifting && localNetworkBlocked)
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

    var speakerRows: [SpeakerRow] {
        makeSpeakerRows(speakers)
    }

    func isSpeakerRowSelected(_ row: SpeakerRow) -> Bool {
        row.speakers.contains { $0.id == selectedSpeakerID }
    }

    func selectedSpeakerKind(in row: SpeakerRow) -> SpeakerKind {
        if let selected = selectedSpeaker, let match = row.speakers.first(where: { $0.id == selected.id }) {
            return match.kind
        }
        let remembered = SelectionStore.rememberedSpeakerKind(named: row.primary.name)
        return preferredSpeaker(in: row, rememberedKind: remembered).kind
    }

    func selectSpeakerRow(_ row: SpeakerRow) {
        let remembered = SelectionStore.rememberedSpeakerKind(named: row.primary.name)
        let target = row.speakers.first { $0.id == selectedSpeakerID }
            ?? preferredSpeaker(in: row, rememberedKind: remembered)
        SelectionStore.rememberSpeakerKind(target.kind, named: target.name)
        selectSpeaker(target.id)
    }

    func selectSpeakerKind(_ kind: SpeakerKind, in row: SpeakerRow) {
        guard let target = row.speakers.first(where: { $0.kind == kind }) else { return }
        SelectionStore.rememberSpeakerKind(target.kind, named: target.name)
        selectSpeaker(target.id)
    }

    private init() {
        startAtLogin = loginItem.isEnabled
        hiddenSourceIDs = HiddenDeviceStore.load(key: HiddenDeviceStore.sourceKey)
        hiddenSpeakerIDs = HiddenDeviceStore.load(key: HiddenDeviceStore.speakerKey)
        if let saved = SelectionStore.loadSource(), !hiddenSourceIDs.contains(saved) {
            selectedSourceID = saved
        }
        if let saved = SelectionStore.loadSpeaker(), !hiddenSpeakerIDs.contains(saved.id) {
            selectedSpeakerID = saved.id
            pendingSavedSpeaker = saved
        }
        if let stored = UserDefaults.standard.object(forKey: "showHiddenDevices") as? Bool {
            showHiddenDevices = stored
        }
        if let stored = UserDefaults.standard.object(forKey: "speakerVolume") as? Int {
            speakerVolume = min(100, max(0, stored))
        }
        browser.onUpdate = { [weak self] devices, settled in
            self?.applySpeakers(devices, settled: settled)
        }
        browser.onNetworkBlocked = { [weak self] blocked in
            self?.localNetworkBlocked = blocked
        }
        browser.onPermissionPrompt = { [weak self] active in
            self?.browserAwaitingLocalNetwork = active
        }
        airPlay.onEvent = { [weak self] event in
            guard let self else { return }
            self.handleOutputEvent(event, from: self.airPlay)
        }
        cast.onEvent = { [weak self] event in
            guard let self else { return }
            self.handleOutputEvent(event, from: self.cast)
        }
        outputVolume.onChange = { [weak self] volume in
            self?.applyOutputVolumeChange(volume)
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
        connectRetryTask?.cancel()
        connectRetryTask = nil
        activeResolver?.cancel()
        activeResolver = nil
        stopCapture()
        pendingSource = nil
        stopWaveformTimer()
        resetWaveform()
        airPlay.kill()
        cast.kill()
        outputVolume.detach()
        activeOutput = nil
    }

    private func handleActivation() {
        isOpeningSystemSettings = false
        if localNetworkBlocked {
            browser.start()
        }
    }

    func selectSource(_ id: String) {
        guard selectedSourceID != id, !hiddenSourceIDs.contains(id) else { return }
        selectedSourceID = id
        if case .failed = state {
            state = .idle
        }
        updateOutputVolumeSync()
        guard isLifting else {
            refreshPermissionState()
            return
        }
        guard let source = selectedSource else { return }
        if source.needsInputChannels || state == .connecting, let speaker = selectedSpeaker {
            startStreaming(source: source, speaker: speaker)
        } else {
            rebuildCapture()
        }
    }

    func selectSpeaker(_ id: String) {
        guard selectedSpeakerID != id, !hiddenSpeakerIDs.contains(id) else {
            return
        }
        selectedSpeakerID = id
        if case .failed = state {
            state = .idle
        }
        if isLifting, let source = selectedSource, let speaker = selectedSpeaker {
            startStreaming(source: source, speaker: speaker)
        }
    }

    func isSourceHidden(_ id: String) -> Bool {
        hiddenSourceIDs.contains(id)
    }


    func toggleSourceHidden(_ id: String) {
        guard let next = toggledHiddenIDs(hiddenSourceIDs, id: id, selectedID: selectedSourceID) else { return }
        hiddenSourceIDs = next
        HiddenDeviceStore.save(hiddenSourceIDs, key: HiddenDeviceStore.sourceKey)
        sources = visibleSources(allSources)
        if selectedSourceID == nil {
            selectedSourceID = selectableSources(allSources).first?.id
        }
    }

    func isSpeakerRowHidden(_ row: SpeakerRow) -> Bool {
        row.speakers.allSatisfy { hiddenSpeakerIDs.contains($0.id) }
    }

    func toggleSpeakerRowHidden(_ row: SpeakerRow) {
        let ids = Set(row.speakers.map(\.id))
        let next: Set<String>
        if ids.isSubset(of: hiddenSpeakerIDs) {
            next = hiddenSpeakerIDs.subtracting(ids)
        } else {
            guard !ids.contains(selectedSpeakerID ?? "") else { return }
            next = hiddenSpeakerIDs.union(ids)
        }
        hiddenSpeakerIDs = next
        HiddenDeviceStore.save(hiddenSpeakerIDs, key: HiddenDeviceStore.speakerKey)
        let all = allSpeakerList()
        speakers = visibleSpeakers(all)
        if selectedSpeakerID == nil {
            selectedSpeakerID = selectableSpeakers(all).first?.id
        }
    }

    func setShowHiddenDevices(_ on: Bool) {
        guard showHiddenDevices != on else { return }
        showHiddenDevices = on
        UserDefaults.standard.set(on, forKey: "showHiddenDevices")
        sources = visibleSources(allSources)
        refreshSpeakers()
    }

    func setPopoverVisible(_ visible: Bool) {
        guard popoverVisible != visible else { return }
        popoverVisible = visible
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
        activeOutput?.setVolume(clamped)
        if tappedOutputUID() != nil {
            outputVolume.write(clamped)
        }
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
        guard let source = selectedSource, let speaker = selectedSpeaker else {
            return
        }
        startStreaming(source: source, speaker: speaker)
    }

    func stopLifting() {
        guard isLifting else { return }
        finishActive(.idle, stopEngine: true)
    }

    func openSystemSettings() {
        openPrivacySettings("Privacy_Microphone")
    }

    func openAudioRecordingSettings() {
        openPrivacySettings("Privacy_AudioCapture")
    }

    private func openPrivacySettings(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?\(pane)") {
            isOpeningSystemSettings = true
            NSWorkspace.shared.open(url)
        }
    }

    private func requestMicrophoneAccess(_ completion: @escaping (Bool) -> Void) {
        permissionWaiters.append(completion)
        guard !isRequestingPermission else { return }
        isRequestingPermission = true
        AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
            DispatchQueue.main.async {
                guard let self else { return }
                self.isRequestingPermission = false
                let waiters = self.permissionWaiters
                self.permissionWaiters = []
                for waiter in waiters {
                    waiter(granted)
                }
            }
        }
    }

    func refreshPermissionState() {
        startAtLogin = loginItem.isEnabled
        if !isLifting,
           let selected = selectedSpeakerID,
           !discoveredSpeakers.contains(where: { $0.id == selected }) {
            browser.start()
        }
        if selectedSource?.isTap == true {
            if !isLifting {
                if case .permissionDenied = state {
                    state = .idle
                }
                switch AudioCapturePermission.status {
                case .authorized, .unknown:
                    if case .audioPermissionDenied = state {
                        state = .idle
                    }
                case .denied:
                    state = .audioPermissionDenied
                }
            }
            return
        }
        if !isLifting, case .audioPermissionDenied = state {
            state = .idle
        }
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            if case .permissionDenied = state {
                state = .idle
            }
        case .notDetermined:
            requestMicrophoneAccess { [weak self] granted in
                guard let self, !self.isLifting else { return }
                self.state = granted ? .idle : .permissionDenied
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
        openPrivacySettings("privacy-localnetwork")
    }

    private func beginLiftSession(source: SourceItem, speaker: SpeakerDevice, open: @escaping (Int) -> Void) {
        startID += 1
        let currentID = startID
        activeResolver?.cancel()
        activeResolver = nil
        // A speaker switch keeps the capture and its tap mute alive; only a source change rebuilds it.
        if !(isLifting && captureSourceID == source.id) {
            stopActiveAudio()
        }
        state = .connecting
        let previousOutput = activeOutput
        activeOutput = nil
        let openSession = { [weak self] in
            DispatchQueue.main.async {
                guard let self, self.startID == currentID else { return }
                self.activeSpeaker = speaker
                self.activeSourceName = source.name
                self.activeOutput = self.output(for: speaker)
                open(currentID)
            }
        }
        if let previousOutput {
            previousOutput.stop(openSession)
        } else {
            openSession()
        }
    }

    private func waitForInput(source: SourceItem, speaker: SpeakerDevice) {
        beginLiftSession(source: source, speaker: speaker) { _ in }
        waitingForInput = true
    }

    private func startStreaming(source: SourceItem, speaker: SpeakerDevice) {
        connectRetryTask?.cancel()
        connectRetryTask = nil
        connectRetryCount = 0

        if source.needsInputChannels {
            waitForInput(source: source, speaker: speaker)
            return
        }
        waitingForInput = false

        if source.isTap {
            startTapStreaming(source: source, speaker: speaker)
            return
        }

        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            beginStreaming(source: source, speaker: speaker)
        case .notDetermined:
            requestMicrophoneAccess { [weak self] granted in
                guard let self else { return }
                if granted {
                    self.beginStreaming(source: source, speaker: speaker)
                } else {
                    self.handle(.permissionDenied)
                }
            }
        default:
            handle(.permissionDenied)
        }
    }

    private func startTapStreaming(source: SourceItem, speaker: SpeakerDevice) {
        switch AudioCapturePermission.status {
        case .authorized:
            beginStreaming(source: source, speaker: speaker)
        case .unknown:
            AudioCapturePermission.requestAccess { [weak self] granted in
                guard let self else { return }
                if granted {
                    self.beginStreaming(source: source, speaker: speaker)
                } else {
                    self.handle(.audioPermissionDenied)
                }
            }
        case .denied:
            log.write("startStreaming system audio recording denied")
            handle(.audioPermissionDenied)
        }
    }

    private func beginStreaming(source: SourceItem, speaker: SpeakerDevice) {
        connectRetryTask?.cancel()
        connectRetryTask = nil
        engineAwaitingLocalNetwork = true
        beginLiftSession(source: source, speaker: speaker) { [weak self] currentID in
            self?.resolveAndLaunch(source: source, speaker: speaker, startID: currentID)
        }
    }

    private func resolveAndLaunch(source: SourceItem, speaker: SpeakerDevice, startID currentID: Int) {
        if let ip = speaker.resolvedIP {
            launchEngine(source: source, speaker: speaker, ip: ip, startID: currentID)
            return
        }
        let resolver = SpeakerResolver()
        activeResolver = resolver
        resolver.resolve(name: speaker.serviceName, kind: speaker.kind) { [weak self] address in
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
        log.write("launch \(speaker.kind.rawValue) speaker=\(speaker.name) ip=\(ip)")
        let output = activeOutput ?? self.output(for: speaker)
        activeOutput = output
        do {
            try output.start(
                ip: ip,
                txt: speaker.txtArgument,
                speakerName: speaker.name,
                volume: speakerVolume,
                native: speaker.needsNativeAirPlay2,
                adoptReceiverVolume: tappedOutputUID() == nil
            )
            pendingSource = source
        } catch {
            log.write("launch failed: \(error.localizedDescription)")
            failActive(error, stopEngine: true)
        }
    }

    private func rebuildCapture() {
        guard isLifting, let source = selectedSource else { return }
        do {
            try attachCapture(source: source, force: true)
        } catch {
            failActive(error, stopEngine: true)
        }
    }

    private func attachCapture(source: SourceItem, force: Bool = false) throws {
        if !force, captureSourceID == source.id, captureFormat != nil {
            return
        }
        stopCapture()
        let active = capture(for: source)
        let format = try active.prepare(source: source)
        let converter = try PCMConverter(
            format: format,
            fadeInFrames: Int(PCMConverter.outputRate * 0.05)
        )
        captureFormat = format
        captureSourceID = source.id
        activeSourceName = source.name
        let sampleRate = format.mSampleRate
        let channels = Int(format.mChannelsPerFrame)
        active.onBuffer = { [weak self] data in
            guard let self else { return }
            if let pcm = converter.convert(data), !pcm.isEmpty {
                self.activeOutput?.writePCM(pcm)
            }
            self.captureWaveform(data, channels: channels, sampleRate: sampleRate)
        }
        resetWaveform()
        let currentID = startID
        active.start { [weak self] error in
            guard let self, self.startID == currentID, self.isLifting else { return }
            if let error {
                self.failActive(error, stopEngine: true)
            } else {
                self.startWaveformTimer()
            }
        }
    }

    private func capture(for source: SourceItem) -> AudioCapture {
        source.isTap ? tapCapture : deviceCapture
    }

    private func stopCapture() {
        deviceCapture.stop()
        deviceCapture.onBuffer = nil
        tapCapture.stop()
        tapCapture.onBuffer = nil
    }

    private func handleOutputEvent(_ event: StreamerEvent, from output: StreamOutput) {
        guard activeOutput === output else { return }
        handleStreamerEvent(event)
    }

    private func handleStreamerEvent(_ event: StreamerEvent) {
        switch event {
        case .connected:
            engineAwaitingLocalNetwork = false
            if isLifting, state == .connecting, let source = pendingSource {
                pendingSource = nil
                do {
                    try attachCapture(source: source)
                } catch {
                    failActive(error, stopEngine: true)
                }
            }
        case .playing:
            engineAwaitingLocalNetwork = false
            if isLifting {
                state = .lifting
            }
        case .volumeChanged(let volume):
            let clamped = min(100, max(0, volume))
            guard speakerVolume != clamped else { return }
            speakerVolume = clamped
            UserDefaults.standard.set(clamped, forKey: "speakerVolume")
            if tappedOutputUID() != nil {
                outputVolume.write(clamped)
            }
        case .receiverClosed:
            engineAwaitingLocalNetwork = false
            if isLifting {
                finishActive(.connectionLost)
            }
        case .failed(let message):
            engineAwaitingLocalNetwork = false
            if isLifting {
                let retryLimit = Streamer.isAirPlayReconnect(message)
                    ? Self.maxAirPlayReconnectRetries
                    : Self.maxConnectRetries
                if state == .connecting,
                   Streamer.isNetworkGuidance(message) || Streamer.isAirPlayReconnect(message),
                   connectRetryCount < retryLimit,
                   let source = selectedSource,
                   let speaker = activeSpeaker {
                    connectRetryCount += 1
                    scheduleConnectRetry(source: source, speaker: speaker)
                    return
                }
                log.write("stream failed: \(message)")
                finishActive(.failed(message))
            }
        }
    }

    private func scheduleConnectRetry(source: SourceItem, speaker: SpeakerDevice) {
        connectRetryTask?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.isLifting, self.state == .connecting else { return }
            self.beginStreaming(source: source, speaker: speaker)
        }
        connectRetryTask = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0, execute: work)
    }

    private func finishActive(_ newState: LiftingState, stopEngine: Bool = false) {
        startID += 1
        engineAwaitingLocalNetwork = false
        connectRetryTask?.cancel()
        connectRetryTask = nil
        connectRetryCount = 0
        activeResolver?.cancel()
        activeResolver = nil
        if stopEngine {
            activeOutput?.stop({})
        }
        stopActiveAudio()
        waitingForInput = false
        state = newState
        activeSpeaker = nil
        refreshSpeakers()
        if !isLifting {
            let all = allSpeakerList()
            let selectable = selectableSpeakers(all)
            if let selected = selectedSpeakerID, !selectable.contains(where: { $0.id == selected }) {
                selectedSpeakerID = selectable.first?.id
            }
        }
    }

    private func failActive(_ error: Error, stopEngine: Bool) {
        finishActive(liftingState(for: error), stopEngine: stopEngine)
    }

    private func liftingState(for error: Error) -> LiftingState {
        if let captureError = error as? CaptureError {
            if case .permissionDenied = captureError {
                return .permissionDenied
            }
            if case .audioPermissionDenied = captureError {
                return .audioPermissionDenied
            }
            return .failed(captureError.message)
        }
        return .failed(error.localizedDescription)
    }

    private func stopActiveAudio() {
        stopCapture()
        captureFormat = nil
        captureSourceID = nil
        activeSourceName = nil
        pendingSource = nil
        stopWaveformTimer()
    }

    private func handle(_ error: CaptureError) {
        let newState = liftingState(for: error)
        if isLifting {
            finishActive(newState, stopEngine: true)
        } else {
            engineAwaitingLocalNetwork = false
            state = newState
        }
    }

    private func visibleSources(_ all: [SourceItem]) -> [SourceItem] {
        visibleDevices(all, hiddenIDs: hiddenSourceIDs, showHidden: showHiddenDevices) { $0.id }
    }

    private func selectableSources(_ all: [SourceItem]) -> [SourceItem] {
        selectableDevices(all, hiddenIDs: hiddenSourceIDs) { $0.id }
    }

    private func output(for speaker: SpeakerDevice) -> StreamOutput {
        speaker.kind == .cast ? cast : airPlay
    }

    private func allSpeakerList() -> [SpeakerDevice] {
        speakerList(discovered: discoveredSpeakers, active: activeSpeaker, isLifting: isLifting)
    }

    private func visibleSpeakers(_ all: [SpeakerDevice]) -> [SpeakerDevice] {
        visibleDevices(all, hiddenIDs: hiddenSpeakerIDs, showHidden: showHiddenDevices) { $0.id }
    }

    private func selectableSpeakers(_ all: [SpeakerDevice]) -> [SpeakerDevice] {
        selectableDevices(all, hiddenIDs: hiddenSpeakerIDs) { $0.id }
    }

    private func refreshSpeakers() {
        speakers = visibleSpeakers(allSpeakerList())
    }

    private func refreshSources() {
        let current = AudioSourceCatalog.currentSources()
        allSources = current
        let visible = visibleSources(current)
        if sources != visible {
            sources = visible
        }

        let selectable = selectableSources(current)
        if let selected = selectedSourceID, let source = selectable.first(where: { $0.id == selected }) {
            if isLifting {
                if waitingForInput {
                    if source.inputChannels > 0, let speaker = activeSpeaker {
                        startStreaming(source: source, speaker: speaker)
                    }
                } else if source.needsInputChannels {
                    finishActive(.failed("\(source.name) has no audio input"), stopEngine: true)
                } else {
                    ensureFormatUnchanged(source)
                }
            }
            updateOutputVolumeSync()
            return
        }

        if isLifting {
            let name = activeSourceName ?? "The source"
            finishActive(.failed("\(name) disconnected"), stopEngine: true)
        }

        selectedSourceID = selectable.first?.id
        updateOutputVolumeSync()
    }

    private func tappedOutputUID() -> String? {
        guard let source = selectedSource else { return nil }
        return AudioSourceCatalog.tappedOutputUID(
            for: source,
            defaultOutputUID: AudioSourceCatalog.defaultOutputUID()
        )
    }

    private func updateOutputVolumeSync() {
        guard let uid = tappedOutputUID() else {
            if syncedOutputUID != nil {
                syncedOutputUID = nil
                outputVolume.detach()
            }
            return
        }
        guard syncedOutputUID != uid else { return }
        syncedOutputUID = uid
        if let value = outputVolume.attach(deviceUID: uid), speakerVolume != value {
            speakerVolume = value
            UserDefaults.standard.set(value, forKey: "speakerVolume")
            activeOutput?.setVolume(value)
        }
    }

    private func applyOutputVolumeChange(_ volume: Int) {
        guard tappedOutputUID() != nil else { return }
        let clamped = min(100, max(0, volume))
        guard speakerVolume != clamped else { return }
        speakerVolume = clamped
        UserDefaults.standard.set(clamped, forKey: "speakerVolume")
        activeOutput?.setVolume(clamped)
    }

    private func ensureFormatUnchanged(_ source: SourceItem) {
        guard let active = captureFormat else { return }
        guard let current = capture(for: source).currentFormat(for: source) else {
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
        discoveredSpeakers = devices
        let all = allSpeakerList()
        speakers = visibleSpeakers(all)
        speakersSettled = settled
        let selectable = selectableSpeakers(all)
        if let pending = pendingSavedSpeaker {
            switch pendingSpeakerOutcome(saved: pending, selectedID: selectedSpeakerID, selectable: selectable, settled: settled) {
            case .inactive:
                pendingSavedSpeaker = nil
            case .wait:
                return
            case .restored:
                pendingSavedSpeaker = nil
                if let match = selectable.first(where: { $0.id == pending.id && $0.kind == pending.kind }) {
                    SelectionStore.saveSpeaker(SavedSpeaker(id: match.id, kind: match.kind, name: match.name))
                }
                return
            case .fallback(let id):
                pendingSavedSpeaker = nil
                selectedSpeakerID = id
                return
            }
        }
        if let selected = selectedSpeakerID, selectable.contains(where: { $0.id == selected }) {
            return
        }
        if isLifting { return }
        selectedSpeakerID = selectable.first?.id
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
