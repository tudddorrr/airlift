import SwiftUI

enum LiftRouteMode: Equatable {
    case idle
    case connecting
    case lifting
}

struct LiftRouteView: View {
    let waveform: [CGFloat]
    let mode: LiftRouteMode

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var connectStart = Date()
    @State private var cycleStart = Date()
    @State private var modeStart = Date()
    @State private var previousMode: LiftRouteMode = .idle
    @State private var liftStart: Date?
    @State private var liftFromConnecting = false
    @State private var frozenConnectElapsed = 0.0
    @State private var frozenLiveTime = 0.0
    @State private var finishStartDate: Date?
    @State private var finishStartPhase = 0.0
    @State private var finishSeed = 0.0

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

    private static let planeShape: Path = {
        var path = Path()
        path.move(to: CGPoint(x: 32.781, y: 52.55))
        path.addCurve(to: CGPoint(x: 36.531, y: 48.848), control1: CGPoint(x: 34.469, y: 52.55), control2: CGPoint(x: 35.664, y: 51.098))
        path.addLine(to: CGPoint(x: 51.883, y: 8.746))
        path.addCurve(to: CGPoint(x: 52.563, y: 5.91), control1: CGPoint(x: 52.305, y: 7.668), control2: CGPoint(x: 52.563, y: 6.707))
        path.addCurve(to: CGPoint(x: 50.078, y: 3.45), control1: CGPoint(x: 52.563, y: 4.387), control2: CGPoint(x: 51.602, y: 3.45))
        path.addCurve(to: CGPoint(x: 47.242, y: 4.106), control1: CGPoint(x: 49.281, y: 3.45), control2: CGPoint(x: 48.32, y: 3.684))
        path.addLine(to: CGPoint(x: 6.93, y: 19.55))
        path.addCurve(to: CGPoint(x: 3.437, y: 23.206), control1: CGPoint(x: 4.96, y: 20.3), control2: CGPoint(x: 3.437, y: 21.495))
        path.addCurve(to: CGPoint(x: 7.328, y: 26.769), control1: CGPoint(x: 3.437, y: 25.362), control2: CGPoint(x: 5.078, y: 26.089))
        path.addLine(to: CGPoint(x: 20.008, y: 30.612))
        path.addCurve(to: CGPoint(x: 23.336, y: 30.097), control1: CGPoint(x: 21.484, y: 31.082), control2: CGPoint(x: 22.328, y: 31.034))
        path.addLine(to: CGPoint(x: 49.046, y: 6.073))
        path.addCurve(to: CGPoint(x: 49.938, y: 6.05), control1: CGPoint(x: 49.351, y: 5.792), control2: CGPoint(x: 49.703, y: 5.839))
        path.addCurve(to: CGPoint(x: 49.914, y: 6.94), control1: CGPoint(x: 50.172, y: 6.284), control2: CGPoint(x: 50.195, y: 6.636))
        path.addLine(to: CGPoint(x: 25.984, y: 32.745))
        path.addCurve(to: CGPoint(x: 25.469, y: 36.073), control1: CGPoint(x: 25.094, y: 33.706), control2: CGPoint(x: 25.0, y: 34.503))
        path.addLine(to: CGPoint(x: 29.172, y: 48.448))
        path.addCurve(to: CGPoint(x: 32.782, y: 52.55), control1: CGPoint(x: 29.875, y: 50.815), control2: CGPoint(x: 30.602, y: 52.55))
        path.closeSubpath()
        return path
    }()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: reduceMotion)) { timeline in
            Canvas { context, size in
                let logicalHeight = 32.0
                let sideInset = Double(Self.tileSize + Self.barGap)
                let usable = max(1, Double(size.width) - sideInset * 2)
                let barWidth = 3.0
                let count = Self.barCount
                let gap = (usable - barWidth * Double(count)) / Double(count - 1)
                let centerY = logicalHeight / 2
                let planeStart = Double(Self.tileSize / 2)
                let planeEnd = max(planeStart + 1, Double(size.width) - Double(Self.tileSize / 2))

                let raw = waveform.map(Double.init)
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

                context.clip(to: Path(CGRect(origin: .zero, size: size)))

                func planeGlide(_ t: Double, seed: Double) -> Double {
                    let envelope = pow(max(0, sin(.pi * t)), 1.5)
                    let a = sin(2 * .pi * 1.35 * t + seed * 1.9)
                    let b = sin(2 * .pi * 2.7 * t + seed * 3.1)
                    let c = sin(2 * .pi * 4.3 * t + seed * 4.7)
                    return 2.6 * envelope * (0.55 * a + 0.30 * b + 0.15 * c)
                }

                let now = timeline.date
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
                        let bar = Path(roundedRect: rect, cornerRadius: barWidth / 2)
                        context.fill(bar, with: .color(Palette.inkMuted.opacity(pulse.alpha)))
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
                            let bar = Path(roundedRect: rect, cornerRadius: barWidth / 2)
                            let greyAlpha = pulse.alpha * (1 - transition)
                            if greyAlpha > 0 {
                                context.fill(bar, with: .color(Palette.inkMuted.opacity(greyAlpha)))
                            }
                            let accentAlpha = (0.40 + 0.60 * opacity) * transition
                            if accentAlpha > 0 {
                                context.fill(bar, with: .color(Palette.accent.opacity(accentAlpha)))
                            }
                        } else {
                            let rect = CGRect(x: x, y: centerY - barHeight / 2, width: barWidth, height: barHeight)
                            let bar = Path(roundedRect: rect, cornerRadius: barWidth / 2)
                            context.fill(bar, with: .color(Palette.accent.opacity(0.40 + 0.60 * opacity)))
                        }
                    } else if mode == .idle {
                        if previousMode == .idle || reduceMotion {
                            let rect = CGRect(x: x, y: centerY - Self.idleHeight / 2, width: barWidth, height: Self.idleHeight)
                            let bar = Path(roundedRect: rect, cornerRadius: barWidth / 2)
                            context.fill(bar, with: .color(Palette.inkMuted.opacity(0.35)))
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
                                let bar = Path(roundedRect: rect, cornerRadius: barWidth / 2)
                                let alpha = oldAlpha * (1 - fade) + 0.35 * fade
                                context.fill(bar, with: .color(Palette.inkMuted.opacity(alpha)))
                            } else {
                                oldHeight = Self.liveHeight(level: max(0, waveSample(t)), logicalHeight: logicalHeight)
                                let fill = Self.trailFill(barCenter: barCenter, planeStart: planeStart, planeEnd: planeEnd, time: frozenLiveTime)
                                oldAlpha = 0.40 + 0.60 * fill
                                let height = oldHeight * (1 - fade) + Self.idleHeight * fade
                                let rect = CGRect(x: x, y: centerY - height / 2, width: barWidth, height: height)
                                let bar = Path(roundedRect: rect, cornerRadius: barWidth / 2)
                                if oldAlpha * (1 - fade) > 0 {
                                    context.fill(bar, with: .color(Palette.accent.opacity(oldAlpha * (1 - fade))))
                                }
                                if 0.35 * fade > 0 {
                                    context.fill(bar, with: .color(Palette.inkMuted.opacity(0.35 * fade)))
                                }
                            }
                        }
                    }
                }

                if mode == .lifting {
                    // Plane outline comes from src/AppIcon.svg and points 45 degrees up-right.
                    let plane = Self.planePath(centerX: planeX, centerY: centerY + planeOffset, rotation: .pi / 4 + planeAngle)
                    context.stroke(
                        plane,
                        with: .color(Palette.ground),
                        style: StrokeStyle(lineWidth: 2.4, lineJoin: .round)
                    )
                    context.fill(plane, with: .color(Palette.accent))
                } else if mode == .idle, previousMode == .lifting, let finishStartDate {
                    let stopElapsed = reduceMotion ? 10.0 : max(0, now.timeIntervalSince(finishStartDate))
                    let glideDuration = 0.75
                    let fallDelay = 0.30
                    let fallDuration = 0.75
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
                        context.stroke(
                            plane,
                            with: .color(Palette.ground),
                            style: StrokeStyle(lineWidth: 2.4, lineJoin: .round)
                        )
                        if 1 - fade > 0 {
                            context.fill(plane, with: .color(Palette.accent.opacity(1 - fade)))
                        }
                        if fade > 0 {
                            context.fill(plane, with: .color(Palette.inkMuted.opacity(fade)))
                        }
                    }
                }
            }
        }
        .frame(height: 44, alignment: .top)
        .onAppear {
            let now = Date()
            connectStart = now
            cycleStart = now
            modeStart = now
            previousMode = mode
            liftStart = mode == .lifting ? now : nil
            liftFromConnecting = false
        }
        .onChange(of: mode) { oldMode, newMode in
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
            }
        }
        .accessibilityHidden(true)
        .frame(height: 32, alignment: .top)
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
        let decibels = 20 * log10(max(0.00001, level))
        let normalized = max(0, min(1, (decibels + 55) / 50))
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

    private static func planePath(centerX: Double, centerY: Double, rotation: Double) -> Path {
        let transform = CGAffineTransform(translationX: centerX, y: centerY)
            .rotated(by: rotation)
            .scaledBy(x: 0.42, y: 0.42)
            .translatedBy(x: -28, y: -28)
        return planeShape.applying(transform)
    }
}
