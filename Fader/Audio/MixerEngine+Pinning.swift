import Foundation

extension MixerEngine {
    func isPinned(_ app: AudioApp) -> Bool {
        pinnedApps.contains { $0.bundleID == app.bundleID }
    }

    /// Keeps an app in the list while it isn't playing, so its volume can be
    /// set before its first sound; syncTaps applies it once the app's process
    /// registers with the HAL.
    func pin(_ app: PinnedApp) {
        guard app.bundleID != Bundle.main.bundleIdentifier,
              !pinnedApps.contains(where: { $0.bundleID == app.bundleID }) else { return }
        pinnedApps.append(app)
        savePinnedApps()
    }

    /// Also resets the app: an unpinned app drops out of the list whenever it
    /// is silent, and a saved mute left behind would keep silencing it with
    /// no visible row to undo it from.
    func unpin(_ app: AudioApp) {
        pinnedApps.removeAll { $0.bundleID == app.bundleID }
        reset(app)
        savePinnedApps()
    }

    /// Every change to volumes or pins lands here, so the monitor's set can't
    /// drift from them.
    func retainSilentApps() {
        let keys = AudioApp.retainedKeys(pinned: pinnedApps, volumes: volumes)
        if keys != processMonitor.retainedBundleIDs { processMonitor.retainedBundleIDs = keys }
    }

    private func savePinnedApps() {
        pinnedStore.save(pinnedApps)
        processMonitor.refresh()
    }
}
