import Foundation

/// Verifies that the English and Simplified Chinese app string tables stay in
/// sync. Compiled by tests/smoke.sh; takes the repository root as argv[1].
@main
struct LocalizationTests {
    static func main() {
        let root = URL(
            fileURLWithPath: CommandLine.arguments.count > 1
                ? CommandLine.arguments[1]
                : FileManager.default.currentDirectoryPath
        )
        let enURL = root.appendingPathComponent(
            "Resources/en.lproj/Localizable.strings"
        )
        let zhURL = root.appendingPathComponent(
            "Resources/zh-Hans.lproj/Localizable.strings"
        )

        guard let en = load(enURL) else {
            fail("cannot read \(enURL.path)")
        }
        guard let zh = load(zhURL) else {
            fail("cannot read \(zhURL.path)")
        }

        let enKeys = Set(en.keys)
        let zhKeys = Set(zh.keys)
        if enKeys != zhKeys {
            let missingZH = enKeys.subtracting(zhKeys).sorted()
            let missingEN = zhKeys.subtracting(enKeys).sorted()
            fail(
                "localization key mismatch: missing zh-Hans=\(missingZH), "
                    + "missing en=\(missingEN)"
            )
        }
        expect(!en.isEmpty, "localization table is not empty")

        for key in enKeys.sorted() {
            let enValue = en[key] ?? ""
            let zhValue = zh[key] ?? ""
            expect(!enValue.isEmpty, "\(key): en value is empty")
            expect(!zhValue.isEmpty, "\(key): zh-Hans value is empty")
            expect(
                specifiers(in: enValue) == specifiers(in: zhValue),
                "\(key): format specifiers differ"
            )
        }

        print("localization tests passed")
    }

    private static func load(_ url: URL) -> [String: String]? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        var format = PropertyListSerialization.PropertyListFormat.openStep
        guard let plist = try? PropertyListSerialization.propertyList(
            from: data,
            options: [],
            format: &format
        ) else {
            return nil
        }
        return plist as? [String: String]
    }

    private static func specifiers(in value: String) -> [String] {
        let pattern = "%(?:%|(?:[0-9]+\\$)?[-+0-9.]*(?:hh|h|ll|l|q|z|t|j)?"
            + "[dDuUxXoOfeEgGcCsSpaA@])"
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return []
        }
        let range = NSRange(value.startIndex..<value.endIndex, in: value)
        return regex.matches(in: value, range: range).map {
            String(value[Range($0.range, in: value)!])
        }
    }

    private static func expect(_ condition: Bool, _ name: String) {
        guard condition else { fail(name) }
    }

    private static func fail(_ message: String) -> Never {
        FileHandle.standardError.write(Data("FAIL - \(message)\n".utf8))
        exit(1)
    }
}
