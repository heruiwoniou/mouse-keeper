import CoreGraphics
import Darwin
import Foundation

public struct DaemonConfig: Codable, Sendable, Equatable {
    public static let minIdleThreshold: TimeInterval = 1
    public static let maxIdleThreshold: TimeInterval = 86_400
    public static let minDistance: Double = 1
    public static let maxDistance: Double = 100

    public var idleThreshold: TimeInterval
    public var distance: Double
    public var quietHours: QuietHours?
    public var pollInterval: TimeInterval

    public init(
        idleThreshold: TimeInterval = 180,
        distance: Double = 1,
        quietHours: QuietHours? = nil
    ) {
        self.idleThreshold = idleThreshold
        self.distance = distance
        self.quietHours = quietHours
        // Half a second by default; shortened automatically for tiny test
        // thresholds so short-lived runs still behave predictably.
        self.pollInterval = min(0.5, max(0.05, idleThreshold / 10))
    }

    public var isValid: Bool {
        (Self.minIdleThreshold...Self.maxIdleThreshold).contains(idleThreshold)
            && (Self.minDistance...Self.maxDistance).contains(distance)
            && (quietHours.map { $0.start != $0.end } ?? true)
    }
}

/// `sig_atomic_t` written only from a signal handler.
private nonisolated(unsafe) var stopRequested: sig_atomic_t = 0

private func handleSignal(_: Int32) {
    stopRequested = 1
}

public final class Daemon {
    public let config: DaemonConfig

    private var lock: DaemonLock?
    private var startedAt = Date()
    private var tracker: IdleTracker
    private var nudgeCount = 0
    private var lastNudgeAt: Date?
    private var note: String?
    private var lastTickWall = Date()
    private var lastTickUptime = ProcessInfo.processInfo.systemUptime
    private var wasQuiet = false

    public init(config: DaemonConfig) {
        self.config = config
        self.tracker = IdleTracker(
            threshold: config.idleThreshold,
            now: ProcessInfo.processInfo.systemUptime,
            position: Mouse.location() ?? .zero
        )
    }

    public func run() -> Int32 {
        stopRequested = 0

        guard let lock = DaemonLock() else {
            Log.info("mouse-keeper is already running; not starting a second daemon")
            return 1
        }
        self.lock = lock

        do {
            try AppPaths.ensureStateDirectory()
        } catch {
            Log.info("cannot create state directory: \(error)")
            return 1
        }

        let now = ProcessInfo.processInfo.systemUptime
        startedAt = Date()
        lastTickWall = startedAt
        lastTickUptime = now
        wasQuiet = config.quietHours?.isActive(at: startedAt) ?? false
        if wasQuiet {
            note = "quiet hours"
        }
        tracker = IdleTracker(
            threshold: config.idleThreshold,
            now: now,
            position: Mouse.location() ?? .zero
        )

        let record = DaemonRecord(
            pid: getpid(),
            executable: ProcessUtils.currentExecutablePath(),
            startedAt: startedAt,
            idleThreshold: config.idleThreshold,
            distance: config.distance,
            pollInterval: config.pollInterval,
            quietHours: config.quietHours
        )
        do {
            try PidFile.write(record)
        } catch {
            Log.info("cannot write pid file: \(error)")
            return 1
        }

        installSignalHandlers()

        let trusted = Mouse.accessibilityTrusted()
        let quietDescription = config.quietHours.map {
            " quiet=\($0.text)\($0.isOvernight ? " (overnight)" : "")"
        } ?? ""
        Log.info(
            "started pid=\(getpid()) idle=\(format(config.idleThreshold))s "
                + "distance=\(format(config.distance))pt poll=\(format(config.pollInterval))s"
                + quietDescription
                + " accessibility=\(trusted ? "granted" : "not-granted")"
        )
        if !trusted {
            Log.info(
                "accessibility not granted: cursor moves via warp, "
                    + "but macOS may not count it as user activity"
            )
        }

        var lastStateWrite = -Double.infinity
        writeState(now: now)

        while stopRequested == 0 {
            let wall = Date()
            let tick = ProcessInfo.processInfo.systemUptime
            let position = Mouse.location()

            // `systemUptime` stops while the machine is asleep. A wall-clock
            // jump that the monotonic clock did not see means we just woke up;
            // start a fresh idle interval instead of nudging immediately.
            let wallDelta = wall.timeIntervalSince(lastTickWall)
            let uptimeDelta = tick - lastTickUptime
            if wallDelta - uptimeDelta > 5 {
                if let position {
                    tracker.reset(position: position, now: tick)
                }
                Log.info("woke from sleep; idle timer restarted")
                writeState(now: tick)
                lastStateWrite = tick
            }
            lastTickWall = wall
            lastTickUptime = tick

            let previousNote = note
            let quiet = config.quietHours?.isActive(at: wall) ?? false

            if quiet {
                if !wasQuiet {
                    Log.info("quiet hours started: \(config.quietHours?.text ?? "")")
                    lastStateWrite = tick
                }
                note = "quiet hours"
                if let position {
                    tracker.reset(position: position, now: tick)
                }
                wasQuiet = true
            } else if wasQuiet {
                // The window just ended. Start a full idle interval from now,
                // so the first nudge is one threshold after the window end.
                wasQuiet = false
                note = nil
                if let position {
                    tracker.reset(position: position, now: tick)
                }
                Log.info("quiet hours ended; idle timer restarted")
                writeState(now: tick)
                lastStateWrite = tick
            } else if Mouse.screenLocked() {
                note = "screen locked"
                if let position {
                    tracker.reset(position: position, now: tick)
                }
            } else if Mouse.displayAsleep() {
                note = "display asleep"
                if let position {
                    tracker.reset(position: position, now: tick)
                }
            } else {
                note = nil
                if let position {
                    let due = tracker.observe(position: position, now: tick)
                    if due {
                        performNudgeTick(position: position, now: tick)
                        lastStateWrite = ProcessInfo.processInfo.systemUptime
                    }
                }
            }

            if note != previousNote {
                writeState(now: tick)
                lastStateWrite = tick
            }

            if tick - lastStateWrite >= 10 {
                writeState(now: tick)
                lastStateWrite = tick
            }

            usleep(UInt32(config.pollInterval * 1_000_000))
        }

        cleanup()
        Log.info("stopped pid=\(getpid()) nudges=\(nudgeCount)")
        return 0
    }

