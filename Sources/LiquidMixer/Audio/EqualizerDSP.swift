import Foundation

/// Pure-Swift, allocation-free DSP helpers for gain curves, soft limiting, and 5-band biquad EQ.
enum AudioDSP {
    static let maxVolume: Float = 2.0

    /// Maps slider value (0...2.0) to linear amplitude gain.
    /// 0...1 uses a quadratic perceptual curve; 1...2 boosts smoothly up to 2.5x.
    static func perceptualGain(for volume: Float) -> Float {
        let clamped = max(0, min(maxVolume, volume))
        if clamped <= 1.0 {
            return clamped * clamped
        }
        return 1.0 + (clamped - 1.0) * 1.5
    }

    /// Transparent soft-knee limiter above 0.85 to prevent harsh digital clipping on boost/EQ.
    @inline(__always)
    static func softLimit(_ sample: Float) -> Float {
        let absVal = abs(sample)
        let threshold: Float = 0.85
        guard absVal > threshold else { return sample }
        let headroom: Float = 0.15
        let compressed = threshold + headroom * tanhf((absVal - threshold) / headroom)
        return sample >= 0 ? compressed : -compressed
    }

    /// Computes left/right stereo balance multipliers for pan in -1...1.
    @inline(__always)
    static func stereoPanGains(for pan: Float) -> (left: Float, right: Float) {
        let clamped = max(-1, min(1, pan))
        let left = clamped <= 0 ? 1.0 : max(0, 1.0 - clamped)
        let right = clamped >= 0 ? 1.0 : max(0, 1.0 + clamped)
        return (left, right)
    }
}

struct BiquadCoefficients: Equatable, Sendable {
    var b0: Float = 1
    var b1: Float = 0
    var b2: Float = 0
    var a1: Float = 0
    var a2: Float = 0

    static let identity = BiquadCoefficients()

    static func lowShelf(frequency: Float, sampleRate: Float, gainDB: Float, slope: Float = 0.707) -> BiquadCoefficients {
        guard abs(gainDB) >= 0.05, sampleRate > 0 else { return .identity }
        let a = powf(10, gainDB / 40)
        let w0 = 2 * Float.pi * min(frequency, sampleRate * 0.45) / sampleRate
        let cosW0 = cosf(w0)
        let sinW0 = sinf(w0)
        let alpha = sinW0 / 2 * sqrtf((a + 1 / a) * (1 / slope - 1) + 2)
        let twoSqrtAAlpha = 2 * sqrtf(a) * alpha

        let a0 = (a + 1) + (a - 1) * cosW0 + twoSqrtAAlpha
        return BiquadCoefficients(
            b0: (a * ((a + 1) - (a - 1) * cosW0 + twoSqrtAAlpha)) / a0,
            b1: (2 * a * ((a - 1) - (a + 1) * cosW0)) / a0,
            b2: (a * ((a + 1) - (a - 1) * cosW0 - twoSqrtAAlpha)) / a0,
            a1: (-2 * ((a - 1) + (a + 1) * cosW0)) / a0,
            a2: ((a + 1) + (a - 1) * cosW0 - twoSqrtAAlpha) / a0
        )
    }

    static func highShelf(frequency: Float, sampleRate: Float, gainDB: Float, slope: Float = 0.707) -> BiquadCoefficients {
        guard abs(gainDB) >= 0.05, sampleRate > 0 else { return .identity }
        let a = powf(10, gainDB / 40)
        let w0 = 2 * Float.pi * min(frequency, sampleRate * 0.45) / sampleRate
        let cosW0 = cosf(w0)
        let sinW0 = sinf(w0)
        let alpha = sinW0 / 2 * sqrtf((a + 1 / a) * (1 / slope - 1) + 2)
        let twoSqrtAAlpha = 2 * sqrtf(a) * alpha

        let a0 = (a + 1) - (a - 1) * cosW0 + twoSqrtAAlpha
        return BiquadCoefficients(
            b0: (a * ((a + 1) + (a - 1) * cosW0 + twoSqrtAAlpha)) / a0,
            b1: (-2 * a * ((a - 1) + (a + 1) * cosW0)) / a0,
            b2: (a * ((a + 1) + (a - 1) * cosW0 - twoSqrtAAlpha)) / a0,
            a1: (2 * ((a - 1) - (a + 1) * cosW0)) / a0,
            a2: ((a + 1) - (a - 1) * cosW0 - twoSqrtAAlpha) / a0
        )
    }

    static func peaking(frequency: Float, sampleRate: Float, gainDB: Float, q: Float = 0.9) -> BiquadCoefficients {
        guard abs(gainDB) >= 0.05, sampleRate > 0 else { return .identity }
        let a = powf(10, gainDB / 40)
        let w0 = 2 * Float.pi * min(frequency, sampleRate * 0.45) / sampleRate
        let cosW0 = cosf(w0)
        let alpha = sinf(w0) / (2 * q)

        let a0 = 1 + alpha / a
        return BiquadCoefficients(
            b0: (1 + alpha * a) / a0,
            b1: (-2 * cosW0) / a0,
            b2: (1 - alpha * a) / a0,
            a1: (-2 * cosW0) / a0,
            a2: (1 - alpha / a) / a0
        )
    }
}

