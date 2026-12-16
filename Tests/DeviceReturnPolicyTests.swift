import CoreAudio
import Foundation
import Testing

private let model = "USB Mic:1234:5678"

private func usb(_ uid: String, name: String = "USB Mic", model modelUID: String? = model) -> AudioDevice {
    AudioDevice(id: AudioDeviceID(0), uid: uid, name: name, transport: kAudioDeviceTransportTypeUSB,
                outputDataSource: 0, inputDataSource: 0,
                identity: DeviceIdentity(transport: kAudioDeviceTransportTypeUSB, modelUID: modelUID,
                                         name: name, manufacturer: "Maker"))
}

private let builtIn = AudioDevice(id: AudioDeviceID(0), uid: "built-in", name: "Built-in Microphone",
                                  transport: kAudioDeviceTransportTypeBuiltIn,
                                  outputDataSource: 0, inputDataSource: 0)

private let start = Date(timeIntervalSince1970: 1000)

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
            trackedUIDs: [],
            now: start
        )
        let fallback = policy.refresh(
            previous: .init(devices: gone, defaultUID: nil),
            current: .init(devices: gone, defaultUID: "built-in"),
            trackedUIDs: [],
            now: start
        )
        let returned = policy.refresh(
            previous: .init(devices: gone, defaultUID: "built-in"),
            current: .init(devices: back, defaultUID: "built-in"),
            trackedUIDs: [],
            now: start.addingTimeInterval(5)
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
            trackedUIDs: [],
            now: start
        )

        #expect(returned == .init(renames: [.init(from: "usb-a", to: "usb-b")], restoreUID: "usb-b"))
    }

    @Test("a ranked device that was not the default only carries its rank over")
    func rankedNotDefault() {
        var policy = DeviceReturnPolicy()
        _ = policy.refresh(
            previous: .init(devices: [usb("usb-a"), builtIn], defaultUID: "built-in"),
            current: .init(devices: [builtIn], defaultUID: "built-in"),
            trackedUIDs: ["usb-a"],
            now: start
        )

        let returned = policy.refresh(
            previous: .init(devices: [builtIn], defaultUID: "built-in"),
            current: .init(devices: [usb("usb-b"), builtIn], defaultUID: "built-in"),
            trackedUIDs: [],
            now: start.addingTimeInterval(1)
        )

        #expect(returned == .init(renames: [.init(from: "usb-a", to: "usb-b")]))
    }

    @Test("an untracked device that was not the default is ignored")
    func untracked() {
        var policy = DeviceReturnPolicy()
        _ = policy.refresh(
            previous: .init(devices: [usb("usb-a"), builtIn], defaultUID: "built-in"),
            current: .init(devices: [builtIn], defaultUID: "built-in"),
            trackedUIDs: [],
            now: start
        )

        let returned = policy.refresh(
            previous: .init(devices: [builtIn], defaultUID: "built-in"),
            current: .init(devices: [usb("usb-b"), builtIn], defaultUID: "built-in"),
            trackedUIDs: [],
            now: start.addingTimeInterval(1)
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
            trackedUIDs: [],
            now: start
        )

        let early = policy.refresh(
            previous: .init(devices: [builtIn], defaultUID: "built-in"),
            current: .init(devices: back, defaultUID: nil),
            trackedUIDs: [],
            now: start.addingTimeInterval(1)
        )
        let settled = policy.refresh(
            previous: .init(devices: back, defaultUID: nil),
            current: .init(devices: back, defaultUID: "built-in"),
            trackedUIDs: [],
            now: start.addingTimeInterval(1)
        )

        #expect(early == .init())
        #expect(settled == .init(renames: [.init(from: "usb-a", to: "usb-b")], restoreUID: "usb-b"))
    }

    @Test("a device returning after the window is a fresh device")
    func expired() {
        var policy = DeviceReturnPolicy()
        _ = policy.refresh(
            previous: .init(devices: [usb("usb-a"), builtIn], defaultUID: "usb-a"),
            current: .init(devices: [builtIn], defaultUID: "built-in"),
            trackedUIDs: [],
            now: start
        )

        let returned = policy.refresh(
            previous: .init(devices: [builtIn], defaultUID: "built-in"),
            current: .init(devices: [usb("usb-b"), builtIn], defaultUID: "built-in"),
            trackedUIDs: [],
            now: start.addingTimeInterval(DeviceReturnPolicy.window + 0.001)
        )

        #expect(returned == .init())
    }

    @Test("a return under the original UID is left to macOS")
    func sameUID() {
        var policy = DeviceReturnPolicy()
        _ = policy.refresh(
            previous: .init(devices: [usb("usb-a"), builtIn], defaultUID: "usb-a"),
            current: .init(devices: [builtIn], defaultUID: "built-in"),
            trackedUIDs: [],
            now: start
        )

        let returned = policy.refresh(
            previous: .init(devices: [builtIn], defaultUID: "built-in"),
            current: .init(devices: [usb("usb-a"), builtIn], defaultUID: "usb-a"),
            trackedUIDs: [],
            now: start.addingTimeInterval(1)
        )

        #expect(returned == .init())
    }

    @Test("a later reset flipping the UID back matches again")
    func flipBack() {
        var policy = DeviceReturnPolicy()
        _ = policy.refresh(
            previous: .init(devices: [usb("usb-serial"), builtIn], defaultUID: "usb-serial"),
            current: .init(devices: [usb("usb-location"), builtIn], defaultUID: "built-in"),
            trackedUIDs: [],
            now: start
        )

        let flipped = policy.refresh(
            previous: .init(devices: [usb("usb-location"), builtIn], defaultUID: "usb-location"),
            current: .init(devices: [usb("usb-serial"), builtIn], defaultUID: "built-in"),
            trackedUIDs: [],
            now: start.addingTimeInterval(60)
        )

        #expect(flipped == .init(renames: [.init(from: "usb-location", to: "usb-serial")],
                                 restoreUID: "usb-serial"))
    }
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

@Suite("DeviceRanking.rename")
struct DeviceRankingRenameTests {
    @Test("moves rank and consent to the new UID")
    func movesRankAndConsent() {
        var ranking = DeviceRanking(order: ["built-in", "usb-a", "dock"], armed: ["usb-a"])

        let changed = ranking.rename("usb-a", to: "usb-b")

        #expect(changed)
        #expect(ranking.order == ["built-in", "usb-b", "dock"])
        #expect(ranking.armed == ["usb-b"])
    }

    @Test("replaces a stale entry under the new UID instead of duplicating it")
    func dedupes() {
        var ranking = DeviceRanking(order: ["usb-b", "built-in", "usb-a"], armed: ["usb-a", "usb-b"])

        let changed = ranking.rename("usb-a", to: "usb-b")

        #expect(changed)
        #expect(ranking.order == ["built-in", "usb-b"])
        #expect(ranking.armed == ["usb-b"])
    }

    @Test("leaves an unranked device alone")
    func unranked() {
        var ranking = DeviceRanking(order: ["built-in"], armed: ["built-in"])

        let changed = ranking.rename("usb-a", to: "usb-b")

        #expect(!changed)
        #expect(ranking.order == ["built-in"])
    }
}
