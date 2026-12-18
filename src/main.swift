import Foundation

let arguments = Array(CommandLine.arguments.dropFirst())
if arguments.contains("--record") || arguments.contains("--help") || arguments.contains("-h") {
    exit(runRecordCLI(arguments))
}
AirliftApp.main()
