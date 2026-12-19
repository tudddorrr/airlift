import SwiftUI
import AppKit
import Combine

extension Color {
    init(hex: UInt32) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: 1
        )
    }

    static func adaptive(light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return NSColor(airliftHex: isDark ? dark : light)
        })
    }
}

extension NSColor {
    convenience init(airliftHex hex: UInt32) {
        self.init(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }
}

enum Palette {
    static let ground = Color.adaptive(light: 0xFFFFFF, dark: 0x1B1917)
    static let surface = Color.adaptive(light: 0xF5F4F1, dark: 0x282522)
    static let ink = Color.adaptive(light: 0x161514, dark: 0xF5F2EE)
    static let inkMuted = Color.adaptive(light: 0x6A665F, dark: 0xA8A29A)
    static let icon = Color.adaptive(light: 0x6A665F, dark: 0xB3ACA3)
    static let line = Color.adaptive(light: 0xE4E1DB, dark: 0x37322E)
    static let accent = Color(hex: 0xB83D7A)
    static let accentBright = Color(hex: 0xBF4A85)
    static let accentLight = Color(hex: 0xCF77A3)
    static let accentSoft = Color.adaptive(light: 0xFAEBF4, dark: 0x3A1D2C)
    static let accentText = Color.adaptive(light: 0xB83D7A, dark: 0xE58BB0)
    static let onAccent = Color.white
    static let controlLine = Color.adaptive(light: 0x807B73, dark: 0x8D867D)
    static let secondaryGround = Color(hex: 0xFFFFFF)
    static let secondaryHover = Color(hex: 0xF5F4F1)
    static let secondaryInk = Color(hex: 0x161514)
    static let secondaryLine = Color(hex: 0xE4E1DB)
}

enum FontRamp {
    static let title = Font.system(size: 22, weight: .heavy)

    static func body(_ weight: Font.Weight = .regular) -> Font {
        .system(size: 13, weight: weight)
    }

    static func caption(_ weight: Font.Weight = .regular) -> Font {
        .system(size: 12, weight: weight)
    }
}

struct PopoverView: View {
    var onHeightChange: ((CGFloat) -> Void)? = nil
    @EnvironmentObject private var model: AppModel
    @State private var showSettings = false
    @State private var hoveringMenu = false
    @FocusState private var volumeFocused: Bool

    private let brandOffsets: [CGFloat] = [1.0, 0.2, 0.8, -0.8, -0.2, -1.6, -1.0]

