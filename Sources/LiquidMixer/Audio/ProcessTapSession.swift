import AudioToolbox
import CoreAudio
import Foundation
import os

/// Manages a live CoreAudio Process Tap + Aggregate Device IOProc for a single app.
/// Mutes the app's direct hardware output while active and renders gain-scaled audio
/// to the selected output device with smooth click-free ramping.
final class ProcessTapSession: @unchecked Sendable {
    private struct GainState {
        var targetGain: Float
        var isMuted: Bool
        var pan: Float
        var isMono: Bool
        var isNormalized: Bool
        var eq: AppEQSettings
    }

    let processObjectIDs: [AudioObjectID]
    let outputDeviceUID: String

    private var tapID: AudioObjectID = kAudioObjectUnknown
    private var aggregateDeviceID: AudioObjectID = kAudioObjectUnknown
    private var ioProcID: AudioDeviceIOProcID?
    private let gainLock = OSAllocatedUnfairLock(initialState: GainState(targetGain: 1.0, isMuted: false, pan: 0.0, isMono: false, isNormalized: false, eq: .flat))
    private let peakLock = OSAllocatedUnfairLock(initialState: Float(0))
    private let ioQueue = DispatchQueue(label: "com.liquidmixer.tap.io", qos: .userInteractive)
    private var isStarted = false

    init(
        processObjectIDs: [AudioObjectID],
        outputDeviceUID: String,
        initialVolume: Float,
        isMuted: Bool,
        initialPan: Float = 0.0,
        isMono: Bool = false,
        isNormalized: Bool = false,
        initialEQ: AppEQSettings = .flat
    ) {
        self.processObjectIDs = processObjectIDs
        self.outputDeviceUID = outputDeviceUID
        updateAudioProcessing(volume: initialVolume, isMuted: isMuted, pan: initialPan, isMono: isMono, isNormalized: isNormalized, eq: initialEQ)
    }

    deinit {
        stop()
    }

    func currentPeakLevel() -> Float {
        peakLock.withLock { level in
            let current = level
            level *= 0.82
            return current
        }
    }

    func updateAudioProcessing(volume: Float, isMuted: Bool, pan: Float, isMono: Bool, isNormalized: Bool, eq: AppEQSettings) {
        let perceptualGain = AudioDSP.perceptualGain(for: volume)
        let clampedPan = max(-1, min(1, pan))
        gainLock.withLock { state in
            state.targetGain = perceptualGain
            state.isMuted = isMuted
            state.pan = clampedPan
            state.isMono = isMono
            state.isNormalized = isNormalized
            state.eq = eq
        }
    }

    func start() throws {
        guard !isStarted else { return }

        let tapDescription = CATapDescription(stereoMixdownOfProcesses: processObjectIDs)
        tapDescription.name = "Shhifter Process Tap"
        tapDescription.muteBehavior = .mutedWhenTapped
        tapDescription.isPrivate = true

        var createdTapID: AudioObjectID = kAudioObjectUnknown
        let tapStatus = AudioHardwareCreateProcessTap(tapDescription, &createdTapID)
        guard tapStatus == noErr, createdTapID != kAudioObjectUnknown else {
            throw CoreAudioError.osStatus(tapStatus, "AudioHardwareCreateProcessTap failed")
        }
        self.tapID = createdTapID

        let tapUUID = tapDescription.uuid.uuidString
        let aggregateDescription: [String: Any] = [
            kAudioAggregateDeviceNameKey: "LiquidMixer Tap Aggregate",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: outputDeviceUID,
            kAudioAggregateDeviceSubDeviceListKey: [
                [kAudioSubDeviceUIDKey: outputDeviceUID]
            ],
            kAudioAggregateDeviceTapListKey: [
                [
                    kAudioSubTapDriftCompensationKey: true,
                    kAudioSubTapUIDKey: tapUUID
                ]
            ],
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceIsPrivateKey: true
        ]

        var createdAggID: AudioObjectID = kAudioObjectUnknown
        let aggStatus = AudioHardwareCreateAggregateDevice(aggregateDescription as CFDictionary, &createdAggID)
        guard aggStatus == noErr, createdAggID != kAudioObjectUnknown else {
            AudioHardwareDestroyProcessTap(createdTapID)
            self.tapID = kAudioObjectUnknown
            throw CoreAudioError.osStatus(aggStatus, "AudioHardwareCreateAggregateDevice failed")
        }
        self.aggregateDeviceID = createdAggID

        let sampleRate = Float(
            CoreAudioHelpers.getPropertyData(
                objectID: createdAggID,
                selector: kAudioDevicePropertyNominalSampleRate,
                defaultValue: Float64(48000)
            ) ?? 48000
        )

        var currentSmoothedGain: Float = gainLock.withLock { $0.isMuted ? 0 : $0.targetGain }
        var eqProcessor = EqualizerProcessor()
        var dynamics = DynamicsProcessor()
        var createdIOProcID: AudioDeviceIOProcID?

        let ioStatus = AudioDeviceCreateIOProcIDWithBlock(
            &createdIOProcID,
            createdAggID,
            ioQueue
        ) { [weak self] _, inInputData, _, outOutputData, _ in
            guard let self else { return }
            let state = self.gainLock.withLock { $0 }
            let desiredGain: Float = state.isMuted ? 0.0 : state.targetGain
            eqProcessor.configure(settings: state.eq, sampleRate: sampleRate)

            let inList = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inInputData))
            let outList = UnsafeMutableAudioBufferListPointer(outOutputData)

