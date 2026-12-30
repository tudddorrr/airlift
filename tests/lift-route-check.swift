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

        print("lift route checks passed")
    }
}
