import Foundation

/// Locations used by the daemon. Everything lives under
/// `~/Library/Application Support/mouse-keeper/`.
public enum AppPaths {
    public static let directoryName = "mouse-keeper"

    public static var stateDirectory: URL {
        // Allows tests and sandboxed callers to keep their state away from the
        // real installation. The daemon inherits this from the CLI process.
        if let override = ProcessInfo.processInfo.environment["MOUSE_KEEPER_STATE_DIR"],
           !override.isEmpty
        {
            let expanded = (override as NSString).expandingTildeInPath
            return URL(fileURLWithPath: expanded, isDirectory: true)
        }

        let base = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support", isDirectory: true)
        return base.appendingPathComponent(directoryName, isDirectory: true)
    }

    /// JSON record written by the running daemon (pid + executable + config).
    public static var pidFile: URL {
        stateDirectory.appendingPathComponent("daemon.json")
    }

    /// `flock`-ed for the whole lifetime of the daemon, so stale pid files can
    /// never make us think a dead daemon is running.
    public static var lockFile: URL {
        stateDirectory.appendingPathComponent("daemon.lock")
    }

    /// Runtime state refreshed by the daemon (last activity, nudge count, ...).
    public static var stateFile: URL {
        stateDirectory.appendingPathComponent("state.json")
    }

    public static var logFile: URL {
        stateDirectory.appendingPathComponent("mouse-keeper.log")
    }

    /// Persisted user settings (idle threshold and nudge distance). Unlike
    /// daemon.json, this survives restarts and is the source of truth for the
    /// menu bar UI.
    public static var configFile: URL {
        stateDirectory.appendingPathComponent("config.json")
    }

    /// Absolute path of the binary installed by `install.sh`, one path per
    /// line. Lets `uninstall` remove the right copy even when it is invoked
    /// from a development build.
    public static var installManifest: URL {
        stateDirectory.appendingPathComponent("installed-binary")
    }

    /// Absolute path of the menu bar app installed by `install.sh`, so
    /// `uninstall` can stop and remove it as well.
    public static var installAppManifest: URL {
        stateDirectory.appendingPathComponent("installed-app")
    }

    public static func ensureStateDirectory() throws {
        try FileManager.default.createDirectory(
            at: stateDirectory,
            withIntermediateDirectories: true
        )
    }
}
