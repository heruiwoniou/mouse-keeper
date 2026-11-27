import ApplicationServices
import CoreGraphics
import Darwin
import Foundation

public struct NudgeResult: Sendable, Equatable {
    public var before: CGPoint
    public var after: CGPoint
    public var moved: Bool
    public var activityPosted: Bool

    public init(before: CGPoint, after: CGPoint, moved: Bool, activityPosted: Bool) {
        self.before = before
        self.after = after
        self.moved = moved
        self.activityPosted = activityPosted
    }
}

public enum Mouse {
    public static func location() -> CGPoint? {
        CGEvent(source: nil)?.location
    }

    public static func accessibilityTrusted() -> Bool {
        AXIsProcessTrusted()
    }

    /// Triggers the macOS "control your computer" prompt. The returned value is
    /// the current trust state (it stays false until the user flips the switch).
    @discardableResult
    public static func requestAccessibility() -> Bool {
        // Literal avoids a Swift 6 concurrency diagnostic on the imported
        // `kAXTrustedCheckOptionPrompt` CFString global. The value is documented
        // and stable.
        let key = "AXTrustedCheckOptionPrompt"
        return AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    /// Never nudge in the middle of a click/drag.
    public static func buttonsPressed() -> Bool {
        CGEventSource.buttonState(.combinedSessionState, button: .left)
            || CGEventSource.buttonState(.combinedSessionState, button: .right)
            || CGEventSource.buttonState(.combinedSessionState, button: .center)
    }

    public static func screenLocked() -> Bool {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else {
            return false
        }
        return session["CGSSessionScreenIsLocked"] as? Bool ?? false
    }

    /// True while the main display is asleep. Posting input events in this
    /// state can wake the screen, so the daemon pauses instead.
    public static func displayAsleep() -> Bool {
        let display = CGMainDisplayID()
        guard display != 0 else { return false }
        return CGDisplayIsAsleep(display) != 0
    }

    /// Moves the cursor by (at most) `distance` points and puts it back.
    ///
    /// Warping is used for the actual movement because it works without any
    /// TCC permission. When Accessibility is granted a real `.mouseMoved` event
    /// is also posted, which is what resets macOS' HID idle timer; warping alone
    /// does not.
    ///
    /// If the user moves the cursor while we are nudging, we leave it alone
    /// rather than yanking it back.
    public static func nudge(distance: CGFloat) -> NudgeResult {
        guard let origin = location() else {
            return NudgeResult(before: .zero, after: .zero, moved: false, activityPosted: false)
        }

        let trusted = accessibilityTrusted()
        let candidates = [
            CGPoint(x: origin.x + distance, y: origin.y),
            CGPoint(x: origin.x - distance, y: origin.y),
            CGPoint(x: origin.x, y: origin.y + distance),
            CGPoint(x: origin.x, y: origin.y - distance),
        ]

        for target in candidates {
            guard distanceBetween(origin, target) > 0.5 else { continue }

            apply(target, from: origin, postEvent: trusted)
            usleep(60_000)

            guard let observed = location() else { break }
            let fromOrigin = distanceBetween(origin, observed)
            let fromTarget = distanceBetween(target, observed)

            if fromOrigin > 0.05 && fromTarget <= 1.0 {
                // Our nudge landed. Restore the user's cursor position.
                apply(origin, from: observed, postEvent: trusted)
                usleep(20_000)
                let final = location() ?? origin
                return NudgeResult(
                    before: origin,
                    after: final,
                    moved: true,
                    activityPosted: trusted
                )
            }

            if fromOrigin <= 0.05 {
                // The cursor did not move: usually clamped by a screen edge.
                // Try the next direction.
                continue
            }

            // Somebody else moved the cursor in the meantime. Do not fight them.
            return NudgeResult(
                before: origin,
                after: observed,
                moved: true,
                activityPosted: trusted
            )
        }

        return NudgeResult(
            before: origin,
            after: location() ?? origin,
            moved: false,
            activityPosted: false
        )
    }

    private static func apply(_ point: CGPoint, from previous: CGPoint, postEvent: Bool) {
        if postEvent {
            let source = CGEventSource(stateID: .hidSystemState)
            if let event = CGEvent(
                mouseEventSource: source,
                mouseType: .mouseMoved,
                mouseCursorPosition: point,
                mouseButton: .left
            ) {
                event.setIntegerValueField(
                    .mouseEventDeltaX,
                    value: Int64((point.x - previous.x).rounded())
                )
                event.setIntegerValueField(
                    .mouseEventDeltaY,
                    value: Int64((point.y - previous.y).rounded())
                )
                event.post(tap: .cghidEventTap)
            }
        }
        // Warping both guarantees the movement (when post is blocked) and is a
        // harmless no-op when the event above already moved the cursor.
        CGWarpMouseCursorPosition(point)
    }

    private static func distanceBetween(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x
        let dy = b.y - a.y
        return (dx * dx + dy * dy).squareRoot()
    }
}
