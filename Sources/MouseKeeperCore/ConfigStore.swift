import Foundation

/// What is written to `config.json`. Deliberately smaller than `DaemonConfig`
/// so the file stays readable and hand-editable, and so `pollInterval` is
/// always derived from the idle threshold.
public struct StoredConfig: Codable, Sendable, Equatable {
    public var idleThreshold: TimeInterval
    public var distance: Double
    public var quietHours: QuietHours?

    public init(
        idleThreshold: TimeInterval,
        distance: Double,
        quietHours: QuietHours? = nil
    ) {
        self.idleThreshold = idleThreshold
        self.distance = distance
        self.quietHours = quietHours
    }
}

/// Persisted settings shared by the CLI and the menu bar UI.
public enum ConfigStore {
    public static func load() -> DaemonConfig? {
        guard let data = try? Data(contentsOf: AppPaths.configFile),
              let stored = try? JSONCoding.decoder.decode(StoredConfig.self, from: data)
        else {
            return nil
        }
        let config = DaemonConfig(
            idleThreshold: stored.idleThreshold,
            distance: stored.distance,
            quietHours: stored.quietHours
        )
        return config.isValid ? config : nil
    }

    public static func save(_ config: DaemonConfig) throws {
        let stored = StoredConfig(
            idleThreshold: config.idleThreshold,
            distance: config.distance,
            quietHours: config.quietHours
        )
        let data = try JSONCoding.encoder.encode(stored)
        try AtomicFile.write(data, to: AppPaths.configFile)
    }

    public static func remove() {
        try? FileManager.default.removeItem(at: AppPaths.configFile)
    }
}
