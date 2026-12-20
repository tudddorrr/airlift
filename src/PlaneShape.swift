import SwiftUI

enum PlaneShape {
    static let path: Path = {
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
}
