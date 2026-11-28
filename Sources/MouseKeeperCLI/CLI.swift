import Darwin
import Foundation
import MouseKeeperCore

public enum CLI {
    public static let version = "0.4.0"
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
        case "config":
            return configCommand(rest)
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

        if isDaemonRunning() {
            if options.didOverride {
                print("mouse-keeper is already running; apply changes with:")
                print("  mouse-keeper config set --idle <duration> [--distance <points>] [--quiet <start-end>]")
                print("  mouse-keeper restart [--idle <duration>] [--distance <points>] [--quiet <start-end>]")
            } else if let record = PidFile.read() {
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
            // Pass "off" explicitly: the daemon otherwise loads the previous
            // config.json, which would defeat `start --quiet off`.
            "--quiet", config.quietHours?.text ?? "off",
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

        do {
            try ConfigStore.save(config)
        } catch {
            fail("warning: daemon started, but settings could not be saved: \(error)")
        }

        print("mouse-keeper started (pid \(record.pid))")
        print("  idle threshold: \(humanDuration(record.idleThreshold))")
        print("  nudge distance: \(formatNumber(record.distance)) pt")
        if let quietHours = record.quietHours {
            print("  quiet hours: \(quietHours.displayText)"
                + (quietHours.isOvernight ? " (overnight)" : ""))
        }
        print("  log: \(AppPaths.logFile.path)")

        let daemonTrusted = RuntimeStateFile.read()?.accessibilityTrusted
        let trusted = Mouse.accessibilityTrusted() || (daemonTrusted ?? false)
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
        let installedApp = readInstalledApp()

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
            if let installedApp {
                print("  stop and remove the menu bar app \(installedApp)")
            }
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

        guard removeInstalledApp() else { return 1 }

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

    private static func readInstalledApp() -> String? {
        guard let data = try? Data(contentsOf: AppPaths.installAppManifest),
              let path = String(data: data, encoding: .utf8)?
                  .trimmingCharacters(in: .whitespacesAndNewlines),
              !path.isEmpty
        else {
            return nil
        }
        return path
    }

    /// Stops and removes the menu bar app recorded by install.sh. The app is a
    /// separate process that only shells out to this CLI, so it must be stopped
    /// before its bundle is deleted.
    private static func removeInstalledApp() -> Bool {
        guard let appPath = readInstalledApp() else { return true }
        let appURL = URL(fileURLWithPath: appPath)

        guard appURL.pathExtension == "app",
              ["Mouse Keeper.app", "mouse-keeper.app"]
                  .contains(appURL.lastPathComponent)
        else {
            try? FileManager.default.removeItem(at: AppPaths.installAppManifest)
            return true
        }

        let executable = appURL
            .appendingPathComponent("Contents/MacOS/mouse-keeper-bar").path
        ProcessUtils.terminateProcesses(matchingExecutable: executable)

        if FileManager.default.fileExists(atPath: appURL.path) {
            do {
                try FileManager.default.removeItem(at: appURL)
                print("removed \(appPath)")
            } catch {
                fail("could not remove \(appPath): \(error)")
                return false
            }
        }
        try? FileManager.default.removeItem(at: AppPaths.installAppManifest)
        return true
    }

    private static func restart(_ arguments: [String]) -> Int32 {
        let stopResult = stop()
        guard stopResult == 0 else { return stopResult }
        return start(arguments)
    }

    private static func isDaemonRunning() -> Bool {
        if DaemonLock.isHeld() { return true }
        guard let record = PidFile.read() else { return false }
        return ProcessUtils.isAlive(record.pid)
            && ProcessUtils.ownsProcess(record.pid, recordedExecutable: record.executable)
    }

    // MARK: - Config

    private static func configCommand(_ arguments: [String]) -> Int32 {
        if arguments.contains("--help") || arguments.contains("-h") {
            printConfigHelp()
            return 0
        }

        if arguments.isEmpty || arguments == ["--json"] {
            return showConfig(json: arguments.contains("--json"))
        }

        guard arguments.first == "set" else {
            fail("unknown config option: \(arguments.first ?? "")")
            printConfigHelp(toStandardError: true)
            return 2
        }
        return setConfig(Array(arguments.dropFirst()))
    }

    private static func showConfig(json: Bool) -> Int32 {
        let config = ConfigStore.load() ?? DaemonConfig()

        if json {
            let stored = StoredConfig(
                idleThreshold: config.idleThreshold,
                distance: config.distance,
                quietHours: config.quietHours
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            if let data = try? encoder.encode(stored),
               let text = String(data: data, encoding: .utf8)
            {
                print(text)
            }
            return 0
        }

        print("idle threshold: \(humanDuration(config.idleThreshold))")
        print("nudge distance: \(formatNumber(config.distance)) pt")
        if let quietHours = config.quietHours {
            print("quiet hours: \(quietHours.displayText)"
                + (quietHours.isOvernight ? " (overnight)" : ""))
        } else {
            print("quiet hours: off")
        }
        print("config file: \(AppPaths.configFile.path)")
        return 0
    }

    private static func setConfig(_ arguments: [String]) -> Int32 {
        let stored = ConfigStore.load() ?? DaemonConfig()
        let options: ParsedOptions
        do {
            options = try parseConfig(arguments, base: stored)
        } catch {
            fail(String(describing: error))
            return 2
        }
        if options.showHelp {
            printConfigHelp()
            return 0
        }
        guard options.didOverride else {
            fail("config set requires --idle, --distance, and/or --quiet")
            return 2
        }

        do {
            try ConfigStore.save(options.config)
        } catch {
            fail("could not save settings: \(error)")
            return 1
        }

        print(
            "settings saved: idle \(humanDuration(options.config.idleThreshold)), "
                + "distance \(formatNumber(options.config.distance)) pt, "
                + "quiet \(options.config.quietHours?.displayText ?? "off")"
        )
        print("  file: \(AppPaths.configFile.path)")

        guard isDaemonRunning() else {
            print("  daemon is not running; changes apply on next start")
            return 0
        }

        guard stop(quiet: true) == 0 else {
            fail("settings were saved, but the running daemon could not be restarted")
            return 1
        }

        print("  restarting daemon to apply settings")
        return start([])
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

        // Persisted settings are the source of truth for the UI, even while the
        // daemon is stopped. Fall back to the running record for installs that
        // predate config.json.
        let configured = ConfigStore.load()
            ?? record.map {
                DaemonConfig(
                    idleThreshold: $0.idleThreshold,
                    distance: $0.distance,
                    quietHours: $0.quietHours
                )
            }
            ?? state.map {
                DaemonConfig(
                    idleThreshold: $0.idleThreshold,
                    distance: $0.distance,
                    quietHours: $0.quietHours
                )
            }
            ?? DaemonConfig()

        let now = Date()
        let quietActive = running
            ? (configured.quietHours?.isActive(at: now) ?? false)
            : nil
        let quietEndsAt = quietActive == true
            ? configured.quietHours?.endDate(after: now)
            : nil

        let idleSeconds: Double?
        if running, let lastActivity = state?.lastActivityAt {
            idleSeconds = max(0, Date().timeIntervalSince(lastActivity))
        } else {
            idleSeconds = nil
        }

        // The daemon records the permission state it observed. A daemon started
        // before the user granted Accessibility keeps reporting false until it
        // is restarted, so also ask the current CLI process, which is fresh on
        // every status call. The app combines both values.
        let currentAccessibility = Mouse.accessibilityTrusted()
        let daemonAccessibility = state?.accessibilityTrusted

        let report = StatusReport(
            schemaVersion: 1,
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
            config: ConfigSnapshot(
                idleThreshold: configured.idleThreshold,
                distance: configured.distance,
                quietHours: configured.quietHours
            ),
            quietHours: configured.quietHours,
            quietActive: quietActive,
            quietEndsAt: quietEndsAt,
            idleSeconds: idleSeconds,
            lastActivityAt: running ? state?.lastActivityAt : nil,
            lastNudgeAt: running ? state?.lastNudgeAt : nil,
            nudgeCount: running ? state?.nudgeCount : nil,
            accessibilityTrusted: currentAccessibility,
            daemonAccessibilityTrusted: daemonAccessibility,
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
            if let quietHours = report.quietHours {
                print("  quiet hours: \(quietHours.displayText)"
                    + (quietHours.isOvernight ? " (overnight)" : ""))
                if report.quietActive == true {
                    print("  quiet: active until \(quietHours.end.text)")
                }
            } else {
                print("  quiet hours: off")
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
            if let daemonTrusted = report.daemonAccessibilityTrusted {
                print(
                    "  daemon accessibility: "
                        + "\(daemonTrusted ? "granted" : "not granted")"
                )
            }
            if let note = report.note {
                print("  note: \(note)")
            }
            print("  log: \(report.logFile)")
            return 0
        }

        print("mouse-keeper is not running")
        print("  configured idle threshold: \(humanDuration(report.config.idleThreshold))")
        print("  configured nudge distance: \(formatNumber(report.config.distance)) pt")
        print("  configured quiet hours: \(report.config.quietHours?.displayText ?? "off")")
        print("  config file: \(AppPaths.configFile.path)")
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
        let running = isDaemonRunning()
        let config = ConfigStore.load() ?? DaemonConfig()

        print("mouse-keeper \(version)")
        print("  binary: \(ProcessUtils.currentExecutablePath())")
        if let installed = readInstallManifest() {
            print("  installed binary: \(installed)")
        }
        if let app = readInstalledApp() {
            print("  installed app: \(app)")
        }
        print("  state dir: \(AppPaths.stateDirectory.path)")
        print("  log: \(AppPaths.logFile.path)")
        print(
            "  config: idle \(humanDuration(config.idleThreshold)), "
                + "distance \(formatNumber(config.distance)) pt, "
                + "quiet \(config.quietHours?.displayText ?? "off")"
        )
        print("  config file: \(AppPaths.configFile.path)")
        if let record, running {
            print("  daemon: running (pid \(record.pid))")
        } else if running {
            print("  daemon: running")
        } else {
            print("  daemon: not running")
        }
        print("  lock held: \(DaemonLock.isHeld() ? "yes" : "no")")
        print("  accessibility: \(Mouse.accessibilityTrusted() ? "granted" : "not granted")")
        if let daemonTrusted = RuntimeStateFile.read()?.accessibilityTrusted {
            print(
                "  daemon accessibility: "
                    + "\(daemonTrusted ? "granted" : "not granted")"
            )
        }
        print("  screen locked: \(Mouse.screenLocked() ? "yes" : "no")")
        print("  display asleep: \(Mouse.displayAsleep() ? "yes" : "no")")
        return 0
    }

    // MARK: - Options

    private struct ParsedOptions {
        var config: DaemonConfig
        var showHelp = false
        var didOverride = false

        init(base: DaemonConfig) {
            self.config = base
        }
    }

    private enum OptionError: Error, CustomStringConvertible {
        case message(String)

        var description: String {
            switch self {
            case .message(let text): return text
            }
        }
    }

    private static func parseConfig(
        _ arguments: [String],
        base: DaemonConfig? = nil
    ) throws -> ParsedOptions {
        var options = ParsedOptions(
            base: base ?? ConfigStore.load() ?? DaemonConfig()
        )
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
            case "--quiet":
                index += 1
                guard index < arguments.count else {
                    throw OptionError.message(
                        "--quiet requires a value like 23:00-07:00 or off"
                    )
                }
                try applyQuiet(arguments[index], to: &options)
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
                } else if argument.hasPrefix("--quiet=") {
                    try applyQuiet(
                        String(argument.dropFirst("--quiet=".count)),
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
        guard let seconds = DurationParser.parse(raw),
              (DaemonConfig.minIdleThreshold...DaemonConfig.maxIdleThreshold).contains(seconds)
        else {
            throw OptionError.message(
                "invalid --idle value '\(raw)'; use seconds or a suffix like 30s, 3m, 1h"
            )
        }
        options.config = DaemonConfig(
            idleThreshold: seconds,
            distance: options.config.distance,
            quietHours: options.config.quietHours
        )
        options.didOverride = true
    }

    private static func applyDistance(_ raw: String, to options: inout ParsedOptions) throws {
        guard let distance = Double(raw),
              (DaemonConfig.minDistance...DaemonConfig.maxDistance).contains(distance)
        else {
            throw OptionError.message("invalid --distance value '\(raw)'; use 1...100 points")
        }
        options.config = DaemonConfig(
            idleThreshold: options.config.idleThreshold,
            distance: distance,
            quietHours: options.config.quietHours
        )
        options.didOverride = true
    }

    private static func applyQuiet(_ raw: String, to options: inout ParsedOptions) throws {
        let quietHours: QuietHours?
        do {
            quietHours = try QuietHours.parse(raw)
        } catch {
            throw OptionError.message(String(describing: error))
        }
        options.config = DaemonConfig(
            idleThreshold: options.config.idleThreshold,
            distance: options.config.distance,
            quietHours: quietHours
        )
        options.didOverride = true
    }

    // MARK: - Output helpers

    private struct ConfigSnapshot: Codable {
        var idleThreshold: TimeInterval
        var distance: Double
        var quietHours: QuietHours?
    }

    private struct StatusReport: Codable {
        var schemaVersion: Int
        var running: Bool
        var pid: Int32?
        var executable: String?
        var startedAt: Date?
        var uptimeSeconds: Double?
        var idleThreshold: TimeInterval?
        var distance: Double?
        var config: ConfigSnapshot
        var quietHours: QuietHours?
        var quietActive: Bool?
        var quietEndsAt: Date?
        var idleSeconds: Double?
        var lastActivityAt: Date?
        var lastNudgeAt: Date?
        var nudgeCount: Int?
        var accessibilityTrusted: Bool?
        var daemonAccessibilityTrusted: Bool?
        var note: String?
        var logFile: String
        var stateDirectory: String
    }

    private static func printHelp(toStandardError: Bool = false) {
        let text = """
        mouse-keeper \(version) — nudge the cursor when the mouse has been idle

        Usage:
          mouse-keeper start [--idle <duration>] [--distance <points>] [--quiet <start-end>]
          mouse-keeper stop
          mouse-keeper restart [--idle <duration>] [--distance <points>] [--quiet <start-end>]
          mouse-keeper config [--json]
          mouse-keeper config set --idle <duration> [--distance <points>] [--quiet <start-end>]
          mouse-keeper status [--json]
          mouse-keeper uninstall [--yes] [--keep-state]
          mouse-keeper permission
          mouse-keeper doctor
          mouse-keeper run [--idle <duration>] [--distance <points>] [--quiet <start-end>]
          mouse-keeper version

        Commands:
          start       Start the background daemon (no-op if already running)
          stop        Stop the daemon
          restart     Stop, then start with the given options
          config      Show saved settings; `config set` updates them live
          status      Show daemon state; --json for machine-readable output
          uninstall   Stop the daemon, remove the installed binary and state
          permission  Request macOS Accessibility access (recommended)
          doctor      Print paths and permission diagnostics
          run         Run the daemon in the foreground (debugging)

        Options:
          --idle <duration>     Idle time before nudging. Default: 3m.
                                Accepts 180, 30s, 3m, 1h.
          --distance <points>   Nudge distance. Default: 1 (smallest useful).
          --quiet <start-end>   Daily window with no nudges, e.g. 23:00-07:00.
                                A start later than the end crosses midnight.
                                Use `--quiet off` to disable it.

        Settings passed to start/restart/config set are saved to config.json.
        """
        if toStandardError {
            FileHandle.standardError.write(Data((text + "\n").utf8))
        } else {
            print(text)
        }
    }

    private static func printConfigHelp(toStandardError: Bool = false) {
        let text = """
        Usage:
          mouse-keeper config [--json]
          mouse-keeper config set --idle <duration> [--distance <points>] [--quiet <start-end>]

        `config set` saves the values to config.json and, if the daemon is
        running, restarts it immediately so the change takes effect.

        Examples:
          mouse-keeper config                        # show saved settings
          mouse-keeper config --json                 # machine-readable
          mouse-keeper config set --idle 5m          # keep the distance
          mouse-keeper config set --idle 3m --distance 1
          mouse-keeper config set --quiet 23:00-07:00
          mouse-keeper config set --quiet off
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
