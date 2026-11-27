import Darwin
import Foundation
import MouseKeeperCore

public enum CLI {
    public static let version = "0.0.1"
    private static let binaryName = "mouse-keeper"

    public static func run(arguments: [String]) -> Int32 {
        guard let command = arguments.first else {
            printHelp()
            return 0
        }
        let rest = Array(arguments.dropFirst())

        switch command {
        case "start":
            return start(rest)
        case "stop":
            return stop()
        case "uninstall":
            return uninstall(rest)
        case "restart":
            return restart(rest)
        case "status":
            return status(json: rest.contains("--json"))
        case "run":
            return runForeground(rest)
        case "permission":
            return permission()
        case "doctor":
            return doctor()
        case "version", "--version", "-v":
            print("mouse-keeper \(version)")
            return 0
        case "help", "--help", "-h":
            printHelp()
            return 0
        default:
            fail("unknown command: \(command)")
            printHelp(toStandardError: true)
            return 2
        }
    }

    // MARK: - Commands

    private static func start(_ arguments: [String]) -> Int32 {
        let options: ParsedOptions
        do {
            options = try parseConfig(arguments)
        } catch {
            fail(String(describing: error))
            return 2
        }
        if options.showHelp {
            printHelp()
            return 0
        }

        if DaemonLock.isHeld() {
            if let record = PidFile.read() {
                print("mouse-keeper is already running (pid \(record.pid))")
            } else {
                print("mouse-keeper is already running")
            }
            return 0
        }

        // Remove leftovers from a daemon that was killed with SIGKILL or whose
        // pid file predates the lock.
        PidFile.remove()
        RuntimeStateFile.remove()

        do {
            try AppPaths.ensureStateDirectory()
        } catch {
            fail("cannot create state directory: \(error)")
            return 1
        }

        let config = options.config
        let executable = ProcessUtils.currentExecutablePath()
        let daemonArguments = [
            "run",
            "--idle", formatNumber(config.idleThreshold),
            "--distance", formatNumber(config.distance),
        ]

        let pid: pid_t
        do {
            pid = try ProcessUtils.spawnDetached(
                executable: executable,
                arguments: daemonArguments,
                logPath: AppPaths.logFile.path
            )
        } catch {
            fail("cannot start daemon: \(error)")
            return 1
        }

        var record: DaemonRecord?
        for _ in 0..<50 {
            usleep(100_000)
            if let current = PidFile.read(), current.pid == pid {
                record = current
                break
            }
            if !ProcessUtils.isAlive(pid) { break }
        }

        guard let record, ProcessUtils.isAlive(pid) else {
            fail("daemon failed to start; recent log output:")
            printLogTail()
            return 1
        }

        print("mouse-keeper started (pid \(record.pid))")
        print("  idle threshold: \(humanDuration(record.idleThreshold))")
        print("  nudge distance: \(formatNumber(record.distance)) pt")
        print("  log: \(AppPaths.logFile.path)")

        let trusted = RuntimeStateFile.read()?.accessibilityTrusted
            ?? Mouse.accessibilityTrusted()
        if !trusted {
            print("")
            print("note: Accessibility access is not granted. The cursor will still move,")
            print("      but macOS may not treat it as user activity. To grant it, run:")
            print("        mouse-keeper permission")
        }
        return 0
    }

    private static func stop(quiet: Bool = false) -> Int32 {
        var targetPid: pid_t?
        var removedStaleState = false

        if let record = PidFile.read() {
            if ProcessUtils.isAlive(record.pid),
               ProcessUtils.ownsProcess(record.pid, recordedExecutable: record.executable)
            {
                targetPid = record.pid
            } else {
                removedStaleState = true
            }
        }

        // Fall back to the pid written into the flock file, so a missing or
        // corrupt daemon.json cannot leave an unstoppable daemon behind.
        if targetPid == nil,
           DaemonLock.isHeld(),
           let lockPid = DaemonLock.recordedPid(),
           ProcessUtils.isAlive(lockPid),
           let executable = ProcessUtils.executablePath(of: lockPid),
           URL(fileURLWithPath: executable).lastPathComponent == binaryName
        {
            targetPid = lockPid
        }

        guard let pid = targetPid else {
            if DaemonLock.isHeld() {
                if !quiet {
                    fail("a daemon holds \(AppPaths.lockFile.path) but its pid could not be determined")
                }
                return 1
            }
            PidFile.remove()
            RuntimeStateFile.remove()
            if !quiet {
                print(removedStaleState
                    ? "mouse-keeper is not running (removed stale state)"
                    : "mouse-keeper is not running")
            }
            return 0
        }

        let stopped = ProcessUtils.terminate(pid: pid)
        PidFile.remove()
        RuntimeStateFile.remove()

        if stopped {
            if !quiet {
                print("mouse-keeper stopped (pid \(pid))")
            }
            return 0
        }
        if !quiet {
            fail("could not stop pid \(pid)")
        }
        return 1
    }

