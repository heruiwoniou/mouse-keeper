import Darwin
import Foundation

/// Held for the daemon's entire lifetime. Because the kernel releases `flock`
/// when the process dies, a crashed daemon can never leave a lock behind.
public final class DaemonLock {
    private var descriptor: Int32 = -1

    public init?() {
        try? AppPaths.ensureStateDirectory()
        descriptor = open(AppPaths.lockFile.path, O_CREAT | O_RDWR, S_IRUSR | S_IWUSR)
        guard descriptor >= 0 else { return nil }

        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
            close(descriptor)
            descriptor = -1
            return nil
        }

        ftruncate(descriptor, 0)
        let line = "\(getpid())\n"
        _ = line.withCString { write(descriptor, $0, strlen($0)) }
    }

    deinit {
        if descriptor >= 0 {
            flock(descriptor, LOCK_UN)
            close(descriptor)
        }
    }

    /// The pid the current lock holder wrote. Useful when the JSON pid file is
    /// missing but the lock proves a daemon is alive.
    public static func recordedPid() -> pid_t? {
        guard let text = try? String(contentsOf: AppPaths.lockFile, encoding: .utf8) else {
            return nil
        }
        return pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// Non-destructive probe used by `start`/`status`/`stop`.
    public static func isHeld() -> Bool {
        let descriptor = open(AppPaths.lockFile.path, O_RDWR)
        guard descriptor >= 0 else { return false }
        defer { close(descriptor) }

        if flock(descriptor, LOCK_EX | LOCK_NB) == 0 {
            flock(descriptor, LOCK_UN)
            return false
        }
        return true
    }
}
