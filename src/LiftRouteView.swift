import SwiftUI
import AppKit

enum LiftRouteMode: Equatable {
    case idle
    case connecting
    case lifting
}

enum LiftRouteTimeline {
    static func isPaused(mode: LiftRouteMode, isVisible: Bool, reduceMotion: Bool, settling: Bool) -> Bool {
        if reduceMotion || !isVisible { return true }
        return mode == .idle && !settling
    }
}

struct LiftRouteView: NSViewRepresentable {
    let waveform: () -> [CGFloat]
    let mode: LiftRouteMode
    let isVisible: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeNSView(context: Context) -> LiftRouteNSView {
        let view = LiftRouteNSView()
        view.setAccessibilityElement(false)
        view.configure(waveform: waveform, mode: mode, isVisible: isVisible, reduceMotion: reduceMotion)
        return view
    }

    func updateNSView(_ view: LiftRouteNSView, context: Context) {
        view.update(waveform: waveform, mode: mode, isVisible: isVisible, reduceMotion: reduceMotion)
    }

    static func dismantleNSView(_ view: LiftRouteNSView, coordinator: ()) {
        view.stop()
    }
}

final class LiftRouteNSView: NSView {
    private var waveform: () -> [CGFloat] = { [] }
    private var mode: LiftRouteMode = .idle
    private var isVisible = false
    private var reduceMotion = false
    private var configured = false

    private var connectStart = Date()
    private var cycleStart = Date()
    private var modeStart = Date()
    private var previousMode: LiftRouteMode = .idle
    private var liftStart: Date?
    private var liftFromConnecting = false
    private var frozenConnectElapsed = 0.0
    private var frozenLiveTime = 0.0
    private var finishStartDate: Date?
    private var finishStartPhase = 0.0
    private var finishSeed = 0.0
    private var settling = false
    private var settleWorkItem: DispatchWorkItem?
    private var timer: Timer?

    private static let barCount = 32
    private static let tileSize: CGFloat = 24
    private static let barGap: CGFloat = 4
    private static let cycle = 3.8
    private static let travel = 3.8
    private static let trailDuration = 1.4
    private static let connectPeriod = 1.8
    private static let connectDelay = 0.075
    private static let attackDuration = 0.05
    private static let idleHeight = 6.0
    private static let stopFallDelay = 0.30
    private static let stopFallDuration = 0.75
    // Covers the stop transition plus a frame of margin before the timeline pauses.
    private static let stopAnimationDuration = stopFallDelay + stopFallDuration + 0.05

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    deinit {
        timer?.invalidate()
        settleWorkItem?.cancel()
    }

    func configure(waveform: @escaping () -> [CGFloat], mode: LiftRouteMode, isVisible: Bool, reduceMotion: Bool) {
        self.waveform = waveform
        self.isVisible = isVisible
        self.reduceMotion = reduceMotion
        let now = Date()
        connectStart = now
        cycleStart = now
        modeStart = now
        previousMode = mode
        liftStart = mode == .lifting ? now : nil
        liftFromConnecting = false
        self.mode = mode
        configured = true
        updateAnimationTimer()
        needsDisplay = true
    }

