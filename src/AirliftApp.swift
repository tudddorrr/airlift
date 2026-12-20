import AppKit
import SwiftUI
import Combine

extension Notification.Name {
    static let airliftPopoverDidHide = Notification.Name("com.tudor.airlift.popoverDidHide")
    static let airliftShowAbout = Notification.Name("com.tudor.airlift.showAbout")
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

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        statusBar?.handleReopen()
        return false
    }
}

final class PopoverPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

func configureFloatingPanel(_ panel: NSPanel, hasShadow: Bool, movable: Bool) {
    panel.backgroundColor = .clear
    panel.isOpaque = false
    panel.hasShadow = hasShadow
    panel.isFloatingPanel = true
    panel.hidesOnDeactivate = false
    panel.level = .floating
    panel.isReleasedWhenClosed = false
    panel.isMovable = movable
    panel.isMovableByWindowBackground = movable
    panel.collectionBehavior = [.ignoresCycle]
}

func clearFocus(_ panel: NSPanel) {
    panel.initialFirstResponder = nil
    panel.makeFirstResponder(nil)
    DispatchQueue.main.async { [weak panel] in
        panel?.makeFirstResponder(nil)
    }
}

final class StatusBarController: NSObject {
    private let model: AppModel
    private let statusItem: NSStatusItem
    private let panel: PopoverPanel
    private var contentHeight: CGFloat = 400
    private var resignObserver: NSObjectProtocol?
    private var aboutObserver: NSObjectProtocol?
    private var reduceMotionObserver: NSObjectProtocol?
    private var stateObserver: AnyCancellable?
    private var markTimer: Timer?
    private var markMotion = MenuBarMotionState()
    private let markRenderer = MenuBarIcon.Renderer()
    private let about = AboutPanelController()
    private var toggleGate = ToggleGate()

    init(model: AppModel) {
        self.model = model
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.isVisible = true
        panel = PopoverPanel(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 400),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        super.init()

        configureFloatingPanel(panel, hasShadow: true, movable: false)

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
            button.target = self
            button.action = #selector(togglePopover)
            button.toolTip = "Airlift"
        }

        stateObserver = model.$state
            .receive(on: DispatchQueue.main)
            .sink { [weak self] state in
                self?.updateStatusIcon(for: state)
            }
        updateStatusIcon(for: model.state)

        reduceMotionObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self, self.model.isLifting else { return }
            self.updateStatusIcon(for: self.model.state)
        }

        aboutObserver = NotificationCenter.default.addObserver(
            forName: .airliftShowAbout,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            self.hidePopover()
            self.about.show()
        }
        about.onDismiss = { [weak self] in
            self?.showPopover()
        }
    }

    deinit {
        if let resignObserver {
            NotificationCenter.default.removeObserver(resignObserver)
        }
        if let aboutObserver {
            NotificationCenter.default.removeObserver(aboutObserver)
        }
        if let reduceMotionObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(reduceMotionObserver)
        }
        close()
    }

    func showOnLaunch() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            self?.showPopover()
        }
    }

    func handleReopen() {
        showPopover()
    }

    func close() {
        stopMarkAnimation()
        hidePopover()
        about.close()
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
        about.close()
        panel.setContentSize(NSSize(width: 320, height: contentHeight))
        positionPanel()
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        clearFocus(panel)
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

    private func updateStatusIcon(for state: LiftingState) {
        let label: String
        switch state {
        case .idle:
            label = "Airlift"
        case .connecting:
            label = "Airlift, connecting"
        case .lifting:
            label = "Airlift, lifting"
        case .connectionLost:
            label = "Airlift, connection lost"
        case .permissionDenied:
            label = "Airlift, permissions missing"
        case .failed:
            label = "Airlift, failed to stream audio"
        }
        statusItem.button?.setAccessibilityLabel(label)
        let motion = markMotion.update(
            requested: requestedMotion(for: state),
            reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
            now: ProcessInfo.processInfo.systemUptime
        )
        if motion != nil {
            startMarkAnimation()
        } else {
            stopMarkAnimation()
            statusItem.button?.image = staticMarkImage(for: state)
        }
    }

    private func requestedMotion(for state: LiftingState) -> MenuBarMotion? {
        switch state {
        case .connecting:
            return .connecting
        case .lifting:
            return .lifting
        default:
            return nil
        }
    }

    private func staticMarkImage(for state: LiftingState) -> NSImage? {
        switch state {
        case .connecting:
            return MenuBarIcon.connectingStaticImage()
        case .lifting:
            return MenuBarIcon.liftingStaticImage()
        case .idle:
            return menuBarImage(named: "menubar-idle")
        case .connectionLost, .permissionDenied, .failed:
            return menuBarImage(named: "menubar-lost")
        }
    }

    private func startMarkAnimation() {
        if markTimer != nil { return }
        statusItem.button?.image = markRenderer.image
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            self?.tickMarkAnimation()
        }
        RunLoop.main.add(timer, forMode: .common)
        markTimer = timer
        tickMarkAnimation()
    }

    private func stopMarkAnimation() {
        markTimer?.invalidate()
        markTimer = nil
    }

    private func tickMarkAnimation() {
        guard let motion = markMotion.motion, let startedAt = markMotion.startedAt else { return }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            updateStatusIcon(for: model.state)
            return
        }
        guard requestedMotion(for: model.state) == motion else {
            updateStatusIcon(for: model.state)
            return
        }
        let elapsed = ProcessInfo.processInfo.systemUptime - startedAt
        switch motion {
        case .connecting:
            markRenderer.drawConnecting(MenuBarConnectAnimation.frame(time: elapsed))
        case .lifting:
            markRenderer.drawLifting(MenuBarLiftAnimation.frame(waveform: model.waveform, time: elapsed))
        }
        statusItem.button?.needsDisplay = true
    }

    private func menuBarImage(named name: String) -> NSImage? {
        guard let oneX = Bundle.main.url(forResource: name, withExtension: "png"),
              let image = NSImage(contentsOf: oneX) else { return nil }
        if let twoX = Bundle.main.url(forResource: "\(name)@2x", withExtension: "png"),
           let data = try? Data(contentsOf: twoX),
           let rep = NSBitmapImageRep(data: data) {
            rep.size = NSSize(width: 18, height: 18)
            image.addRepresentation(rep)
        }
        image.size = NSSize(width: 18, height: 18)
        image.isTemplate = true
        return image
    }
}
