import AppKit
import Foundation

let arguments = CommandLine.arguments

// Offscreen preview for local icon iteration; never starts the app.
if let dumpIndex = arguments.firstIndex(of: "--dump-icons") {
    let directory: String
    if dumpIndex + 1 < arguments.count {
        directory = arguments[dumpIndex + 1]
    } else {
        directory = NSTemporaryDirectory()
    }
    StatusIcon.dumpPreviews(to: directory)
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate(
    showMenuOnLaunch: arguments.contains("--show-menu")
)
app.delegate = delegate

// Menu bar only: no Dock icon, no main menu, no window.
app.setActivationPolicy(.accessory)
app.run()