    func update(waveform: @escaping () -> [CGFloat], mode: LiftRouteMode, isVisible: Bool, reduceMotion: Bool) {
        guard configured else {
            configure(waveform: waveform, mode: mode, isVisible: isVisible, reduceMotion: reduceMotion)
            return
        }
        self.waveform = waveform
        let visibilityChanged = self.isVisible != isVisible || self.reduceMotion != reduceMotion
        self.isVisible = isVisible
        self.reduceMotion = reduceMotion
        if self.mode != mode {
            setMode(mode)
        } else if visibilityChanged {
            updateAnimationTimer()
            needsDisplay = true
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        settleWorkItem?.cancel()
        settleWorkItem = nil
        settling = false
    }

    private func setMode(_ newMode: LiftRouteMode) {
        let oldMode = mode
        guard oldMode != newMode else { return }
        let now = Date()
        previousMode = oldMode
        modeStart = now
        if newMode == .connecting {
            connectStart = now
        }
        if newMode == .lifting {
            cycleStart = now
            liftStart = now
            liftFromConnecting = oldMode == .connecting
            if oldMode == .connecting {
                frozenConnectElapsed = max(0, now.timeIntervalSince(connectStart))
            }
        }
        if newMode == .idle && oldMode != .idle {
            frozenConnectElapsed = max(0, now.timeIntervalSince(connectStart))
            let elapsed = max(0, now.timeIntervalSince(cycleStart))
            let pass = floor(elapsed / Self.cycle)
            let time = elapsed - pass * Self.cycle
            frozenLiveTime = time
            if oldMode == .lifting {
                finishStartDate = now
                finishStartPhase = min(1, time / Self.cycle)
                finishSeed = Double(pass)
            }
            beginSettle()
        } else if newMode != .idle {
            settleWorkItem?.cancel()
            settleWorkItem = nil
            settling = false
        }
        mode = newMode
        updateAnimationTimer()
        needsDisplay = true
    }

    private func beginSettle() {
        settleWorkItem?.cancel()
        settling = true
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.settling = false
            self.updateAnimationTimer()
            self.needsDisplay = true
        }
        settleWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.stopAnimationDuration, execute: work)
    }

    private func updateAnimationTimer() {
        let paused = LiftRouteTimeline.isPaused(
            mode: mode,
            isVisible: isVisible,
            reduceMotion: reduceMotion,
            settling: settling
        )
        if paused {
            timer?.invalidate()
            timer = nil
            return
        }
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            self?.needsDisplay = true
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let cg = NSGraphicsContext.current?.cgContext else { return }
        cg.saveGState()
        cg.translateBy(x: 0, y: bounds.height)
        cg.scaleBy(x: 1, y: -1)
        drawRoute(in: cg, size: bounds.size)
        cg.restoreGState()
    }

    private func drawRoute(in cg: CGContext, size: CGSize) {
        let logicalHeight = 32.0
        let sideInset = Double(Self.tileSize + Self.barGap)
        let usable = max(1, Double(size.width) - sideInset * 2)
        let barWidth = 3.0
        let count = Self.barCount
        let gap = (usable - barWidth * Double(count)) / Double(count - 1)
        let centerY = logicalHeight / 2
        let planeStart = Double(Self.tileSize / 2)
        let planeEnd = max(planeStart + 1, Double(size.width) - Double(Self.tileSize / 2))

        let raw = waveform().map(Double.init)
        let weights = [1.0, 8.0, 28.0, 56.0, 70.0, 56.0, 28.0, 8.0, 1.0]
        let weightSum = weights.reduce(0, +)
        let smoothed: [Double] = raw.indices.map { index in
            var total = 0.0
            for (offset, weight) in weights.enumerated() {
                let sampleIndex = max(0, min(raw.count - 1, index + offset - weights.count / 2))
                total += raw[sampleIndex] * weight
            }
            return total / weightSum
        }

        func waveSample(_ t: Double) -> Double {
            guard smoothed.count > 1 else { return 0 }
            let position = max(0, min(1, t)) * Double(smoothed.count - 1)
            let index = Int(position)
            let fraction = position - Double(index)
            let p0 = smoothed[max(0, index - 1)]
            let p1 = smoothed[index]
            let p2 = smoothed[min(smoothed.count - 1, index + 1)]
            let p3 = smoothed[min(smoothed.count - 1, index + 2)]
            return 0.5 * (
                2 * p1
                + (-p0 + p2) * fraction
                + (2 * p0 - 5 * p1 + 4 * p2 - p3) * fraction * fraction
                + (-p0 + 3 * p1 - 3 * p2 + p3) * fraction * fraction * fraction
            )
        }

        cg.clip(to: CGRect(origin: .zero, size: size))
        var inkColor = CGColor(gray: 0.5, alpha: 1)
        var groundColor = CGColor(gray: 1, alpha: 1)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            inkColor = NSColor(Palette.inkMuted).cgColor
            groundColor = NSColor(Palette.ground).cgColor
        }
        let accentColor = NSColor(Palette.accent).cgColor

        func fill(_ path: CGPath, color: CGColor, alpha: Double) {
            cg.setFillColor(color)
            cg.setAlpha(CGFloat(alpha))
            cg.addPath(path)
            cg.fillPath()
        }

        func stroke(_ path: CGPath, color: CGColor) {
            cg.setStrokeColor(color)
            cg.setLineWidth(2.4)
            cg.setLineJoin(.round)
            cg.setAlpha(1)
            cg.addPath(path)
            cg.strokePath()
        }

        func planeGlide(_ t: Double, seed: Double) -> Double {
            let envelope = pow(max(0, sin(.pi * t)), 1.5)
            let a = sin(2 * .pi * 1.35 * t + seed * 1.9)
            let b = sin(2 * .pi * 2.7 * t + seed * 3.1)
            let c = sin(2 * .pi * 4.3 * t + seed * 4.7)
            return 2.6 * envelope * (0.55 * a + 0.30 * b + 0.15 * c)
        }

        let now = Date()
        let connectElapsed = reduceMotion ? 0.9 : max(0, now.timeIntervalSince(connectStart))
        let modeTransition = reduceMotion ? 1 : min(1, max(0, now.timeIntervalSince(modeStart) / 0.32))
        let transition: Double
        if mode != .lifting || reduceMotion {
            transition = mode == .lifting ? 1 : 0
        } else if let liftStart {
            transition = min(1, max(0, now.timeIntervalSince(liftStart) / 0.4))
        } else {
            transition = 1
        }
        var progress = 0.6
        var planeOffset = 0.0
        var planeAngle = 0.0
        var time = 0.0
        var animated = false

        if mode == .lifting {
            let elapsed = reduceMotion ? 0 : max(0, now.timeIntervalSince(cycleStart))
            let pass = floor(elapsed / Self.cycle)
            time = elapsed - pass * Self.cycle
            let seed = Double(pass)
            let phase = min(1, time / Self.travel)
            progress = phase
            let eps = 0.002
            let before = planeGlide(max(0, progress - eps), seed: seed)
            let after = planeGlide(min(1, progress + eps), seed: seed)
            planeOffset = planeGlide(progress, seed: seed)
            let dy = (after - before) / (2 * eps)
            planeAngle = atan2(dy, planeEnd - planeStart)
            animated = !reduceMotion
        }

        let planeX = planeStart + (planeEnd - planeStart) * progress
        let fadeWidth = 12.0
        let centerIndex = Double(count - 1) / 2

        for index in 0..<count {
            let t = Double(index) / Double(count - 1)
            let x = sideInset + Double(index) * (barWidth + gap)
            let barCenter = x + barWidth / 2

            if mode == .connecting {
                let pulse = Self.connectPulse(elapsed: connectElapsed, index: Double(index), centerIndex: centerIndex)
                let rect = CGRect(x: x, y: centerY - pulse.height / 2, width: barWidth, height: pulse.height)
                let bar = CGPath(roundedRect: rect, cornerWidth: barWidth / 2, cornerHeight: barWidth / 2, transform: nil)
                fill(bar, color: inkColor, alpha: pulse.alpha)
            } else if mode == .lifting {
                let barHeight = Self.liveHeight(level: max(0, waveSample(t)), logicalHeight: logicalHeight)
                let opacity: Double
                if animated {
                    opacity = Self.trailFill(barCenter: barCenter, planeStart: planeStart, planeEnd: planeEnd, time: time)
                } else {
                    opacity = max(0, min(1, (planeX - barCenter + fadeWidth / 2) / fadeWidth))
                }

                if liftFromConnecting && transition < 1 {
                    let pulse = Self.connectPulse(elapsed: frozenConnectElapsed, index: Double(index), centerIndex: centerIndex)
                    let mixedHeight = pulse.height * (1 - transition) + barHeight * transition
                    let rect = CGRect(x: x, y: centerY - mixedHeight / 2, width: barWidth, height: mixedHeight)
                    let bar = CGPath(roundedRect: rect, cornerWidth: barWidth / 2, cornerHeight: barWidth / 2, transform: nil)
                    let greyAlpha = pulse.alpha * (1 - transition)
                    if greyAlpha > 0 {
                        fill(bar, color: inkColor, alpha: greyAlpha)
                    }
                    let accentAlpha = (0.40 + 0.60 * opacity) * transition
                    if accentAlpha > 0 {
                        fill(bar, color: accentColor, alpha: accentAlpha)
                    }
                } else {
                    let rect = CGRect(x: x, y: centerY - barHeight / 2, width: barWidth, height: barHeight)
                    let bar = CGPath(roundedRect: rect, cornerWidth: barWidth / 2, cornerHeight: barWidth / 2, transform: nil)
                    fill(bar, color: accentColor, alpha: 0.40 + 0.60 * opacity)
                }
            } else if mode == .idle {
                if previousMode == .idle || reduceMotion {
                    let rect = CGRect(x: x, y: centerY - Self.idleHeight / 2, width: barWidth, height: Self.idleHeight)
                    let bar = CGPath(roundedRect: rect, cornerWidth: barWidth / 2, cornerHeight: barWidth / 2, transform: nil)
                    fill(bar, color: inkColor, alpha: 0.35)
                } else {
                    let fade = modeTransition
                    let oldHeight: Double
                    let oldAlpha: Double
                    if previousMode == .connecting {
                        let pulse = Self.connectPulse(elapsed: frozenConnectElapsed, index: Double(index), centerIndex: centerIndex)
                        oldHeight = pulse.height
                        oldAlpha = pulse.alpha
                        let height = oldHeight * (1 - fade) + Self.idleHeight * fade
                        let rect = CGRect(x: x, y: centerY - height / 2, width: barWidth, height: height)
                        let bar = CGPath(roundedRect: rect, cornerWidth: barWidth / 2, cornerHeight: barWidth / 2, transform: nil)
                        let alpha = oldAlpha * (1 - fade) + 0.35 * fade
                        fill(bar, color: inkColor, alpha: alpha)
                    } else {
                        oldHeight = Self.liveHeight(level: max(0, waveSample(t)), logicalHeight: logicalHeight)
                        let fillAmount = Self.trailFill(barCenter: barCenter, planeStart: planeStart, planeEnd: planeEnd, time: frozenLiveTime)
                        oldAlpha = 0.40 + 0.60 * fillAmount
                        let height = oldHeight * (1 - fade) + Self.idleHeight * fade
                        let rect = CGRect(x: x, y: centerY - height / 2, width: barWidth, height: height)
                        let bar = CGPath(roundedRect: rect, cornerWidth: barWidth / 2, cornerHeight: barWidth / 2, transform: nil)
                        if oldAlpha * (1 - fade) > 0 {
                            fill(bar, color: accentColor, alpha: oldAlpha * (1 - fade))
                        }
                        if 0.35 * fade > 0 {
                            fill(bar, color: inkColor, alpha: 0.35 * fade)
                        }
                    }
                }
            }
        }

        if mode == .lifting {
            // Plane outline comes from src/AppIcon.svg and points 45 degrees up-right.
            let plane = Self.planePath(centerX: planeX, centerY: centerY + planeOffset, rotation: .pi / 4 + planeAngle)
            stroke(plane, color: groundColor)
            fill(plane, color: accentColor, alpha: 1)
        } else if mode == .idle, previousMode == .lifting, let finishStartDate {
            let stopElapsed = reduceMotion ? 10.0 : max(0, now.timeIntervalSince(finishStartDate))
            let glideDuration = 0.75
            let fallDelay = Self.stopFallDelay
            let fallDuration = Self.stopFallDuration
            if stopElapsed < fallDelay + fallDuration {
                let eps = 0.002
                let normalSpeed = 1.0 / Self.travel
                let glideElapsed = min(stopElapsed, glideDuration)
                let advance = normalSpeed * (glideElapsed - glideElapsed * glideElapsed / (2 * glideDuration))
                let phase = min(1, finishStartPhase + advance)
                let before = planeGlide(max(0, phase - eps), seed: finishSeed)
                let after = planeGlide(min(1, phase + eps), seed: finishSeed)
                let pathY = centerY + planeGlide(phase, seed: finishSeed)
                let pathAngle = atan2((after - before) / (2 * eps), planeEnd - planeStart)
                let fallRaw = max(0, min(1, (stopElapsed - fallDelay) / fallDuration))
                let fallEase = fallRaw * fallRaw
                let x = planeStart + (planeEnd - planeStart) * phase
                let y = pathY + (62.0 - pathY) * fallEase
                let rotation = .pi / 4 + pathAngle + (.pi / 2) * fallEase
                let plane = Self.planePath(centerX: x, centerY: y, rotation: rotation)
                let fade = modeTransition
                stroke(plane, color: groundColor)
                if 1 - fade > 0 {
                    fill(plane, color: accentColor, alpha: 1 - fade)
                }
                if fade > 0 {
                    fill(plane, color: inkColor, alpha: fade)
                }
            }
        }
    }

    private static func connectPulse(elapsed: Double, index: Double, centerIndex: Double) -> (height: Double, alpha: Double) {
        let distance = abs(index - centerIndex)
        let local = elapsed - distance * connectDelay
        var wave = 0.0
        if local > 0 {
            wave = 0.5 - 0.5 * cos(2 * .pi * local / connectPeriod)
        }
        return (24.0 * (0.25 + 0.41 * wave), 0.35 + 0.37 * wave)
    }

    private static func liveHeight(level: Double, logicalHeight: Double) -> Double {
        let normalized = normalizedAudioLevel(level)
        return max(4, min(logicalHeight - 4, 4 + (logicalHeight - 8) * normalized))
    }

    private static func trailFill(barCenter: Double, planeStart: Double, planeEnd: Double, time: Double) -> Double {
        let passPhase = (barCenter - planeStart) / (planeEnd - planeStart)
        let passTime = passPhase * travel
        let age = time >= passTime ? time - passTime : time + cycle - passTime
        if age < attackDuration {
            let fraction = max(0, age) / attackDuration
            return fraction * fraction * (3 - 2 * fraction)
        }
        if age < trailDuration {
            let fraction = (age - attackDuration) / (trailDuration - attackDuration)
            return 1 - fraction * fraction * (3 - 2 * fraction)
        }
        return 0
    }

    private static func planePath(centerX: Double, centerY: Double, rotation: Double) -> CGPath {
        let transform = CGAffineTransform(translationX: centerX, y: centerY)
            .rotated(by: rotation)
            .scaledBy(x: 0.42, y: 0.42)
            .translatedBy(x: -28, y: -28)
        return PlaneShape.path.applying(transform).cgPath
    }
}
