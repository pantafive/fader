import CoreAudio
import Foundation
import Testing

private let start = ReturnFixture.start
private let builtIn = ReturnFixture.builtIn

private func usb(_ uid: String, name: String = "USB Mic", model: String? = ReturnFixture.model) -> AudioDevice {
    ReturnFixture.usb(uid, name: name, model: model)
}

@Suite("DeviceReturnPolicy safeguards")
struct DeviceReturnSafeguardTests {
    @Test("an identical device still connected makes the return ambiguous")
    func ambiguousTwin() {
        var policy = DeviceReturnPolicy()
        let twin = usb("usb-twin")
        _ = policy.refresh(
            previous: .init(devices: [usb("usb-a"), twin, builtIn], defaultUID: "usb-a"),
            current: .init(devices: [twin, builtIn], defaultUID: "built-in"),
            trackedUIDs: [],
            now: start
        )

        let returned = policy.refresh(
            previous: .init(devices: [twin, builtIn], defaultUID: "built-in"),
            current: .init(devices: [usb("usb-b"), twin, builtIn], defaultUID: "built-in"),
            trackedUIDs: [],
            now: start.addingTimeInterval(1)
        )

        #expect(returned == .init(ambiguousUIDs: ["usb-a"]))
    }

    @Test("two identical devices appearing at once make the return ambiguous")
    func ambiguousCandidates() {
        var policy = DeviceReturnPolicy()
        _ = policy.refresh(
            previous: .init(devices: [usb("usb-a"), builtIn], defaultUID: "usb-a"),
            current: .init(devices: [builtIn], defaultUID: "built-in"),
            trackedUIDs: [],
            now: start
        )

        let returned = policy.refresh(
            previous: .init(devices: [builtIn], defaultUID: "built-in"),
            current: .init(devices: [usb("usb-b"), usb("usb-c"), builtIn], defaultUID: "built-in"),
            trackedUIDs: [],
            now: start.addingTimeInterval(1)
        )

        #expect(returned == .init(ambiguousUIDs: ["usb-a"]))
    }

    @Test("two identical devices vanishing at once make the return ambiguous")
    func ambiguousVanished() {
        var policy = DeviceReturnPolicy()
        _ = policy.refresh(
            previous: .init(devices: [usb("usb-a"), usb("usb-b"), builtIn], defaultUID: "usb-a"),
            current: .init(devices: [builtIn], defaultUID: "built-in"),
            trackedUIDs: ["usb-b"],
            now: start
        )

        let returned = policy.refresh(
            previous: .init(devices: [builtIn], defaultUID: "built-in"),
            current: .init(devices: [usb("usb-c"), builtIn], defaultUID: "built-in"),
            trackedUIDs: [],
            now: start.addingTimeInterval(1)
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
            trackedUIDs: [],
            now: start
        )

        let returned = policy.refresh(
            previous: .init(devices: [builtIn], defaultUID: "built-in"),
            current: .init(devices: [usb("usb-b-location"), builtIn], defaultUID: "built-in"),
            trackedUIDs: [],
            now: start.addingTimeInterval(1)
        )

        #expect(returned == .init(ambiguousUIDs: ["usb-a"]))
    }

    @Test("an unranked identical device vanishing one refresh earlier makes the return ambiguous")
    func unrankedTwinEarlierRefresh() {
        var policy = DeviceReturnPolicy()
        _ = policy.refresh(
            previous: .init(devices: [usb("usb-a"), usb("usb-b"), builtIn], defaultUID: "usb-a"),
            current: .init(devices: [usb("usb-a"), builtIn], defaultUID: "usb-a"),
            trackedUIDs: [],
            now: start
        )
        _ = policy.refresh(
            previous: .init(devices: [usb("usb-a"), builtIn], defaultUID: "usb-a"),
            current: .init(devices: [builtIn], defaultUID: "built-in"),
            trackedUIDs: [],
            now: start
        )

        let returned = policy.refresh(
            previous: .init(devices: [builtIn], defaultUID: "built-in"),
            current: .init(devices: [usb("usb-b-location"), builtIn], defaultUID: "built-in"),
            trackedUIDs: [],
            now: start.addingTimeInterval(1)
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
            trackedUIDs: [],
            now: start
        )

        let returned = policy.refresh(
            previous: .init(devices: [builtIn], defaultUID: "built-in"),
            current: .init(devices: [newcomer, builtIn], defaultUID: "built-in"),
            trackedUIDs: [],
            now: start.addingTimeInterval(1)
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
            trackedUIDs: [],
            now: start
        )
        _ = policy.refresh(
            previous: .init(devices: [builtIn, other], defaultUID: "built-in"),
            current: .init(devices: [builtIn, other], defaultUID: "other"),
            trackedUIDs: [],
            now: start
        )

        let returned = policy.refresh(
            previous: .init(devices: [builtIn, other], defaultUID: "other"),
            current: .init(devices: [usb("usb-b"), builtIn, other], defaultUID: "other"),
            trackedUIDs: [],
            now: start.addingTimeInterval(1)
        )

        #expect(returned == .init(renames: [.init(from: "usb-a", to: "usb-b")]))
    }

    @Test("honors a manual selection in Fader while waiting")
    func manualChoice() {
        var policy = DeviceReturnPolicy()
        _ = policy.refresh(
            previous: .init(devices: [usb("usb-a"), builtIn], defaultUID: "usb-a"),
            current: .init(devices: [builtIn], defaultUID: "built-in"),
            trackedUIDs: [],
            now: start
        )
        policy.cancelRestore()
        policy.didSwitch(to: "built-in")

        let returned = policy.refresh(
            previous: .init(devices: [builtIn], defaultUID: "built-in"),
            current: .init(devices: [usb("usb-b"), builtIn], defaultUID: "built-in"),
            trackedUIDs: [],
            now: start.addingTimeInterval(1)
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
            trackedUIDs: [],
            now: start
        )
        policy.didSwitch(to: "dock")

        let returned = policy.refresh(
            previous: .init(devices: [builtIn, dock], defaultUID: "dock"),
            current: .init(devices: [usb("usb-b"), builtIn, dock], defaultUID: "dock"),
            trackedUIDs: [],
            now: start.addingTimeInterval(1)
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

    @Test("leaves an unranked device alone")
    func unranked() {
        var ranking = DeviceRanking(order: ["built-in"], armed: ["built-in"])

        let changed = ranking.alias("usb-a", as: "usb-b")

        #expect(!changed)
        #expect(ranking.order == ["built-in"])
    }
}