    private static func uninstall(_ arguments: [String]) -> Int32 {
        let knownOptions: Set<String> = ["--yes", "-y", "--keep-state"]
        for argument in arguments where !knownOptions.contains(argument) {
            fail("unknown option: \(argument)")
            return 2
        }

        let assumeYes = arguments.contains("--yes") || arguments.contains("-y")
        let keepState = arguments.contains("--keep-state")

        let current = ProcessUtils.currentExecutablePath()
        let recorded = readInstallManifest() ?? current
        let recordedURL = URL(fileURLWithPath: recorded).resolvingSymlinksInPath()

        // Never delete a development build from .build/. Only a normal
        // installed binary (recorded by install.sh) is removed.
        let removableBinary: String?
        if recordedURL.lastPathComponent == binaryName,
           !recordedURL.path.contains("/.build/")
        {
            removableBinary = recordedURL.path
        } else {
            removableBinary = nil
        }

        if !assumeYes {
            guard isatty(STDIN_FILENO) == 1 else {
                fail("refusing to uninstall non-interactively; re-run with --yes")
                return 1
            }
            print("This will:")
            print("  stop the mouse-keeper daemon")
            if let removableBinary {
                print("  remove \(removableBinary)")
            } else {
                print("  leave \(current) in place (development build)")
            }
            print(keepState
                ? "  keep runtime state and logs"
                : "  remove \(AppPaths.stateDirectory.path)")
            print("Continue? [y/N] ", terminator: "")
            let answer = readLine()?.trimmingCharacters(in: .whitespaces).lowercased()
            guard answer == "y" || answer == "yes" else {
                print("aborted")
                return 1
            }
        }

        guard stop(quiet: true) == 0 else {
            fail("the daemon could not be stopped; nothing was removed")
            return 1
        }

        if let removableBinary {
            if FileManager.default.fileExists(atPath: removableBinary) {
                do {
                    try FileManager.default.removeItem(atPath: removableBinary)
                    print("removed \(removableBinary)")
                } catch {
                    fail("could not remove \(removableBinary): \(error)")
                    return 1
                }
            }
        } else {
            print("left \(current) in place (development build)")
        }

        if keepState {
            try? FileManager.default.removeItem(at: AppPaths.installManifest)
            print("kept state in \(AppPaths.stateDirectory.path)")
        } else if FileManager.default.fileExists(atPath: AppPaths.stateDirectory.path) {
            do {
                try FileManager.default.removeItem(at: AppPaths.stateDirectory)
                print("removed \(AppPaths.stateDirectory.path)")
            } catch {
                fail("could not remove state directory: \(error)")
                return 1
            }
        }

        print("mouse-keeper uninstalled")
        print("")
        print("macOS keeps the Accessibility permission until you remove it manually:")
        print("  System Settings → Privacy & Security → Accessibility → remove mouse-keeper")
        return 0
    }

    private static func readInstallManifest() -> String? {
        guard let data = try? Data(contentsOf: AppPaths.installManifest),
              let path = String(data: data, encoding: .utf8)?
                  .trimmingCharacters(in: .whitespacesAndNewlines),
              !path.isEmpty
        else {
            return nil
        }
        return path
    }

    private static func restart(_ arguments: [String]) -> Int32 {
        let stopResult = stop()
        guard stopResult == 0 else { return stopResult }
        return start(arguments)
    }