/// Fixed-size, zero-allocation 5-band biquad EQ state for up to 8 audio channels.
struct EqualizerProcessor: Sendable {
    private static let bandCount = 5
    private static let maxChannels = 8

    private var coefficients: [BiquadCoefficients] = Array(repeating: .identity, count: bandCount)
    // State per (channel * bandCount + band) -> (z1, z2)
    private var z1: [Float] = Array(repeating: 0, count: maxChannels * bandCount)
    private var z2: [Float] = Array(repeating: 0, count: maxChannels * bandCount)
    private var activeMask: [Bool] = Array(repeating: false, count: bandCount)
    private(set) var isBypassed = true
    private var lastSettings = AppEQSettings.flat
    private var lastSampleRate: Float = 0

    mutating func configure(settings: AppEQSettings, sampleRate: Float) {
        guard settings != lastSettings || abs(sampleRate - lastSampleRate) > 1 else { return }
        lastSettings = settings
        lastSampleRate = sampleRate

        if settings.isFlat || sampleRate <= 0 {
            isBypassed = true
            return
        }

        let freqs = AppEQSettings.bandFrequencies
        for band in 0..<Self.bandCount {
            let db = settings.bands[band]
            activeMask[band] = abs(db) >= 0.05
            if band == 0 {
                coefficients[band] = .lowShelf(frequency: freqs[band], sampleRate: sampleRate, gainDB: db)
            } else if band == Self.bandCount - 1 {
                coefficients[band] = .highShelf(frequency: freqs[band], sampleRate: sampleRate, gainDB: db)
            } else {
                coefficients[band] = .peaking(frequency: freqs[band], sampleRate: sampleRate, gainDB: db)
            }
        }
        isBypassed = false
    }

    @inline(__always)
    mutating func processSample(_ input: Float, channel: Int) -> Float {
        guard !isBypassed, channel < Self.maxChannels else { return input }
        var x = input
        let baseIdx = channel * Self.bandCount
        for band in 0..<Self.bandCount where activeMask[band] {
            let c = coefficients[band]
            let idx = baseIdx + band
            let y = c.b0 * x + z1[idx]
            z1[idx] = c.b1 * x - c.a1 * y + z2[idx]
            z2[idx] = c.b2 * x - c.a2 * y
            x = y
        }
        return x
    }
}

/// Real-time loudness normalizer / night compressor that lifts quiet dialogue and tames loud peaks.
struct DynamicsProcessor: Sendable {
    private var envelope: Float = 0

    mutating func reset() {
        envelope = 0
    }

    @inline(__always)
    mutating func processSample(_ input: Float, sampleRate: Float) -> Float {
        let absIn = abs(input)
        let sr = max(8000, sampleRate)
        let attackCoeff = expf(-1.0 / (0.005 * sr))
        let releaseCoeff = expf(-1.0 / (0.140 * sr))
        let coeff = absIn > envelope ? attackCoeff : releaseCoeff
        envelope = coeff * envelope + (1.0 - coeff) * absIn

        // Gentle noise gate below -54 dB so silence isn't boosted.
        guard envelope > 0.002 else { return input }

        let targetLevel: Float = 0.24
        let rawGain: Float
        if envelope < targetLevel {
            // Upward lift for quiet dialogue, capped at 2.2x (+6.8 dB).
            rawGain = min(2.2, powf(targetLevel / envelope, 0.45))
        } else {
            // Downward 4:1 compression above threshold.
            let compressed = targetLevel + (envelope - targetLevel) * 0.25
            rawGain = compressed / envelope
        }
        return AudioDSP.softLimit(input * rawGain)
    }
}

/// Identifies communication/conferencing apps for automatic call ducking.
enum CallAppDetector {
    static let callBundleIDs: Set<String> = [
        "us.zoom.xos",
        "com.hnc.Discord",
        "com.apple.FaceTime",
        "com.microsoft.teams2",
        "com.microsoft.teams",
        "com.tinyspeck.slackmacgap",
        "ru.keepcoder.Telegram",
        "org.whispersystems.signal-desktop",
        "com.skype.skype",
        "com.cisco.webexmeetingsapp"
    ]

    static func isCallApp(bundleID: String?) -> Bool {
        guard let bundleID else { return false }
        if callBundleIDs.contains(bundleID) { return true }
        return bundleID.localizedCaseInsensitiveContains("zoom") ||
               bundleID.localizedCaseInsensitiveContains("discord") ||
               bundleID.localizedCaseInsensitiveContains("facetime") ||
               bundleID.localizedCaseInsensitiveContains("teams")
    }
}
