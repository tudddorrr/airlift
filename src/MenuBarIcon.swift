import AppKit
import CoreGraphics
import Foundation

final class MenuBarAppearanceObserver: NSView {
    var onChange: (() -> Void)?

    // KVO on effectiveAppearance misses menu bar tint changes; AppKit calls this hook instead.
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        onChange?()
    }
}

struct MenuBarLiftFrame {
    let barHeights: [CGFloat]
    let planeOffset: CGFloat
}

struct MenuBarConnectFrame {
    let dotScales: [CGFloat]
    let dotOpacities: [CGFloat]
}

enum MenuBarLiftAnimation {
    // Tuned for the 18 pt menu bar mark, not shared with the popover route.
    private static let barHeightRanges: [ClosedRange<CGFloat>] = [
        1.806...7.14,
        1.848...7.168,
        1.824...7.144
    ]
    private static let barPulsePeriods: [TimeInterval] = [2.1, 1.8, 2.3]
    private static let pulseDepth = 0.8
    private static let bobAmplitude: CGFloat = 1.6
    private static let bobPeriod: TimeInterval = 1.9

    static func frame(waveform: [CGFloat], time: TimeInterval) -> MenuBarLiftFrame {
        let levels = waveLevels(waveform)
        let heights = zip(barHeightRanges, levels).enumerated().map { index, pair in
            let (range, level) = pair
            let pulse = 0.5 - 0.5 * cos(2 * .pi * time / barPulsePeriods[index])
            let driven = min(1, max(0, Double(level) + (pulse - 0.5) * pulseDepth))
            return range.lowerBound + (range.upperBound - range.lowerBound) * CGFloat(driven)
        }
        let phase = time.truncatingRemainder(dividingBy: bobPeriod) / bobPeriod
        let bob = 0.5 - 0.5 * cos(2 * .pi * phase)
        return MenuBarLiftFrame(barHeights: heights, planeOffset: -bobAmplitude * CGFloat(bob))
    }

    static func waveLevels(_ waveform: [CGFloat]) -> [CGFloat] {
        guard !waveform.isEmpty else { return [0, 0, 0] }
        let count = waveform.count

        return (0..<3).map { segment in
            let start = segment * count / 3
            let end = max(start + 1, (segment + 1) * count / 3)
            let upper = min(count, end)
            var sumSquares = 0.0

            for index in start..<upper {
                let value = Double(waveform[index])
                sumSquares += value * value
            }

            let rms = sqrt(sumSquares / Double(max(1, upper - start)))
            return CGFloat(normalizedAudioLevel(rms, floorDecibels: -42, rangeDecibels: 32))
        }
    }
}

enum MenuBarConnectAnimation {
    // Menu bar dot pulse, independent of the popover route pulse.
    private static let period: TimeInterval = 1.8
    private static let outerDelay: TimeInterval = 0.18

    static func frame(time: TimeInterval) -> MenuBarConnectFrame {
        let delays: [TimeInterval] = [outerDelay, 0, outerDelay]
        let pulses = delays.map { delay -> Double in
            let local = time - delay
            guard local > 0 else { return 0 }
            return 0.5 - 0.5 * cos(2 * .pi * local / period)
        }

        return MenuBarConnectFrame(
            dotScales: pulses.map { CGFloat(0.75 + 0.43 * $0) },
            dotOpacities: pulses.map { CGFloat(0.35 + 0.65 * $0) }
        )
    }
}

enum MenuBarMotion: Equatable {
    case connecting
    case lifting
}

struct MenuBarMotionState: Equatable {
    private(set) var motion: MenuBarMotion?
    private(set) var startedAt: TimeInterval?

    mutating func update(requested: MenuBarMotion?, reduceMotion: Bool, now: TimeInterval) -> MenuBarMotion? {
        guard !reduceMotion, let next = requested else {
            motion = nil
            startedAt = nil
            return nil
        }
        if motion != next {
            motion = next
            startedAt = now
        }
        return next
    }
}

enum MenuBarIcon {
    fileprivate static let canvasSize = NSSize(width: 18, height: 18)
    private static let markCenterY: CGFloat = 14.4
    private static let barWidth: CGFloat = 2.2
    private static let barXs: [CGFloat] = [4.9, 7.9, 10.9]
    private static let dotRadius: CGFloat = 1.15
    private static let dotXs: [CGFloat] = [5, 9, 13]

