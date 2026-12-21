import CoreAudio
import Foundation
import Testing

private let builtIn = ReturnFixture.builtIn
private let start = Date(timeIntervalSince1970: 1000)

private func usb(_ uid: String, name: String = "USB Mic", model: String? = ReturnFixture.model) -> AudioDevice {
    ReturnFixture.usb(uid, name: name, model: model)
}

@Suite("DeviceReturnPolicy safeguards")
struct DeviceReturnSafeguardTests {
    /// Telling them apart needs no guess: the twin kept its UID, so the one
    /// new UID belongs to the one device that vanished.
    @Test("an identical device connected throughout does not block the match")
    func twinConnectedThroughout() {
        var policy = DeviceReturnPolicy()
        let twin = usb("usb-twin")
        _ = policy.refresh(
            previous: .init(devices: [usb("usb-a"), twin, builtIn], defaultUID: "usb-a"),
            current: .init(devices: [twin, builtIn], defaultUID: "built-in"),
            ranking: DeviceRanking()
        )

        let returned = policy.refresh(
            previous: .init(devices: [twin, builtIn], defaultUID: "built-in"),
            current: .init(devices: [usb("usb-b"), twin, builtIn], defaultUID: "built-in"),
            ranking: DeviceRanking()
        )

        #expect(returned == .init(renames: [.init(from: "usb-a", to: "usb-b")], restoreUID: "usb-b"))
    }

    @Test("an identical device returning under its own UID does not block the match")
    func twinReturnedUnderOwnUID() {
        var policy = DeviceReturnPolicy()
        _ = policy.refresh(
            previous: .init(devices: [usb("usb-a"), usb("usb-twin"), builtIn], defaultUID: "usb-a"),
            current: .init(devices: [builtIn], defaultUID: "built-in"),
            ranking: DeviceRanking()
        )

        let returned = policy.refresh(
            previous: .init(devices: [builtIn], defaultUID: "built-in"),
            current: .init(devices: [usb("usb-b"), usb("usb-twin"), builtIn], defaultUID: "built-in"),
            ranking: DeviceRanking()
        )

        #expect(returned == .init(renames: [.init(from: "usb-a", to: "usb-b")], restoreUID: "usb-b"))
    }

    /// Accepted cost of matching without a time limit: the twin's entry
    /// never expires, and until Fader restarts nothing tells its return
    /// apart from the other device's.
    @Test("an identical device unplugged earlier keeps a later return ambiguous")
    func staleTwin() {
        var policy = DeviceReturnPolicy()
        _ = policy.refresh(
            previous: .init(devices: [usb("usb-a"), usb("usb-twin"), builtIn], defaultUID: "usb-a"),
            current: .init(devices: [usb("usb-a"), builtIn], defaultUID: "usb-a"),
            ranking: DeviceRanking()
        )
        _ = policy.refresh(
            previous: .init(devices: [usb("usb-a"), builtIn], defaultUID: "usb-a"),
            current: .init(devices: [builtIn], defaultUID: "built-in"),
            ranking: DeviceRanking()
        )

        let returned = policy.refresh(
            previous: .init(devices: [builtIn], defaultUID: "built-in"),
            current: .init(devices: [usb("usb-b"), builtIn], defaultUID: "built-in"),
            ranking: DeviceRanking()
        )

        #expect(returned == .init(ambiguousUIDs: ["usb-a"]))
    }

    /// Another unit of the model, with its own rank, plugged in hours after
    /// the first was unplugged took its rank, consent and the default.
    @Test("bug: a second unit with its own rank plugged in hours later stays itself")
    func rankedUnitLater() {
        var policy = DeviceReturnPolicy()
        let ranking = DeviceRanking(order: ["usb-1", "built-in", "usb-2"], armed: ["usb-1"])
        _ = policy.refresh(
            previous: .init(devices: [usb("usb-1"), builtIn], defaultUID: "usb-1"),
            current: .init(devices: [builtIn], defaultUID: "built-in"),
            ranking: ranking, now: start
        )

        let returned = policy.refresh(
            previous: .init(devices: [builtIn], defaultUID: "built-in"),
            current: .init(devices: [usb("usb-2"), builtIn], defaultUID: "built-in"),
            ranking: ranking, now: start.addingTimeInterval(3 * 3600)
        )

        #expect(returned == .init())
    }

