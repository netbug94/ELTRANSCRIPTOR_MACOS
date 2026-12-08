import AppKit

let arguments = Array(CommandLine.arguments.dropFirst())
if arguments.first == "--check" {
    runCheck(file: arguments.dropFirst().first)
}

let app = NSApplication.shared
let controller = AppController()
app.delegate = controller
app.setActivationPolicy(.regular)
app.run()
