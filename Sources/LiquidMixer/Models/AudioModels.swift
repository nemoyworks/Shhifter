import AppKit
import CoreAudio
import Foundation

/// Represents a physical or virtual macOS audio output device.
struct AudioOutputDevice: Identifiable, Equatable, Sendable {
    let id: AudioObjectID
    let uid: String
    let name: String
    let transportType: UInt32
    var volume: Float
    var isMuted: Bool
    var isDefault: Bool

    func menuBarSymbol(usesHeadphones: Bool) -> String {
        guard !isMuted, volume > 0.001 else { return "speaker.slash.fill" }
        return usesHeadphones ? "headphones" : volumeIcon(for: volume)
    }

    var iconName: String {
        if isMuted || volume <= 0.001 {
            return "speaker.slash.fill"
        }
        switch transportType {
        case kAudioDeviceTransportTypeBluetooth,
             kAudioDeviceTransportTypeBluetoothLE:
            return "headphones"
        case kAudioDeviceTransportTypeAirPlay:
            return "airplayaudio"
        case kAudioDeviceTransportTypeHDMI,
             kAudioDeviceTransportTypeDisplayPort:
            return "display"
        case kAudioDeviceTransportTypeUSB:
            return "hifispeaker.fill"
        default:
            if name.localizedCaseInsensitiveContains("Headphone") ||
               name.localizedCaseInsensitiveContains("AirPods") ||
               name.localizedCaseInsensitiveContains("Beats") {
                return "headphones"
            }
            return volumeIcon(for: volume)
        }
    }

    private func volumeIcon(for level: Float) -> String {
        switch level {
        case ..<0.33: "speaker.wave.1.fill"
        case ..<0.66: "speaker.wave.2.fill"
        default: "speaker.wave.3.fill"
        }
    }
}

/// 5-band equalizer settings in dB (-12...+12 dB per band).
struct AppEQSettings: Codable, Equatable, Sendable {
    static let bandFrequencies: [Float] = [60, 230, 910, 3600, 14000]
    static let bandLabels: [String] = ["60", "230", "910", "3.6k", "14k"]
    static let minDB: Float = -12
    static let maxDB: Float = 12

    var bands: [Float]

    init(bands: [Float] = [0, 0, 0, 0, 0]) {
        let padded = (bands + [0, 0, 0, 0, 0]).prefix(5)
        self.bands = padded.map { max(Self.minDB, min(Self.maxDB, $0)) }
    }

    var isFlat: Bool {
        bands.allSatisfy { abs($0) < 0.05 }
    }

    static let flat = AppEQSettings(bands: [0, 0, 0, 0, 0])
    static let bassBoost = AppEQSettings(bands: [5.5, 3.0, -0.5, 0.5, 1.0])
    static let vocal = AppEQSettings(bands: [-3.5, -1.0, 3.0, 4.5, 1.5])
    static let cinema = AppEQSettings(bands: [4.5, 1.5, -1.5, 2.5, 4.0])
    static let lateNight = AppEQSettings(bands: [-5.0, 0.5, 2.5, 2.0, -2.5])

    static let presets: [(name: String, settings: AppEQSettings)] = [
        ("Flat", .flat),
        ("Bass", .bassBoost),
        ("Vocal", .vocal),
        ("Cinema", .cinema),
        ("Night", .lateNight)
    ]
}

/// Represents an application producing audio on macOS (aggregating all its helper processes).
struct AppAudioStream: Identifiable, @unchecked Sendable {
    let id: String
    let processObjectIDs: [AudioObjectID]
    let pid: pid_t
    let bundleID: String?
    let name: String
    let icon: NSImage?
    var volume: Float
    var isMuted: Bool
    var pan: Float = 0.0
    var isMono: Bool = false
    var isNormalized: Bool = false
    var eq: AppEQSettings = .flat
    var isRunningOutput: Bool
    var hasActiveTap: Bool

    var effectiveVolume: Float {
        isMuted ? 0 : volume
    }

    var speakerIconName: String {
        if isMuted || volume <= 0.001 {
            return "speaker.slash.fill"
        } else if volume < 0.33 {
            return "speaker.wave.1.fill"
        } else if volume < 0.66 {
            return "speaker.wave.2.fill"
        } else {
            return "speaker.wave.3.fill"
        }
    }
}
