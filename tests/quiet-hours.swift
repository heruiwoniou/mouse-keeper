import Foundation

/// Pure boundary tests for the quiet-hours model. Compiled together with
/// Sources/MouseKeeperCore/QuietHours.swift by tests/smoke.sh.
@main
struct QuietHoursTests {
    static func main() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!

        func at(_ hour: Int, _ minute: Int) -> Date {
            calendar.date(
                from: DateComponents(
                    year: 2026,
                    month: 11,
                    day: 27,
                    hour: hour,
                    minute: minute
                )
            )!
        }

        let overnight = QuietHours(start: "23:00", end: "07:00")!
        expect(!overnight.isActive(at: at(22, 59), calendar: calendar), "before start")
        expect(overnight.isActive(at: at(23, 0), calendar: calendar), "at start")
        expect(overnight.isActive(at: at(23, 30), calendar: calendar), "late evening")
        expect(overnight.isActive(at: at(0, 0), calendar: calendar), "midnight")
        expect(overnight.isActive(at: at(6, 59), calendar: calendar), "before end")
        expect(!overnight.isActive(at: at(7, 0), calendar: calendar), "at end")
        expect(!overnight.isActive(at: at(12, 0), calendar: calendar), "midday")

        let endDate = overnight.endDate(after: at(23, 30), calendar: calendar)
        expect(
            calendar.component(.day, from: endDate!) == 28
                && calendar.component(.hour, from: endDate!) == 7,
            "overnight end is next day 07:00"
        )
        let sameDayEnd = overnight.endDate(after: at(6, 30), calendar: calendar)
        expect(
            calendar.component(.day, from: sameDayEnd!) == 27
                && calendar.component(.hour, from: sameDayEnd!) == 7,
            "early-morning end is same day 07:00"
        )

        let lunch = QuietHours(start: "11:30", end: "13:30")!
        expect(!lunch.isActive(at: at(11, 29), calendar: calendar), "before lunch")
        expect(lunch.isActive(at: at(11, 30), calendar: calendar), "lunch start")
        expect(lunch.isActive(at: at(13, 29), calendar: calendar), "lunch end - 1m")
        expect(!lunch.isActive(at: at(13, 30), calendar: calendar), "lunch end")

        expect(parse("2300-0700") != nil, "compact parse")
        expect(parse("23:00–07:00") != nil, "en-dash parse")
        expect(parse("off") == nil, "off parse")
        do {
            _ = try QuietHours.parse("10:00-10:00")
            fail("equal start/end should be rejected")
        } catch {}
        do {
            _ = try QuietHours.parse("24:00-07:00")
            fail("hour 24 should be rejected")
        } catch {}

        print("quiet-hours tests passed")
    }

    private static func expect(_ condition: @autoclosure () -> Bool, _ name: String) {
        guard condition() else {
            fail(name)
        }
    }

    private static func parse(_ raw: String) -> QuietHours? {
        do {
            return try QuietHours.parse(raw)
        } catch {
            fail("unexpected parse error for \(raw)")
        }
    }

    private static func fail(_ message: String) -> Never {
        FileHandle.standardError.write(Data("FAIL - \(message)\n".utf8))
        exit(1)
    }
}
