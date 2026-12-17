import CoreAudio
import Foundation

/// What a USB audio device looks like apart from its UID. A USB device's UID
/// embeds its serial number, and when a reset leaves the serial descriptor
/// unreadable the device re-enumerates under a location-based UID instead,
/// so the same hardware comes back as a "new" device. The model UID carries
/// the USB vendor and product IDs; together with the name and manufacturer
/// it separates models even when their names are generic. Channel layout is
/// left out on purpose: the same re-enumeration can expose fewer streams.
struct DeviceIdentity: Hashable {
    let modelUID: String
    let name: String
    let manufacturer: String

    /// Only USB devices get an identity: built-in UIDs never change, and a
    /// Bluetooth UID is the MAC address, so a new Bluetooth UID is always a
    /// different device.
    init?(transport: UInt32, modelUID: String?, name: String, manufacturer: String?) {
        guard transport == kAudioDeviceTransportTypeUSB, let modelUID, !modelUID.isEmpty else { return nil }
        self.modelUID = modelUID
        self.name = name
        self.manufacturer = manufacturer ?? ""
    }
}

/// Recognizes a ranked or default device that vanished and came back under a
/// new UID with the same identity, so the monitor can carry its rank over and
/// put it back as the default. Pure state machine; the monitor feeds it every
/// device-list refresh.
struct DeviceReturnPolicy {
    struct Rename: Equatable {
        let from: String
        let to: String
    }

    struct Outcome: Equatable {
        var renames: [Rename] = []
        /// New UID to make the default again; nil when nothing to restore.
        var restoreUID: String?
        /// Vanished UIDs given up because more than one device could be them.
        var ambiguousUIDs: [String] = []
    }

    /// A reset with an unreadable serial descriptor took about 5 s to
    /// re-enumerate; slow ones take 10 s. Long enough for those, short enough
    /// that a device plugged in much later is treated as a fresh choice.
    static let window: TimeInterval = 30

    private struct Pending {
        let identity: DeviceIdentity
        let vanishedAt: Date
        /// UIDs present just before the device vanished; anything else with
        /// the same identity is a candidate for the returning device.
        let knownUIDs: Set<String>
        /// Ranked or default; untracked entries only count toward ambiguity.
        let tracked: Bool
        /// Another device with the same identity was connected at the time.
        let hadTwin: Bool
        var restore: Bool
        /// The default that replaced the vanished device (macOS's choice or
        /// Fader's own fallback). Any other default means someone chose.
        var fallbackUID: String?
    }

    private var pending: [String: Pending] = [:]

    /// One device-list refresh as the monitor saw it.
    struct Snapshot {
        let devices: [AudioDevice]
        let defaultUID: String?
    }

    mutating func refresh(previous: Snapshot, current: Snapshot, trackedUIDs: Set<String>,
                          now: Date) -> Outcome {
        recordVanished(previous: previous, current: current, trackedUIDs: trackedUIDs, now: now)
        // Mid re-enumeration the HAL reports no default; decide once it does.
        guard !pending.isEmpty, let currentDefaultUID = current.defaultUID else { return Outcome() }
        trackDefault(currentDefaultUID)
        return matchReturned(current.devices, defaultUID: currentDefaultUID)
    }

    private mutating func recordVanished(previous: Snapshot, current: Snapshot, trackedUIDs: Set<String>,
                                         now: Date) {
        let currentUIDs = Set(current.devices.map(\.uid))
        let previousUIDs = Set(previous.devices.map(\.uid))
        // Same-UID returns are macOS's (and InputReconnectPolicy's) business.
        pending = pending.filter { uid, entry in
            !currentUIDs.contains(uid) && now.timeIntervalSince(entry.vanishedAt) <= Self.window
        }
        // Every vanished device is recorded, ranked or not: an identical
        // unranked device resetting alongside must make the match ambiguous.
        for device in previous.devices where !currentUIDs.contains(device.uid) {
            guard let identity = device.identity else { continue }
            let wasDefault = device.uid == previous.defaultUID
            let hadTwin = previous.devices.contains { $0.uid != device.uid && $0.identity == identity }
            pending[device.uid] = Pending(
                identity: identity, vanishedAt: now, knownUIDs: previousUIDs,
                tracked: wasDefault || trackedUIDs.contains(device.uid), hadTwin: hadTwin,
                restore: wasDefault, fallbackUID: nil
            )
        }
    }

    /// The first default after a vanish is the fallback; a later different
    /// one is a deliberate choice that cancels the restore.
    private mutating func trackDefault(_ defaultUID: String) {
        for uid in pending.keys where uid != defaultUID {
            if let fallback = pending[uid]?.fallbackUID {
                if fallback != defaultUID { pending[uid]?.restore = false }
            } else {
                pending[uid]?.fallbackUID = defaultUID
            }
        }
    }

    private mutating func matchReturned(_ devices: [AudioDevice], defaultUID: String) -> Outcome {
        var outcome = Outcome()
        let vanishedPerIdentity = Dictionary(grouping: pending.values, by: \.identity).mapValues(\.count)
        for (uid, entry) in pending.sorted(by: { $0.key < $1.key }) {
            let sameIdentity = devices.filter { $0.identity == entry.identity }
            let candidates = sameIdentity.filter { !entry.knownUIDs.contains($0.uid) }
            guard !candidates.isEmpty else { continue }
            pending[uid] = nil
            // Any other device with the same identity — connected, vanished
            // or just appeared — leaves no way to tell which one returned.
            guard !entry.hadTwin, candidates.count == 1, sameIdentity.count == 1,
                  vanishedPerIdentity[entry.identity] == 1, let returned = candidates.first
            else {
                if entry.tracked { outcome.ambiguousUIDs.append(uid) }
                continue
            }
            guard entry.tracked else { continue }
            outcome.renames.append(Rename(from: uid, to: returned.uid))
            if entry.restore, defaultUID != returned.uid {
                outcome.restoreUID = returned.uid
            }
        }
        return outcome
    }

    /// A manual choice in Fader while waiting: carry ranks over, but leave
    /// the default alone.
    mutating func cancelRestore() {
        for uid in pending.keys {
            pending[uid]?.restore = false
        }
    }

    /// Fader's own write (fallback or reconnect) is the fallback, not a choice.
    mutating func didSwitch(to uid: String) {
        for key in pending.keys where key != uid {
            pending[key]?.fallbackUID = uid
        }
    }
}
