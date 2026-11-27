import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let showMenuOnLaunch: Bool
    private var controller: StatusController?

    init(showMenuOnLaunch: Bool) {
        self.showMenuOnLaunch = showMenuOnLaunch
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let controller = StatusController()
        self.controller = controller
        controller.start()

        if showMenuOnLaunch {
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 800_000_000)
                controller.showMenu()
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(
        _ sender: NSApplication
    ) -> Bool {
        false
    }
}