            guard !outList.isEmpty else { return }

            if inList.isEmpty {
                for buffer in outList {
                    if let data = buffer.mData {
                        memset(data, 0, Int(buffer.mDataByteSize))
                    }
                }
                return
            }

            let bufferCount = min(inList.count, outList.count)
            let smoothingCoeff: Float = 0.005
            let panGains = AudioDSP.stereoPanGains(for: state.pan)
            let hasPan = abs(state.pan) > 0.01
            let needsLimiter = desiredGain > 1.001 || currentSmoothedGain > 1.001 || !eqProcessor.isBypassed
            var bufferPeak: Float = 0

            // Handle planar stereo mono mixdown before per-buffer processing if 2 separate buffers.
            if state.isMono && bufferCount == 2,
               let inL = inList[0].mData?.assumingMemoryBound(to: Float.self),
               let inR = inList[1].mData?.assumingMemoryBound(to: Float.self),
               let outL = outList[0].mData?.assumingMemoryBound(to: Float.self),
               let outR = outList[1].mData?.assumingMemoryBound(to: Float.self) {
                let n = min(
                    Int(inList[0].mDataByteSize) / MemoryLayout<Float>.size,
                    min(Int(inList[1].mDataByteSize) / MemoryLayout<Float>.size,
                        min(Int(outList[0].mDataByteSize) / MemoryLayout<Float>.size,
                            Int(outList[1].mDataByteSize) / MemoryLayout<Float>.size))
                )
                var gain = currentSmoothedGain
                for i in 0..<n {
                    if abs(desiredGain - gain) >= 0.0001 {
                        gain += (desiredGain - gain) * smoothingCoeff
                    } else {
                        gain = desiredGain
                    }
                    let monoIn = 0.5 * (inL[i] + inR[i])
                    bufferPeak = max(bufferPeak, abs(monoIn))
                    let leveled = state.isNormalized ? dynamics.processSample(monoIn, sampleRate: sampleRate) : monoIn
                    var l = eqProcessor.processSample(leveled, channel: 0) * gain * panGains.left
                    var r = eqProcessor.processSample(leveled, channel: 1) * gain * panGains.right
                    if needsLimiter {
                        l = AudioDSP.softLimit(l)
                        r = AudioDSP.softLimit(r)
                    }
                    outL[i] = l
                    outR[i] = r
                }
                currentSmoothedGain = gain
            } else {
                for bufferIndex in 0..<bufferCount {
                    let inBuf = inList[bufferIndex]
                    let outBuf = outList[bufferIndex]
                    guard let inPtr = inBuf.mData?.assumingMemoryBound(to: Float.self),
                          let outPtr = outBuf.mData?.assumingMemoryBound(to: Float.self) else {
                        continue
                    }

                    let inSamples = Int(inBuf.mDataByteSize) / MemoryLayout<Float>.size
                    let outSamples = Int(outBuf.mDataByteSize) / MemoryLayout<Float>.size
                    let sampleCount = min(inSamples, outSamples)
                    let channels = max(1, Int(inBuf.mNumberChannels))

                    var gain = currentSmoothedGain
                    if abs(desiredGain - gain) < 0.0001 && gain == 0 {
                        gain = 0
                        memset(outPtr, 0, Int(outBuf.mDataByteSize))
                    } else if abs(desiredGain - gain) < 0.0001 && gain == 1.0 && eqProcessor.isBypassed && !hasPan && !state.isMono && !state.isNormalized {
                        gain = 1.0
                        memcpy(outPtr, inPtr, sampleCount * MemoryLayout<Float>.size)
                        for i in stride(from: 0, to: sampleCount, by: 4) {
                            bufferPeak = max(bufferPeak, abs(inPtr[i]))
                        }
                    } else if state.isMono && bufferCount == 1 && channels == 2 {
                        for i in stride(from: 0, to: sampleCount - 1, by: 2) {
                            if abs(desiredGain - gain) >= 0.0001 {
                                gain += (desiredGain - gain) * smoothingCoeff
                            } else {
                                gain = desiredGain
                            }
                            let monoIn = 0.5 * (inPtr[i] + inPtr[i + 1])
                            bufferPeak = max(bufferPeak, abs(monoIn))
                            let leveled = state.isNormalized ? dynamics.processSample(monoIn, sampleRate: sampleRate) : monoIn
                            var l = eqProcessor.processSample(leveled, channel: 0) * gain * panGains.left
                            var r = eqProcessor.processSample(leveled, channel: 1) * gain * panGains.right
                            if needsLimiter {
                                l = AudioDSP.softLimit(l)
                                r = AudioDSP.softLimit(r)
                            }
                            outPtr[i] = l
                            outPtr[i + 1] = r
                        }
                    } else {
                        for i in 0..<sampleCount {
                            if abs(desiredGain - gain) >= 0.0001 {
                                gain += (desiredGain - gain) * smoothingCoeff
                            } else {
                                gain = desiredGain
                            }
                            let ch = bufferCount > 1 ? bufferIndex : (i % channels)
                            let chGain = ch == 0 ? panGains.left : (ch == 1 ? panGains.right : 1.0)
                            let rawIn = inPtr[i]
                            bufferPeak = max(bufferPeak, abs(rawIn))
                            let leveled = state.isNormalized ? dynamics.processSample(rawIn, sampleRate: sampleRate) : rawIn
                            var sample = eqProcessor.processSample(leveled, channel: ch) * gain * chGain
                            if needsLimiter {
                                sample = AudioDSP.softLimit(sample)
                            }
                            outPtr[i] = sample
                        }
                    }

                    if outSamples > sampleCount {
                        let remainingBytes = (outSamples - sampleCount) * MemoryLayout<Float>.size
                        memset(outPtr.advanced(by: sampleCount), 0, remainingBytes)
                    }

                    if bufferIndex == bufferCount - 1 {
                        currentSmoothedGain = gain
                    }
                }
            }

