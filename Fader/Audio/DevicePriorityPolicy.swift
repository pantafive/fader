import Foundation

/// The user's device ranking: the full display order, plus the subset of
/// devices the user has personally dragged. Ranking every visible row is a
/// display necessity (a drop position must persist), so `order` alone cannot
/// mean consent — `armed` does.
struct DeviceRanking {
    var order: [String] = []
    var armed: Set<String> = []
    /// UIDs one device has had across USB resets; a drag moves them together.
    var aliasGroups: [[String]] = []

    var rankedUIDs: Set<String> {
        armed.union(order)
    }

    /// Both UIDs belong to one device, as a past reset showed.
    func linked(_ lhs: String, _ rhs: String) -> Bool {
        aliasGroups.contains { $0.contains(lhs) && $0.contains(rhs) }
    }

    /// Ranks a device's new UID right after its old one and copies its
    /// consent, keeping the old UID: that is usually the stable serial-based
    /// UID the device returns under on its next clean plug-in. A stale entry
    /// under the new UID gives way. Links the two UIDs even for an unranked
    /// device, so a later drag ranks both. Returns whether anything changed.
    mutating func alias(_ old: String, as new: String) -> Bool {
        guard old != new else { return false }
        let before = (order, armed, Set(aliasGroups))
        if order.contains(old) {
            order.removeAll { $0 == new }
            if let index = order.firstIndex(of: old) {
                order.insert(new, at: index + 1)
            }
        }
        if armed.contains(old) {
            armed.insert(new)
        }
        let joined = aliasGroups.filter { $0.contains(old) || $0.contains(new) }
        aliasGroups.removeAll { $0.contains(old) || $0.contains(new) }
        aliasGroups.append(Set(joined.joined()).union([old, new]).sorted())
        return before != (order, armed, Set(aliasGroups))
    }

    /// Applies a drag of the visible rows. The device's hidden UIDs follow
    /// its row, and the moved device arms under all of them: it may return
    /// under any one after the next reset.
    mutating func reorder(visible: [String], moved: String) {
        order = DevicePriorityStore.merge(stored: order, visible: visible)
        let shown = Set(visible)
        for uid in visible {
            guard let group = aliasGroups.first(where: { $0.contains(uid) }) else { continue }
            let hidden = group.filter { !shown.contains($0) }
            guard !hidden.isEmpty else { continue }
            order.removeAll { hidden.contains($0) }
            if let index = order.firstIndex(of: uid) {
                order.insert(contentsOf: hidden, at: index + 1)
            }
        }
        armed.insert(moved)
        armed.formUnion(aliasGroups.first { $0.contains(moved) } ?? [])
    }
}

/// Pure decisions around the user's device-priority list — display order and
/// auto-switch gating — split from AudioDeviceMonitor so the branchy parts
/// are unit-testable without a HAL. The monitor stays the only HAL toucher.
enum DevicePriorityPolicy {
    /// Position in the priority list; unranked devices sink to `Int.max`.
    static func rank(_ uid: String, priority: [String]) -> Int {
        priority.firstIndex(of: uid) ?? Int.max
    }

    /// Ranked devices in priority order first, unranked after, alphabetical
    /// within equal rank.
    static func ordered(_ list: [AudioDevice], priority: [String]) -> [AudioDevice] {
        list.sorted {
            let lhs = rank($0.uid, priority: priority)
            let rhs = rank($1.uid, priority: priority)
            if lhs != rhs { return lhs < rhs }
            return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    /// What a device-list refresh means for the default output.
    enum AutoSwitch: Equatable {
        case stay
        /// The previous default disappeared; route to the best-ranked device left.
        case fallback(toUID: String)
        /// Exactly one ranked device appeared and it outranks the default.
        case hotplug(toUID: String)
    }

    /// Gated to explicit events so auto-switch never fights a manual choice:
    /// - the previous default disappeared → override macOS's fallback with
    ///   the best-ranked armed device still present — only once the current
    ///   default is readable: mid USB re-enumeration the HAL reports none,
    ///   often while macOS has already re-selected the returning device;
    /// - exactly one armed device appeared (hotplug, not a wake storm) and
    ///   it outranks the current default → switch to it.
    ///
    /// Only armed devices (see DeviceRanking) are candidates.
    static func autoSwitch(presentUIDs: [String],
                           previousUIDs: Set<String>,
                           ranking: DeviceRanking,
                           previousDefaultUID: String?,
                           currentDefaultUID: String?) -> AutoSwitch {
        let priority = ranking.order
        func eligible(_ uid: String) -> Bool {
            ranking.armed.contains(uid) && rank(uid, priority: priority) != Int.max
        }

        if let previous = previousDefaultUID, previousUIDs.contains(previous),
           !presentUIDs.contains(previous) {
            if let currentDefaultUID, let fallback = presentUIDs
                .filter(eligible)
                .min(by: { rank($0, priority: priority) < rank($1, priority: priority) }),
               fallback != currentDefaultUID {
                return .fallback(toUID: fallback)
            }
            return .stay
        }

        let appeared = presentUIDs.filter { !previousUIDs.contains($0) && eligible($0) }
        guard appeared.count == 1, let candidate = appeared.first, let currentDefaultUID,
              rank(candidate, priority: priority) < rank(currentDefaultUID, priority: priority)
        else { return .stay }
        return .hotplug(toUID: candidate)
    }
}