    /// A drag ranks every visible row, so both UIDs of one microphone can be
    /// ranked without a link. A reset is quick enough to match them anyway.
    @Test("a quick reset to a ranked, unlinked UID still matches")
    func rankedUnlinkedReset() {
        var policy = DeviceReturnPolicy()
        let ranking = DeviceRanking(order: ["usb-serial", "built-in", "usb-location"])
        _ = policy.refresh(
            previous: .init(devices: [usb("usb-serial"), builtIn], defaultUID: "usb-serial"),
            current: .init(devices: [builtIn], defaultUID: "built-in"),
            ranking: ranking, now: start
        )

        let returned = policy.refresh(
            previous: .init(devices: [builtIn], defaultUID: "built-in"),
            current: .init(devices: [usb("usb-location"), builtIn], defaultUID: "built-in"),
            ranking: ranking, now: start.addingTimeInterval(DeviceReturnPolicy.unlinkedRankedWindow)
        )

        #expect(returned == .init(renames: [.init(from: "usb-serial", to: "usb-location")],
                                  restoreUID: "usb-location"))
    }

    @Test("a ranked UID linked by an earlier reset matches at any delay")
    func rankedLinkedLate() {
        var policy = DeviceReturnPolicy()
        let ranking = DeviceRanking(order: ["usb-serial", "built-in", "usb-location"],
                                    aliasGroups: [["usb-location", "usb-serial"]])
        _ = policy.refresh(
            previous: .init(devices: [usb("usb-serial"), builtIn], defaultUID: "usb-serial"),
            current: .init(devices: [builtIn], defaultUID: "built-in"),
            ranking: ranking, now: start
        )

        let returned = policy.refresh(
            previous: .init(devices: [builtIn], defaultUID: "built-in"),
            current: .init(devices: [usb("usb-location"), builtIn], defaultUID: "built-in"),
            ranking: ranking, now: start.addingTimeInterval(3 * 3600)
        )

        #expect(returned == .init(renames: [.init(from: "usb-serial", to: "usb-location")],
                                  restoreUID: "usb-location"))
    }

    @Test("two identical devices appearing at once make the return ambiguous")
    func ambiguousCandidates() {
        var policy = DeviceReturnPolicy()
        _ = policy.refresh(
            previous: .init(devices: [usb("usb-a"), builtIn], defaultUID: "usb-a"),
            current: .init(devices: [builtIn], defaultUID: "built-in"),
            ranking: DeviceRanking()
        )

        let returned = policy.refresh(
            previous: .init(devices: [builtIn], defaultUID: "built-in"),
            current: .init(devices: [usb("usb-b"), usb("usb-c"), builtIn], defaultUID: "built-in"),
            ranking: DeviceRanking()
        )

        #expect(returned == .init(ambiguousUIDs: ["usb-a"]))
    }

    @Test("two identical devices vanishing at once make the return ambiguous")
    func ambiguousVanished() {
        var policy = DeviceReturnPolicy()
        _ = policy.refresh(
            previous: .init(devices: [usb("usb-a"), usb("usb-b"), builtIn], defaultUID: "usb-a"),
            current: .init(devices: [builtIn], defaultUID: "built-in"),
            ranking: DeviceRanking(order: ["usb-b"])
        )

        let returned = policy.refresh(
            previous: .init(devices: [builtIn], defaultUID: "built-in"),
            current: .init(devices: [usb("usb-c"), builtIn], defaultUID: "built-in"),
            ranking: DeviceRanking()
        )

        #expect(returned == .init(ambiguousUIDs: ["usb-a", "usb-b"]))
    }

    /// A hub reset two identical microphones; the unranked one came back
    /// first under a new UID and was taken for the default one.
    @Test("bug: an unranked identical device resetting alongside makes the return ambiguous")
    func bugUnrankedTwinSameRefresh() {
        var policy = DeviceReturnPolicy()
        _ = policy.refresh(
            previous: .init(devices: [usb("usb-a"), usb("usb-b"), builtIn], defaultUID: "usb-a"),
            current: .init(devices: [builtIn], defaultUID: "built-in"),
            ranking: DeviceRanking()
        )

        let returned = policy.refresh(
            previous: .init(devices: [builtIn], defaultUID: "built-in"),
            current: .init(devices: [usb("usb-b-location"), builtIn], defaultUID: "built-in"),
            ranking: DeviceRanking()
        )

        #expect(returned == .init(ambiguousUIDs: ["usb-a"]))
    }

    @Test("an unranked identical device vanishing one refresh earlier makes the return ambiguous")
    func unrankedTwinEarlierRefresh() {
        var policy = DeviceReturnPolicy()
        _ = policy.refresh(
            previous: .init(devices: [usb("usb-a"), usb("usb-b"), builtIn], defaultUID: "usb-a"),
            current: .init(devices: [usb("usb-a"), builtIn], defaultUID: "usb-a"),
            ranking: DeviceRanking()
        )
        _ = policy.refresh(
            previous: .init(devices: [usb("usb-a"), builtIn], defaultUID: "usb-a"),
            current: .init(devices: [builtIn], defaultUID: "built-in"),
            ranking: DeviceRanking()
        )

        let returned = policy.refresh(
            previous: .init(devices: [builtIn], defaultUID: "built-in"),
            current: .init(devices: [usb("usb-b-location"), builtIn], defaultUID: "built-in"),
            ranking: DeviceRanking()
        )

        #expect(returned == .init(ambiguousUIDs: ["usb-a"]))
    }

    @Test("a shared name alone is not the same device", arguments: [
        usb("usb-b", model: "USB Mic:9999:0001"),
        usb("usb-b", model: nil),
        AudioDevice(id: AudioDeviceID(0), uid: "usb-b", name: "USB Mic",
                    transport: kAudioDeviceTransportTypeBluetooth, outputDataSource: 0, inputDataSource: 0),
    ])
    func differentDevice(newcomer: AudioDevice) {
        var policy = DeviceReturnPolicy()
        _ = policy.refresh(
            previous: .init(devices: [usb("usb-a"), builtIn], defaultUID: "usb-a"),
            current: .init(devices: [builtIn], defaultUID: "built-in"),
            ranking: DeviceRanking()
        )

        let returned = policy.refresh(
            previous: .init(devices: [builtIn], defaultUID: "built-in"),
            current: .init(devices: [newcomer, builtIn], defaultUID: "built-in"),
            ranking: DeviceRanking()
        )

        #expect(returned == .init())
    }

    @Test("honors a default chosen outside Fader while waiting")
    func externalChoice() {
        var policy = DeviceReturnPolicy()
        let other = usb("other", name: "Other Mic", model: "Other:1:1")
        _ = policy.refresh(
            previous: .init(devices: [usb("usb-a"), builtIn, other], defaultUID: "usb-a"),
            current: .init(devices: [builtIn, other], defaultUID: "built-in"),
            ranking: DeviceRanking()
        )
        _ = policy.refresh(
            previous: .init(devices: [builtIn, other], defaultUID: "built-in"),
            current: .init(devices: [builtIn, other], defaultUID: "other"),
            ranking: DeviceRanking()
        )

        let returned = policy.refresh(
            previous: .init(devices: [builtIn, other], defaultUID: "other"),
            current: .init(devices: [usb("usb-b"), builtIn, other], defaultUID: "other"),
            ranking: DeviceRanking()
        )

        #expect(returned == .init(renames: [.init(from: "usb-a", to: "usb-b")]))
    }

    @Test("honors a manual selection in Fader while waiting")
    func manualChoice() {
        var policy = DeviceReturnPolicy()
        _ = policy.refresh(
            previous: .init(devices: [usb("usb-a"), builtIn], defaultUID: "usb-a"),
            current: .init(devices: [builtIn], defaultUID: "built-in"),
            ranking: DeviceRanking()
        )
        policy.cancelRestore()
        policy.didSwitch(to: "built-in")

        let returned = policy.refresh(
            previous: .init(devices: [builtIn], defaultUID: "built-in"),
            current: .init(devices: [usb("usb-b"), builtIn], defaultUID: "built-in"),
            ranking: DeviceRanking()
        )

        #expect(returned == .init(renames: [.init(from: "usb-a", to: "usb-b")]))
    }

    @Test("Fader's own fallback write does not cancel the restore")
    func ownFallback() {
        var policy = DeviceReturnPolicy()
        let dock = usb("dock", name: "Dock", model: "Dock:2:2")
        _ = policy.refresh(
            previous: .init(devices: [usb("usb-a"), builtIn, dock], defaultUID: "usb-a"),
            current: .init(devices: [builtIn, dock], defaultUID: "built-in"),
            ranking: DeviceRanking()
        )
        policy.didSwitch(to: "dock")

        let returned = policy.refresh(
            previous: .init(devices: [builtIn, dock], defaultUID: "dock"),
            current: .init(devices: [usb("usb-b"), builtIn, dock], defaultUID: "dock"),
            ranking: DeviceRanking()
        )

        #expect(returned.restoreUID == "usb-b")
    }
}

