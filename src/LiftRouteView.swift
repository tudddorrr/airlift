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

private final class PlaneLayer: CALayer {
    var fillColor: CGColor?
    var strokeColor: CGColor?
    var lineWidth: CGFloat = 2.4

    override func draw(in cg: CGContext) {
        cg.clear(bounds)
        guard fillColor != nil || strokeColor != nil else { return }
        cg.saveGState()
        // Plane outline comes from src/AppIcon.svg and points 45 degrees up-right.
        let transform = CGAffineTransform(translationX: bounds.midX, y: bounds.midY)
            .scaledBy(x: LiftRouteNSView.planeScale, y: LiftRouteNSView.planeScale)
            .translatedBy(x: -LiftRouteNSView.planeViewBox / 2, y: -LiftRouteNSView.planeViewBox / 2)
        let path = PlaneShape.path.applying(transform).cgPath
        if let fillColor {
            cg.setFillColor(fillColor)
            cg.addPath(path)
            cg.fillPath()
        }
        if let strokeColor {
            cg.setStrokeColor(strokeColor)
            cg.setLineWidth(lineWidth)
            cg.setLineJoin(.round)
            cg.addPath(path)
            cg.strokePath()
        }
        cg.restoreGState()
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

    private let contentLayer = CALayer()
    private var barLayers: [(ink: CALayer, accent: CALayer)] = []
    private let planeStrokeLayer = PlaneLayer()
    private let planeAccentLayer = PlaneLayer()
    private let planeInkLayer = PlaneLayer()
    private var barCenters: [CGFloat] = []
    private var inkColor = CGColor(gray: 0.5, alpha: 1)
    private var accentColor = CGColor(gray: 0.7, alpha: 1)
    private var groundColor = CGColor(gray: 1, alpha: 1)

    private static let barCount = 32
    private static let barWidth: CGFloat = 3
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
    static let planeViewBox: CGFloat = 56
    static let planeScale: CGFloat = 0.42
    static let planeSide: CGFloat = planeViewBox * planeScale
    private static let minBarHeight: Double = 4
    private static let maxBarHeight: Double = Double(planeSide) * 0.95

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        setupLayersIfNeeded()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func makeBackingLayer() -> CALayer {
        CALayer()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshColors()
        updateLayers()
    }

    override func layout() {
        super.layout()
        setupLayersIfNeeded()
        contentLayer.frame = bounds
        updateGeometry()
        updateLayers()
    }

    deinit {
        timer?.invalidate()
        settleWorkItem?.cancel()
    }

    func configure(waveform: @escaping () -> [CGFloat], mode: LiftRouteMode, isVisible: Bool, reduceMotion: Bool) {
        setupLayersIfNeeded()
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
        refreshColors()
        updateGeometry()
        updateAnimationTimer()
        updateLayers()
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
            updateLayers()
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        settleWorkItem?.cancel()
        settleWorkItem = nil
        settling = false
    }

    private func setupLayersIfNeeded() {
        guard contentLayer.superlayer == nil, let host = layer else { return }
        host.masksToBounds = true
        contentLayer.masksToBounds = true
        contentLayer.isGeometryFlipped = true
        Self.disableImplicitActions(contentLayer)
        host.addSublayer(contentLayer)

        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        for _ in 0..<Self.barCount {
            let ink = CALayer()
            ink.cornerRadius = Self.barWidth / 2
            ink.contentsScale = scale
            Self.disableImplicitActions(ink)
            let accent = CALayer()
            accent.cornerRadius = Self.barWidth / 2
            accent.contentsScale = scale
            Self.disableImplicitActions(accent)
            contentLayer.addSublayer(ink)
            contentLayer.addSublayer(accent)
            barLayers.append((ink: ink, accent: accent))
        }

        for layer in [planeStrokeLayer, planeAccentLayer, planeInkLayer] {
            layer.bounds = CGRect(x: 0, y: 0, width: Self.planeSide, height: Self.planeSide)
            layer.contentsScale = scale
            layer.opacity = 0
            Self.disableImplicitActions(layer)
            contentLayer.addSublayer(layer)
        }
        planeStrokeLayer.strokeColor = groundColor
        planeAccentLayer.fillColor = accentColor
        planeInkLayer.fillColor = inkColor
    }

    private static func disableImplicitActions(_ layer: CALayer) {
        layer.actions = [
            "bounds": NSNull(),
            "position": NSNull(),
            "opacity": NSNull(),
            "transform": NSNull(),
            "backgroundColor": NSNull(),
            "contents": NSNull(),
            "cornerRadius": NSNull()
        ]
    }

    private func refreshColors() {
        var ink = CGColor(gray: 0.5, alpha: 1)
        var ground = CGColor(gray: 1, alpha: 1)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            ink = NSColor(Palette.inkMuted).cgColor
            ground = NSColor(Palette.ground).cgColor
        }
        let accent = NSColor(Palette.accent).cgColor
        inkColor = ink
        accentColor = accent
        groundColor = ground

        for bar in barLayers {
            bar.ink.backgroundColor = ink
            bar.accent.backgroundColor = accent
        }
        planeStrokeLayer.strokeColor = ground
        planeAccentLayer.fillColor = accent
        planeInkLayer.fillColor = ink
        planeStrokeLayer.setNeedsDisplay()
        planeAccentLayer.setNeedsDisplay()
        planeInkLayer.setNeedsDisplay()
    }

    private func updateGeometry() {
        let width = Double(bounds.width)
        let sideInset = Double(Self.tileSize + Self.barGap)
        let usable = max(1, width - sideInset * 2)
        let gap = (usable - Double(Self.barWidth) * Double(Self.barCount)) / Double(Self.barCount - 1)
        barCenters = (0..<Self.barCount).map { index in
            let x = sideInset + Double(index) * (Double(Self.barWidth) + gap)
            return CGFloat(x + Double(Self.barWidth) / 2)
        }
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
        updateLayers()
    }