            if bufferPeak > 0 {
                let finalPeak = min(1.0, bufferPeak)
                self.peakLock.withLock { peak in
                    peak = max(peak, finalPeak)
                }
            }

            if outList.count > bufferCount {
                for bufferIndex in bufferCount..<outList.count {
                    if let data = outList[bufferIndex].mData {
                        memset(data, 0, Int(outList[bufferIndex].mDataByteSize))
                    }
                }
            }
        }

        guard ioStatus == noErr, let ioProc = createdIOProcID else {
            stop()
            throw CoreAudioError.osStatus(ioStatus, "AudioDeviceCreateIOProcIDWithBlock failed")
        }
        self.ioProcID = ioProc

        let startStatus = AudioDeviceStart(createdAggID, ioProc)
        guard startStatus == noErr else {
            stop()
            throw CoreAudioError.osStatus(startStatus, "AudioDeviceStart failed")
        }

        isStarted = true
    }

    func stop() {
        if let ioProcID, aggregateDeviceID != kAudioObjectUnknown {
            AudioDeviceStop(aggregateDeviceID, ioProcID)
            AudioDeviceDestroyIOProcID(aggregateDeviceID, ioProcID)
            self.ioProcID = nil
        }
        if aggregateDeviceID != kAudioObjectUnknown {
            AudioHardwareDestroyAggregateDevice(aggregateDeviceID)
            aggregateDeviceID = kAudioObjectUnknown
        }
        if tapID != kAudioObjectUnknown {
            AudioHardwareDestroyProcessTap(tapID)
            tapID = kAudioObjectUnknown
        }
        isStarted = false
    }
}