    private static func status(json: Bool) -> Int32 {
        let record = PidFile.read()
        let state = RuntimeStateFile.read()
        let lockHeld = DaemonLock.isHeld()
        let alive = record.map {
            ProcessUtils.isAlive($0.pid)
                && ProcessUtils.ownsProcess($0.pid, recordedExecutable: $0.executable)
        } ?? false
        let running = alive || lockHeld

        let report = StatusReport(
            running: running,
            pid: running ? record?.pid : nil,
            executable: running ? record?.executable : nil,
            startedAt: running ? (record?.startedAt ?? state?.startedAt) : nil,
            uptimeSeconds: running
                ? (record?.startedAt ?? state?.startedAt)
                    .map { Date().timeIntervalSince($0) }
                : nil,
            idleThreshold: running
                ? (record?.idleThreshold ?? state?.idleThreshold)
                : nil,
            distance: running ? (record?.distance ?? state?.distance) : nil,
            lastActivityAt: running ? state?.lastActivityAt : nil,
            lastNudgeAt: running ? state?.lastNudgeAt : nil,
            nudgeCount: running ? state?.nudgeCount : nil,
            accessibilityTrusted: state?.accessibilityTrusted
                ?? Mouse.accessibilityTrusted(),
            note: running ? state?.note : nil,
            logFile: AppPaths.logFile.path,
            stateDirectory: AppPaths.stateDirectory.path
        )

        if json {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            if let data = try? encoder.encode(report),
               let text = String(data: data, encoding: .utf8) {
                print(text)
            }
            return running ? 0 : 3
        }

        if running {
            let pidSuffix = report.pid.map { " (pid \($0))" } ?? ""
            print("mouse-keeper is running\(pidSuffix)")
            if let executable = report.executable {
                print("  executable: \(executable)")
            }
            if let uptime = report.uptimeSeconds {
                print("  uptime: \(humanDuration(uptime))")
            }
            if let threshold = report.idleThreshold {
                print("  idle threshold: \(humanDuration(threshold))")
            }
            if let distance = report.distance {
                print("  nudge distance: \(formatNumber(distance)) pt")
            }
            if let lastActivity = report.lastActivityAt {
                print("  last activity: \(humanAgo(lastActivity))")
            }
            if let lastNudge = report.lastNudgeAt {
                print("  last nudge: \(humanAgo(lastNudge))")
            } else {
                print("  last nudge: never")
            }
            if let count = report.nudgeCount {
                print("  nudges: \(count)")
            }
            if let trusted = report.accessibilityTrusted {
                print("  accessibility: \(trusted ? "granted" : "not granted")")
            }
            if let note = report.note {
                print("  note: \(note)")
            }
            print("  log: \(report.logFile)")
            return 0
        }

        print("mouse-keeper is not running")
        return 3
    }

    private static func runForeground(_ arguments: [String]) -> Int32 {
        let options: ParsedOptions
        do {
            options = try parseConfig(arguments)
        } catch {
            fail(String(describing: error))
            return 2
        }
        if options.showHelp {
            printHelp()
            return 0
        }
        return Daemon(config: options.config).run()
    }

    private static func permission() -> Int32 {
        if Mouse.accessibilityTrusted() {
            print("Accessibility access: granted")
            return 0
        }

        print("Accessibility access: not granted")
        _ = Mouse.requestAccessibility()
        print("")
        print("If macOS did not show a prompt, open:")
        print("  System Settings → Privacy & Security → Accessibility")
        print("and enable the terminal app you started this command from, or add:")
        print("  \(ProcessUtils.currentExecutablePath())")
        print("")
        print("Then restart the daemon: mouse-keeper restart")
        return 0
    }

    private static func doctor() -> Int32 {
        let record = PidFile.read()
        let running = DaemonLock.isHeld()
            || (record.map { ProcessUtils.isAlive($0.pid) } ?? false)

        print("mouse-keeper \(version)")
        print("  binary: \(ProcessUtils.currentExecutablePath())")
        if let installed = readInstallManifest() {
            print("  installed binary: \(installed)")
        }
        print("  state dir: \(AppPaths.stateDirectory.path)")
        print("  log: \(AppPaths.logFile.path)")
        if running, let record {
            print("  daemon: running (pid \(record.pid))")
        } else if running {
            print("  daemon: running")
        } else {
            print("  daemon: not running")
        }
        print("  lock held: \(DaemonLock.isHeld() ? "yes" : "no")")
        print("  accessibility: \(Mouse.accessibilityTrusted() ? "granted" : "not granted")")
        print("  screen locked: \(Mouse.screenLocked() ? "yes" : "no")")
        return 0
    }

    // MARK: - Options

    private struct ParsedOptions {
        var config = DaemonConfig()
        var showHelp = false
    }

    private enum OptionError: Error, CustomStringConvertible {
        case message(String)

        var description: String {
            switch self {
            case .message(let text): return text
            }
        }
    }

