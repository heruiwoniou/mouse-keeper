import Foundation

/// A wall-clock time with minute precision, stored as `"HH:mm"` in JSON.
public struct ClockTime: Codable, Hashable, Sendable, Comparable {
    public var hour: Int
    public var minute: Int

    public init?(hour: Int, minute: Int) {
        guard (0...23).contains(hour), (0...59).contains(minute) else {
            return nil
        }
        self.hour = hour
        self.minute = minute
    }

    /// Parses `23:00`, `7:00`, `2300`, `700`, `23`, or `7`.
    public init?(_ raw: String) {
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

    public var minutesSinceMidnight: Int {
        hour * 60 + minute
    }

    public var text: String {
        String(format: "%02d:%02d", hour, minute)
    }

    public static func < (lhs: ClockTime, rhs: ClockTime) -> Bool {
        lhs.minutesSinceMidnight < rhs.minutesSinceMidnight
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        guard let value = ClockTime(raw) else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Expected a 24-hour time like 23:00"
            )
        }
        self = value
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(text)
    }
}

/// A single daily window during which the daemon does not nudge.
///
/// `start > end` means the window crosses midnight. `start == end` is invalid:
/// it would be either an empty window or a full-day window, and silently
/// choosing one of those is worse than rejecting it.
public struct QuietHours: Codable, Hashable, Sendable {
    public var start: ClockTime
    public var end: ClockTime

    public init?(start: ClockTime, end: ClockTime) {
        guard start != end else { return nil }
        self.start = start
        self.end = end
    }

    public init?(start: String, end: String) {
        guard let start = ClockTime(start),
              let end = ClockTime(end),
              start != end
        else {
            return nil
        }
        self.start = start
        self.end = end
    }

    public var isOvernight: Bool {
        start > end
    }

    /// Half-open interval `[start, end)`. At `end` the daemon is active again.
    public func isActive(at date: Date, calendar: Calendar = .current) -> Bool {
        let components = calendar.dateComponents([.hour, .minute], from: date)
        guard let hour = components.hour, let minute = components.minute else {
            return false
        }
        let now = hour * 60 + minute
        let startMinutes = start.minutesSinceMidnight
        let endMinutes = end.minutesSinceMidnight
        if startMinutes < endMinutes {
            return now >= startMinutes && now < endMinutes
        }
        return now >= startMinutes || now < endMinutes
    }

    /// The end of the currently active window, or `nil` when not quiet.
    public func endDate(after date: Date, calendar: Calendar = .current) -> Date? {
        guard isActive(at: date, calendar: calendar) else { return nil }

        var components = calendar.dateComponents([.year, .month, .day], from: date)
        components.hour = end.hour
        components.minute = end.minute
        components.second = 0
        guard var result = calendar.date(from: components) else { return nil }
        if result <= date {
            result = calendar.date(byAdding: .day, value: 1, to: result) ?? result
        }
        return result
    }

    /// CLI/JSON form: `23:00-07:00`.
    public var text: String {
        "\(start.text)-\(end.text)"
    }

    public var displayText: String {
        "\(start.text)–\(end.text)"
    }

    public var summary: String {
        isOvernight
            ? "\(start.text) → 次日 \(end.text)（跨夜）"
            : "\(start.text) → \(end.text)（当天）"
    }

    /// `nil` means the feature is off.
    public static func parse(_ raw: String) throws -> QuietHours? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let lowered = trimmed.lowercased()
        if ["off", "none", "disable", "disabled", "关闭", "关"].contains(lowered) {
            return nil
        }

        let separators: Set<Character> = ["-", "–", "—", "~", "～"]
        guard let separator = trimmed.firstIndex(where: { separators.contains($0) }) else {
            throw QuietHoursError.invalidFormat(raw)
        }

        let startText = trimmed[..<separator]
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let endText = trimmed[trimmed.index(after: separator)...]
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let start = ClockTime(startText),
              let end = ClockTime(endText),
              start != end
        else {
            throw QuietHoursError.invalidFormat(raw)
        }
        return QuietHours(start: start, end: end)
    }
}

public enum QuietHoursError: Error, CustomStringConvertible, Equatable {
    case invalidFormat(String)

    public var description: String {
        switch self {
        case .invalidFormat(let raw):
            return "invalid quiet hours '\(raw)'; use HH:mm-HH:mm, e.g. 23:00-07:00, or 'off'"
        }
    }
}
