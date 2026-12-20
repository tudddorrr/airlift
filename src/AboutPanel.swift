import SwiftUI
import AppKit

final class AboutPanel: NSPanel {
    var onClose: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        onClose?()
    }

    func centerOnScreen() {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let visible = screen.visibleFrame
        let size = frame.size
        setFrameOrigin(NSPoint(
            x: visible.midX - size.width / 2,
            y: visible.midY - size.height / 2
        ))
    }
}

final class AboutPanelController {
    var onDismiss: (() -> Void)?
    private var panel: AboutPanel?

    func show() {
        let target: AboutPanel
        if let existing = panel {
            target = existing
        } else {
            let view = AboutView { [weak self] in self?.dismiss() }
            let hosting = NSHostingView(rootView: view)
            hosting.setFrameSize(hosting.fittingSize)

            let created = AboutPanel(
                contentRect: NSRect(origin: .zero, size: hosting.fittingSize),
                styleMask: [.borderless],
                backing: .buffered,
                defer: false
            )
            configureFloatingPanel(created, hasShadow: false, movable: true)
            created.contentView = hosting
            created.onClose = { [weak self] in self?.dismiss() }
            target = created
            self.panel = created
        }
        target.centerOnScreen()
        target.initialFirstResponder = nil
        target.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        clearFocus(target)
    }

    func dismiss() {
        close()
        onDismiss?()
    }

    func close() {
        panel?.orderOut(nil)
    }
}

struct AboutView: View {
    let onClose: () -> Void

    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }

    var body: some View {
        card.padding(16)
    }

    private var card: some View {
        VStack(spacing: 0) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 72, height: 72)
                .padding(.bottom, 10)
            Wordmark()
            Text("v\(version)")
                .font(FontRamp.caption())
                .foregroundColor(Palette.inkMuted)
                .padding(.top, 4)
            Text("Made by Tudor Sandulescu")
                .font(FontRamp.caption())
                .foregroundColor(Palette.inkMuted)
                .padding(.top, 4)
            SecondaryButton(title: "View source on GitHub") {
                if let url = URL(string: "https://github.com/tudddorrr/airlift") {
                    NSWorkspace.shared.open(url)
                }
            }
            .padding(.top, 18)
        }
        .padding(.horizontal, 16)
        .padding(.top, 24)
        .padding(.bottom, 16)
        .frame(width: 320)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(Palette.ground)
                .shadow(color: Color.black.opacity(0.25), radius: 12, x: 0, y: 4)
        )
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Palette.line, lineWidth: 1))
        .overlay(alignment: .topTrailing) {
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(Palette.inkMuted)
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close")
            .padding(.top, 12)
            .padding(.trailing, 12)
        }
        .onExitCommand { onClose() }
        .simultaneousGesture(TapGesture().onEnded {
            NSApp.keyWindow?.makeFirstResponder(nil)
        })
    }
}
