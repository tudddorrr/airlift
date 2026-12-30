import SwiftUI
import AppKit
import Combine

private let menuShortcutWidth: CGFloat = 36
private let shortcutFeedbackHold: UInt64 = 1_600_000_000
private let deviceRowHeight: CGFloat = 40
private let deviceRowSpacing: CGFloat = 4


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

private let deviceSymbolRules: [(keywords: [String], symbol: String)] = [
    (["homepod mini", "audioaccessory5", "audioaccessorysingle5"], "homepod.mini"),
    (["homepod", "audioaccessory"], "homepod"),
    (["apple tv", "appletv"], "tv"),
    (["microphone", "mic"], "mic"),
    (["speaker"], "hifispeaker"),
    (["turntable", "record", "phono"], "opticaldisc"),
    (["headphone", "airpods"], "headphones"),
    (["macbook", "imac", "mac mini", "macmini", "mac studio", "macstudio", "mac16", "mac1"], "laptopcomputer"),
    (["display", "monitor"], "display"),
]

private let displayTransportCodes: Set<UInt32> = Set(["hdmi", "dprt", "rscr"].map { text in
    text.utf8.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
})

private func deviceSymbol(name: String, transportType: UInt32? = nil, fallback: String) -> String {
    if let transportType, displayTransportCodes.contains(transportType) {
        return "display"
    }
    let text = name.lowercased()
    if let rule = deviceSymbolRules.first(where: { rule in
        rule.keywords.contains { keyword in text.contains(keyword) }
    }) {
        return rule.symbol
    }
    return fallback
}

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

