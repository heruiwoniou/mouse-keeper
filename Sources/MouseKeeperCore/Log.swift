import Foundation

/// Tiny timestamped logger. The daemon's stderr is redirected to the log file
/// by its parent, so writing to stderr is enough for both foreground and
/// detached modes.
public enum Log {
    public static func info(_ message: String) {
        let timestamp = ISO8601DateFormatter().string(from: Date())
        FileHandle.standardError.write(Data("[\(timestamp)] \(message)\n".utf8))
    }
}