@Suite("DeviceRanking.alias")
struct DeviceRankingAliasTests {
    /// The rank moved to a location-based UID, so the next clean plug-in
    /// under the serial-based UID found the device unranked and unarmed.
    @Test("bug: keeps the original UID's rank and consent")
    func bugKeepsOriginal() {
        var ranking = DeviceRanking(order: ["built-in", "usb-serial", "dock"], armed: ["usb-serial"])

        let changed = ranking.alias("usb-serial", as: "usb-location")

        #expect(changed)
        #expect(ranking.order == ["built-in", "usb-serial", "usb-location", "dock"])
        #expect(ranking.armed == ["usb-serial", "usb-location"])
    }

    @Test("moves a stale entry under the new UID next to the old one")
    func dedupes() {
        var ranking = DeviceRanking(order: ["usb-b", "built-in", "usb-a"], armed: ["usb-a"])

        let changed = ranking.alias("usb-a", as: "usb-b")

        #expect(changed)
        #expect(ranking.order == ["built-in", "usb-a", "usb-b"])
        #expect(ranking.armed == ["usb-a", "usb-b"])
    }

    @Test("links an unranked device's UIDs without ranking it")
    func unranked() {
        var ranking = DeviceRanking(order: ["built-in"], armed: ["built-in"])

        let changed = ranking.alias("usb-a", as: "usb-b")
        let again = ranking.alias("usb-a", as: "usb-b")

        #expect(changed)
        #expect(!again)
        #expect(ranking.order == ["built-in"])
        #expect(ranking.aliasGroups == [["usb-a", "usb-b"]])
    }
}

