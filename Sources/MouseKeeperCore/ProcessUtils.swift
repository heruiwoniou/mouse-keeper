import Darwin
import Foundation

public enum ProcessError: Error, CustomStringConvertible {
    case setup(String)
    case spawn(Int32)

    public var description: String {
        switch self {
        case .setup(let message):
            return "failed to prepare daemon spawn: \(message)"
        case .spawn(let code):
            return "posix_spawn failed: \(String(cString: strerror(code))) (\(code))"
        }
    }
}

public enum ProcessUtils {
    public static func isAlive(_ pid: pid_t) -> Bool {
        guard pid > 0 else { return false }
        if kill(pid, 0) == 0 { return true }
        return errno == EPERM
    }

    public static func executablePath(of pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 4096)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        return String(decoding: bytes, as: UTF8.self)
    }

    public static func currentExecutablePath() -> String {
        if let path = Bundle.main.executablePath {
            return URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        }
        return URL(fileURLWithPath: CommandLine.arguments[0])
            .resolvingSymlinksInPath().path
    }

    /// True when `pid` is alive and is either the recorded executable or a
    /// process named `mouse-keeper` (so reinstalling the binary does not make
    /// an already-running daemon impossible to stop).
    public static func ownsProcess(_ pid: pid_t, recordedExecutable: String) -> Bool {
        guard isAlive(pid) else { return false }
        guard let actual = executablePath(of: pid) else { return true }
        let actualURL = URL(fileURLWithPath: actual).resolvingSymlinksInPath()
        let recordedURL = URL(fileURLWithPath: recordedExecutable).resolvingSymlinksInPath()
        if actualURL.path == recordedURL.path { return true }
        return actualURL.lastPathComponent == "mouse-keeper"
            && recordedURL.lastPathComponent == "mouse-keeper"
    }

    /// Spawns the daemon in a new session (`POSIX_SPAWN_SETSID`), detached from
    /// the terminal, with stdin on /dev/null and stdout/stderr appended to the
    /// log file. It keeps running after the CLI exits.
    public static func spawnDetached(
        executable: String,
        arguments: [String],
        logPath: String
    ) throws -> pid_t {
        var attributes: posix_spawnattr_t?
        guard posix_spawnattr_init(&attributes) == 0 else {
            throw ProcessError.setup("posix_spawnattr_init")
        }
        defer { posix_spawnattr_destroy(&attributes) }

        let spawnFlags = Int16(POSIX_SPAWN_SETSID)
        guard posix_spawnattr_setflags(&attributes, spawnFlags) == 0 else {
            throw ProcessError.setup("posix_spawnattr_setflags")
        }

        var actions: posix_spawn_file_actions_t?
        guard posix_spawn_file_actions_init(&actions) == 0 else {
            throw ProcessError.setup("posix_spawn_file_actions_init")
        }
        defer { posix_spawn_file_actions_destroy(&actions) }

        posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, "/dev/null", O_RDONLY, 0)
        let outputFlags = O_WRONLY | O_CREAT | O_APPEND
        posix_spawn_file_actions_addopen(&actions, STDOUT_FILENO, logPath, outputFlags, 0o644)
        posix_spawn_file_actions_addopen(&actions, STDERR_FILENO, logPath, outputFlags, 0o644)

        var argv: [UnsafeMutablePointer<CChar>?] = ([executable] + arguments).map { strdup($0) }
        argv.append(nil)
        defer {
            for pointer in argv where pointer != nil {
                free(pointer)
            }
        }

        var pid: pid_t = 0
        let result = argv.withUnsafeMutableBufferPointer { buffer in
            posix_spawn(
                &pid,
                executable,
                &actions,
                &attributes,
                buffer.baseAddress,
                environ
            )
        }
        guard result == 0 else {
            throw ProcessError.spawn(result)
        }
        return pid
    }

    /// Sends SIGTERM and waits; escalates to SIGKILL. Returns true once the
    /// process is gone.
    public static func terminate(pid: pid_t, timeout: TimeInterval = 3) -> Bool {
        guard isAlive(pid) else { return true }
        if kill(pid, SIGTERM) != 0 && !isAlive(pid) { return true }

        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if !isAlive(pid) { return true }
            usleep(100_000)
        }

        _ = kill(pid, SIGKILL)
        let killDeadline = Date().addingTimeInterval(1)
        while Date() < killDeadline {
            if !isAlive(pid) { return true }
            usleep(100_000)
        }
        return !isAlive(pid)
    }

    /// Kills processes whose command line matches `executablePath`. Used to
    /// stop the menu bar app during uninstall. Falls back to SIGKILL.
    public static func terminateProcesses(matchingExecutable executablePath: String) {
        runTool("/usr/bin/pkill", ["-f", executablePath])
        usleep(400_000)
        runTool("/usr/bin/pkill", ["-9", "-f", executablePath])
    }

    private static func runTool(_ path: String, _ arguments: [String]) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try? process.run()
        process.waitUntilExit()
    }
}
