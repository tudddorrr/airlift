import Foundation

func expect(_ condition: Bool, _ message: String) {
    if !condition {
        FileHandle.standardError.write(Data("toggle check failed: \(message)\n".utf8))
        exit(1)
    }
}

@main
struct ToggleCheck {
    static func main() {
        var gate = ToggleGate()
        let start = 10.0

        expect(gate.shouldAccept(at: start, interval: 0.5), "first click is accepted")
        expect(!gate.shouldAccept(at: start + 0.1, interval: 0.5), "quick second click is rejected")
        expect(!gate.shouldAccept(at: start + 0.45, interval: 0.5), "click inside the double-click interval is rejected")
        expect(gate.shouldAccept(at: start + 0.6, interval: 0.5), "click after the interval is accepted")
        expect(!gate.shouldAccept(at: start + 0.8, interval: 0.5), "another quick click is rejected after an accepted one")

        print("toggle checks passed")
    }
}
