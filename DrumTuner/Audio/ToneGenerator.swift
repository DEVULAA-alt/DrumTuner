import AVFoundation
import Foundation
import os

/// Click-free sine-wave reference tone generator built on `AVAudioSourceNode`.
/// Zero heap allocations in the real-time audio render block.
public final class ToneGenerator: @unchecked Sendable {
    private struct RenderState {
        var frequency: Double = 196.0
        var phase: Double = 0.0
        var currentGain: Float = 0.0
        var targetGain: Float = 0.0
        var sampleRate: Double = 48_000.0
    }

    private let stateLock = OSAllocatedUnfairLock(initialState: RenderState())
    public private(set) var sourceNode: AVAudioSourceNode!

    public init(sampleRate: Double = 48_000.0) {
        stateLock.withLock { $0.sampleRate = sampleRate }

        self.sourceNode = AVAudioSourceNode { [weak self] _, _, frameCount, audioBufferList -> OSStatus in
            guard let self = self else { return noErr }
            let ablPointer = UnsafeMutableAudioBufferListPointer(audioBufferList)

            // Snapshot parameters under minimal lock duration
            var freq: Double = 196.0
            var phase: Double = 0.0
            var gain: Float = 0.0
            var targetGain: Float = 0.0
            var sr: Double = 48_000.0

            self.stateLock.withLock { state in
                freq = state.frequency
                phase = state.phase
                gain = state.currentGain
                targetGain = state.targetGain
                sr = state.sampleRate
            }

            let frames = Int(frameCount)

            // Fast path: completely silent
            if gain < 1e-5 && targetGain < 1e-5 {
                for buffer in ablPointer {
                    if let mData = buffer.mData {
                        memset(mData, 0, Int(buffer.mDataByteSize))
                    }
                }
                return noErr
            }

            let phaseIncrement = (2.0 * Double.pi * freq) / max(sr, 8_000.0)
            let rampStep: Float = 1.0 / max(Float(sr * 0.010), 1.0) // 10 ms smooth anti-click ramp

            for frame in 0..<frames {
                if gain < targetGain {
                    gain = min(targetGain, gain + rampStep)
                } else if gain > targetGain {
                    gain = max(targetGain, gain - rampStep)
                }

                let sample = Float(sin(phase)) * gain
                phase += phaseIncrement
                if phase >= 2.0 * Double.pi {
                    phase -= 2.0 * Double.pi
                }

                for buffer in ablPointer {
                    if let data = buffer.mData?.assumingMemoryBound(to: Float.self) {
                        data[frame] = sample
                    }
                }
            }

            self.stateLock.withLock { state in
                state.phase = phase
                state.currentGain = gain
            }
            return noErr
        }
    }

    public func updateSampleRate(_ sampleRate: Double) {
        stateLock.withLock { $0.sampleRate = sampleRate }
    }

    public func start(frequency: Double, amplitude: Float = 0.25) {
        let clampedFreq = min(max(frequency, 30.0), 1_000.0)
        let clampedAmp = min(max(amplitude, 0.0), 0.5)
        stateLock.withLock { state in
            state.frequency = clampedFreq
            state.targetGain = clampedAmp
        }
    }

    public func setFrequency(_ frequency: Double) {
        let clampedFreq = min(max(frequency, 30.0), 1_000.0)
        stateLock.withLock { state in
            state.frequency = clampedFreq
        }
    }

    public func stop() {
        stateLock.withLock { state in
            state.targetGain = 0.0
        }
    }
}
