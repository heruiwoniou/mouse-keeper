import Foundation

/// Remembers that the daemon was stopped for a Sparkle update so the relaunched
/// app can start it again. Stored in UserDefaults because the process that
/// installs the update is not the process that relaunches.
enum UpdateDaemonHandoff {
    static let restartKey = "MouseKeeperRestartDaemonAfterUpdate"

    static func markNeeded(in defaults: UserDefaults = .standard) {
        defaults.set(true, forKey: restartKey)
        defaults.synchronize()
    }

    static func consume(in defaults: UserDefaults = .standard) -> Bool {
        guard defaults.bool(forKey: restartKey) else { return false }
        defaults.removeObject(forKey: restartKey)
        return true
    }
}
