import Foundation

/// Pure input rules for the two `HH:mm` fields. Keeping this separate from the
/// AppKit view makes the masking behaviour testable without a UI.
enum QuietTimeInput {
    /// Strips non-digits and expands a lone 3–9 hour to a leading-zero hour
    /// (typing "7" becomes "07:"), so single-digit hours work with the mask.
    static func normalizedDigits(from text: String) -> String {
        var digits = text.filter { $0.isNumber }
        if digits.count == 1,
           let first = digits.first?.wholeNumberValue,
           first > 2
        {
            digits = "0" + digits
        }
        return digits
    }

    /// Formats up to four digits as `H`, `HH:`, `HH:M`, or `HH:MM`.
    static func format(digits: String) -> String {
        switch digits.count {
        case 0:
            return ""
        case 1:
            return digits
        case 2:
            return digits + ":"
        case 3:
            return String(digits.prefix(2)) + ":" + String(digits.suffix(1))
        default:
            return String(digits.prefix(2)) + ":" + String(digits.suffix(2))
        }
    }

    /// Range-checks the *proposed* digit sequence before it is inserted.
    static func accepts(digits: String) -> Bool {
        guard digits.count <= 4 else { return false }
        if digits.count >= 2,
           let hour = Int(digits.prefix(2)),
           hour > 23
        {
            return false
        }
        if digits.count == 3,
           let tens = Int(digits.dropFirst(2)),
           tens > 5
        {
            return false
        }
        if digits.count == 4,
           let minute = Int(digits.suffix(2)),
           minute > 59
        {
            return false
        }
        return true
    }

    static func normalize(_ text: String) -> String {
        if text.count == 5,
           let time = QuietTime(text)
        {
            return time.text
        }
        return format(digits: normalizedDigits(from: text))
    }
}
