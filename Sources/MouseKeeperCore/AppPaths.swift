import Foundation

/// Locations used by the daemon. Everything lives under
/// `~/Library/Application Support/mouse-keeper/`.
public enum AppPaths {
    public static let directoryName = "mouse-keeper"

    public static var stateDirectory: URL {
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

    /// Absolute path of the binary installed by `install.sh`, one path per
    /// line. Lets `uninstall` remove the right copy even when it is invoked
    /// from a development build.
    public static var installManifest: URL {
        stateDirectory.appendingPathComponent("installed-binary")
    }

    public static func ensureStateDirectory() throws {
        try FileManager.default.createDirectory(
            at: stateDirectory,
            withIntermediateDirectories: true
        )
    }
}