    private func performNudgeTick(position: CGPoint, now: TimeInterval) {
        if Mouse.screenLocked() {
            note = "screen locked"
            tracker.didNudge(position: position, now: now)
            writeState(now: now)
            return
        }

        if Mouse.displayAsleep() {
            note = "display asleep"
            tracker.didNudge(position: position, now: now)
            writeState(now: now)
            return
        }

        if Mouse.buttonsPressed() {
            note = "mouse button held"
            tracker.didNudge(position: position, now: now)
            writeState(now: now)
            return
        }

        note = nil
        let result = Mouse.nudge(distance: CGFloat(config.distance))
        let after = ProcessInfo.processInfo.systemUptime
        tracker.didNudge(position: result.after, now: after)

        if result.moved {
            nudgeCount += 1
            lastNudgeAt = Date()
            Log.info(
                "nudged at (\(format(result.before.x)), \(format(result.before.y))) "
                    + "by \(format(config.distance))pt, restored; "
                    + "activity-event=\(result.activityPosted)"
            )
        } else {
            Log.info("idle threshold reached, but the cursor could not be moved")
        }

        writeState(now: after)
    }

    private func writeState(now: TimeInterval) {
        let idle = tracker.idleDuration(now: now)
        let wall = Date()
        let quietActive = config.quietHours?.isActive(at: wall) ?? false
        let state = RuntimeState(
            pid: getpid(),
            startedAt: startedAt,
            updatedAt: wall,
            idleThreshold: config.idleThreshold,
            distance: config.distance,
            lastActivityAt: wall.addingTimeInterval(-idle),
            lastNudgeAt: lastNudgeAt,
            nudgeCount: nudgeCount,
            accessibilityTrusted: Mouse.accessibilityTrusted(),
            note: note,
            quietHours: config.quietHours,
            quietActive: quietActive,
            quietEndsAt: quietActive
                ? config.quietHours?.endDate(after: wall)
                : nil
        )
        do {
            try RuntimeStateFile.write(state)
        } catch {
            Log.info("cannot write state file: \(error)")
        }
    }

    private func cleanup() {
        PidFile.remove()
        RuntimeStateFile.remove()
        lock = nil
    }

    private func installSignalHandlers() {
        signal(SIGTERM, handleSignal)
        signal(SIGINT, handleSignal)
        signal(SIGHUP, SIG_IGN)
    }

    private func format(_ value: Double) -> String {
        value == value.rounded() ? String(Int(value)) : String(format: "%.1f", value)
    }
}
