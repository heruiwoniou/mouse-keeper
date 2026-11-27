import Foundation

struct StatusSnapshot: Decodable, Sendable {
    struct Config: Decodable, Sendable {
        var idleThreshold: Double
        var distance: Double
        var quietHours: QuietWindow?
    }

    var schemaVersion: Int
    var running: Bool
    var config: Config
    var quietHours: QuietWindow?
    var quietActive: Bool?
    var quietEndsAt: Date?
    var idleSeconds: Double?
    var lastNudgeAt: Date?
    var nudgeCount: Int?
    var accessibilityTrusted: Bool?
    var daemonAccessibilityTrusted: Bool?
    var note: String?
    var logFile: String?
    var stateDirectory: String?
}
