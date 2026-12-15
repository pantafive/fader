import Foundation

/// Decides which mixer row a HAL audio process belongs to. Pure logic, no
/// AppKit or HAL, so it is unit-tested directly.
///
/// The original rule groups every process under its *responsible* app (the
/// one TCC attributes it to): a browser tab's audio belongs to the browser.
/// That rule also swallows standalone programs started from a terminal, an
/// IDE or an agent — a game, a test binary, `mpv` — into the launching app's
/// row, and drops processes that have no bundle identifier at all. Here such
/// programs get their own row keyed by executable path.
enum ProcessIdentity {
    /// Key prefix for standalone programs. Never a valid bundle identifier.
    static let standaloneKeyPrefix = "exe:"

    enum Resolution: Equatable {
        /// Group under the responsible app (original behaviour).
        case responsibleApp
        /// The process is an app of its own, keyed by its bundle identifier.
        case ownBundle(String)
        /// A standalone program, keyed by `exe:<path>`.
        case standalone(key: String, name: String)
    }

    /// OS locations: helpers and services here (WebKit's GPU process,
    /// `afplay`, …) keep the responsible app's row.
    static let systemPrefixes = [
        "/System/", "/usr/", "/bin/", "/sbin/", "/Library/Apple/",
        "/private/var/db/", "/Library/Developer/CommandLineTools/",
    ]

    static func isSystemPath(_ path: String) -> Bool {
        systemPrefixes.contains { path.hasPrefix($0) }
    }

    /// - Parameters:
    ///   - pid / ownerPID: the process and its responsible process.
    ///   - executablePath: the process's executable, standardized; nil when
    ///     it cannot be read.
    ///   - ownerBundlePath: the responsible app's bundle path, if any.
    ///   - processBundleID: the process's own bundle identifier, if any.
    static func resolve(
        pid: pid_t,
        ownerPID: pid_t,
        executablePath: String?,
        ownerBundlePath: String?,
        processBundleID: String?
    ) -> Resolution {
        guard let path = executablePath, !isSystemPath(path) else { return .responsibleApp }
        let isOwnersHelper = ownerPID != pid
            && ownerBundlePath.map { path.hasPrefix($0 + "/") } == true
        if isOwnersHelper { return .responsibleApp }
        if let processBundleID { return .ownBundle(processBundleID) }
        let name = (path as NSString).lastPathComponent
        return .standalone(key: standaloneKey(forExecutablePath: path), name: name)
    }

    /// The saved-volume key of a standalone program. The kernel reports the
    /// real path, and Homebrew runs a formula from its versioned keg
    /// (`<prefix>/Cellar/<formula>/<version>/…`), so that path changes on
    /// every upgrade. The key uses the formula's `<prefix>/opt/<formula>`
    /// link instead, which always points to the current keg.
    static func standaloneKey(forExecutablePath path: String) -> String {
        for prefix in homebrewPrefixes where path.hasPrefix(prefix + "/Cellar/") {
            // <formula>/<version>/<file…>: drop the version.
            let keg = path.dropFirst(prefix.count + "/Cellar/".count).split(separator: "/", maxSplits: 2)
            guard keg.count == 3 else { break }
            return standaloneKeyPrefix + prefix + "/opt/" + keg[0] + "/" + keg[2]
        }
        return standaloneKeyPrefix + path
    }

    /// Default Homebrew prefixes: Apple silicon, then Intel.
    static let homebrewPrefixes = ["/opt/homebrew", "/usr/local"]

    /// A saved key in the current form: rewrites a standalone key saved with
    /// a versioned Homebrew path. Pure string transform — the old keg is
    /// usually gone by the time it runs.
    static func migratedKey(_ key: String) -> String {
        guard key.hasPrefix(standaloneKeyPrefix) else { return key }
        return standaloneKey(forExecutablePath: String(key.dropFirst(standaloneKeyPrefix.count)))
    }
}
