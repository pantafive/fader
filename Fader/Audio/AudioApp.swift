import AppKit
import CoreAudio

/// A running application that owns one or more HAL audio processes.
/// Browsers and Electron apps play audio from helper processes; they group
/// under the responsible application here.
struct AudioApp: Identifiable, Hashable {
    let id: pid_t
    /// Volume, tap and pin key: the bundle identifier for an app,
    /// `exe:<path>` for a program without a bundle (see `ProcessIdentity`).
    let key: String
    let name: String
    let objectIDs: [AudioObjectID]
    let isPlaying: Bool
    let isRecording: Bool

    /// The app's bundle identifier; nil for a program without a bundle.
    var bundleID: String? {
        key.hasPrefix(ProcessIdentity.standaloneKeyPrefix) ? nil : key
    }

    /// App icon resolved through NSRunningApplication; cheap, AppKit caches it.
    @MainActor
    var icon: NSImage {
        #if RENDER_SHOTS
            // Render harness has no live process behind its demo pids; fetch the
            // real icon by bundle id so screenshots show app marks, not the grey
            // generic-application placeholder.
            if RenderHarness.isActive, let bundleID, let demo = RenderHarness.demoIcon(forBundleID: bundleID) {
                return demo
            }
        #endif
        // A program without a bundle has no app icon, but its file has one
        // (the executable icon), running or not.
        if let path = ProcessIdentity.executablePath(forKey: key) {
            return NSWorkspace.shared.icon(forFile: path)
        }
        if let icon = NSRunningApplication(processIdentifier: id)?.icon { return icon }
        // A pinned app that isn't running has no process to ask.
        if let bundleID, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            return NSWorkspace.shared.icon(forFile: url.path)
        }
        return NSWorkspace.shared.icon(for: .applicationBundle)
    }
}

extension AudioApp {
    /// Whether the process monitor publishes an app. Regular apps always;
    /// agents, helpers and programs without a bundle only while they play or
    /// record — keeps Control Center, Siri and GPU helpers out without
    /// dropping background recorders (meeting helpers) — or while retained.
    static func isListed(key: String, isRegular: Bool, isPlaying: Bool, isRecording: Bool,
                         retained: Set<String>) -> Bool {
        isRegular || isPlaying || isRecording || retained.contains(key)
    }

    /// Keys the monitor lists while silent: pinned apps, and apps with a
    /// saved non-neutral volume. Such an app's tap then exists before its
    /// next sound. Without it, the app shows up only on the 2 s playing
    /// poll: until then it plays at full volume, and a short sound is over
    /// before the tap is built.
    static func retainedKeys(pinned: [PinnedApp], volumes: [String: AppVolume]) -> Set<String> {
        Set(pinned.map(\.key)).union(volumes.filter { !$0.value.isNeutral }.keys)
    }

    /// The mixer's rows: running apps that are audible, adjusted, or pinned —
    /// hiding a silent adjusted app would strand its saved volume — plus an
    /// idle row for each pinned app that isn't running. A pinned app that
    /// runs keeps its single row: the running entry replaces the idle one.
    static func mixerRows(running: [AudioApp], pinned: [PinnedApp],
                          volumes: [String: AppVolume]) -> [AudioApp] {
        let pinnedIDs = Set(pinned.map(\.key))
        let runningIDs = Set(running.map(\.key))
        var rows = running.filter {
            $0.isPlaying || pinnedIDs.contains($0.key) || volumes[$0.key]?.isNeutral == false
        }
        for (index, app) in pinned.enumerated() where !runningIDs.contains(app.key) {
            // Negative ids can't collide with a real pid.
            rows.append(AudioApp(id: -pid_t(index + 1), key: app.key, name: app.name,
                                 objectIDs: [], isPlaying: false, isRecording: false))
        }
        // Same order AudioProcessMonitor publishes: playing first, then by name.
        return rows.sorted {
            if $0.isPlaying != $1.isPlaying { return $0.isPlaying }
            return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }
}

extension AudioApp {
    /// Multiple independently launched copies of one application can own
    /// different HAL process objects while sharing a key. Fader exposes one
    /// slider per key, so fold those copies together instead of
    /// letting a duplicate dictionary key trap the main actor.
    static func coalescedByKey(_ apps: [AudioApp]) -> [AudioApp] {
        var indices: [String: Int] = [:]
        var result: [AudioApp] = []

        for app in apps {
            guard let index = indices[app.key] else {
                indices[app.key] = result.count
                result.append(app)
                continue
            }

            let existing = result[index]
            let representative = existing.id <= app.id ? existing : app
            result[index] = AudioApp(
                id: representative.id,
                key: app.key,
                name: representative.name,
                objectIDs: Array(Set(existing.objectIDs + app.objectIDs)).sorted(),
                isPlaying: existing.isPlaying || app.isPlaying,
                isRecording: existing.isRecording || app.isRecording
            )
        }
        return result
    }
}
