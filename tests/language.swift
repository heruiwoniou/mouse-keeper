import Foundation

/// Verifies the in-app language override without launching the menu bar app.
/// Compiled by tests/smoke.sh; takes the repository root as argv[1].
@main
struct LanguageTests {
    static func main() {
        let root = URL(
            fileURLWithPath: CommandLine.arguments.count > 1
                ? CommandLine.arguments[1]
                : FileManager.default.currentDirectoryPath
        )

        checkPersistence()
        checkBundleOverride(root: root)

        print("language tests passed")
    }

    private static func checkPersistence() {
        let suite = "mouse-keeper-language-tests-\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else {
            fail("cannot create test defaults")
        }
        defer { defaults.removePersistentDomain(forName: suite) }

        expect(
            AppLanguage.load(from: defaults) == .system,
            "missing preference defaults to system"
        )
        AppLanguage.set(.simplifiedChinese, in: defaults)
        expect(
            AppLanguage.load(from: defaults) == .simplifiedChinese,
            "Chinese preference persists"
        )
        AppLanguage.set(.english, in: defaults)
        expect(
            AppLanguage.load(from: defaults) == .english,
            "English preference persists"
        )
        AppLanguage.set(.system, in: defaults)
        expect(
            AppLanguage.load(from: defaults) == .system,
            "system preference removes the override"
        )
    }

    private static func checkBundleOverride(root: URL) {
        let temp = FileManager.default.temporaryDirectory
            .appendingPathComponent("mouse-keeper-language-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: temp) }

        let resources = temp.appendingPathComponent(
            "Test.bundle/Contents/Resources"
        )
        let en = resources.appendingPathComponent("en.lproj")
        let zh = resources.appendingPathComponent("zh-Hans.lproj")

        do {
            try FileManager.default.createDirectory(
                at: en,
                withIntermediateDirectories: true
            )
            try FileManager.default.createDirectory(
                at: zh,
                withIntermediateDirectories: true
            )
            try "\"test.hello\" = \"Hello\";\n".write(
                to: en.appendingPathComponent("Localizable.strings"),
                atomically: true,
                encoding: .utf8
            )
            try "\"test.hello\" = \"你好\";\n".write(
                to: zh.appendingPathComponent("Localizable.strings"),
                atomically: true,
                encoding: .utf8
            )
            try testInfoPlist.write(
                to: temp.appendingPathComponent(
                    "Test.bundle/Contents/Info.plist"
                ),
                atomically: true,
                encoding: .utf8
            )
        } catch {
            fail("cannot build test bundle: \(error)")
        }

        guard let testBundle = Bundle(
            path: temp.appendingPathComponent("Test.bundle").path
        ) else {
            fail("cannot load test bundle")
        }

        expect(
            L10n.string("test.hello", language: .english, bundle: testBundle)
                == "Hello",
            "English table is selectable"
        )
        expect(
            L10n.string(
                "test.hello",
                language: .simplifiedChinese,
                bundle: testBundle
            ) == "你好",
            "Simplified Chinese table is selectable"
        )
        expect(
            L10n.string("test.missing", language: .english, bundle: testBundle)
                == "test.missing",
            "missing keys keep their key"
        )

        let appEN = load(
            root.appendingPathComponent("Resources/en.lproj/Localizable.strings")
        )
        let appZH = load(
            root.appendingPathComponent(
                "Resources/zh-Hans.lproj/Localizable.strings"
            )
        )
        expect(appEN?["language.menu"] == "Language", "English language menu")
        expect(appZH?["language.menu"] == "语言", "Chinese language menu")
        expect(
            appEN?["language.system"] == "Follow System",
            "English system language label"
        )
        expect(
            appZH?["language.system"] == "跟随系统",
            "Chinese system language label"
        )
    }

    private static let testInfoPlist = """
    <?xml version="1.0" encoding="UTF-8"?>
    <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" \
    "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
    <plist version="1.0">
    <dict>
        <key>CFBundleIdentifier</key>
        <string>com.example.mouse-keeper-language-tests</string>
        <key>CFBundlePackageType</key>
        <string>BNDL</string>
    </dict>
    </plist>
    """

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

    private static func expect(_ condition: Bool, _ name: String) {
        guard condition else { fail(name) }
    }

    private static func fail(_ message: String) -> Never {
        FileHandle.standardError.write(Data("FAIL - \(message)\n".utf8))
        exit(1)
    }
}
