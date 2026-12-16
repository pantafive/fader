import CoreAudio
import Foundation
import Testing

private let start = ReturnFixture.start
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
