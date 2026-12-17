import CoreAudio
import Foundation

/// Shared devices for the DeviceReturnPolicy suites.
enum ReturnFixture {
    static let model = "USB Mic:1234:5678"
    static let start = Date(timeIntervalSince1970: 1000)

    static func usb(_ uid: String, name: String = "USB Mic", model modelUID: String? = model) -> AudioDevice {
        AudioDevice(id: AudioDeviceID(0), uid: uid, name: name, transport: kAudioDeviceTransportTypeUSB,
                    outputDataSource: 0, inputDataSource: 0,
                    identity: DeviceIdentity(transport: kAudioDeviceTransportTypeUSB, modelUID: modelUID,
                                             name: name, manufacturer: "Maker"))
    }

    static let builtIn = AudioDevice(id: AudioDeviceID(0), uid: "built-in", name: "Built-in Microphone",
                                     transport: kAudioDeviceTransportTypeBuiltIn,
                                     outputDataSource: 0, inputDataSource: 0)
}
