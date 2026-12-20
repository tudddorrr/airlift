import Foundation
import AppKit

@main
struct MenuBarCheck {
    static func main() {
        let quiet = [CGFloat](repeating: 0, count: 128)
        let loud = [CGFloat](repeating: 1, count: 128)
        let quietFrame = MenuBarLiftAnimation.frame(waveform: quiet, time: 0)
        let loudFrame = MenuBarLiftAnimation.frame(waveform: loud, time: 0)

        expect(quietFrame.barHeights.count == 3, "lifting mark has three bars")
        expect(quietFrame.planeOffset == 0, "plane rests at the start of the bob")
        expect(abs(MenuBarLiftAnimation.frame(waveform: quiet, time: 0.95).planeOffset + 1.6) < 0.001, "plane reaches its lift mid-bob")
        expect(zip(quietFrame.barHeights, loudFrame.barHeights).allSatisfy { $1 > $0 }, "live levels raise the bars")
        expect(loudFrame.barHeights.allSatisfy { $0 >= 1.8 && $0 <= 7.2 }, "bar heights stay inside the icon")

        let steady = [CGFloat](repeating: 0.05, count: 128)
        let steadyStart = MenuBarLiftAnimation.frame(waveform: steady, time: 0)
        let steadyLater = MenuBarLiftAnimation.frame(waveform: steady, time: 0.95)
        expect(zip(steadyStart.barHeights, steadyLater.barHeights).allSatisfy { $1 - $0 > 1.0 }, "steady audio still moves the bars")

        let lowImage = MenuBarIcon.liftingImage(frame: quietFrame)
        let highImage = MenuBarIcon.liftingImage(frame: loudFrame)
        expect(lowImage.isTemplate && highImage.isTemplate, "lifting frames stay template images")
        expect(lowImage.size == NSSize(width: 18, height: 18), "lifting frames stay 18 points wide")
        expect(lowImage.representations.count == 2, "lifting frames include 1x and 2x bitmaps")
        expect(lowImage.tiffRepresentation != highImage.tiffRepresentation, "frame pixels follow the bars")
        expectCoversQuadrants(lowImage, "lifting frame")
        expectBarsSitBelowPlane(lowImage, "lifting frame")

        let connectStart = MenuBarConnectAnimation.frame(time: 0.18)
        let connectPeak = MenuBarConnectAnimation.frame(time: 0.9)
        expect(connectStart.dotOpacities[1] > connectStart.dotOpacities[0], "center dot leads outer dots")
        expect(connectStart.dotOpacities[0] == connectStart.dotOpacities[2], "outer dots pulse together")
        expect(abs(connectPeak.dotOpacities[1] - 1) < 0.001, "center dot reaches full pulse")

        let connectImage = MenuBarIcon.connectingImage(frame: connectStart)
        let peakImage = MenuBarIcon.connectingImage(frame: connectPeak)
        expect(connectImage.isTemplate && peakImage.isTemplate, "connecting frames stay template images")
        expect(connectImage.size == NSSize(width: 18, height: 18), "connecting frames stay 18 points wide")
        expect(connectImage.representations.count == 2, "connecting frames include 1x and 2x bitmaps")
        expect(connectImage.tiffRepresentation != peakImage.tiffRepresentation, "frame pixels follow the dot pulse")
        expectCoversQuadrants(connectImage, "connecting frame")
        expectBarsSitBelowPlane(connectImage, "connecting frame")

        let staticLift = MenuBarIcon.liftingStaticImage()
        let staticConnect = MenuBarIcon.connectingStaticImage()
        expect(staticLift.isTemplate && staticConnect.isTemplate, "static marks stay template images")
        expect(staticLift.size == NSSize(width: 18, height: 18) && staticConnect.size == NSSize(width: 18, height: 18), "static marks stay 18 points wide")

        let renderer = MenuBarIcon.Renderer()
        renderer.drawLifting(quietFrame)
        let firstPixels = renderer.image.tiffRepresentation
        renderer.drawLifting(loudFrame)
        expect(renderer.image.tiffRepresentation != firstPixels, "mark renderer redraws with the new frame")

        var motionState = MenuBarMotionState()
        let connecting = motionState.update(requested: .connecting, reduceMotion: false, now: 10)
        expect(connecting == .connecting && motionState.startedAt == 10, "connecting starts the mark timer")
        let staying = motionState.update(requested: .connecting, reduceMotion: false, now: 10.5)
        expect(staying == .connecting && motionState.startedAt == 10, "same motion keeps the mark timer")
        let lifting = motionState.update(requested: .lifting, reduceMotion: false, now: 11)
        expect(lifting == .lifting && motionState.startedAt == 11, "connecting to lifting restarts the mark timer")
        let paused = motionState.update(requested: .lifting, reduceMotion: true, now: 12)
        expect(paused == nil && motionState.motion == nil && motionState.startedAt == nil, "Reduce Motion stops the mark timer")
        let resumed = motionState.update(requested: .lifting, reduceMotion: false, now: 13)
        expect(resumed == .lifting && motionState.startedAt == 13, "Reduce Motion off restarts the mark timer")
        let stopped = motionState.update(requested: nil, reduceMotion: false, now: 14)
        expect(stopped == nil && motionState.motion == nil && motionState.startedAt == nil, "lifting to idle stops the mark timer")
        let connectPaused = motionState.update(requested: .connecting, reduceMotion: true, now: 15)
        expect(connectPaused == nil && motionState.motion == nil, "Reduce Motion stops connecting too")

        let host = NSView(frame: NSRect(x: 0, y: 0, width: 18, height: 18))
        let observer = MenuBarAppearanceObserver(frame: .zero)
        var appearanceChanges = 0
        observer.onChange = { appearanceChanges += 1 }
        host.addSubview(observer)
        host.appearance = NSAppearance(named: .aqua)
        let beforeChange = appearanceChanges
        host.appearance = NSAppearance(named: .darkAqua)
        expect(appearanceChanges > beforeChange, "menu bar observer reports appearance changes")

        print("menubar checks passed")
    }

    private static func expectBarsSitBelowPlane(_ image: NSImage, _ label: String) {
        for rep in image.representations.compactMap({ $0 as? NSBitmapImageRep }) {
            let width = rep.pixelsWide
            let height = rep.pixelsHigh
            var bottomBarRows = 0
            var topBarRows = 0
            for y in 0..<height {
                var runs = 0
                var previous = false
                for x in 0..<width {
                    let on = (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.05
                    if on && !previous {
                        runs += 1
                    }
                    previous = on
                }
                if runs >= 3 {
                    if y >= height * 2 / 3 {
                        bottomBarRows += 1
                    } else {
                        topBarRows += 1
                    }
                }
            }
            expect(bottomBarRows > 0, "\(label) bars or dots sit in the bottom third at \(width)px")
            expect(topBarRows == 0, "\(label) has no bars or dots in the top two thirds at \(width)px")
        }
    }

    private static func expectCoversQuadrants(_ image: NSImage, _ label: String) {
        for rep in image.representations.compactMap({ $0 as? NSBitmapImageRep }) {
            let width = rep.pixelsWide
            let height = rep.pixelsHigh
            var quadrants = [false, false, false, false]
            for y in 0..<height {
                for x in 0..<width {
                    let alpha = rep.colorAt(x: x, y: y)?.alphaComponent ?? 0
                    if alpha > 0.05 {
                        quadrants[(y >= height / 2 ? 2 : 0) + (x >= width / 2 ? 1 : 0)] = true
                    }
                }
            }
            expect(quadrants.allSatisfy { $0 }, "\(label) covers all four quadrants at \(width)px")
        }
    }
}
