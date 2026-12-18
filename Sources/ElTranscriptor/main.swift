import AppKit

let arguments = Array(CommandLine.arguments.dropFirst())
if arguments.first == "--check" {
    runCheck(Array(arguments.dropFirst()))
}

let app = NSApplication.shared
let controller = AppController()
app.delegate = controller
app.setActivationPolicy(.regular)
app.run()