    private func beginSettle() {
        settleWorkItem?.cancel()
        settling = true
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.settling = false
            self.updateAnimationTimer()
            self.updateLayers()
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
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            self?.updateLayers()
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func updateLayers() {
        guard configured, barLayers.count == Self.barCount, barCenters.count == Self.barCount else { return }

        let width = Double(bounds.width)
        let logicalHeight = 32.0
        let centerY = logicalHeight / 2
        let planeStart = Double(Self.tileSize / 2)
        let planeEnd = max(planeStart + 1, width - Double(Self.tileSize / 2))
        let count = Self.barCount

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
        let inkTop = mode == .idle && previousMode == .lifting && !reduceMotion

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        for index in 0..<count {
            let t = Double(index) / Double(count - 1)
            var inkHeight = 0.0
            var inkAlpha = 0.0
            var accentHeight = 0.0
            var accentAlpha = 0.0

            if mode == .connecting {
                let pulse = Self.connectPulse(elapsed: connectElapsed, index: Double(index), centerIndex: centerIndex)
                inkHeight = pulse.height
                inkAlpha = pulse.alpha
            } else if mode == .lifting {
                let barHeight = Self.liveHeight(level: max(0, waveSample(t)))
                let opacity: Double
                if animated {
                    opacity = Self.trailFill(barCenter: Double(barCenters[index]), planeStart: planeStart, planeEnd: planeEnd, time: time)
                } else {
                    opacity = max(0, min(1, (planeX - Double(barCenters[index]) + fadeWidth / 2) / fadeWidth))
                }

                if liftFromConnecting && transition < 1 {
                    let pulse = Self.connectPulse(elapsed: frozenConnectElapsed, index: Double(index), centerIndex: centerIndex)
                    let mixedHeight = pulse.height * (1 - transition) + barHeight * transition
                    accentHeight = mixedHeight
                    inkHeight = mixedHeight
                    inkAlpha = pulse.alpha * (1 - transition)
                    accentAlpha = (0.40 + 0.60 * opacity) * transition
                } else {
                    accentHeight = barHeight
                    accentAlpha = 0.40 + 0.60 * opacity
                }
            } else if mode == .idle {
                if previousMode == .idle || reduceMotion {
                    inkHeight = Self.idleHeight
                    inkAlpha = 0.35
                } else {
                    let fade = modeTransition
                    if previousMode == .connecting {
                        let pulse = Self.connectPulse(elapsed: frozenConnectElapsed, index: Double(index), centerIndex: centerIndex)
                        let height = pulse.height * (1 - fade) + Self.idleHeight * fade
                        inkHeight = height
                        inkAlpha = pulse.alpha * (1 - fade) + 0.35 * fade
                    } else {
                        let baseHeight = Self.liveHeight(level: max(0, waveSample(t)))
                        let fillAmount = Self.trailFill(barCenter: Double(barCenters[index]), planeStart: planeStart, planeEnd: planeEnd, time: frozenLiveTime)
                        let oldAlpha = 0.40 + 0.60 * fillAmount
                        let height = baseHeight * (1 - fade) + Self.idleHeight * fade
                        accentHeight = height
                        inkHeight = height
                        accentAlpha = oldAlpha * (1 - fade)
                        inkAlpha = 0.35 * fade
                    }
                }
            }

            let bar = barLayers[index]
            let centerX = barCenters[index]
            bar.ink.bounds = CGRect(x: 0, y: 0, width: Self.barWidth, height: CGFloat(max(0, inkHeight)))
            bar.ink.position = CGPoint(x: centerX, y: centerY)
            bar.ink.opacity = Float(inkAlpha)
            bar.ink.zPosition = inkTop ? 2 : 0
            bar.accent.bounds = CGRect(x: 0, y: 0, width: Self.barWidth, height: CGFloat(max(0, accentHeight)))
            bar.accent.position = CGPoint(x: centerX, y: centerY)
            bar.accent.opacity = Float(accentAlpha)
            bar.accent.zPosition = 1
        }

        var planeVisible = false
        var planePosition = CGPoint(x: planeX, y: centerY)
        var planeRotation = 0.0
        var strokeOpacity = 0.0
        var accentOpacity = 0.0
        var inkOpacity = 0.0

        if mode == .lifting {
            planeVisible = true
            planePosition = CGPoint(x: planeX, y: centerY + planeOffset)
            planeRotation = .pi / 4 + planeAngle
            strokeOpacity = 1
            accentOpacity = 1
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
                planeVisible = true
                planePosition = CGPoint(x: x, y: y)
                planeRotation = .pi / 4 + pathAngle + (.pi / 2) * fallEase
                strokeOpacity = 1
                accentOpacity = 1 - modeTransition
                inkOpacity = modeTransition
            }
        }

        if planeVisible {
            let transform = CATransform3DMakeRotation(CGFloat(planeRotation), 0, 0, 1)
            for layer in [planeStrokeLayer, planeAccentLayer, planeInkLayer] {
                layer.position = planePosition
                layer.transform = transform
            }
        }
        planeStrokeLayer.opacity = Float(strokeOpacity)
        planeAccentLayer.opacity = Float(accentOpacity)
        planeInkLayer.opacity = Float(inkOpacity)

        CATransaction.commit()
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

    static func liveHeight(level: Double) -> Double {
        let normalized = normalizedAudioLevel(level, floorDecibels: -42, rangeDecibels: 32)
        return max(minBarHeight, min(maxBarHeight, minBarHeight + (maxBarHeight - minBarHeight) * normalized))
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
}
