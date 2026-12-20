import Foundation
import AppKit

let arguments = Array(CommandLine.arguments.dropFirst())
if arguments.contains("--record") || arguments.contains("--help") || arguments.contains("-h") {
    exit(runRecordCLI(arguments))
}

if let bundleID = Bundle.main.bundleIdentifier {
    let currentPID = ProcessInfo.processInfo.processIdentifier
    let otherRunning = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
        .contains { $0.processIdentifier != currentPID }
    if otherRunning {
        exit(0)
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
