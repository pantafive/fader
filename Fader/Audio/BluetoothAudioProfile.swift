import Foundation

/// Inferred Bluetooth audio profile from CoreAudio's live stream parameters.
/// CoreAudio does not expose the codec, so a codec is named only where the
/// stream format pins it down:
///   - 1 channel, 16 kHz: HFP with mSBC
///   - 1 channel, 8 kHz: HFP with CVSD
///   - 1 channel, any other rate: HFP, codec unknown
///   - 2+ channels: stereo, profile and codec unknown
enum BluetoothAudioProfile: Equatable, Hashable, Sendable {
    case stereo(sampleRateHz: Double)
    case hfpMSBC
    case hfpCVSD
    case hfpOther(sampleRateHz: Double)

    static func infer(sampleRateHz: Double, outputChannels: Int) -> Self? {
        guard sampleRateHz > 0, outputChannels > 0 else { return nil }
        guard outputChannels == 1 else { return .stereo(sampleRateHz: sampleRateHz) }
        switch sampleRateHz {
        case 16000: return .hfpMSBC
        case 8000: return .hfpCVSD
        default: return .hfpOther(sampleRateHz: sampleRateHz)
        }
    }

    var sampleRateHz: Double {
        switch self {
        case let .stereo(hz), let .hfpOther(hz): hz
        case .hfpMSBC: 16000
        case .hfpCVSD: 8000
        }
    }

    /// True when the headset has dropped into mono hands-free telephony mode.
    var isDegraded: Bool {
        switch self {
        case .stereo: false
        case .hfpMSBC, .hfpCVSD, .hfpOther: true
        }
    }

    /// Compact pill label for device rows (e.g. "44.1k", "mSBC 16k").
    var badgeText: String {
        let rate = Self.shortSampleRate(sampleRateHz)
        switch self {
        case .stereo: return rate
        case .hfpMSBC: return "mSBC \(rate)"
        case .hfpCVSD: return "CVSD \(rate)"
        case .hfpOther: return "HFP \(rate)"
        }
    }

    /// Detailed tooltip explaining the active Bluetooth profile.
    var helpText: String {
        let rate = Self.fullSampleRate(sampleRateHz)
        let advice = "switch Input off this headset for stereo"
        switch self {
        case .stereo:
            return "Bluetooth stereo (\(rate))"
        case .hfpMSBC:
            return "Bluetooth Hands-Free mSBC (\(rate) mono) — \(advice)"
        case .hfpCVSD:
            return "Bluetooth Hands-Free CVSD (\(rate) mono) — \(advice)"
        case .hfpOther:
            return "Bluetooth Hands-Free (\(rate) mono) — \(advice)"
        }
    }

    static func shortSampleRate(_ hz: Double) -> String {
        let khz = hz / 1000.0
        if abs(khz - khz.rounded()) < 0.05 {
            return "\(Int(khz.rounded()))k"
        }
        return String(format: "%.1fk", khz)
    }

    static func fullSampleRate(_ hz: Double) -> String {
        let khz = hz / 1000.0
        if abs(khz - khz.rounded()) < 0.05 {
            return "\(Int(khz.rounded())) kHz"
        }
        return String(format: "%.1f kHz", khz)
    }
}
