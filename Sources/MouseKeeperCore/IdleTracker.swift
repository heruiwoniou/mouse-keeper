import CoreGraphics
import Foundation

/// Decides when the cursor has been idle long enough for a nudge.
///
/// Time is monotonic (`ProcessInfo.systemUptime`), never wall-clock, so clock
/// changes cannot cause a burst of nudges.
public struct IdleTracker: Sendable {
    public let threshold: TimeInterval
    public private(set) var lastActivity: TimeInterval
    public private(set) var lastPosition: CGPoint
    private let movementEpsilonSquared: CGFloat

    public init(
        threshold: TimeInterval,
        now: TimeInterval,
        position: CGPoint,
        movementEpsilon: CGFloat = 0.25
    ) {
        self.threshold = threshold
        self.lastActivity = now
        self.lastPosition = position
        self.movementEpsilonSquared = movementEpsilon * movementEpsilon
    }

    /// Records the observed cursor position and returns `true` when a nudge is due.
    ///
    /// Any real cursor movement (beyond `movementEpsilon`) counts as activity and
    /// restarts the idle timer.
    public mutating func observe(position: CGPoint, now: TimeInterval) -> Bool {
        let dx = position.x - lastPosition.x
        let dy = position.y - lastPosition.y
        if dx * dx + dy * dy > movementEpsilonSquared {
            lastPosition = position
            lastActivity = now
        }
        return now - lastActivity >= threshold
    }

    /// Called after the daemon itself moved the cursor. This must not be
    /// mistaken for user activity, but it does schedule the next nudge one
    /// threshold from now, so an idle machine is nudged every `threshold`.
    public mutating func didNudge(position: CGPoint, now: TimeInterval) {
        reset(position: position, now: now)
    }

    /// Restarts the idle interval without a nudge. Used when the daemon is
    /// paused (lock screen, display sleep, quiet hours) and when the machine
    /// wakes up, so a pause never causes an immediate nudge on resume.
    public mutating func reset(position: CGPoint, now: TimeInterval) {
        lastPosition = position
        lastActivity = now
    }

    /// Seconds since the last user activity (or last nudge).
    public func idleDuration(now: TimeInterval) -> TimeInterval {
        max(0, now - lastActivity)
    }
}
