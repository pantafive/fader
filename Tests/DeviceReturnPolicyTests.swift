import CoreAudio
import Foundation
import Testing

private let builtIn = ReturnFixture.builtIn

private func usb(_ uid: String, name: String = "USB Mic", model: String? = ReturnFixture.model) -> AudioDevice {
    ReturnFixture.usb(uid, name: name, model: model)
}

@Suite("DeviceReturnPolicy")
struct DeviceReturnPolicyTests {
    /// Replays a USB reset whose serial read failed: the default microphone
    /// vanishes while the HAL reports no default, macOS falls back to the
    /// built-in microphone, and 5 s later the microphone returns under a
    /// location-based UID with fewer streams.
    @Test("bug: a USB reset with a new UID restores the microphone")
    func bugResetWithNewUID() {
        var policy = DeviceReturnPolicy()
        let before = [usb("usb-serial"), builtIn]
        let gone = [builtIn]
        let back = [usb("usb-location"), builtIn]

        let vanished = policy.refresh(
            previous: .init(devices: before, defaultUID: "usb-serial"),
            current: .init(devices: gone, defaultUID: nil),
            ranking: DeviceRanking()
        )
        let fallback = policy.refresh(
            previous: .init(devices: gone, defaultUID: nil),
            current: .init(devices: gone, defaultUID: "built-in"),
            ranking: DeviceRanking()
        )
        let returned = policy.refresh(
            previous: .init(devices: gone, defaultUID: "built-in"),
            current: .init(devices: back, defaultUID: "built-in"),
            ranking: DeviceRanking()
        )

        #expect(vanished == .init())
        #expect(fallback == .init())
        #expect(returned == .init(renames: [.init(from: "usb-serial", to: "usb-location")],
                                  restoreUID: "usb-location"))
    }

    @Test("vanishing and returning within one debounced refresh still matches")
    func sameRefresh() {
        var policy = DeviceReturnPolicy()

        let returned = policy.refresh(
            previous: .init(devices: [usb("usb-a"), builtIn], defaultUID: "usb-a"),
            current: .init(devices: [usb("usb-b"), builtIn], defaultUID: "built-in"),
            ranking: DeviceRanking()
        )

        #expect(returned == .init(renames: [.init(from: "usb-a", to: "usb-b")], restoreUID: "usb-b"))
    }

    @Test("a ranked device that was not the default only carries its rank over")
    func rankedNotDefault() {
        var policy = DeviceReturnPolicy()
        _ = policy.refresh(
            previous: .init(devices: [usb("usb-a"), builtIn], defaultUID: "built-in"),
            current: .init(devices: [builtIn], defaultUID: "built-in"),
            ranking: DeviceRanking(order: ["usb-a"])
        )

        let returned = policy.refresh(
            previous: .init(devices: [builtIn], defaultUID: "built-in"),
            current: .init(devices: [usb("usb-b"), builtIn], defaultUID: "built-in"),
            ranking: DeviceRanking()
        )

        #expect(returned == .init(renames: [.init(from: "usb-a", to: "usb-b")]))
    }

    @Test("an untracked device that was not the default is ignored")
    func untracked() {
        var policy = DeviceReturnPolicy()
        _ = policy.refresh(
            previous: .init(devices: [usb("usb-a"), builtIn], defaultUID: "built-in"),
            current: .init(devices: [builtIn], defaultUID: "built-in"),
            ranking: DeviceRanking()
        )

        let returned = policy.refresh(
            previous: .init(devices: [builtIn], defaultUID: "built-in"),
            current: .init(devices: [usb("usb-b"), builtIn], defaultUID: "built-in"),
            ranking: DeviceRanking()
        )

        #expect(returned == .init())
    }

    @Test("waits for a readable default before deciding")
    func unreadableDefaultAtReturn() {
        var policy = DeviceReturnPolicy()
        let back = [usb("usb-b"), builtIn]
        _ = policy.refresh(
            previous: .init(devices: [usb("usb-a"), builtIn], defaultUID: "usb-a"),
            current: .init(devices: [builtIn], defaultUID: "built-in"),
            ranking: DeviceRanking()
        )

        let early = policy.refresh(
            previous: .init(devices: [builtIn], defaultUID: "built-in"),
            current: .init(devices: back, defaultUID: nil),
            ranking: DeviceRanking()
        )
        let settled = policy.refresh(
            previous: .init(devices: back, defaultUID: nil),
            current: .init(devices: back, defaultUID: "built-in"),
            ranking: DeviceRanking()
        )

        #expect(early == .init())
        #expect(settled == .init(renames: [.init(from: "usb-a", to: "usb-b")], restoreUID: "usb-b"))
    }

    /// The 30 s window gave up on a device that came back later, after a
    /// slow hub or a wake, and left the fallback as the default.
    @Test("bug: a device returning long after it vanished is still restored")
    func lateReturn() {
        var policy = DeviceReturnPolicy()
        let dock = usb("dock", name: "Dock", model: "Dock:2:2")
        _ = policy.refresh(
            previous: .init(devices: [usb("usb-a"), builtIn], defaultUID: "usb-a"),
            current: .init(devices: [builtIn], defaultUID: "built-in"),
            ranking: DeviceRanking()
        )
        // Unrelated device traffic while the microphone stays away.
        _ = policy.refresh(
            previous: .init(devices: [builtIn], defaultUID: "built-in"),
            current: .init(devices: [builtIn, dock], defaultUID: "built-in"),
            ranking: DeviceRanking()
        )
        _ = policy.refresh(
            previous: .init(devices: [builtIn, dock], defaultUID: "built-in"),
            current: .init(devices: [builtIn], defaultUID: "built-in"),
            ranking: DeviceRanking()
        )

        let returned = policy.refresh(
            previous: .init(devices: [builtIn], defaultUID: "built-in"),
            current: .init(devices: [usb("usb-b"), builtIn], defaultUID: "built-in"),
            ranking: DeviceRanking()
        )

        #expect(returned == .init(renames: [.init(from: "usb-a", to: "usb-b")], restoreUID: "usb-b"))
    }

    @Test("a return under the original UID is left to macOS")
    func sameUID() {
        var policy = DeviceReturnPolicy()
        _ = policy.refresh(
            previous: .init(devices: [usb("usb-a"), builtIn], defaultUID: "usb-a"),
            current: .init(devices: [builtIn], defaultUID: "built-in"),
            ranking: DeviceRanking()
        )

        let returned = policy.refresh(
            previous: .init(devices: [builtIn], defaultUID: "built-in"),
            current: .init(devices: [usb("usb-a"), builtIn], defaultUID: "usb-a"),
            ranking: DeviceRanking()
        )

        #expect(returned == .init())
    }

    /// Fader's fallback write puts the fallback first in macOS's order, so
    /// macOS no longer restores a device that comes back under its own UID
    /// after InputReconnectPolicy's one second.
    @Test("bug: a return under the original UID after Fader's fallback write is restored")
    func sameUIDAfterOwnFallback() {
        var policy = DeviceReturnPolicy()
        _ = policy.refresh(
            previous: .init(devices: [usb("usb-a"), builtIn], defaultUID: "usb-a"),
            current: .init(devices: [builtIn], defaultUID: "built-in"),
            ranking: DeviceRanking()
        )
        policy.didSwitch(to: "built-in")

        let returned = policy.refresh(
            previous: .init(devices: [builtIn], defaultUID: "built-in"),
            current: .init(devices: [usb("usb-a"), builtIn], defaultUID: "built-in"),
            ranking: DeviceRanking()
        )

        #expect(returned == .init(restoreUID: "usb-a"))
    }

    /// A hub reset drops every device on it. Fader hot-plugs to the ranked
    /// sibling that came back first, under its old UID or a new one linked
    /// to it; the former default still follows.
    @Test("a hub reset restores the default after Fader hot-plugs a sibling", arguments: ["dock", "dock-loc"])
    func hubResetWithSibling(siblingUID: String) {
        var policy = DeviceReturnPolicy()
        var ranking = DeviceRanking(order: ["dock"], armed: ["dock"])
        let sibling = usb(siblingUID, name: "Dock", model: "Dock:2:2")
        _ = policy.refresh(
            previous: .init(devices: [usb("usb-a"), usb("dock", name: "Dock", model: "Dock:2:2"), builtIn],
                            defaultUID: "usb-a"),
            current: .init(devices: [builtIn], defaultUID: "built-in"),
            ranking: ranking
        )
        let siblingBack = policy.refresh(
            previous: .init(devices: [builtIn], defaultUID: "built-in"),
            current: .init(devices: [sibling, builtIn], defaultUID: "built-in"),
            ranking: ranking
        )
        // The monitor aliases before it hot-plugs.
        for rename in siblingBack.renames {
            _ = ranking.alias(rename.from, as: rename.to)
        }
        policy.willHotplug(to: siblingUID, ranking: ranking)
        policy.didSwitch(to: siblingUID)

        let returned = policy.refresh(
            previous: .init(devices: [sibling, builtIn], defaultUID: siblingUID),
            current: .init(devices: [usb("usb-b"), sibling, builtIn], defaultUID: siblingUID),
            ranking: ranking
        )

        #expect(returned == .init(renames: [.init(from: "usb-a", to: "usb-b")], restoreUID: "usb-b"))
    }

    /// Plugging the old default back after Fader hot-plugged to a headset
    /// the user ranked higher took the default from the headset.
    @Test("bug: a device plugged in after the vanish and hot-plugged to keeps the default")
    func hotplugAfterVanish() {
        var policy = DeviceReturnPolicy()
        let headset = usb("headset", name: "Headset", model: "Headset:3:3")
        _ = policy.refresh(
            previous: .init(devices: [usb("usb-a"), builtIn], defaultUID: "usb-a"),
            current: .init(devices: [builtIn], defaultUID: "built-in"),
            ranking: DeviceRanking(order: ["headset"])
        )
        _ = policy.refresh(
            previous: .init(devices: [builtIn], defaultUID: "built-in"),
            current: .init(devices: [headset, builtIn], defaultUID: "built-in"),
            ranking: DeviceRanking(order: ["headset"])
        )
        policy.willHotplug(to: "headset", ranking: DeviceRanking(order: ["headset"]))
        policy.didSwitch(to: "headset")

        let returned = policy.refresh(
            previous: .init(devices: [headset, builtIn], defaultUID: "headset"),
            current: .init(devices: [usb("usb-a"), headset, builtIn], defaultUID: "headset"),
            ranking: DeviceRanking(order: ["headset"])
        )

        #expect(returned == .init())
    }

    @Test("a later reset flipping the UID back matches again")
    func flipBack() {
        var policy = DeviceReturnPolicy()
        _ = policy.refresh(
            previous: .init(devices: [usb("usb-serial"), builtIn], defaultUID: "usb-serial"),
            current: .init(devices: [usb("usb-location"), builtIn], defaultUID: "built-in"),
            ranking: DeviceRanking()
        )

        let flipped = policy.refresh(
            previous: .init(devices: [usb("usb-location"), builtIn], defaultUID: "usb-location"),
            current: .init(devices: [usb("usb-serial"), builtIn], defaultUID: "built-in"),
            ranking: DeviceRanking()
        )

        #expect(flipped == .init(renames: [.init(from: "usb-location", to: "usb-serial")],
                                 restoreUID: "usb-serial"))
    }
}
