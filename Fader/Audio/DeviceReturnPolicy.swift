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

/// Recognizes a ranked or default device that vanished and came back, under
/// its own UID or a new UID with the same identity, so the monitor can carry
/// its rank over and put it back as the default. Pure state machine; the
/// monitor feeds it every device-list refresh.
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

    /// A UID with its own rank and no link to the vanished one may be
    /// another unit of the same model (a drag ranks every visible row, so it
    /// may also be the same device seen earlier). Only a return as quick as
    /// a reset links them: observed resets re-enumerated within 8 s.
    static let unlinkedRankedWindow: TimeInterval = 30

    private struct Pending {
        let identity: DeviceIdentity
        let vanishedAt: Date
        /// UIDs present just before the device vanished; anything else with
        /// the same identity is a candidate for the returning device.
        let knownUIDs: Set<String>
        /// Ranked or default; untracked entries only count toward ambiguity.
        let tracked: Bool
        var restore: Bool
        /// The default that replaced the vanished device (macOS's choice or
        /// Fader's own fallback). Any other default means someone chose.
        var fallbackUID: String?
    }

    /// No time limit otherwise: a device can return after a wake or a slow
    /// hub. The match needs a unique identity, and any default chosen after
    /// the fallback cancels the restore.
    private var pending: [String: Pending] = [:]

    /// One device-list refresh as the monitor saw it.
    struct Snapshot {
        let devices: [AudioDevice]
        let defaultUID: String?
    }

    mutating func refresh(previous: Snapshot, current: Snapshot, ranking: DeviceRanking,
                          now: Date = Date()) -> Outcome {
        recordVanished(previous: previous, current: current, trackedUIDs: ranking.rankedUIDs, now: now)
        // Mid re-enumeration the HAL reports no default; decide once it does.
        guard !pending.isEmpty, let currentDefaultUID = current.defaultUID else { return Outcome() }
        trackDefault(currentDefaultUID)
        return matchReturned(current.devices, defaultUID: currentDefaultUID, ranking: ranking, now: now)
    }

    private mutating func recordVanished(previous: Snapshot, current: Snapshot, trackedUIDs: Set<String>,
                                         now: Date) {
        let currentUIDs = Set(current.devices.map(\.uid))
        let previousUIDs = Set(previous.devices.map(\.uid))
        // Every vanished device is recorded, ranked or not: an identical
        // unranked device resetting alongside must make the match ambiguous.
        for device in previous.devices where !currentUIDs.contains(device.uid) {
            guard let identity = device.identity else { continue }
            let wasDefault = device.uid == previous.defaultUID
            pending[device.uid] = Pending(
                identity: identity, vanishedAt: now, knownUIDs: previousUIDs,
                tracked: wasDefault || trackedUIDs.contains(device.uid),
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

    private mutating func matchReturned(_ devices: [AudioDevice], defaultUID: String, ranking: DeviceRanking,
                                        now: Date) -> Outcome {
        var outcome = Outcome()
        let presentUIDs = Set(devices.map(\.uid))
        let stillGone = pending.filter { !presentUIDs.contains($0.key) }
        let vanishedPerIdentity = Dictionary(grouping: stillGone.values, by: \.identity).mapValues(\.count)
        for (uid, entry) in pending.sorted(by: { $0.key < $1.key }) {
            // Back under its own UID: macOS usually restores it, but not
            // after Fader's own fallback write ranked the fallback above it.
            if presentUIDs.contains(uid) {
                pending[uid] = nil
                if entry.restore, defaultUID != uid {
                    outcome.restoreUID = uid
                }
                continue
            }
            // An identical device connected throughout keeps its known UID,
            // so it is not a candidate.
            let late = now.timeIntervalSince(entry.vanishedAt) > Self.unlinkedRankedWindow
            let candidates = devices.filter { device in
                device.identity == entry.identity && !entry.knownUIDs.contains(device.uid)
                    && !(late && ranking.rankedUIDs.contains(device.uid) && !ranking.linked(uid, device.uid))
            }
            guard !candidates.isEmpty else { continue }
            pending[uid] = nil
            // Several new devices, or several vanished ones, with the same
            // identity leave no way to tell which one returned.
            guard candidates.count == 1, vanishedPerIdentity[entry.identity] == 1,
                  let returned = candidates.first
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

    /// A priority switch to a device plugged in after the vanish is the
    /// user's ranking choosing, so the vanished device stays out of the
    /// default. A device that was already connected (a sibling back from the
    /// same hub reset, possibly under a UID linked to its old one) is only
    /// part of the fallback.
    mutating func willHotplug(to uid: String, ranking: DeviceRanking) {
        for (key, entry) in pending
            where !entry.knownUIDs.contains(where: { $0 == uid || ranking.linked($0, uid) }) {
            pending[key]?.restore = false
        }
    }

    /// Fader's own write (fallback or reconnect) is the fallback, not a choice.
    mutating func didSwitch(to uid: String) {
        for key in pending.keys where key != uid {
            pending[key]?.fallbackUID = uid
        }
    }
}