    private static func parseConfig(_ arguments: [String]) throws -> ParsedOptions {
        var options = ParsedOptions()
        var index = 0

        while index < arguments.count {
            let argument = arguments[index]

            switch argument {
            case "--idle":
                index += 1
                guard index < arguments.count else {
                    throw OptionError.message("--idle requires a value (e.g. 3m or 180)")
                }
                try applyIdle(arguments[index], to: &options)
            case "--distance":
                index += 1
                guard index < arguments.count else {
                    throw OptionError.message("--distance requires a value in points (e.g. 1)")
                }
                try applyDistance(arguments[index], to: &options)
            case "-h", "--help":
                options.showHelp = true
            default:
                if argument.hasPrefix("--idle=") {
                    try applyIdle(String(argument.dropFirst("--idle=".count)), to: &options)
                } else if argument.hasPrefix("--distance=") {
                    try applyDistance(
                        String(argument.dropFirst("--distance=".count)),
                        to: &options
                    )
                } else {
                    throw OptionError.message("unknown option: \(argument)")
                }
            }

            index += 1
        }
        return options
    }

    private static func applyIdle(_ raw: String, to options: inout ParsedOptions) throws {
        guard let seconds = DurationParser.parse(raw), seconds >= 1, seconds <= 86400 else {
            throw OptionError.message(
                "invalid --idle value '\(raw)'; use seconds or a suffix like 30s, 3m, 1h"
            )
        }
        options.config = DaemonConfig(
            idleThreshold: seconds,
            distance: options.config.distance
        )
    }

    private static func applyDistance(_ raw: String, to options: inout ParsedOptions) throws {
        guard let distance = Double(raw), distance >= 1, distance <= 100 else {
            throw OptionError.message("invalid --distance value '\(raw)'; use 1...100 points")
        }
        options.config = DaemonConfig(
            idleThreshold: options.config.idleThreshold,
            distance: distance
        )
    }

    // MARK: - Output helpers

    private struct StatusReport: Codable {
        var running: Bool
        var pid: Int32?
        var executable: String?
        var startedAt: Date?
        var uptimeSeconds: Double?
        var idleThreshold: TimeInterval?
        var distance: Double?
        var lastActivityAt: Date?
        var lastNudgeAt: Date?
        var nudgeCount: Int?
        var accessibilityTrusted: Bool?
        var note: String?
        var logFile: String
        var stateDirectory: String
    }

    private static func printHelp(toStandardError: Bool = false) {
        let text = """
        mouse-keeper \(version) — nudge the cursor when the mouse has been idle

        Usage:
          mouse-keeper start [--idle <duration>] [--distance <points>]
          mouse-keeper stop
          mouse-keeper restart [--idle <duration>] [--distance <points>]
          mouse-keeper status [--json]
          mouse-keeper uninstall [--yes] [--keep-state]
          mouse-keeper permission
          mouse-keeper doctor
          mouse-keeper run [--idle <duration>] [--distance <points>]
          mouse-keeper version

        Commands:
          start       Start the background daemon (no-op if already running)
          stop        Stop the daemon
          restart     Stop, then start with the given options
          status      Show daemon state; --json for machine-readable output
          uninstall   Stop the daemon, remove the installed binary and state
          permission  Request macOS Accessibility access (recommended)
          doctor      Print paths and permission diagnostics
          run         Run the daemon in the foreground (debugging)

        Options:
          --idle <duration>     Idle time before nudging. Default: 3m.
                                Accepts 180, 30s, 3m, 1h.
          --distance <points>   Nudge distance. Default: 1 (smallest useful).
        """
        if toStandardError {
            FileHandle.standardError.write(Data((text + "\n").utf8))
        } else {
            print(text)
        }
    }

    private static func printLogTail() {
        guard let data = try? Data(contentsOf: AppPaths.logFile),
              let text = String(data: data.suffix(64 * 1024), encoding: .utf8)
        else {
            return
        }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: true)
        for line in lines.suffix(15) {
            FileHandle.standardError.write(Data("  \(line)\n".utf8))
        }
    }

    private static func fail(_ message: String) {
        FileHandle.standardError.write(Data("error: \(message)\n".utf8))
    }

    private static func formatNumber(_ value: Double) -> String {
        if value == value.rounded() {
            return String(Int(value))
        }
        return String(value)
    }

    private static func humanDuration(_ seconds: TimeInterval) -> String {
        let total = Int(max(0, seconds).rounded())
        if total < 60 { return "\(total)s" }

        let minutes = total / 60
        let remainderSeconds = total % 60
        if minutes < 60 {
            return remainderSeconds == 0
                ? "\(minutes)m"
                : "\(minutes)m \(remainderSeconds)s"
        }

        let hours = minutes / 60
        let remainderMinutes = minutes % 60
        return remainderMinutes == 0
            ? "\(hours)h"
            : "\(hours)h \(remainderMinutes)m"
    }

    private static func humanAgo(_ date: Date) -> String {
        let seconds = Date().timeIntervalSince(date)
        if seconds < 1 { return "just now" }
        return "\(humanDuration(seconds)) ago"
    }
}
