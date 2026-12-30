import Foundation
import Testing
@testable import LiquidMixer

@Suite("AudioDSP and Profile Store Tests")
struct LiquidMixerTests {
    @Test("Perceptual gain curve covers 0...200% boost")
    func perceptualGainCurve() {
        #expect(AudioDSP.perceptualGain(for: -0.5) == 0)
        #expect(abs(AudioDSP.perceptualGain(for: 0.5) - 0.25) < 0.0001)
        #expect(abs(AudioDSP.perceptualGain(for: 1.0) - 1.0) < 0.0001)
        #expect(abs(AudioDSP.perceptualGain(for: 2.0) - 2.5) < 0.0001)
        #expect(abs(AudioDSP.perceptualGain(for: 5.0) - 2.5) < 0.0001)
    }

    @Test("Soft limiter caps peaks cleanly below 1.0")
    func softLimiterBounds() {
        #expect(AudioDSP.softLimit(0.5) == 0.5)
        #expect(AudioDSP.softLimit(-0.5) == -0.5)
        let boostedPos = AudioDSP.softLimit(3.0)
        let boostedNeg = AudioDSP.softLimit(-3.0)
        #expect(boostedPos > 0.85 && boostedPos <= 1.0)
        #expect(boostedNeg < -0.85 && boostedNeg >= -1.0)
    }

    @Test("EqualizerProcessor bypasses flat EQ and shapes boosted bass")
    func equalizerProcessing() {
        var eq = EqualizerProcessor()
        eq.configure(settings: .flat, sampleRate: 48000)
        #expect(eq.isBypassed)
        #expect(eq.processSample(0.42, channel: 0) == 0.42)

        eq.configure(settings: .bassBoost, sampleRate: 48000)
        #expect(!eq.isBypassed)

        // Feed a low-frequency 60 Hz sine wave and verify RMS increases under bassBoost.
        var inputSqSum: Float = 0
        var outputSqSum: Float = 0
        for i in 0..<2400 {
            let x = 0.2 * sinf(2 * .pi * 60 * Float(i) / 48000)
            let y = eq.processSample(x, channel: 0)
            if i >= 480 {
                inputSqSum += x * x
                outputSqSum += y * y
            }
        }
        #expect(outputSqSum > inputSqSum * 1.5)
    }

    @Test("AppProfileStore scopes volume, mute, and EQ by output device with global fallback")
    func profileStoreScoping() {
        var store = AppProfileStore()
        store.volumes["com.spotify.client"] = 0.6
        #expect(store.volume(for: "com.spotify.client", deviceUID: "AirPods") == 0.6)

        store.setVolume(1.4, isMuted: false, for: "com.spotify.client", deviceUID: "AirPods")
        store.setEQ(.bassBoost, for: "com.spotify.client", deviceUID: "AirPods")

        #expect(store.volume(for: "com.spotify.client", deviceUID: "AirPods") == 1.4)
        #expect(store.volume(for: "com.spotify.client", deviceUID: "BuiltInSpeakers") == 0.6)
        #expect(store.eq(for: "com.spotify.client", deviceUID: "AirPods") == .bassBoost)
        #expect(store.eq(for: "com.spotify.client", deviceUID: "BuiltInSpeakers") == nil)
        #expect(store.hasCustomState(for: "com.spotify.client", deviceUID: "AirPods"))

        store.reset(bundleID: "com.spotify.client", deviceUID: "AirPods")
        #expect(store.volume(for: "com.spotify.client", deviceUID: "AirPods") == nil)
        #expect(store.eq(for: "com.spotify.client", deviceUID: "AirPods") == nil)
    }

    @Test("Stereo pan gains and Mono/Pan persistence")
    func stereoPanAndPersistence() {
        let center = AudioDSP.stereoPanGains(for: 0)
        #expect(center.left == 1.0 && center.right == 1.0)

        let hardLeft = AudioDSP.stereoPanGains(for: -1)
        #expect(hardLeft.left == 1.0 && hardLeft.right == 0.0)

        let hardRight = AudioDSP.stereoPanGains(for: 1)
        #expect(hardRight.left == 0.0 && hardRight.right == 1.0)

        var store = AppProfileStore()
        store.setPan(-0.6, for: "com.apple.Music", deviceUID: "Headphones")
        store.setMono(true, for: "com.apple.Music", deviceUID: "Headphones")
        #expect(store.pan(for: "com.apple.Music", deviceUID: "Headphones") == -0.6)
        #expect(store.isMono(for: "com.apple.Music", deviceUID: "Headphones") == true)
        #expect(store.hasCustomState(for: "com.apple.Music", deviceUID: "Headphones"))
    }

    @Test("All 12 localization bundles load cleanly")
    func localizationBundlesPresent() {
        let langs = ["en", "uk", "ru", "de", "fr", "es", "it", "pt-BR", "ja", "ko", "zh-Hans", "pl"]
        for lang in langs {
            let path = Bundle.module.path(forResource: "Localizable", ofType: "strings", inDirectory: nil, forLocalization: lang)
            #expect(path != nil)
        }
        #expect(!L10n.tr("Sound").isEmpty)
    }

    @Test("DynamicsProcessor lifts quiet audio and compresses loud peaks")
    func dynamicsProcessorBehavior() {
        var proc = DynamicsProcessor()
        var quietOut: Float = 0
        for _ in 0..<2000 {
            quietOut = proc.processSample(0.05, sampleRate: 48000)
        }
        #expect(quietOut > 0.06)

        proc.reset()
        var loudOut: Float = 0
        for _ in 0..<2000 {
            loudOut = proc.processSample(0.95, sampleRate: 48000)
        }
        #expect(loudOut < 0.7)
    }

    @Test("CallAppDetector identifies conferencing apps")
    func callAppDetector() {
        #expect(CallAppDetector.isCallApp(bundleID: "us.zoom.xos"))
        #expect(CallAppDetector.isCallApp(bundleID: "com.hnc.Discord"))
        #expect(CallAppDetector.isCallApp(bundleID: "com.apple.FaceTime"))
        #expect(!CallAppDetector.isCallApp(bundleID: "com.apple.Music"))
    }
}
