import CoreGraphics
import Foundation

/// Pure scheduling tests for `IdleTracker`. Compiled together with
/// Sources/MouseKeeperCore/IdleTracker.swift by tests/smoke.sh.
@main
struct IdleTrackerTests {
    static func main() {
        let origin = CGPoint(x: 100, y: 100)
        var tracker = IdleTracker(threshold: 5, now: 0, position: origin)

        expect(
            !tracker.observe(position: origin, now: 4.9),
            "no nudge before the threshold"
        )
        expect(
            tracker.observe(position: origin, now: 5),
            "nudge at the threshold"
        )

        tracker.didNudge(position: origin, now: 5)
        expect(
            !tracker.observe(position: origin, now: 9.9),
            "didNudge restarts the interval"
        )
        expect(
            tracker.observe(position: origin, now: 10),
            "next nudge is one threshold after didNudge"
        )

        tracker = IdleTracker(threshold: 5, now: 0, position: origin)
        expect(
            !tracker.observe(position: CGPoint(x: 110, y: 100), now: 4),
            "movement resets the interval"
        )
        expect(
            tracker.observe(position: CGPoint(x: 110, y: 100), now: 9),
            "threshold is measured from the last movement"
        )

        tracker = IdleTracker(threshold: 5, now: 0, position: origin)
        expect(
            !tracker.observe(position: CGPoint(x: 100.2, y: 100), now: 4),
            "sub-epsilon movement does not reset"
        )
        expect(
            tracker.observe(position: CGPoint(x: 100.2, y: 100), now: 5),
            "sub-epsilon movement does not delay the nudge"
        )

        tracker.reset(position: origin, now: 100)
        expect(
            !tracker.observe(position: origin, now: 104.9),
            "reset restarts the interval"
        )
        expect(
            tracker.observe(position: origin, now: 105),
            "nudge is due one threshold after reset"
        )
        expect(
            abs(tracker.idleDuration(now: 107) - 7) < 0.001,
            "idleDuration is measured from the last reset"
        )

        print("idle-tracker tests passed")
    }

    private static func expect(_ condition: @autoclosure () -> Bool, _ name: String) {
        guard condition() else {
            FileHandle.standardError.write(Data("FAIL - \(name)\n".utf8))
            exit(1)
        }
    }
}