    static func liftingImage(frame: MenuBarLiftFrame) -> NSImage {
        let renderer = Renderer()
        renderer.drawLifting(frame)
        return renderer.image
    }

    static func connectingImage(frame: MenuBarConnectFrame) -> NSImage {
        let renderer = Renderer()
        renderer.drawConnecting(frame)
        return renderer.image
    }

    static func liftingStaticImage() -> NSImage {
        liftingImage(frame: MenuBarLiftFrame(barHeights: [4.2, 5.6, 3.8], planeOffset: 0))
    }

    static func connectingStaticImage() -> NSImage {
        connectingImage(frame: MenuBarConnectFrame(dotScales: [1, 1, 1], dotOpacities: [1, 1, 1]))
    }

    fileprivate static func drawLifting(in cg: CGContext, frame: MenuBarLiftFrame) {
        drawPlane(in: cg, offset: frame.planeOffset)
        cg.setFillColor(CGColor(gray: 0, alpha: 1))
        for (index, height) in frame.barHeights.enumerated() {
            let rect = CGRect(
                x: barXs[index],
                y: markCenterY - height / 2,
                width: barWidth,
                height: height
            )
            cg.addPath(CGPath(roundedRect: rect, cornerWidth: barWidth / 2, cornerHeight: barWidth / 2, transform: nil))
            cg.fillPath()
        }
    }

    fileprivate static func drawConnecting(in cg: CGContext, frame: MenuBarConnectFrame) {
        drawPlane(in: cg, offset: 0)
        for index in dotXs.indices {
            let radius = dotRadius * frame.dotScales[index]
            let rect = CGRect(
                x: dotXs[index] - radius,
                y: markCenterY - radius,
                width: radius * 2,
                height: radius * 2
            )
            cg.setFillColor(CGColor(gray: 0, alpha: frame.dotOpacities[index]))
            cg.fillEllipse(in: rect)
        }
    }

    private static func drawPlane(in cg: CGContext, offset: CGFloat) {
        cg.setFillColor(CGColor(gray: 0, alpha: 1))
        // Matches translate(4.9 1.4) scale(0.155) rotate(-6 28 28) in src/menubar/lifting.svg.
        let transform = CGAffineTransform(translationX: 9.24, y: 5.74 + offset)
            .rotated(by: -6 * .pi / 180)
            .scaledBy(x: 0.155, y: 0.155)
            .translatedBy(x: -28, y: -28)
        cg.addPath(PlaneShape.path.applying(transform).cgPath)
        cg.fillPath()
    }

    fileprivate static func makeRepresentation(scale: Int) -> NSBitmapImageRep {
        let pixels = Int(canvasSize.width) * scale
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixels,
            pixelsHigh: pixels,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        )!
        rep.size = canvasSize
        return rep
    }

    final class Renderer {
        let image: NSImage
        private let reps: [NSBitmapImageRep]

        init() {
            let image = NSImage(size: MenuBarIcon.canvasSize)
            let reps = [
                MenuBarIcon.makeRepresentation(scale: 1),
                MenuBarIcon.makeRepresentation(scale: 2)
            ]
            for rep in reps {
                image.addRepresentation(rep)
            }
            image.isTemplate = true
            self.image = image
            self.reps = reps
        }

        func drawLifting(_ frame: MenuBarLiftFrame) {
            redraw { MenuBarIcon.drawLifting(in: $0, frame: frame) }
        }

        func drawConnecting(_ frame: MenuBarConnectFrame) {
            redraw { MenuBarIcon.drawConnecting(in: $0, frame: frame) }
        }

        private func redraw(_ draw: (CGContext) -> Void) {
            for rep in reps {
                NSGraphicsContext.saveGraphicsState()
                let context = NSGraphicsContext(bitmapImageRep: rep)!
                NSGraphicsContext.current = context
                let cg = context.cgContext
                cg.clear(CGRect(origin: .zero, size: MenuBarIcon.canvasSize))
                cg.translateBy(x: 0, y: MenuBarIcon.canvasSize.height)
                cg.scaleBy(x: 1, y: -1)
                draw(cg)
                NSGraphicsContext.restoreGraphicsState()
            }
        }
    }
}
