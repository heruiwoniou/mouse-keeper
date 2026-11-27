import Foundation

public enum DurationParser {
    /// Parses "180", "3m", "30s", "1h", "3分钟", "500ms", ...
    public static func parse(_ raw: String) -> TimeInterval? {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !value.isEmpty else { return nil }

        let numberCharacters = CharacterSet(charactersIn: "0123456789.")
        let prefix = value.prefix { character in
            character.unicodeScalars.allSatisfy(numberCharacters.contains)
        }
        guard !prefix.isEmpty, let number = Double(prefix), number > 0 else {
            return nil
        }

        let suffix = value.dropFirst(prefix.count)
            .trimmingCharacters(in: .whitespaces)
        let multiplier: Double
        switch suffix {
        case "", "s", "sec", "secs", "second", "seconds", "秒":
            multiplier = 1
        case "m", "min", "mins", "minute", "minutes", "分", "分钟":
            multiplier = 60
        case "h", "hr", "hrs", "hour", "hours", "小时", "时":
            multiplier = 3600
        case "d", "day", "days", "天":
            multiplier = 86400
        case "ms", "毫秒":
            multiplier = 0.001
        default:
            return nil
        }
        return number * multiplier
    }
}
