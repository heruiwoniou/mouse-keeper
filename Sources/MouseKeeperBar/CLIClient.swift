import Foundation

struct CommandResult: Sendable {
    var status: Int32
    var output: String
}

enum StatusFetch: Sendable {
    case success(StatusSnapshot)
    case failure(String)
    case missingCLI
}

/// The only bridge between the menu bar app and the daemon. Everything goes
/// through the public `mouse-keeper` command, never through internal modules.
struct CLIClient: Sendable {
    static let cliPathDefaultsKey = "MouseKeeperCLIPath"

    static func locateCLI() -> URL? {
        var candidates: [String] = []

        if let override = ProcessInfo.processInfo.environment["MOUSE_KEEPER_BIN"],
           !override.isEmpty
        {
            candidates.append(override)
        }
        if let saved = UserDefaults.standard.string(forKey: Self.cliPathDefaultsKey),
           !saved.isEmpty
        {
            candidates.append(saved)
        }
        if let bundled = Bundle.main.resourceURL?
            .appendingPathComponent("mouse-keeper").path
        {
            candidates.append(bundled)
        }

        let home = FileManager.default.homeDirectoryForCurrentUser
        candidates.append(home.appendingPathComponent(".local/bin/mouse-keeper").path)
        candidates.append("/usr/local/bin/mouse-keeper")
        candidates.append("/opt/homebrew/bin/mouse-keeper")

        for candidate in candidates {
            let path = (candidate as NSString).expandingTildeInPath
            if FileManager.default.isExecutableFile(atPath: path) {
                return URL(fileURLWithPath: path)
            }
        }
        return nil
    }

    func fetchStatus(from binary: URL) -> StatusFetch {
        let result = run(
            binary,
            ["status", "--json"],
            captureStandardError: false
        )

        // Exit code 3 means "stopped"; stdout still contains the full config.
        guard result.status == 0 || result.status == 3 else {
            let message = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
            return .failure(
                message.isEmpty ? "status exited with \(result.status)" : message
            )
        }
        guard let data = result.output.data(using: .utf8) else {
            return .failure(L10n.string("cli.error.unreadable"))
        }

        do {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            return .success(try decoder.decode(StatusSnapshot.self, from: data))
        } catch {
            return .failure(
                L10n.format("cli.error.unparsable", error.localizedDescription)
            )
        }
    }

    func run(
        _ binary: URL,
        _ arguments: [String],
        captureStandardError: Bool
    ) -> CommandResult {
        let process = Process()
        process.executableURL = binary
        process.arguments = arguments

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = captureStandardError
            ? pipe
            : FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            return CommandResult(status: -1, output: error.localizedDescription)
        }

        // Drain the pipe before waiting so a chatty command cannot deadlock on
        // a full pipe buffer.
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        return CommandResult(
            status: process.terminationStatus,
            output: String(decoding: data, as: UTF8.self)
        )
    }
}
