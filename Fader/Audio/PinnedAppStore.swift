import Foundation

/// An app the user added to the mixer by hand, so it has a row (and its
/// saved volume a place to be set) before it ever plays. Apps that only
/// sound a short alert are otherwise gone from the list before they can be
/// caught.
struct PinnedApp: Codable, Equatable {
    /// The row key (`AudioApp.key`).
    let key: String
    let name: String

    init(key: String, name: String) {
        self.key = key
        self.name = name
    }

    /// Saved pins keep the field name from when only apps could be pinned.
    private enum CodingKeys: String, CodingKey {
        case key = "bundleID", name
    }

    /// Nil for a bundle without an identifier: volumes are keyed by it, so
    /// such an app could never be matched to its running process.
    init?(bundleURL url: URL) {
        guard let bundle = Bundle(url: url), let bundleID = bundle.bundleIdentifier else { return nil }
        let name = ["CFBundleDisplayName", "CFBundleName"]
            .compactMap { bundle.object(forInfoDictionaryKey: $0) as? String }
            .first { !$0.isEmpty }
        self.init(key: bundleID, name: name ?? url.deletingPathExtension().lastPathComponent)
    }

    /// A program without a bundle, picked by its executable, keyed the way
    /// its running process will be. Nil for an OS program: it plays on the
    /// row of the app that started it, never its own.
    init?(executableURL url: URL) {
        // The kernel reports real paths, so a picked link
        // (/opt/homebrew/bin/…) must resolve to match the running program.
        guard case let .standalone(key, name) = ProcessIdentity.resolve(
            pid: 0, ownerPID: 0, executablePath: url.resolvingSymlinksInPath().path,
            ownerBundlePath: nil, processBundleID: nil
        ) else { return nil }
        self.init(key: key, name: name)
    }
}

/// Persists pinned apps as a single JSON blob in UserDefaults, in the order
/// they were added.
struct PinnedAppStore {
    private static let key = "pinnedApps"
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func load() -> [PinnedApp] {
        defaults.loadJSON([PinnedApp].self, forKey: Self.key) ?? []
    }

    func save(_ apps: [PinnedApp]) {
        defaults.saveJSON(apps, forKey: Self.key)
    }
}
