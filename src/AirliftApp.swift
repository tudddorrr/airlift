import AppKit
import SwiftUI

extension Notification.Name {
    static let airliftPopoverDidHide = Notification.Name("com.tudor.airlift.popoverDidHide")
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusBar: StatusBarController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppModel.shared.start()
        let controller = StatusBarController(model: AppModel.shared)
        statusBar = controller
        controller.showOnLaunch()
    }

    func applicationWillTerminate(_ notification: Notification) {
        statusBar?.close()
        AppModel.shared.shutdown()
    }
}

final class PopoverPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

final class StatusBarController: NSObject {
    private let model: AppModel
    private let statusItem: NSStatusItem
    private let panel: PopoverPanel
    private var contentHeight: CGFloat = 400
    private var resignObserver: NSObjectProtocol?
    private var toggleGate = ToggleGate()

    init(model: AppModel) {
        self.model = model
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        panel = PopoverPanel(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 400),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        super.init()

        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.isReleasedWhenClosed = false
        panel.isMovable = false
        panel.isMovableByWindowBackground = false
        panel.collectionBehavior = [.ignoresCycle]

        let view = PopoverView(onHeightChange: { [weak self] height in
            self?.heightChanged(height)
        })
        .environmentObject(model)
        let controller = NSHostingController(rootView: AnyView(view))
        panel.contentViewController = controller

        resignObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            if let button = self.statusItem.button, let window = button.window {
                let rect = window.convertToScreen(button.convert(button.bounds, to: nil))
                if rect.contains(NSEvent.mouseLocation) {
                    return
                }
            }
            self.hidePopover()
        }

        if let button = statusItem.button {
            let image = NSImage(systemSymbolName: "waveform", accessibilityDescription: "Airlift")
            image?.isTemplate = true
            button.image = image
            button.toolTip = "Airlift"
            button.target = self
            button.action = #selector(togglePopover)
        }
    }

    deinit {
        if let resignObserver {
            NotificationCenter.default.removeObserver(resignObserver)
        }
        close()
    }

    func showOnLaunch() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            self?.showPopover()
        }
    }

    func close() {
        hidePopover()
    }

    private func hidePopover() {
        NotificationCenter.default.post(name: .airliftPopoverDidHide, object: nil)
        panel.orderOut(nil)
    }

    @objc private func togglePopover() {
        guard toggleGate.shouldAccept(at: ProcessInfo.processInfo.systemUptime, interval: NSEvent.doubleClickInterval) else {
            return
        }
        if panel.isVisible {
            hidePopover()
        } else {
            showPopover()
        }
    }

    private func showPopover() {
        guard statusItem.button?.window != nil else { return }
        panel.setContentSize(NSSize(width: 320, height: contentHeight))
        positionPanel()
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        clearFocus()
        model.refreshPermissionState()
    }

    private func heightChanged(_ height: CGFloat) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let next = ceil(height)
            guard next > 0, abs(next - self.contentHeight) > 0.5 else { return }
            self.contentHeight = next
            if self.panel.isVisible {
                self.panel.setContentSize(NSSize(width: 320, height: next))
                self.positionPanel()
            }
        }
    }

    private func positionPanel() {
        guard let button = statusItem.button, let buttonWindow = button.window else { return }
        let buttonRect = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
        let size = panel.frame.size
        let screen = buttonWindow.screen ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let x = max(visible.minX + 8, min(buttonRect.midX - size.width / 2, visible.maxX - size.width - 8))
        let top = min(buttonRect.minY - 4, visible.maxY - 4)
        panel.setFrameOrigin(NSPoint(x: x, y: top - size.height))
    }

    private func clearFocus() {
        panel.initialFirstResponder = nil
        panel.makeFirstResponder(nil)
        DispatchQueue.main.async { [weak self] in
            self?.panel.makeFirstResponder(nil)
        }
    }
}
