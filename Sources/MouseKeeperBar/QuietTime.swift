import Foundation

/// A small, self-contained time type for the menu bar UI. The app deliberately
/// does not link MouseKeeperCore, so it duplicates only the few rules needed to
/// validate the two HH:mm fields and render a preview.
struct QuietTime: Comparable, Equatable, Sendable {
    let hour: Int
    let minute: Int

    init?(hour: Int, minute: Int) {
        guard (0...23).contains(hour), (0...59).contains(minute) else {
            return nil
        }
        self.hour = hour
        self.minute = minute
    }

    init?(_ raw: String) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }

        if text.contains(":") {
            let parts = text.split(separator: ":", omittingEmptySubsequences: false)
            guard parts.count == 2,
                  (1...2).contains(parts[0].count),
                  (1...2).contains(parts[1].count),
                  let hour = Int(parts[0]),
                  let minute = Int(parts[1])
            else {
                return nil
            }
            self.init(hour: hour, minute: minute)
            return
        }

        guard text.allSatisfy({ $0.isNumber }) else { return nil }
        switch text.count {
        case 1, 2:
            guard let hour = Int(text) else { return nil }
            self.init(hour: hour, minute: 0)
        case 3:
            guard let hour = Int(text.prefix(1)),
                  let minute = Int(text.suffix(2))
            else {
                return nil
            }
            self.init(hour: hour, minute: minute)
        case 4:
            guard let hour = Int(text.prefix(2)),
                  let minute = Int(text.suffix(2))
            else {
                return nil
            }
            self.init(hour: hour, minute: minute)
        default:
            return nil
        }
    }

    var text: String {
        String(format: "%02d:%02d", hour, minute)
    }

    var minutesSinceMidnight: Int {
        hour * 60 + minute
    }

    static func < (lhs: QuietTime, rhs: QuietTime) -> Bool {
        lhs.minutesSinceMidnight < rhs.minutesSinceMidnight
    }
}

struct QuietWindow: Decodable, Equatable, Sendable {
    var start: String
    var end: String

    init(start: String, end: String) {
        self.start = start
        self.end = end
    }

    var startTime: QuietTime? {
        QuietTime(start)
    }

    var endTime: QuietTime? {
        QuietTime(end)
    }

    var isOvernight: Bool? {
        guard let startTime, let endTime, startTime != endTime else { return nil }
        return startTime > endTime
    }

    var displayText: String {
        "\(start)–\(end)"
    }

    var summary: String {
        guard let startTime, let endTime, startTime != endTime else {
            return "—"
        }
        return startTime > endTime
            ? L10n.format(
                "quiet.summary.overnight",
                startTime.text,
                endTime.text
            )
            : L10n.format(
                "quiet.summary.sameDay",
                startTime.text,
                endTime.text
            )
    }
}
