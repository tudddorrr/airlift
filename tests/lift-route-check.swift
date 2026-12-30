// sources: src/Support.swift src/Theme.swift src/PlaneShape.swift src/LiftRouteView.swift
// frameworks: AppKit SwiftUI

import Foundation

@main
struct LiftRouteCheck {
    static func main() {
        expect(LiftRouteTimeline.isPaused(mode: .idle, isVisible: true, reduceMotion: false, settling: false), "idle popover stops the route timeline")
        expect(!LiftRouteTimeline.isPaused(mode: .idle, isVisible: true, reduceMotion: false, settling: true), "idle keeps the timeline during the stop transition")
        expect(!LiftRouteTimeline.isPaused(mode: .connecting, isVisible: true, reduceMotion: false, settling: false), "connecting runs the route timeline")
        expect(!LiftRouteTimeline.isPaused(mode: .lifting, isVisible: true, reduceMotion: false, settling: false), "lifting runs the route timeline")
        expect(LiftRouteTimeline.isPaused(mode: .lifting, isVisible: false, reduceMotion: false, settling: false), "hidden popover stops the route timeline")
        expect(LiftRouteTimeline.isPaused(mode: .connecting, isVisible: true, reduceMotion: true, settling: false), "Reduce Motion stops the route timeline")

        let planeHeight = Double(LiftRouteNSView.planeSide)
        let loud = LiftRouteNSView.liveHeight(level: 1.0)
        expect(abs(loud - planeHeight * 0.95) < 0.001, "loud bars reach 95% of the plane height")
        expect(LiftRouteNSView.liveHeight(level: 0) == 4, "quiet bars stay at the minimum")
        expect(LiftRouteNSView.liveHeight(level: 0.1) > 4, "ordinary audio rises above the minimum")

        print("lift route checks passed")
    }
}
