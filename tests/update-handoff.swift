import Foundation

@main
struct UpdateHandoffTests {
    static func main() {
        let suite = "MouseKeeperUpdateHandoffTests"
        guard let defaults = UserDefaults(suiteName: suite) else {
            fail("cannot create test defaults")
        }
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }

        expect(!UpdateDaemonHandoff.consume(in: defaults), "empty handoff is false")

        UpdateDaemonHandoff.markNeeded(in: defaults)
        expect(UpdateDaemonHandoff.consume(in: defaults), "marked handoff is true")
        expect(!UpdateDaemonHandoff.consume(in: defaults), "handoff is consumed once")

        print("update handoff tests passed")
    }

    private static func expect(_ condition: Bool, _ message: String) {
        if !condition {
            fail(message)
        }
    }

    private static func fail(_ message: String) -> Never {
        fputs("FAIL - \(message)\n", stderr)
        exit(1)
    }
}
