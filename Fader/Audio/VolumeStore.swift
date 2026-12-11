import Foundation

/// Per-app volume settings persisted across launches, keyed by bundle identifier.
struct AppVolume: Codable, Equatable {
    var volume: Float = 1.0
    var isMuted: Bool = false
    /// UIDs of the output devices this app is pinned to, clock first; empty to
    /// follow the system default. A pinned app always needs a tap (the tap IS
    /// the route), so a non-empty list is never neutral even at unity gain.
    var outputDeviceUIDs: [String] = []

    /// Unity gain, unmuted, and following the default output — the app's audio
    /// path does not need a tap.
    var isNeutral: Bool { volume == 1.0 && !isMuted && outputDeviceUIDs.isEmpty }

    init(volume: Float = 1.0, isMuted: Bool = false, outputDeviceUIDs: [String] = []) {
        self.volume = volume
        self.isMuted = isMuted
        self.outputDeviceUIDs = outputDeviceUIDs
    }

    private enum CodingKeys: String, CodingKey {
        case volume, isMuted, outputDeviceUIDs, outputDeviceUID
    }

    /// Tolerates the pre-multi-route blob, which stored a single
    /// `outputDeviceUID` — without this the whole dictionary would fail to
    /// decode and every saved volume would be lost on upgrade.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        volume = try container.decodeIfPresent(Float.self, forKey: .volume) ?? 1.0
        isMuted = try container.decodeIfPresent(Bool.self, forKey: .isMuted) ?? false
        if let list = try container.decodeIfPresent([String].self, forKey: .outputDeviceUIDs) {
            outputDeviceUIDs = list
        } else if let legacy = try container.decodeIfPresent(String.self, forKey: .outputDeviceUID) {
            outputDeviceUIDs = [legacy]
        } else {
            outputDeviceUIDs = []
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(volume, forKey: .volume)
        try container.encode(isMuted, forKey: .isMuted)
        try container.encode(outputDeviceUIDs, forKey: .outputDeviceUIDs)
    }
}

/// Persists app volumes as a single JSON blob in UserDefaults.
struct VolumeStore {
    private static let key = "appVolumes"
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func load() -> [String: AppVolume] {
        let saved = defaults.loadJSON([String: AppVolume].self, forKey: Self.key) ?? [:]
        let migrated = Self.migrated(saved)
        if migrated != saved { save(migrated) }
        return migrated
    }

    /// Rewrites keys saved in an older form (see `ProcessIdentity.migratedKey`).
    /// When several old keys collapse into one, an entry already under the
    /// new key wins, then the old key that sorts last numerically: the
    /// newest version, the one in use most recently.
    static func migrated(_ volumes: [String: AppVolume]) -> [String: AppVolume] {
        var result: [String: AppVolume] = [:]
        var sources: [String: String] = [:]
        for (oldKey, entry) in volumes {
            let key = ProcessIdentity.migratedKey(oldKey)
            if let previous = sources[key] {
                let previousIsCurrent = previous == key
                let wins = oldKey == key
                    || (!previousIsCurrent && oldKey.compare(previous, options: .numeric) == .orderedDescending)
                guard wins else { continue }
            }
            result[key] = entry
            sources[key] = oldKey
        }
        return result
    }

    func save(_ volumes: [String: AppVolume]) {
        // Neutral entries carry no information — drop them to keep the blob minimal.
        defaults.saveJSON(volumes.filter { !$0.value.isNeutral }, forKey: Self.key)
    }
}
