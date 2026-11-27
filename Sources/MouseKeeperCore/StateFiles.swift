import Foundation

/// Record written by the daemon at startup. It lets `stop`/`status` find the
/// exact process, and guards against signalling an unrelated process that
/// happens to reuse the pid.
public struct DaemonRecord: Codable, Sendable, Equatable {
    public var pid: Int32
    public var executable: String
    public var startedAt: Date
    public var idleThreshold: TimeInterval
    public var distance: Double
    public var pollInterval: TimeInterval
    public var quietHours: QuietHours?

    public init(
        pid: Int32,
        executable: String,
        startedAt: Date,
        idleThreshold: TimeInterval,
        distance: Double,
        pollInterval: TimeInterval,
        quietHours: QuietHours? = nil
    ) {
        self.pid = pid
        self.executable = executable
        self.startedAt = startedAt
        self.idleThreshold = idleThreshold
        self.distance = distance
        self.pollInterval = pollInterval
        self.quietHours = quietHours
    }
}

public enum PidFile {
    public static func write(_ record: DaemonRecord) throws {
        let data = try JSONCoding.encoder.encode(record)
        try AtomicFile.write(data, to: AppPaths.pidFile)
    }

    public static func read() -> DaemonRecord? {
        guard let data = try? Data(contentsOf: AppPaths.pidFile) else {
            return nil
        }
        return try? JSONCoding.decoder.decode(DaemonRecord.self, from: data)
    }

    public static func remove() {
        try? FileManager.default.removeItem(at: AppPaths.pidFile)
    }
}

/// Live counter/status information refreshed by the daemon.
public struct RuntimeState: Codable, Sendable, Equatable {
    public var pid: Int32
    public var startedAt: Date
    public var updatedAt: Date
    public var idleThreshold: TimeInterval
    public var distance: Double
    public var lastActivityAt: Date
    public var lastNudgeAt: Date?
    public var nudgeCount: Int
    public var accessibilityTrusted: Bool
    /// Why a due nudge was skipped, e.g. "screen locked".
    public var note: String?
    public var quietHours: QuietHours?
    public var quietActive: Bool?
    public var quietEndsAt: Date?

    public init(
        pid: Int32,
        startedAt: Date,
        updatedAt: Date,
        idleThreshold: TimeInterval,
        distance: Double,
        lastActivityAt: Date,
        lastNudgeAt: Date?,
        nudgeCount: Int,
        accessibilityTrusted: Bool,
        note: String?,
        quietHours: QuietHours? = nil,
        quietActive: Bool? = nil,
        quietEndsAt: Date? = nil
    ) {
        self.pid = pid
        self.startedAt = startedAt
        self.updatedAt = updatedAt
        self.idleThreshold = idleThreshold
        self.distance = distance
        self.lastActivityAt = lastActivityAt
        self.lastNudgeAt = lastNudgeAt
        self.nudgeCount = nudgeCount
        self.accessibilityTrusted = accessibilityTrusted
        self.note = note
        self.quietHours = quietHours
        self.quietActive = quietActive
        self.quietEndsAt = quietEndsAt
    }
}

public enum RuntimeStateFile {
    public static func write(_ state: RuntimeState) throws {
        let data = try JSONCoding.encoder.encode(state)
        try AtomicFile.write(data, to: AppPaths.stateFile)
    }

    public static func read() -> RuntimeState? {
        guard let data = try? Data(contentsOf: AppPaths.stateFile) else {
            return nil
        }
        return try? JSONCoding.decoder.decode(RuntimeState.self, from: data)
    }

    public static func remove() {
        try? FileManager.default.removeItem(at: AppPaths.stateFile)
    }
}
