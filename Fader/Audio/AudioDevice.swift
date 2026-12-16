import CoreAudio

/// An audio device with channels in the monitored direction.
struct AudioDevice: Identifiable, Hashable {
    /// Every aggregate Fader creates carries this name prefix, and
    /// AudioDeviceMonitor keys on it to keep our own plumbing out of the
    /// user-facing device list. Producers and the filter must share it.
    static let plumbingNamePrefix = "Fader"

    let id: AudioDeviceID
    let uid: String
    let name: String
    let transport: UInt32
    /// Per-scope data sources ('hdpn', 'ispk', 'imic', …), 0 when absent.
    /// Read at construction; on Apple Silicon plug/unplug swaps the HAL
    /// device itself, so the values can't go stale within one device's
    /// lifetime.
    let outputDataSource: UInt32
    let inputDataSource: UInt32
    /// Nominal sample rate (Hz) and output channel count reported by the HAL;
    /// used to tell Bluetooth stereo from HFP/SCO telephony mode. Read only
    /// for Classic Bluetooth, 0 otherwise; kept live by
    /// `updatingStreamFormat` while the device stays connected.
    let nominalSampleRate: Double
    let outputChannelCount: Int
    /// Matches the device across a UID change; nil unless USB with a model UID.
    let identity: DeviceIdentity?

    init(
        id: AudioDeviceID,
        uid: String,
        name: String,
        transport: UInt32,
        outputDataSource: UInt32,
        inputDataSource: UInt32,
        nominalSampleRate: Double = 0,
        outputChannelCount: Int = 0,
        identity: DeviceIdentity? = nil
    ) {
        self.id = id
        self.uid = uid
        self.name = name
        self.transport = transport
        self.outputDataSource = outputDataSource
        self.inputDataSource = inputDataSource
        self.nominalSampleRate = nominalSampleRate
        self.outputChannelCount = outputChannelCount
        self.identity = identity
    }

    var isBluetooth: Bool {
        transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE
    }

    /// Classic Bluetooth only: LE Audio has no A2DP/HFP split, so its
    /// stream format says nothing about a call-mode drop.
    var hasBluetoothProfile: Bool {
        transport == kAudioDeviceTransportTypeBluetooth
    }

    var bluetoothProfile: BluetoothAudioProfile? {
        guard hasBluetoothProfile else { return nil }
        return BluetoothAudioProfile.infer(sampleRateHz: nominalSampleRate, outputChannels: outputChannelCount)
    }

    /// The device with a freshly read stream format, or nil when nothing
    /// should change. A read of 0 Hz or 0 channels is the HAL mid-switch
    /// between profiles: keep the last good format instead of blanking it.
    func updatingStreamFormat(sampleRateHz: Double, outputChannels: Int) -> AudioDevice? {
        guard sampleRateHz > 0, outputChannels > 0,
              sampleRateHz != nominalSampleRate || outputChannels != outputChannelCount
        else { return nil }
        return AudioDevice(id: id, uid: uid, name: name, transport: transport,
                           outputDataSource: outputDataSource, inputDataSource: inputDataSource,
                           nominalSampleRate: sampleRateHz, outputChannelCount: outputChannels,
                           identity: identity)
    }

    /// One of Fader's own aggregates — a per-app tap wrapper or the
    /// multi-output. Plumbing, not a user choice.
    var isFaderPlumbing: Bool {
        transport == kAudioDeviceTransportTypeAggregate && name.hasPrefix(Self.plumbingNamePrefix)
    }

    /// CoreAudio UIDs for Bluetooth devices start with the MAC address,
    /// e.g. "50-C0-F0-00-1C-78:output" — IOBluetooth uses the same dashed form.
    func matches(bluetoothID: String) -> Bool {
        uid.lowercased().hasPrefix(bluetoothID.lowercased())
    }
}

extension AudioDevice {
    /// Reads the device's identity straight from the HAL; nil once it's gone.
    /// (Lives in an extension to keep the memberwise initializer.)
    init?(id: AudioObjectID) {
        guard let uid = try? id.readDeviceUID(),
              let name = try? id.readString(kAudioObjectPropertyName)
        else { return nil }
        var transport: UInt32 = 0
        try? id.read(kAudioDevicePropertyTransportType, into: &transport)
        var outputDataSource: UInt32 = 0
        try? id.read(kAudioDevicePropertyDataSource, scope: kAudioDevicePropertyScopeOutput, into: &outputDataSource)
        var inputDataSource: UInt32 = 0
        try? id.read(kAudioDevicePropertyDataSource, scope: kAudioDevicePropertyScopeInput, into: &inputDataSource)
        var nominalSampleRate: Float64 = 0
        var outputChannelCount = 0
        if transport == kAudioDeviceTransportTypeBluetooth {
            try? id.read(kAudioDevicePropertyNominalSampleRate, into: &nominalSampleRate)
            outputChannelCount = id.channelCount(scope: kAudioDevicePropertyScopeOutput)
        }
        let identity = DeviceIdentity(
            transport: transport,
            modelUID: try? id.readString(kAudioDevicePropertyModelUID),
            name: name,
            manufacturer: try? id.readString(kAudioObjectPropertyManufacturer)
        )
        self.init(id: id, uid: uid, name: name, transport: transport,
                  outputDataSource: outputDataSource, inputDataSource: inputDataSource,
                  nominalSampleRate: nominalSampleRate, outputChannelCount: outputChannelCount,
                  identity: identity)
    }
}

extension [AudioDevice] {
    /// The list with one device's stream format replaced in place, or nil
    /// when the device is gone, the read is transient or nothing changed.
    /// Never adds or drops a device: discovery and auto-switch stay with
    /// the device-list refresh.
    func updatingStreamFormat(of id: AudioDeviceID, sampleRateHz: Double, outputChannels: Int) -> [AudioDevice]? {
        guard let index = firstIndex(where: { $0.id == id }),
              let updated = self[index].updatingStreamFormat(sampleRateHz: sampleRateHz,
                                                             outputChannels: outputChannels)
        else { return nil }
        var list = self
        list[index] = updated
        return list
    }

    /// The live profile of the device with this UID. Multi-output members
    /// keep the snapshot taken at pairing, so their badge reads from here.
    func bluetoothProfile(uid: String) -> BluetoothAudioProfile? {
        first(where: { $0.uid == uid })?.bluetoothProfile
    }
}
