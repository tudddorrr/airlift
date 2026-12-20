import SwiftUI
import AppKit
import Combine

private let menuShortcutWidth: CGFloat = 36
private let shortcutFeedbackHold: UInt64 = 1_600_000_000
private let shortcutFeedbackEnter = 0.18
private let shortcutFeedbackExit = 0.14

struct MenuShortcut {
    let key: KeyEquivalent
    let modifiers: EventModifiers

    var label: String {
        var text = ""
        if modifiers.contains(.control) { text += "⌃" }
        if modifiers.contains(.option) { text += "⌥" }
        if modifiers.contains(.shift) { text += "⇧" }
        if modifiers.contains(.command) { text += "⌘" }
        return text + String(key.character).uppercased()
    }
}

private let muteShortcut = MenuShortcut(key: "m", modifiers: [.command, .shift])
private let showHiddenShortcut = MenuShortcut(key: "h", modifiers: [.command, .shift])
private let quitShortcut = MenuShortcut(key: "q", modifiers: .command)

private struct MenuShortcutAction: View {
    let shortcut: MenuShortcut
    let action: () -> Void

    var body: some View {
        Button(action: action) { EmptyView() }
            .keyboardShortcut(shortcut.key, modifiers: shortcut.modifiers)
            .buttonStyle(.plain)
            .frame(width: 0, height: 0)
            .opacity(0)
            .accessibilityHidden(true)
    }
}

private struct ShortcutFeedback: Equatable {
    let id = UUID()
    let text: String
    let shortcut: String
}

struct PopoverView: View {
    var onHeightChange: ((CGFloat) -> Void)? = nil
    @EnvironmentObject private var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showSettings = false
    @State private var hoveringMenu = false
    @State private var shortcutFeedback: ShortcutFeedback?
    @State private var feedbackQueue: [ShortcutFeedback] = []
    @State private var feedbackShown = false
    @State private var feedbackExiting = false
    @State private var feedbackTask: Task<Void, Never>?
    @FocusState private var volumeFocused: Bool


