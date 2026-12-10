import AppKit
import CoreAudio
import Observation
import os

/// Watches the HAL's audio process list and publishes the running apps
/// that can play sound. Helper processes (browser media children, Electron
/// renderers) group under their responsible application.
@MainActor
@Observable
final class AudioProcessMonitor {
    private static let logger = Logger(subsystem: "dev.pantafive.fader", category: "AudioProcessMonitor")

    private(set) var apps: [AudioApp] = []
    /// Pinned bundles stay listed while silent, whatever their activation
    /// policy: an agent that only dings would otherwise surface on the 2 s
    /// playing poll — after the sound is over — and lose its tap in between.
    @ObservationIgnored var retainedBundleIDs: Set<String> = []

    @ObservationIgnored private var listListener: HALListener?
    @ObservationIgnored private var pendingRefresh: Task<Void, Never>?
    @ObservationIgnored private var pollTask: Task<Void, Never>?

    #if RENDER_SHOTS
        /// Render harness only: publish a demo app list without any HAL contact.
        func seedForRender(apps: [AudioApp]) {
            self.apps = apps
        }
    #endif

    func start() {
        guard pollTask == nil else { return } // idempotent: a second call must not double-listen
        installListListener()
        // Per-process IsRunningOutput flips do NOT arrive in practice
        // (observed on macOS 26), so the playing state is polled. Reading the
        // flags of a few dozen process objects costs microseconds.
        pollTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                // Generous tolerance lets the kernel coalesce the wakeup with
                // other timers — playing-state freshness doesn't need precision.
                do {
                    try await Task.sleep(for: .seconds(2), tolerance: .milliseconds(500))
                } catch {
                    break
                }
                guard let self else { break }
                refresh()
            }
        }
        refresh()
    }

    /// Core Audio resets discard client listeners and invalidate process
    /// object IDs. Keep the inexpensive poll task, but replace the listener
    /// and published objects before attempting a fresh enumeration.
    func recoverAfterServiceRestart() {
        pendingRefresh?.cancel()
        pendingRefresh = nil
        apps = []
        installListListener()
        refresh()
    }

    deinit {
        pollTask?.cancel()
        pendingRefresh?.cancel()
    }

    private func installListListener() {
        // List changes (process appeared / exited) arrive as HAL notifications.
        listListener = AudioObjectID.system.listen(kAudioHardwarePropertyProcessObjectList) {
            Task { @MainActor [weak self] in self?.scheduleRefresh() }
        }
    }

    /// Coalesces listener bursts: HAL fires once per process and once per
    /// output-state flip, often a dozen times within a few milliseconds.
    private func scheduleRefresh() {
        pendingRefresh?.cancel()
        pendingRefresh = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(100))
            guard !Task.isCancelled else { return }
            self?.refresh()
        }
    }

    func refresh() {
        guard let objectIDs = try? AudioObjectID.readProcessList() else {
            Self.logger.error("Failed to read HAL process list")
            return
        }

        struct Group {
            let id: pid_t
            let key: String
            let name: String
            let isRegular: Bool
            var objects: [AudioObjectID] = []
            var playing = false
            var recording = false
        }
        var groups: [String: Group] = [:]

        for objectID in objectIDs {
            guard let pid = try? objectID.readProcessPID() else { continue }

            // Helper processes answer to the app the user knows; a browser tab's
            // audio belongs to the browser. A standalone program started from a
            // terminal, an IDE or an agent (a game, a test run, a CLI player)
            // gets its own row instead of hiding inside the app that launched it.
            guard let identity = Self.identity(for: pid) else { continue }

            var group = groups[identity.key] ?? Group(
                id: identity.id, key: identity.key, name: identity.name,
                isRegular: identity.isRegular
            )
            group.objects.append(objectID)
            group.playing = group.playing || objectID.readProcessIsRunningOutput()
            group.recording = group.recording || objectID.readProcessIsRunningInput()
            groups[identity.key] = group
        }

        var nextApps = groups.values.compactMap { group -> AudioApp? in
            // Regular apps always; agents and helpers only while they actually
            // play or record — keeps Control Center, Siri, and GPU helpers out
            // without dropping background recorders (meeting helpers).
            guard group.isRegular || group.playing || group.recording
                || retainedBundleIDs.contains(group.key)
            else { return nil }
            return AudioApp(
                id: group.id,
                bundleID: group.key,
                name: group.name,
                objectIDs: group.objects.sorted(),
                isPlaying: group.playing,
                isRecording: group.recording
            )
        }
        nextApps = AudioApp.coalescedByBundleID(nextApps)

        // Playing apps first, then alphabetical; stable for equal keys.
        nextApps.sort {
            if $0.isPlaying != $1.isPlaying { return $0.isPlaying }
            return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }

        if nextApps != apps {
            apps = nextApps
            let names = nextApps.map { "\($0.name)\($0.isPlaying ? "*" : "")" }.joined(separator: ", ")
            // App names stay redacted in the unified log (default .private).
            Self.logger.info("Apps: \(nextApps.count)/\(objectIDs.count) HAL processes — \(names)")
        }
    }

    // MARK: - Process identity

    struct Identity {
        let id: pid_t
        /// Volume/tap key: the bundle identifier for apps, `exe:<path>` for
        /// standalone programs (see `ProcessIdentity`).
        let key: String
        let name: String
        let isRegular: Bool
    }

    static func identity(for pid: pid_t) -> Identity? {
        let ownBundleID = Bundle.main.bundleIdentifier
        let ownerPID = responsiblePID(for: pid)
        let owner = NSRunningApplication(processIdentifier: ownerPID)
        let process = NSRunningApplication(processIdentifier: pid)

        switch ProcessIdentity.resolve(
            pid: pid,
            ownerPID: ownerPID,
            executablePath: executablePath(for: pid),
            ownerBundlePath: owner?.bundleURL?.standardizedFileURL.path,
            processBundleID: process?.bundleIdentifier
        ) {
        case let .ownBundle(bundleID):
            guard bundleID != ownBundleID else { return nil }
            return Identity(
                id: pid, key: bundleID,
                name: process?.localizedName ?? bundleID,
                isRegular: process?.activationPolicy == .regular
            )
        case let .standalone(key, name):
            return Identity(
                id: pid, key: key,
                name: process?.localizedName ?? name,
                isRegular: process?.activationPolicy == .regular
            )
        case .responsibleApp:
            guard let running = owner ?? process,
                  let bundleID = running.bundleIdentifier,
                  bundleID != ownBundleID
            else { return nil }
            return Identity(
                id: running.processIdentifier, key: bundleID,
                name: running.localizedName ?? bundleID,
                isRegular: running.activationPolicy == .regular
            )
        }
    }

    static func executablePath(for pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        return URL(fileURLWithPath: String(cString: buffer)).standardizedFileURL.path
    }

    // MARK: - Responsible process lookup

    private typealias ResponsiblePIDFunction = @convention(c) (pid_t) -> pid_t

    /// `responsibility_get_pid_responsible_for_pid` maps helper processes to
    /// the app that spawned them — the same attribution TCC uses. Private SPI:
    /// not in any public header, but stable since macOS 10.14 and widely used
    /// in open-source tools. If it ever disappears, the `?? pid` fallback
    /// degrades gracefully to per-helper attribution (browser audio shows as
    /// its helper process instead of the browser).
    private static let responsiblePIDFunction: ResponsiblePIDFunction? = {
        guard let handle = dlopen(nil, RTLD_NOW),
              let symbol = dlsym(handle, "responsibility_get_pid_responsible_for_pid")
        else { return nil }
        return unsafeBitCast(symbol, to: ResponsiblePIDFunction.self)
    }()

    static func responsiblePID(for pid: pid_t) -> pid_t {
        guard let function = responsiblePIDFunction else { return pid }
        let owner = function(pid)
        return owner > 0 ? owner : pid
    }
}
