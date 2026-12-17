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

    /// The executable a standalone key names; nil for a bundle identifier.
    static func executablePath(forKey key: String) -> String? {
        guard key.hasPrefix(standaloneKeyPrefix) else { return nil }
        return String(key.dropFirst(standaloneKeyPrefix.count))
    }

    enum Resolution: Equatable {
        /// Group under the responsible app (original behaviour).
        case responsibleApp
        /// The process is an app of its own, keyed by its bundle identifier.
        case ownBundle(String)
        /// A standalone program, keyed by `exe:<path>`.
        case standalone(key: String, name: String)
    }

    /// OS locations: helpers and services here (WebKit's GPU process,
    /// `afplay`, …) keep the responsible app's row. `/var/db/` appears in
    /// both spellings: symlink resolution drops `/private` only from a path
    /// that still exists.
    static let systemPrefixes = [
        "/System/", "/usr/", "/bin/", "/sbin/", "/Library/Apple/",
        "/var/db/", "/private/var/db/", "/Library/Developer/CommandLineTools/",
    ]

    /// Inside a system prefix, but where users install their own programs
    /// (Intel Homebrew, hand-built tools).
    static let userPrefixes = ["/usr/local/"]

    static func isSystemPath(_ path: String) -> Bool {
        systemPrefixes.contains { path.hasPrefix($0) } && !userPrefixes.contains { path.hasPrefix($0) }
    }

    /// The form both compared paths take: absolute, standardized, symlinks
    /// resolved. The kernel reports an executable's real path while an app's
    /// bundle URL may run through a link (`/Applications/Safari.app` points
    /// into a cryptex; package managers link whole bundles), so a helper
    /// would otherwise fall outside its owner's bundle.
    static func normalizedPath(_ path: String) -> String {
        URL(fileURLWithPath: path).resolvingSymlinksInPath().path
    }

    /// The executable of a running process, normalized; nil when the kernel
    /// does not report it (the process exited, or access is denied).
    static func executablePath(for pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        return normalizedPath(String(cString: buffer))
    }

    /// - Parameters:
    ///   - pid / ownerPID: the process and its responsible process.
    ///   - executablePath: the process's executable, normalized; nil when
    ///     it cannot be read.
    ///   - ownerBundlePath: the responsible app's bundle path, normalized,
    ///     if any.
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

    // MARK: - Row identity

    /// What AppKit reports about a running process.
    struct RunningProcess {
        let pid: pid_t
        let bundleID: String?
        let bundlePath: String?
        let name: String?
        let isRegular: Bool
    }

    struct Identity: Equatable {
        /// The row's representative process.
        let id: pid_t
        /// Volume/tap key: the bundle identifier for apps, `exe:<path>` for
        /// standalone programs.
        let key: String
        let name: String
        let isRegular: Bool
    }

    /// The row a HAL process belongs to; nil for Fader's own processes and
    /// for a process with no bundle identifier to group under.
    /// - Parameters:
    ///   - process / owner: the process and its responsible process, as
    ///     AppKit sees them; nil when AppKit does not know them.
    static func identity(
        pid: pid_t,
        executablePath: String?,
        process: RunningProcess?,
        owner: RunningProcess?,
        ownBundleID: String?
    ) -> Identity? {
        switch resolve(
            pid: pid,
            ownerPID: owner?.pid ?? pid,
            executablePath: executablePath,
            ownerBundlePath: owner?.bundlePath.map(normalizedPath),
            processBundleID: process?.bundleID
        ) {
        case let .ownBundle(bundleID):
            guard bundleID != ownBundleID else { return nil }
            return Identity(id: pid, key: bundleID, name: process?.name ?? bundleID,
                            isRegular: process?.isRegular == true)
        case let .standalone(key, name):
            return Identity(id: pid, key: key, name: process?.name ?? name,
                            isRegular: process?.isRegular == true)
        case .responsibleApp:
            guard let running = owner ?? process,
                  let bundleID = running.bundleID,
                  bundleID != ownBundleID
            else { return nil }
            return Identity(id: running.pid, key: bundleID, name: running.name ?? bundleID,
                            isRegular: running.isRegular)
        }
    }
}
