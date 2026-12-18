import Foundation
import AppKit

let arguments = Array(CommandLine.arguments.dropFirst())
if arguments.contains("--record") || arguments.contains("--help") || arguments.contains("-h") {
    exit(runRecordCLI(arguments))
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