    var body: some View {
        popoverCard
            .background(shortcutActions)
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.height
            } action: { height in
                onHeightChange?(height)
            }
    }

    private func showShortcutFeedback(_ text: String, shortcut: MenuShortcut) {
        guard !showSettings else { return }
        let feedback = ShortcutFeedback(text: text, shortcut: shortcut.label)
        guard shortcutFeedback != nil else {
            startShortcutFeedback(feedback)
            return
        }
        feedbackQueue.append(feedback)
        beginShortcutFeedbackExit()
    }

    private func clearShortcutFeedback() {
        feedbackTask?.cancel()
        feedbackTask = nil
        feedbackQueue.removeAll()
        shortcutFeedback = nil
        feedbackShown = false
        feedbackExiting = false
    }

    private func startShortcutFeedback(_ feedback: ShortcutFeedback) {
        feedbackTask?.cancel()
        feedbackExiting = false
        shortcutFeedback = feedback
        feedbackShown = false

        feedbackTask = Task { @MainActor in
            await Task.yield()
            guard !Task.isCancelled, shortcutFeedback?.id == feedback.id else { return }
            withAnimation(reduceMotion ? nil : .easeOut(duration: shortcutFeedbackEnter)) {
                feedbackShown = true
            }
            try? await Task.sleep(nanoseconds: shortcutFeedbackHold)
            guard !Task.isCancelled, shortcutFeedback?.id == feedback.id else { return }
            beginShortcutFeedbackExit()
        }
    }

    private func beginShortcutFeedbackExit() {
        guard shortcutFeedback != nil, !feedbackExiting else { return }
        feedbackTask?.cancel()
        feedbackExiting = true
        withAnimation(reduceMotion ? nil : .easeIn(duration: shortcutFeedbackExit)) {
            feedbackShown = false
        }
        let delay: UInt64 = reduceMotion ? 0 : UInt64(shortcutFeedbackExit * 1_000_000_000)
        feedbackTask = Task { @MainActor in
            if delay > 0 {
                try? await Task.sleep(nanoseconds: delay)
            }
            guard !Task.isCancelled else { return }
            feedbackExiting = false
            if feedbackQueue.isEmpty {
                shortcutFeedback = nil
                feedbackTask = nil
            } else {
                let next = feedbackQueue.removeFirst()
                feedbackTask = nil
                startShortcutFeedback(next)
            }
        }
    }

    private var shortcutActions: some View {
        HStack(spacing: 0) {
            MenuShortcutAction(shortcut: muteShortcut) {
                let on = !model.muteSource
                model.setMute(on)
                showShortcutFeedback(on ? "Default output muted" : "Default output unmuted", shortcut: muteShortcut)
            }
            MenuShortcutAction(shortcut: showHiddenShortcut) {
                let on = !model.showHiddenDevices
                model.setShowHiddenDevices(on)
                showShortcutFeedback(on ? "Hidden devices listed" : "Hidden devices unlisted", shortcut: showHiddenShortcut)
            }
            MenuShortcutAction(shortcut: quitShortcut) {
                NSApp.terminate(nil)
            }
        }
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
    }

    private var popoverCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            sectionLabel("Source")
            sourceList
            divider
            sectionLabel("Speaker")
            if model.showsVolumeControl {
                volumeRow
            }
            speakerSection
            divider
            statusSection
        }
        .padding(12)
        .frame(width: 320, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Palette.ground))
        .overlay(alignment: .topTrailing) {
            if showSettings {
                ZStack(alignment: .topTrailing) {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture { showSettings = false }
                    settingsMenu
                        .padding(.top, 40)
                        .padding(.trailing, 20)
                }
            }
        }
        .onExitCommand {
            showSettings = false
            volumeFocused = false
        }
        .onReceive(NotificationCenter.default.publisher(for: .airliftPopoverDidHide)) { _ in
            showSettings = false
            clearShortcutFeedback()
            volumeFocused = false
        }
        .simultaneousGesture(TapGesture().onEnded {
            volumeFocused = false
        })
    }

    private var settingsMenu: some View {
        VStack(spacing: 0) {
            menuSwitchRow(title: "Mute default output", shortcut: muteShortcut, isOn: Binding(
                get: { model.muteSource },
                set: { model.setMute($0) }
            ))
            menuSwitchRow(title: "Show hidden devices", shortcut: showHiddenShortcut, isOn: Binding(
                get: { model.showHiddenDevices },
                set: { model.setShowHiddenDevices($0) }
            ))
            menuSwitchRow(title: "Start at login", isOn: Binding(
                get: { model.startAtLogin },
                set: { model.setStartAtLogin($0) }
            ))

            Rectangle()
                .fill(Palette.line)
                .frame(height: 1)
                .padding(.horizontal, 4)
                .padding(.vertical, 4)

            MenuActionButton(title: "About Airlift", shortcut: nil) {
                showSettings = false
                NotificationCenter.default.post(name: .airliftShowAbout, object: nil)
            }
            MenuActionButton(title: "Quit", shortcut: quitShortcut) {
                NSApp.terminate(nil)
            }
        }
        .padding(4)
        .frame(width: 260)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(Palette.ground)
                .shadow(color: Color.black.opacity(0.25), radius: 12, x: 0, y: 4)
        )
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.line, lineWidth: 1))
    }

    private func menuSwitchRow(
        title: String,
        shortcut: MenuShortcut? = nil,
        isOn: Binding<Bool>
    ) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(FontRamp.body())
                .foregroundColor(Palette.ink)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .contentShape(Rectangle())
                .onTapGesture { isOn.wrappedValue.toggle() }
            Spacer(minLength: 0)
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .tint(Palette.accent)
                .accessibilityLabel(title)
            Text(shortcut?.label ?? "")
                .font(FontRamp.caption())
                .foregroundColor(Palette.inkMuted)
                .lineLimit(1)
                .frame(width: menuShortcutWidth, alignment: .trailing)
        }
        .padding(.horizontal, 8)
        .frame(height: 32)
    }

    private var header: some View {
        HStack(spacing: 8) {
            Wordmark()
            Spacer(minLength: 0)
            ZStack(alignment: .trailing) {
                Button {
                    let opening = !showSettings
                    showSettings = opening
                    if opening {
                        clearShortcutFeedback()
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(FontRamp.body(.semibold))
                        .foregroundColor(showSettings ? Palette.ink : Palette.inkMuted)
                        .frame(width: 24, height: 24)
                        .background(RoundedRectangle(cornerRadius: 6).fill(showSettings || hoveringMenu ? Palette.surface : Color.clear))
                }
                .buttonStyle(.plain)
                .onHover { hoveringMenu = $0 }
                .accessibilityLabel("More")
                .help("Settings and Quit")

                if let shortcutFeedback {
                    Button {
                        showSettings = true
                        clearShortcutFeedback()
                    } label: {
                        ShortcutFlashLabel(text: shortcutFeedback.text, shortcut: shortcutFeedback.shortcut)
                    }
                    .buttonStyle(.plain)
                    .id(shortcutFeedback.id)
                    .scaleEffect(feedbackShown ? 1 : 0.92, anchor: .trailing)
                    .accessibilityLabel("\(shortcutFeedback.text), \(shortcutFeedback.shortcut)")
                }
            }
        }
        .frame(minHeight: 24)
        .padding(.leading, 12)
        .padding(.trailing, 8)
        .padding(.bottom, 12)
    }

    private var sourceList: some View {
        Group {
            if model.sources.isEmpty {
                Text("No audio devices found")
                    .font(FontRamp.body())
                    .foregroundColor(Palette.inkMuted)
                    .padding(.horizontal, 12)
                    .padding(.top, 4)
                    .padding(.bottom, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                deviceList(count: model.sources.count) {
                    VStack(spacing: 4) {
                        ForEach(model.sources) { source in
                            PickerRow(
                                title: source.name,
                                icon: sourceSymbol(for: source),
                                selected: model.selectedSourceID == source.id,
                                hidden: model.isSourceHidden(source.id),
                                action: { model.selectSource(source.id) },
                                visibilityAction: { model.toggleSourceHidden(source.id) }
                            )
                        }
                    }
                }
            }
        }
    }

    private func transportCode(_ text: String) -> UInt32 {
        text.utf8.reduce(0) { ($0 << 8) | UInt32($1) }
    }

    private func sourceSymbol(for source: SourceItem) -> String {
        let text = source.name.lowercased()
        let displayTransports = [transportCode("hdmi"), transportCode("dprt"), transportCode("rscr")]
        if displayTransports.contains(source.transportType) {
            return "display"
        }
        if text.contains("microphone") || text.contains("mic") { return "mic" }
        if text.contains("speaker") { return "hifispeaker" }
        if text.contains("turntable") || text.contains("record") || text.contains("phono") { return "opticaldisc" }
        if text.contains("headphone") || text.contains("airpods") { return "headphones" }
        if text.contains("homepod") { return "homepod" }
        if text.contains("macbook") || text.contains("imac") || text.contains("mac mini") || text.contains("macstudio") || text.contains("mac studio") { return "laptopcomputer" }
        if text.contains("display") || text.contains("monitor") { return "display" }
        return "waveform"
    }

    private func speakerSymbol(name: String, model: String) -> String {
        let text = "\(name) \(model)".lowercased()
        if text.contains("homepod mini") || text.contains("audioaccessory5") || text.contains("audioaccessorysingle5") {
            return "homepod.mini"
        }
        if text.contains("homepod") || text.contains("audioaccessory") {
            return "homepod"
        }
        if text.contains("macbook") || text.contains("imac") || text.contains("mac mini") || text.contains("macmini") || text.contains("mac studio") || text.contains("macstudio") || text.contains("mac16") || text.contains("mac1") {
            return "laptopcomputer"
        }
        if text.contains("apple tv") || text.contains("appletv") {
            return "tv"
        }
        return "hifispeaker"
    }

    private var divider: some View {
        Rectangle()
            .fill(Palette.line)
            .frame(height: 1)
            .padding(.vertical, 12)
            .padding(.horizontal, -12)
    }

    @ViewBuilder
    private var speakerSection: some View {
        if model.speakers.isEmpty {
            Text(model.speakersSettled ? "Make sure your AirPlay 2 speakers are on the same network" : "Looking for speakers…")
                .font(FontRamp.body())
                .foregroundColor(Palette.inkMuted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 12)
                .padding(.top, 4)
                .padding(.bottom, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            deviceList(count: model.speakers.count) {
                VStack(spacing: 4) {
                    ForEach(model.speakers) { speaker in
                        PickerRow(
                            title: speaker.name,
                            icon: speakerSymbol(name: speaker.name, model: speaker.model),
                            selected: model.selectedSpeakerID == speaker.id,
                            hidden: model.isSpeakerHidden(speaker.id),
                            action: { model.selectSpeaker(speaker.id) },
                            visibilityAction: { model.toggleSpeakerHidden(speaker.id) }
                        )
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var statusSection: some View {
        if model.permissionsMissing {
            permissionsCard
        } else {
            routeStrip(mode: routeMode)
            switch model.state {
            case .connecting, .lifting:
                primaryButton(title: "Stop lifting", enabled: true) {
                    model.stopLifting()
                }
            case .connectionLost:
                warningStrip(title: "Connection lost", caption: "Reconnect to take the speaker back")
                    .padding(.top, 12)
                primaryButton(title: "Reconnect", enabled: model.canStart) {
                    model.reconnect()
                }
            case .permissionDenied:
                EmptyView()
            case .failed(let message):
                warningStrip(title: "Failed to stream audio", caption: message)
                    .padding(.top, 12)
                primaryButton(title: "Start lifting", enabled: model.canStart) {
                    model.beginLifting()
                }
            case .idle:
                primaryButton(title: "Start lifting", enabled: model.canStart) {
                    model.beginLifting()
                }
            }
        }
    }

    private var routeMode: LiftRouteMode {
        switch model.state {
        case .connecting:
            return .connecting
        case .lifting:
            return .lifting
        default:
            return .idle
        }
    }

    private var permissionsCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(FontRamp.body(.semibold))
                    .foregroundColor(Palette.accentText)
                Text("Missing permissions")
                    .font(FontRamp.body(.semibold))
                    .foregroundColor(Palette.accentText)
            }
            if model.microphonePermissionMissing {
                permissionRow(
                    description: "Microphone access lets Airlift capture audio",
                    buttonTitle: "Open Microphone Settings",
                    action: { model.openSystemSettings() }
                )
            }
            if model.localNetworkBlocked {
                permissionRow(
                    description: "Local Network access lets Airlift find speakers",
                    buttonTitle: "Open Local Network Settings",
                    action: { model.openLocalNetworkSettings() }
                )
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 16)
        .background(RoundedRectangle(cornerRadius: 6).fill(Palette.accentSoft))
    }

    private func permissionRow(description: String, buttonTitle: String, action: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(description)
                .font(FontRamp.caption())
                .foregroundColor(Palette.ink)
                .lineLimit(1)
                .truncationMode(.tail)
            SecondaryButton(title: buttonTitle, action: action)
        }
    }

    private var volumeRow: some View {
        HStack(spacing: 12) {
            Image(systemName: "speaker.wave.1.fill")
                .font(FontRamp.body(.medium))
                .foregroundColor(Palette.icon)
                .frame(width: 24, height: 24)
                .accessibilityHidden(true)
            VolumeSlider(value: Double(model.speakerVolume), isFocused: $volumeFocused) { value in
                model.setVolume(Int(value.rounded()))
            }
            Image(systemName: "speaker.wave.3.fill")
                .font(FontRamp.body(.medium))
                .foregroundColor(Palette.icon)
                .frame(width: 24, height: 24)
                .accessibilityHidden(true)
        }
        .padding(.leading, 12)
        .padding(.trailing, 8)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity)
    }

    private func routeStrip(mode: LiftRouteMode) -> some View {
        ZStack {
            LiftRouteView(waveform: model.waveform, mode: mode)
                .frame(maxWidth: .infinity)
                .frame(height: 32)
            HStack(spacing: 12) {
                nodeTile(sourceNodeSymbol)
                Spacer(minLength: 0)
                nodeTile(speakerNodeSymbol)
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, 8)
    }

    private var sourceNodeSymbol: String {
        if let source = model.selectedSource { return sourceSymbol(for: source) }
        return "waveform"
    }

    private var speakerNodeSymbol: String {
        if let speaker = model.selectedSpeaker {
            return speakerSymbol(name: speaker.name, model: speaker.model)
        }
        return "hifispeaker"
    }

    private func nodeTile(_ symbol: String) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6).fill(Palette.ground)
            RoundedRectangle(cornerRadius: 6).strokeBorder(Palette.line, lineWidth: 1)
            Image(systemName: symbol)
                .font(FontRamp.body(.medium))
                .foregroundColor(Palette.icon)
        }
        .frame(width: 24, height: 24)
    }

    private func warningStrip(title: String, caption: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .frame(width: 16, height: 16)
                    .foregroundColor(Palette.accentText)
                Text(title)
                    .font(FontRamp.body(.semibold))
                    .foregroundColor(Palette.accentText)
            }
            Text(caption)
                .font(FontRamp.caption())
                .foregroundColor(Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 6).fill(Palette.accentSoft))
    }

    private func primaryButton(title: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        PrimaryButton(title: title, enabled: enabled, action: action)
            .padding(.top, 12)
    }

    private func sectionLabel(_ text: String) -> some View {
        Text(text)
            .font(FontRamp.caption(.semibold))
            .kerning(0.2)
            .foregroundColor(Palette.inkMuted)
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
    }

    @ViewBuilder
    private func deviceList<Content: View>(count: Int, @ViewBuilder content: () -> Content) -> some View {
        if count > 5 {
            ScrollView(.vertical, showsIndicators: false) {
                content()
            }
            .frame(height: 216)
            .scrollBounceBehavior(.basedOnSize)
        } else {
            content()
        }
    }
}