@Suite("DeviceRanking.reorder")
struct DeviceRankingReorderTests {
    /// A drag moved only the visible location-based UID. After a restart the
    /// device came back under its serial-based UID, with nothing to match it
    /// against, at its old place above the drag and without consent.
    @Test("bug: a drag after a reset holds when the device returns under its old UID")
    func bugDragAfterReset() {
        var ranking = DeviceRanking(order: ["usb-serial", "built-in"], armed: [])
        _ = ranking.alias("usb-serial", as: "usb-location")

        ranking.reorder(visible: ["built-in", "usb-location"], moved: "usb-location")

        let shown = DevicePriorityPolicy.ordered([ReturnFixture.usb("usb-serial"), ReturnFixture.builtIn],
                                                 priority: ranking.order)
        #expect(shown.map(\.uid) == ["built-in", "usb-serial"])
        #expect(ranking.armed == ["usb-serial", "usb-location"])
    }

    @Test("a first drag of a device never ranked before ranks and arms its old UID too")
    func firstDragAfterReset() {
        var ranking = DeviceRanking(order: [], armed: [])
        _ = ranking.alias("usb-serial", as: "usb-location")

        ranking.reorder(visible: ["usb-location", "built-in"], moved: "usb-location")

        #expect(ranking.order == ["usb-location", "usb-serial", "built-in"])
        #expect(ranking.armed == ["usb-location", "usb-serial"])
    }

    @Test("a device seen under three UIDs moves as one")
    func threeUIDs() {
        var ranking = DeviceRanking(order: ["usb-a", "dock", "built-in"], armed: [])
        _ = ranking.alias("usb-a", as: "usb-b")
        _ = ranking.alias("usb-b", as: "usb-c")

        ranking.reorder(visible: ["dock", "built-in", "usb-c"], moved: "dock")

        #expect(ranking.order == ["dock", "built-in", "usb-c", "usb-a", "usb-b"])
        #expect(ranking.armed == ["dock"])
    }

    @Test("an identical device under its own UID stays where it is")
    func twinStays() {
        var ranking = DeviceRanking(order: ["usb-a", "usb-twin", "built-in"], armed: [])
        _ = ranking.alias("usb-a", as: "usb-b")

        ranking.reorder(visible: ["built-in", "usb-b"], moved: "usb-b")

        #expect(ranking.order == ["built-in", "usb-twin", "usb-b", "usb-a"])
    }
}
