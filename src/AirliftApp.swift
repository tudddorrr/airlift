import AppKit
import SwiftUI
import Combine
import QuartzCore

extension Notification.Name {
    static let airliftPopoverDidHide = Notification.Name("site.tscu.airlift.popoverDidHide")
    static let airliftShowAbout = Notification.Name("site.tscu.airlift.showAbout")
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

class FloatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

private final class MarkLayer: CALayer {
    var drawMark: ((CGContext) -> Void)?

    override func draw(in cg: CGContext) {
        cg.clear(bounds)
        cg.saveGState()
        drawMark?(cg)
        cg.restoreGState()
    }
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
    private let panel: FloatingPanel
    private var contentHeight: CGFloat = 400
    private var displayedPanelHeight: CGFloat = 400
    private var panelHeightTimer: Timer?
    private var panelHeightFrom: CGFloat = 400
    private var panelHeightTo: CGFloat = 400
    private var panelHeightStart: CFTimeInterval = 0
    private var resignObserver: NSObjectProtocol?
    private var appActivationObserver: NSObjectProtocol?
    private var aboutObserver: NSObjectProtocol?
    private var reduceMotionObserver: NSObjectProtocol?
    private var stateObserver: AnyCancellable?
    private var markTimer: Timer?
    private var markLayer: MarkLayer?
    private var markMotion = MenuBarMotionState()
    private let about = AboutPanelController()
    private var toggleGate = ToggleGate()

    init(model: AppModel) {
        self.model = model
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.isVisible = true
        panel = FloatingPanel(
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
            guard let self,
                  !self.model.isRequestingPermission,
                  !self.model.isRequestingLocalNetwork,
                  !self.model.isOpeningSystemSettings else { return }
            if let button = self.statusItem.button, let window = button.window {
                let rect = window.convertToScreen(button.convert(button.bounds, to: nil))
                if rect.contains(NSEvent.mouseLocation) {
                    return
                }
            }
            self.hidePopover()
        }

        appActivationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let self,
                  self.model.isOpeningSystemSettings,
                  self.panel.isVisible,
                  let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            if app.processIdentifier == ProcessInfo.processInfo.processIdentifier {
                return
            }
            if app.bundleIdentifier == "com.apple.systempreferences" {
                return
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
        if let appActivationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(appActivationObserver)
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
        model.setPopoverVisible(false)
        NotificationCenter.default.post(name: .airliftPopoverDidHide, object: nil)
        stopPanelHeightTimer()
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
        stopPanelHeightTimer()
        displayedPanelHeight = contentHeight
        panel.setContentSize(NSSize(width: 320, height: contentHeight))
        positionPanel()
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        model.setPopoverVisible(true)
        clearFocus(panel)
        model.refreshPermissionState()
    }

    private func heightChanged(_ height: CGFloat) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let next = ceil(height)
            guard next > 0 else { return }
            if self.panelHeightTimer != nil, abs(next - self.displayedPanelHeight) <= 1 {
                return
            }
            guard abs(next - self.contentHeight) > 0.5 else { return }
            self.contentHeight = next
            guard self.panel.isVisible else {
                self.displayedPanelHeight = next
                return
            }
            self.animatePanelHeight(to: next)
        }
    }

    private func animatePanelHeight(to target: CGFloat) {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            stopPanelHeightTimer()
            displayedPanelHeight = target
            applyPanelHeight(target)
            return
        }
        panelHeightFrom = displayedPanelHeight
        panelHeightTo = target
        panelHeightStart = CACurrentMediaTime()
        if panelHeightTimer == nil {
            let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
                self?.tickPanelHeight()
            }
            RunLoop.main.add(timer, forMode: .common)
            panelHeightTimer = timer
        }
    }

    private func tickPanelHeight() {
        guard panel.isVisible else {
            stopPanelHeightTimer()
            return
        }
        let progress = min(1, max(0, (CACurrentMediaTime() - panelHeightStart) / deviceRowDuration))
        let eased = progress < 0.5
            ? 4 * progress * progress * progress
            : 1 - pow(-2 * progress + 2, 3) / 2
        if progress >= 1 {
            displayedPanelHeight = panelHeightTo
            applyPanelHeight(panelHeightTo)
            stopPanelHeightTimer()
            return
        }
        displayedPanelHeight = panelHeightFrom + (panelHeightTo - panelHeightFrom) * CGFloat(eased)
        applyPanelHeight(displayedPanelHeight)
    }

    private func applyPanelHeight(_ height: CGFloat) {
        guard let frame = panelFrame(height: height) else { return }
        panel.setFrame(frame, display: true)
    }

    private func stopPanelHeightTimer() {
        panelHeightTimer?.invalidate()
        panelHeightTimer = nil
    }

    private func panelFrame(height: CGFloat) -> NSRect? {
        guard let button = statusItem.button, let buttonWindow = button.window else { return nil }
        let buttonRect = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
        let width: CGFloat = 320
        let screen = buttonWindow.screen ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let x = max(visible.minX + 8, min(buttonRect.midX - width / 2, visible.maxX - width - 8))
        let top = min(buttonRect.minY - 4, visible.maxY - 4)
        return NSRect(x: x, y: top - height, width: width, height: height)
    }

    private func positionPanel() {
        guard let frame = panelFrame(height: panel.frame.size.height) else { return }
        panel.setFrameOrigin(frame.origin)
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
        case .permissionDenied, .audioPermissionDenied:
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
        case .connectionLost, .permissionDenied, .audioPermissionDenied, .failed:
            return menuBarImage(named: "menubar-lost")
        }
    }

    private func startMarkAnimation() {
        if markTimer != nil { return }
        if let button = statusItem.button {
            button.image = nil
            button.wantsLayer = true
            let layer = MarkLayer()
            layer.frame = NSRect(x: (button.bounds.width - 18) / 2, y: (button.bounds.height - 18) / 2, width: 18, height: 18)
            layer.contentsScale = button.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
            button.layer?.addSublayer(layer)
            markLayer = layer
        }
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
        markLayer?.removeFromSuperlayer()
        markLayer = nil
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
        var tint = CGColor(gray: 0, alpha: 1)
        if let button = statusItem.button {
            button.effectiveAppearance.performAsCurrentDrawingAppearance {
                tint = NSColor.labelColor.cgColor
            }
        }
        switch motion {
        case .connecting:
            let frame = MenuBarConnectAnimation.frame(time: elapsed)
            markLayer?.drawMark = { cg in MenuBarIcon.drawConnecting(in: cg, frame: frame, color: tint) }
        case .lifting:
            let frame = MenuBarLiftAnimation.frame(waveform: model.waveform, time: elapsed)
            markLayer?.drawMark = { cg in MenuBarIcon.drawLifting(in: cg, frame: frame, color: tint) }
        }
        markLayer?.setNeedsDisplay()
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