private struct ShortcutFlashLabel: View {
    let text: String
    let shortcut: String

    var body: some View {
        HStack(spacing: 6) {
            Text(text)
                .font(FontRamp.caption(.semibold))
                .foregroundColor(Palette.accentText)
            Text(shortcut)
                .font(FontRamp.caption())
                .foregroundColor(Palette.inkMuted)
        }
        .lineLimit(1)
        .fixedSize(horizontal: true, vertical: false)
        .padding(.horizontal, 8)
        .frame(height: 22)
        .background(RoundedRectangle(cornerRadius: 6).fill(Palette.accentSoft))
        .accessibilityElement(children: .combine)
    }
}

struct Wordmark: View {
    private let offsets: [CGFloat] = [1.0, 0.2, 0.8, -0.8, -0.2, -1.6, -1.0]

    var body: some View {
        HStack(alignment: .center, spacing: 0) {
            ForEach(Array("airlift".enumerated()), id: \.offset) { item in
                Text(String(item.element))
                    .font(FontRamp.title)
                    .tracking(-0.4)
                    .foregroundColor(Palette.accent)
                    .offset(y: offsets[item.offset])
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Airlift")
    }
}

struct MenuActionButton: View {
    let title: String
    let shortcut: MenuShortcut?
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(title)
                    .font(FontRamp.body())
                    .foregroundColor(Palette.ink)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 0)
                Text(shortcut?.label ?? "")
                    .font(FontRamp.caption())
                    .foregroundColor(Palette.inkMuted)
                    .lineLimit(1)
                    .frame(width: menuShortcutWidth, alignment: .trailing)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 32)
            .padding(.horizontal, 8)
            .background(RoundedRectangle(cornerRadius: 5).fill(hovering ? Palette.surface : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

struct VolumeSlider: View {
    let value: Double
    @FocusState.Binding var isFocused: Bool
    let onChange: (Double) -> Void

    private static let thumbSize: CGFloat = 12

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let usable = max(1, width - Self.thumbSize)
            let fraction = max(0, min(1, value / 100))
            let centerX = Self.thumbSize / 2 + usable * fraction

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Palette.line)
                    .frame(height: 4)
                Capsule()
                    .fill(Palette.accent)
                    .frame(width: max(0, centerX), height: 4)
                Circle()
                    .fill(Palette.onAccent)
                    .overlay(Circle().strokeBorder(Palette.accent, lineWidth: 1.5))
                    .frame(width: Self.thumbSize, height: Self.thumbSize)
                    .shadow(color: Color.black.opacity(0.16), radius: 1, x: 0, y: 1)
                    .offset(x: centerX - Self.thumbSize / 2)
            }
            .frame(width: width, height: 24)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        let x = min(max(gesture.location.x, Self.thumbSize / 2), width - Self.thumbSize / 2)
                        let next = Double((x - Self.thumbSize / 2) / usable) * 100
                        onChange(next.rounded())
                    }
            )
        }
        .frame(height: 24)
        .focusable()
        .focused($isFocused)
        .onMoveCommand { direction in
            switch direction {
            case .left, .down: adjust(-5)
            case .right, .up: adjust(5)
            @unknown default: break
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Speaker volume")
        .accessibilityValue("\(Int(value.rounded()))")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: adjust(5)
            case .decrement: adjust(-5)
            @unknown default: break
            }
        }
    }

    private func adjust(_ delta: Double) {
        onChange(min(100, max(0, (value + delta).rounded())))
    }
}