struct PopoverView: View {
    var onHeightChange: ((CGFloat) -> Void)? = nil
    @EnvironmentObject private var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showSettings = false
    @State private var hoveringMenu = false
    @State private var shortcutFeedback: ShortcutFeedback?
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
        feedbackTask?.cancel()
        let feedback = ShortcutFeedback(text: text, shortcut: shortcut.label)
        if shortcutFeedback == nil {
            withAnimation(feedbackEnterAnimation) { shortcutFeedback = feedback }
        } else if shortcutFeedback != feedback {
            shortcutFeedback = feedback
        }
        feedbackTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: shortcutFeedbackHold)
            guard !Task.isCancelled else { return }
            withAnimation(feedbackExitAnimation) { shortcutFeedback = nil }
            feedbackTask = nil
        }
    }

    private func clearShortcutFeedback() {
        feedbackTask?.cancel()
        feedbackTask = nil
        guard shortcutFeedback != nil else { return }
        withAnimation(feedbackExitAnimation) { shortcutFeedback = nil }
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
                        ShortcutFlashLabel(feedback: shortcutFeedback)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(shortcutFeedback.text), \(shortcutFeedback.shortcut)")
                    .transition(feedbackTransition(reduceMotion: reduceMotion))
                }
            }
        }
        .frame(minHeight: 24)
        .padding(.leading, 12)
        .padding(.trailing, 8)
        .padding(.bottom, 12)
    }

    private var sourceList: some View {
        VStack(alignment: .leading, spacing: 0) {
            if model.sources.isEmpty {
                Text("No audio devices found")
                    .font(FontRamp.body())
                    .foregroundColor(Palette.inkMuted)
                    .padding(.horizontal, 12)
                    .padding(.top, 4)
                    .padding(.bottom, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .transition(.opacity)
            }
            deviceList(count: model.sources.count) {
                VStack(spacing: deviceRowSpacing) {
                    ForEach(model.sources) { source in
                        PickerRow(
                            title: source.name,
                            icon: sourceSymbol(for: source),
                            selected: model.selectedSourceID == source.id,
                            hidden: model.isSourceHidden(source.id),
                            action: { model.selectSource(source.id) },
                            visibilityAction: { model.toggleSourceHidden(source.id) }
                        )
                        .transition(rowTransition(reduceMotion: reduceMotion, rowHeight: deviceRowHeight))
                    }
                }
            }
        }
        .animation(reduceMotion ? nil : deviceRowAnimation, value: model.sources.map(\.id))
    }

    private func sourceSymbol(for source: SourceItem) -> String {
        deviceSymbol(name: source.name, transportType: source.transportType, fallback: "waveform")
    }

    private var speakerEmptyMessage: String {
        if model.localNetworkBlocked {
            return "Waiting for Local Network permission"
        }
        return model.speakersSettled ? "Make sure your speakers are on the same network" : "Looking for speakers…"
    }

    private func speakerSymbol(name: String, model: String) -> String {
        deviceSymbol(name: "\(name) \(model)", fallback: "hifispeaker")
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
        VStack(alignment: .leading, spacing: 0) {
            if model.speakers.isEmpty {
                Text(speakerEmptyMessage)
                    .font(FontRamp.body())
                    .foregroundColor(Palette.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 12)
                    .padding(.top, 4)
                    .padding(.bottom, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .transition(.opacity)
            }
            deviceList(count: model.speakerRows.count) {
                VStack(spacing: deviceRowSpacing) {
                    ForEach(model.speakerRows) { row in
                        PickerRow(
                            title: row.primary.name,
                            icon: speakerSymbol(name: row.primary.name, model: row.primary.model),
                            selected: model.isSpeakerRowSelected(row),
                            hidden: model.isSpeakerRowHidden(row),
                            action: { model.selectSpeakerRow(row) },
                            visibilityAction: { model.toggleSpeakerRowHidden(row) },
                            accessory: row.isPaired ? AnyView(
                                SpeakerKindToggle(
                                    selected: model.selectedSpeakerKind(in: row),
                                    onSelect: { model.selectSpeakerKind($0, in: row) }
                                )
                            ) : nil
                        )
                        .transition(rowTransition(reduceMotion: reduceMotion, rowHeight: deviceRowHeight))
                    }
                }
            }
        }
        .animation(reduceMotion ? nil : deviceRowAnimation, value: model.speakerRows.map(\.id))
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
            LiftRouteView(waveform: { model.waveform }, mode: mode, isVisible: model.popoverVisible)
                .frame(maxWidth: .infinity)
                .frame(height: 44, alignment: .top)
                .frame(height: 32, alignment: .top)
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
        if let source = model.selectedSource {
            return sourceSymbol(for: source)
        }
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

    private func deviceList<Content: View>(count: Int, @ViewBuilder content: () -> Content) -> some View {
        ScrollView(.vertical, showsIndicators: false) {
            content()
        }
        .frame(height: deviceListHeight(count))
        .scrollBounceBehavior(.basedOnSize)
    }

    private func deviceListHeight(_ count: Int) -> CGFloat {
        let full = CGFloat(count) * deviceRowHeight + CGFloat(max(0, count - 1)) * deviceRowSpacing
        let maxHeight = 5 * deviceRowHeight + 4 * deviceRowSpacing
        return min(maxHeight, full)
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
    var accessory: AnyView? = nil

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

            if let accessory {
                Button(action: action) {
                    MarqueeText(
                        text: title,
                        font: FontRamp.body(.medium),
                        color: Palette.ink,
                        lineHeight: 18
                    )
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(maxWidth: .infinity, minHeight: deviceRowHeight, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(hidden)
                .onHover { hoveringRow = $0 }
                .accessibilityLabel(title)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityValue(hidden ? "Hidden" : "")

                accessory

                SelectionDot(selected: selected)
            } else {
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
                    .frame(maxWidth: .infinity, minHeight: deviceRowHeight, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(hidden)
                .onHover { hoveringRow = $0 }
                .accessibilityLabel(title)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityValue(hidden ? "Hidden" : "")
            }
        }
        .padding(.horizontal, 12)
        .frame(height: deviceRowHeight)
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

private enum ProtocolGlyph {
    // Cast glyph from Tabler Icons (https://tabler.io/icons), MIT licensed. See THIRD_PARTY_NOTICES.md.
    static let cast: NSImage = {
        let svg = "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"24\" height=\"24\" viewBox=\"0 0 24 24\"><g fill=\"none\" stroke=\"black\" stroke-linecap=\"round\" stroke-linejoin=\"round\" stroke-width=\"2\"><path d=\"M3 19h.01M7 19a4 4 0 0 0-4-4m8 4a8 8 0 0 0-8-8\"/><path d=\"M15 19h3a3 3 0 0 0 3-3V8a3 3 0 0 0-3-3H6a3 3 0 0 0-2.8 2\"/></g></svg>"
        let image = NSImage(data: Data(svg.utf8)) ?? NSImage()
        image.isTemplate = true
        return image
    }()
}

struct SpeakerKindToggle: View {
    let selected: SpeakerKind
    let onSelect: (SpeakerKind) -> Void

    var body: some View {
        HStack(spacing: 2) {
            button(for: .airPlay)
            button(for: .cast)
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 6).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Palette.line, lineWidth: 1))
    }

    private func button(for kind: SpeakerKind) -> some View {
        let isSelected = kind == selected
        return Button {
            onSelect(kind)
        } label: {
            Group {
                if kind == .airPlay {
                    Image(systemName: "airplayvideo")
                        .font(.system(size: 12, weight: .medium))
                } else {
                    Image(nsImage: ProtocolGlyph.cast)
                        .renderingMode(.template)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 16, height: 16)
                }
            }
            .frame(width: 16, height: 16)
            .foregroundColor(isSelected ? Palette.accent : Palette.icon)
            .frame(width: 24, height: 20)
            .background(
                RoundedRectangle(cornerRadius: 4)
                    .fill(isSelected ? Palette.ground : Color.clear)
                    .shadow(color: Color.black.opacity(isSelected ? 0.14 : 0), radius: 1, x: 0, y: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(kind.label)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .help(kind.label)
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
