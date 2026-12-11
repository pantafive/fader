import CoreAudio
import Testing

@Suite("BluetoothAudioProfile")
struct BluetoothAudioProfileTests {
    private static func device(
        id: AudioDeviceID = 1,
        uid: String = "80-C3-BA-0F-35-A1:output",
        transport: UInt32 = kAudioDeviceTransportTypeBluetooth,
        rate: Double = 44100,
        channels: Int = 2
    ) -> AudioDevice {
        AudioDevice(
            id: id, uid: uid, name: "MOMENTUM 4", transport: transport,
            outputDataSource: 0, inputDataSource: 0,
            nominalSampleRate: rate, outputChannelCount: channels
        )
    }

    @Test("infers the profile and labels it", arguments: [
        (44100.0, 2, BluetoothAudioProfile.stereo(sampleRateHz: 44100), "44.1k", false),
        (48000, 2, .stereo(sampleRateHz: 48000), "48k", false),
        // Stereo at a low rate is still stereo, never hands-free.
        (16000, 2, .stereo(sampleRateHz: 16000), "16k", false),
        (24000, 6, .stereo(sampleRateHz: 24000), "24k", false),
        (16000, 1, .hfpMSBC, "mSBC 16k", true),
        (8000, 1, .hfpCVSD, "CVSD 8k", true),
        // Mono at other rates: hands-free, codec unknown.
        (48000, 1, .hfpOther(sampleRateHz: 48000), "HFP 48k", true),
        (32000, 1, .hfpOther(sampleRateHz: 32000), "HFP 32k", true),
        (24000, 1, .hfpOther(sampleRateHz: 24000), "HFP 24k", true),
        (12000, 1, .hfpOther(sampleRateHz: 12000), "HFP 12k", true),
        (16001, 1, .hfpOther(sampleRateHz: 16001), "HFP 16k", true),
        (4000, 1, .hfpOther(sampleRateHz: 4000), "HFP 4k", true),
    ])
    func infer(rate: Double, channels: Int, profile: BluetoothAudioProfile, badge: String, degraded: Bool) {
        let inferred = BluetoothAudioProfile.infer(sampleRateHz: rate, outputChannels: channels)
        #expect(inferred == profile)
        #expect(inferred?.badgeText == badge)
        #expect(inferred?.isDegraded == degraded)
    }

    @Test("tooltip advises moving Input only in hands-free mode")
    func helpText() {
        #expect(BluetoothAudioProfile.stereo(sampleRateHz: 16000).helpText == "Bluetooth stereo (16 kHz)")
        #expect(BluetoothAudioProfile.hfpOther(sampleRateHz: 48000).helpText.contains("48 kHz mono"))
        #expect(BluetoothAudioProfile.hfpMSBC.helpText.contains("switch Input off"))
    }

    @Test("no profile for an unreadable stream format", arguments: [
        (0.0, 2), (44100, 0), (-1, 1), (16000, -1),
    ])
    func invalidInputs(rate: Double, channels: Int) {
        #expect(BluetoothAudioProfile.infer(sampleRateHz: rate, outputChannels: channels) == nil)
    }

    @Test("only Classic Bluetooth gets a profile", arguments: [
        (kAudioDeviceTransportTypeBluetooth, true),
        (kAudioDeviceTransportTypeBluetoothLE, false),
        (kAudioDeviceTransportTypeUSB, false),
        (kAudioDeviceTransportTypeBuiltIn, false),
    ])
    func transportGate(transport: UInt32, hasProfile: Bool) {
        let device = Self.device(transport: transport, rate: 16000, channels: 1)
        #expect((device.bluetoothProfile != nil) == hasProfile)
    }

    @Test("a profile switch updates only that device, in place")
    func streamFormatUpdate() throws {
        let list = [Self.device(id: 1, uid: "a"), Self.device(id: 2, uid: "b"), Self.device(id: 3, uid: "c")]
        let updated = try #require(list.updatingStreamFormat(of: 2, sampleRateHz: 16000, outputChannels: 1))
        #expect(updated.map(\.uid) == ["a", "b", "c"])
        #expect(updated[1].bluetoothProfile == .hfpMSBC)
        #expect(updated[1].name == list[1].name)
        #expect(updated[0] == list[0])
        #expect(updated[2] == list[2])
    }

    @Test("a mid-switch read never drops or blanks the device", arguments: [
        (0.0, 1), (16000, 0), (0, 0),
    ])
    func transientRead(rate: Double, channels: Int) {
        let list = [Self.device(id: 1, uid: "a")]
        #expect(list.updatingStreamFormat(of: 1, sampleRateHz: rate, outputChannels: channels) == nil)
    }

    @Test("an unchanged format or an unknown device changes nothing")
    func noOpUpdates() {
        let list = [Self.device(id: 1, uid: "a", rate: 44100, channels: 2)]
        #expect(list.updatingStreamFormat(of: 1, sampleRateHz: 44100, outputChannels: 2) == nil)
        #expect(list.updatingStreamFormat(of: 9, sampleRateHz: 16000, outputChannels: 1) == nil)
    }

    @Test("multi-output badge reads the live device, not the pairing snapshot")
    func liveProfileByUID() throws {
        let snapshot = Self.device(id: 1, uid: "a", rate: 44100, channels: 2)
        let live = try #require([snapshot].updatingStreamFormat(of: 1, sampleRateHz: 16000, outputChannels: 1))
        #expect(snapshot.bluetoothProfile == .stereo(sampleRateHz: 44100))
        #expect(live.bluetoothProfile(uid: snapshot.uid) == .hfpMSBC)
        #expect(live.bluetoothProfile(uid: "gone") == nil)
    }
}
