import Foundation

/// Pure tests for the masked HH:mm fields in the menu bar editor.
@main
struct QuietTimeInputTests {
    static func main() {
        expect(QuietTimeInput.normalize("7") == "07:", "single 7 becomes 07:")
        expect(QuietTimeInput.normalize("9") == "09:", "single 9 becomes 09:")
        expect(QuietTimeInput.normalize("0") == "0", "0 stays a partial hour")
        expect(QuietTimeInput.normalize("23") == "23:", "23 hours")
        expect(QuietTimeInput.normalize("230") == "23:0", "23:0 partial")
        expect(QuietTimeInput.normalize("2300") == "23:00", "23:00 complete")
        expect(QuietTimeInput.normalize("1130") == "11:30", "11:30 complete")
        expect(QuietTimeInput.normalize("07:00") == "07:00", "complete time is stable")

        expect(QuietTimeInput.accepts(digits: "9"), "single digit accepted")
        expect(QuietTimeInput.accepts(digits: "23"), "hour 23 accepted")
        expect(!QuietTimeInput.accepts(digits: "24"), "hour 24 rejected")
        expect(QuietTimeInput.accepts(digits: "235"), "23:5 partial accepted")
        expect(!QuietTimeInput.accepts(digits: "236"), "minute tens 6 rejected")
        expect(QuietTimeInput.accepts(digits: "2359"), "23:59 accepted")
        expect(!QuietTimeInput.accepts(digits: "2360"), "23:60 rejected")
        expect(!QuietTimeInput.accepts(digits: "12345"), "five digits rejected")

        expect(QuietTime("7:00") == QuietTime(hour: 7, minute: 0), "paste 7:00")
        expect(QuietTime("2300") == QuietTime(hour: 23, minute: 0), "paste 2300")
        expect(QuietTime("23:00") == QuietTime(hour: 23, minute: 0), "parse 23:00")

        print("quiet-time-input tests passed")
    }

    private static func expect(_ condition: @autoclosure () -> Bool, _ name: String) {
        guard condition() else {
            FileHandle.standardError.write(Data("FAIL - \(name)\n".utf8))
            exit(1)
        }
    }
}