struct PickerRow: View {
    let title: String
    let icon: String
    let selected: Bool
    let hidden: Bool
    let action: () -> Void
    let visibilityAction: () -> Void

    @State private var hoveringRow = false
    @State private var hoveringIcon = false

    private var rowHighlighted: Bool {
        if hidden { return false }
        return selected || (hoveringRow && !hoveringIcon)
    }

    private var iconSymbol: String {
        if hidden { return hoveringIcon ? "eye" : icon }
        if !selected && hoveringIcon { return "eye.slash" }
        return icon
    }

    private var iconColor: Color {
        if selected { return Palette.accent }
        if hidden { return hoveringIcon ? Palette.icon : Palette.icon.opacity(0.5) }
        return Palette.icon
    }

    private var iconRenderingMode: SymbolRenderingMode {
        if iconSymbol == "eye" || iconSymbol == "eye.slash" { return .monochrome }
        if hidden && !hoveringIcon { return .monochrome }
        return .hierarchical
    }

    var body: some View {
        HStack(spacing: 12) {
            if selected {
                iconTile
            } else {
                Button(action: visibilityAction) {
                    iconTile
                }
                .buttonStyle(.plain)
                .onHover { hoveringIcon = $0 }
                .accessibilityLabel(hidden ? "Unhide \(title)" : "Hide \(title)")
                .help(hidden ? "Unhide \(title)" : "Hide \(title)")
            }

            Button(action: action) {
                HStack(spacing: 12) {
                    MarqueeText(
                        text: title,
                        font: FontRamp.body(.medium),
                        color: Palette.ink,
                        lineHeight: 18
                    )
                    .frame(maxWidth: .infinity, alignment: .leading)
                    SelectionDot(selected: selected)
                }
                .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(hidden)
            .onHover { hoveringRow = $0 }
            .accessibilityLabel(title)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityValue(hidden ? "Hidden" : "")
        }
        .padding(.horizontal, 12)
        .frame(height: 40)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 6).fill(rowHighlighted ? Palette.accentSoft : Color.clear))
    }

    private var iconTile: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 5).fill(Palette.ground)
            RoundedRectangle(cornerRadius: 5).strokeBorder(Palette.line, lineWidth: 1)
            Image(systemName: iconSymbol)
                .font(FontRamp.body(.medium))
                .symbolRenderingMode(iconRenderingMode)
                .foregroundColor(iconColor)
        }
        .frame(width: 24, height: 24)
    }
}