    var body: some View {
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
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Palette.line, lineWidth: 1))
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
            volumeFocused = false
        }
        .simultaneousGesture(TapGesture().onEnded {
            volumeFocused = false
        })
        .background(GeometryReader { proxy in
            Color.clear.preference(key: PopoverHeightKey.self, value: proxy.size.height)
        })
        .onPreferenceChange(PopoverHeightKey.self) { height in
            onHeightChange?(height)
        }
    }

    private var settingsMenu: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("Mute default output")
                    .font(FontRamp.body())
                    .foregroundColor(Palette.ink)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Toggle("", isOn: Binding(
                    get: { model.muteSource },
                    set: { model.setMute($0) }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .tint(Palette.accent)
                .accessibilityLabel("Mute default output")
            }
            .padding(.horizontal, 8)
            .frame(height: 32)

            Rectangle()
                .fill(Palette.line)
                .frame(height: 1)
                .padding(.horizontal, 4)
                .padding(.vertical, 4)

            MenuActionButton(title: "Quit") {
                NSApp.terminate(nil)
            }
            .keyboardShortcut("q", modifiers: .command)
        }
        .padding(4)
        .frame(width: 220)
        .background(RoundedRectangle(cornerRadius: 8).fill(Palette.ground))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.line, lineWidth: 1))
        .shadow(color: Color.black.opacity(0.25), radius: 12, x: 0, y: 4)
    }

    private var header: some View {
        HStack(spacing: 8) {
            HStack(alignment: .center, spacing: 0) {
                ForEach(Array("airlift".enumerated()), id: \.offset) { item in
                    Text(String(item.element))
                        .font(FontRamp.title)
                        .tracking(-0.4)
                        .foregroundColor(Palette.accent)
                        .offset(y: brandOffsets[item.offset])
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Airlift")
            Spacer(minLength: 0)
            Button {
                showSettings.toggle()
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
        }
        .frame(minHeight: 24)
        .padding(.leading, 12)
        .padding(.trailing, 8)
        .padding(.bottom, 12)
    }

    private var sourceList: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 4) {
                ForEach(model.sources) { source in
                    PickerRow(
                        title: source.name,
                        meta: "",
                        icon: sourceSymbol(for: source),
                        selected: model.selectedSourceID == source.id,
                        action: { model.selectSource(source.id) }
                    )
                }
            }
        }
        .frame(height: listHeight(count: model.sources.count, rowHeight: 40))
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
        if source.outputChannels > 0, source.inputChannels == 0 { return "hifispeaker" }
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
            Text(model.speakersSettled ? "Make sure your AirPlay 2 speakers are on the same network." : "Looking for speakers…")
                .font(FontRamp.body())
                .foregroundColor(Palette.inkMuted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 12)
                .padding(.top, 4)
                .padding(.bottom, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 4) {
                    ForEach(model.speakers) { speaker in
                        PickerRow(
                            title: speaker.name,
                            meta: "",
                            icon: speakerSymbol(name: speaker.name, model: speaker.model),
                            selected: model.selectedSpeakerID == speaker.id,
                            action: { model.selectSpeaker(speaker.id) }
                        )
                    }
                }
            }
            .frame(height: listHeight(count: model.speakers.count, rowHeight: 40))
        }
    }

    @ViewBuilder
    private var statusSection: some View {
        if model.permissionsMissing {
            permissionsCard
        } else {
            switch model.state {
            case .connecting:
                connectingStrip
                primaryButton(title: "Stop lifting", enabled: true, topPadding: 12) {
                    model.stopLifting()
                }
            case .lifting:
                liveStrip
                primaryButton(title: "Stop lifting", enabled: true, topPadding: 12) {
                    model.stopLifting()
                }
            case .connectionLost:
                warningStrip(title: "Connection lost", caption: "Reconnect to take the speaker back.")
                primaryButton(title: "Reconnect", enabled: model.canStart, topPadding: 12) {
                    model.reconnect()
                }
            case .permissionDenied:
                permissionsCard
            case .failed(let message):
                warningStrip(title: "Failed to stream audio", caption: message)
                primaryButton(title: "Start lifting", enabled: model.canStart, topPadding: 12) {
                    model.beginLifting()
                }
            case .idle:
                primaryButton(title: "Start lifting", enabled: model.canStart, topPadding: 0) {
                    model.beginLifting()
                }
            }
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
                    description: "Airlift needs microphone access to capture audio.",
                    buttonTitle: "Open Microphone Settings",
                    action: { model.openSystemSettings() }
                )
            }
            if model.localNetworkBlocked {
                permissionRow(
                    description: "Airlift needs local network access to find speakers.",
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

    private var liveStrip: some View {
        HStack(spacing: 12) {
            nodeTile(sourceNodeSymbol)
            LiftRouteView(energy: model.level)
                .frame(maxWidth: .infinity)
                .frame(height: 32)
            nodeTile(speakerNodeSymbol)
        }
        .padding(.leading, 12)
        .padding(.trailing, 8)
    }

    private var connectingStrip: some View {
        HStack(spacing: 12) {
            nodeTile(sourceNodeSymbol)
            Text("Connecting…")
                .font(FontRamp.body(.medium))
                .foregroundColor(Palette.inkMuted)
                .frame(maxWidth: .infinity)
                .frame(height: 32)
            nodeTile(speakerNodeSymbol)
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
                    .font(.system(size: 16, weight: .semibold))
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

    private func primaryButton(title: String, enabled: Bool, topPadding: CGFloat, action: @escaping () -> Void) -> some View {
        PrimaryButton(title: title, enabled: enabled, action: action)
            .padding(.top, topPadding)
    }

    private func sectionLabel(_ text: String) -> some View {
        Text(text)
            .font(FontRamp.caption(.semibold))
            .kerning(0.2)
            .foregroundColor(Palette.inkMuted)
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
    }

    private func listHeight(count: Int, rowHeight: CGFloat) -> CGFloat {
        let rows = min(count, 5)
        guard rows > 0 else { return 0 }
        return CGFloat(rows) * rowHeight + CGFloat(rows - 1) * 4
    }
}

struct MenuActionButton: View {
    let title: String
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(FontRamp.body(.medium))
                .foregroundColor(Palette.ink)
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
    let meta: String
    let icon: String
    let selected: Bool
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                iconTile
                VStack(alignment: .leading, spacing: 4) {
                    MarqueeText(
                        text: title,
                        font: FontRamp.body(.medium),
                        color: Palette.ink,
                        lineHeight: 18
                    )
                    if !meta.isEmpty {
                        Text(meta)
                            .font(FontRamp.caption())
                            .foregroundColor(Palette.inkMuted)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                SelectionDot(selected: selected)
            }
            .padding(.horizontal, 12)
            .frame(height: meta.isEmpty ? 40 : 52)
            .contentShape(Rectangle())
            .background(RoundedRectangle(cornerRadius: 6).fill(selected || hovering ? Palette.accentSoft : Color.clear))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(meta.isEmpty ? title : "\(title), \(meta)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var iconTile: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 5).fill(Palette.ground)
            RoundedRectangle(cornerRadius: 5).strokeBorder(Palette.line, lineWidth: 1)
            Image(systemName: icon)
                .font(FontRamp.body(.medium))
                .foregroundColor(selected ? Palette.accent : Palette.icon)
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

struct LiftRouteView: View {
    let energy: CGFloat

    var body: some View {
        Canvas { context, size in
            let scaleX = Double(size.width) / 203.0
            let scaleY = Double(size.height) / 30.0

            func map(_ x: Double, _ y: Double) -> CGPoint {
                CGPoint(x: x * scaleX, y: y * scaleY)
            }

            let amplitude = 0.8 + Double(min(1, max(0, energy))) * 0.5

            func wavePoint(_ t: Double) -> CGPoint {
                let x = 4 + 196 * t
                let base = 28 - 20 * sin(.pi * t)
                let envelope = 3.1 * pow(max(0, sin(.pi * t)), 0.7) * amplitude
                let y = base - envelope * sin(2 * .pi * 7 * t)
                return map(x, max(1.5, min(28.5, y)))
            }

            func routePath(from start: Double, to end: Double) -> Path {
                var path = Path()
                let steps = 80
                for index in 0...steps {
                    let t = start + (end - start) * Double(index) / Double(steps)
                    let point = wavePoint(t)
                    if index == 0 {
                        path.move(to: point)
                    } else {
                        path.addLine(to: point)
                    }
                }
                return path
            }

            let style = StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)
            let untraveledStyle = StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round)
            let split = 0.6
            context.stroke(routePath(from: 0.015, to: split), with: .color(Palette.accent), style: style)
            context.stroke(routePath(from: split, to: 0.96), with: .color(Palette.accentLight), style: untraveledStyle)

            let noseX = 4 + 196 * split + 5
            let noseY = 28 - 20 * sin(.pi * split) + 3.5
            let slope = -20 * Double.pi * cos(.pi * split) / 196
            let angle = atan2(slope, 1)
            let cosA = cos(angle)
            let sinA = sin(angle)

            func planePoint(_ x: Double, _ y: Double) -> CGPoint {
                map(x * cosA - y * sinA + noseX, x * sinA + y * cosA + noseY)
            }

            let local: [(Double, Double)] = [(0, 0), (-24, -6.5), (-19, 0), (-24, 6.5)]
            var plane = Path()
            for (index, point) in local.enumerated() {
                let mapped = planePoint(point.0, point.1)
                if index == 0 {
                    plane.move(to: mapped)
                } else {
                    plane.addLine(to: mapped)
                }
            }
            plane.closeSubpath()
            context.fill(plane, with: .color(Palette.accent))

            var crease = Path()
            crease.move(to: planePoint(local[0].0, local[0].1))
            crease.addLine(to: planePoint(local[2].0, local[2].1))
            context.stroke(crease, with: .color(Palette.ground), style: StrokeStyle(lineWidth: 1.1, lineCap: .round))
        }
        .accessibilityHidden(true)
    }
}

private struct PopoverHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

private struct WidthPreferenceKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

struct MarqueeText: View {
    let text: String
    let font: Font
    let color: Color
    let lineHeight: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var measuredWidth: CGFloat = 0
    @State private var containerWidth: CGFloat = 0
    @State private var offset: CGFloat = 0
    @State private var scrolling = false
    @State private var cycleTask: Task<Void, Never>?

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            ZStack(alignment: .leading) {
                if scrolling {
                    Text(text)
                        .font(font)
                        .foregroundColor(color)
                        .fixedSize(horizontal: true, vertical: false)
                        .offset(x: -offset)
                } else {
                    Text(text)
                        .font(font)
                        .foregroundColor(color)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                Text(text)
                    .font(font)
                    .fixedSize(horizontal: true, vertical: false)
                    .opacity(0)
                    .background(GeometryReader { inner in
                        Color.clear.preference(key: WidthPreferenceKey.self, value: inner.size.width)
                    })
            }
            .frame(width: width, alignment: .leading)
            .clipped()
            .onAppear {
                containerWidth = width
                updateCycle()
            }
            .onChange(of: width) { _, newWidth in
                containerWidth = newWidth
                updateCycle()
            }
            .onPreferenceChange(WidthPreferenceKey.self) { value in
                if abs(value - measuredWidth) > 0.5 {
                    measuredWidth = value
                    updateCycle()
                }
            }
        }
        .frame(height: lineHeight)
        .onDisappear { cycleTask?.cancel() }
    }

    private func updateCycle() {
        cycleTask?.cancel()
        scrolling = false
        offset = 0

        let overflow = measuredWidth - containerWidth
        guard overflow > 1, !reduceMotion else { return }

        let duration = max(0.9, Double(overflow) / 26.0)
        cycleTask = Task { @MainActor in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                guard !Task.isCancelled else { return }
                scrolling = true
                withAnimation(.linear(duration: duration)) { offset = overflow }
                try? await Task.sleep(nanoseconds: UInt64((duration + 1.4) * 1_000_000_000))
                guard !Task.isCancelled else { return }
                withAnimation(.easeInOut(duration: 0.35)) { offset = 0 }
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard !Task.isCancelled else { return }
                scrolling = false
            }
        }
    }
}