struct SelectionDot: View {
    let selected: Bool

    var body: some View {
        ZStack {
            if selected {
                Circle().strokeBorder(Palette.ink, lineWidth: 1.5)
                Circle().fill(Palette.ink).frame(width: 8, height: 8)
            } else {
                Circle().strokeBorder(Palette.controlLine, lineWidth: 1.5)
            }
        }
        .frame(width: 16, height: 16)
    }
}

struct PrimaryButton: View {
    let title: String
    let enabled: Bool
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(FontRamp.body(.semibold))
                .foregroundColor(enabled ? Palette.onAccent : Palette.inkMuted)
                .frame(maxWidth: .infinity, minHeight: 36)
                .background(
                    RoundedRectangle(cornerRadius: 8)
                        .fill(enabled
                            ? AnyShapeStyle(LinearGradient(colors: [Palette.accentBright, Palette.accent], startPoint: .top, endPoint: .bottom))
                            : AnyShapeStyle(Palette.line))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8)
                                .strokeBorder(Palette.onAccent.opacity(enabled ? 0.18 : 0), lineWidth: 1)
                        )
                        .shadow(color: Color(hex: 0x161514).opacity(enabled ? 0.14 : 0), radius: 2, x: 0, y: 2)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(PressButtonStyle(enabled: enabled))
        .disabled(!enabled)
        .brightness(hovering ? 0.04 : 0)
        .onHover { hovering = $0 && enabled }
    }
}

struct SecondaryButton: View {
    let title: String
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(FontRamp.body(.semibold))
                .foregroundColor(Palette.secondaryInk)
                .frame(maxWidth: .infinity, minHeight: 36)
                .background(RoundedRectangle(cornerRadius: 8).fill(hovering ? Palette.secondaryHover : Palette.secondaryGround))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.secondaryLine, lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(PressButtonStyle(enabled: true))
        .onHover { hovering = $0 }
    }
}

struct PressButtonStyle: ButtonStyle {
    let enabled: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && enabled ? 0.985 : 1)
            .brightness(configuration.isPressed && enabled ? -0.04 : 0)
            .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
    }
}
