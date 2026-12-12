import XCTest
@testable import DrumTuner

final class DrumDSPEngineTests: XCTestCase {
    private let sampleRate: Double = 48_000.0

    // MARK: - Deterministic Drum Signal Synthesizer

    /// Deterministic xorshift64* PRNG so unit tests are 100% reproducible.
    private struct SeededRNG {
        private var state: UInt64

        init(seed: UInt64 = 0x5EED_CAFE_1234_5678) {
            self.state = seed
        }

        mutating func nextUniform() -> Float {
            state ^= state >> 12
            state ^= state << 25
            state ^= state >> 27
            let val = state &* 0x2545_F491_4F6C_DD1D
            let normalized = Float(val >> 40) / Float(1 << 24)
            return normalized * 2.0 - 1.0
        }
    }

    /// Synthesizes a realistic 48 kHz acoustic drum strike:
    /// - Leading 20 ms silence
    /// - 30 ms of high-amplitude white noise (stick impact transient)
    /// - Sum of exponentially decaying sinusoids at circular-membrane Bessel ratios:
    ///   (0,1) = 1.000 * f01, (1,1) = 1.593 * f01, (2,1) = 2.136 * f01, (0,2) = 2.295 * f01
    private func synthesizeDrumStrike(
        f01: Double,
        amp01: Double,
        amp11: Double,
        amp21: Double = 0.25,
        amp02: Double = 0.15,
        totalDurationSec: Double = 0.65,
        stickNoiseDurationSec: Double = 0.030,
        stickNoiseAmplitude: Double = 0.70,
        ambientNoiseAmplitude: Double = 0.002,
        seed: UInt64 = 42
    ) -> [Float] {
        let totalSamples = Int(totalDurationSec * sampleRate)
        let leadInSamples = Int(0.020 * sampleRate)
        let stickSamples = Int(stickNoiseDurationSec * sampleRate)

        var rng = SeededRNG(seed: seed)
        var signal = [Float](repeating: 0.0, count: totalSamples)

        let f11 = 1.593 * f01
        let f21 = 2.136 * f01
        let f02 = 2.295 * f01

        let twoPi = 2.0 * Double.pi

        for i in 0..<totalSamples {
            var sample = Double(rng.nextUniform()) * ambientNoiseAmplitude

            if i >= leadInSamples {
                let n = i - leadInSamples
                let t = Double(n) / sampleRate

                // 30 ms stick-impact broadband white noise with fast exponential decay
                if n < stickSamples {
                    let attackEnv = exp(-t / 0.012)
                    sample += Double(rng.nextUniform()) * stickNoiseAmplitude * attackEnv
                }

                // Inharmonic circular membrane modes
                let m01 = amp01 * exp(-t / 0.35) * sin(twoPi * f01 * t)
                let m11 = amp11 * exp(-t / 0.28) * sin(twoPi * f11 * t + 0.4)
                let m21 = amp21 * exp(-t / 0.18) * sin(twoPi * f21 * t + 1.1)
                let m02 = amp02 * exp(-t / 0.14) * sin(twoPi * f02 * t + 2.0)

                sample += (m01 + m11 + m21 + m02)
            }

            signal[i] = Float(max(-0.95, min(0.95, sample)))
        }

        return signal
    }

    /// Feeds audio into the engine in realistic 256-sample CoreAudio I/O chunks and returns all detected strikes.
    private func runEngine(_ engine: DrumDSPEngine, signal: [Float], chunkSize: Int = 256) -> (strikes: [StrikeAnalysisResult], sawClipping: Bool) {
        var strikes: [StrikeAnalysisResult] = []
        var sawClipping = false

        var offset = 0
        while offset < signal.count {
            let end = min(offset + chunkSize, signal.count)
            let chunk = Array(signal[offset..<end])
            let output = engine.process(samples: chunk)
            if output.telemetry.isClipping {
                sawClipping = true
            }
            if let strike = output.strike {
                strikes.append(strike)
            }
            offset = end
        }
        return (strikes, sawClipping)
    }

    // MARK: - Required Accuracy Tests (< 0.5 Hz Error)

    func testFloorTom73Hz_CenterAndEdgeModes() {
        let f01 = 73.0
        let f11 = 1.593 * f01 // 116.289 Hz

        // Center strike: f01 is strong, but even with a prominent (1,1) overtone Center mode must recover f01
        let centerSignal = synthesizeDrumStrike(f01: f01, amp01: 0.45, amp11: 0.55, seed: 101)
        let centerConfig = DSPConfiguration(sampleRate: sampleRate, mode: .center, centerBand: .low)
        let centerEngine = DrumDSPEngine(configuration: centerConfig)
        let (centerStrikes, _) = runEngine(centerEngine, signal: centerSignal)

        XCTAssertEqual(centerStrikes.count, 1, "Expected exactly 1 strike in Center mode")
        if let result = centerStrikes.first {
            XCTAssertEqual(result.frequency, f01, accuracy: 0.5, "73 Hz floor tom Center mode error exceeded 0.5 Hz")
            XCTAssertGreaterThan(result.confidence, 0.5)
        }

        // Edge strike: (1,1) lug mode dominates
        let edgeSignal = synthesizeDrumStrike(f01: f01, amp01: 0.25, amp11: 0.65, seed: 102)
        let edgeConfig = DSPConfiguration(sampleRate: sampleRate, mode: .edge)
        let edgeEngine = DrumDSPEngine(configuration: edgeConfig)
        let (edgeStrikes, _) = runEngine(edgeEngine, signal: edgeSignal)

        XCTAssertEqual(edgeStrikes.count, 1, "Expected exactly 1 strike in Edge mode")
        if let result = edgeStrikes.first {
            XCTAssertEqual(result.frequency, f11, accuracy: 0.5, "73 Hz floor tom Edge mode (116.29 Hz) error exceeded 0.5 Hz")
        }
    }

    func testRackTom110Hz_CenterAndEdgeModes() {
        let f01 = 110.0
        let f11 = 1.593 * f01 // 175.23 Hz

        let centerSignal = synthesizeDrumStrike(f01: f01, amp01: 0.50, amp11: 0.55, seed: 201)
        let centerEngine = DrumDSPEngine(configuration: DSPConfiguration(sampleRate: sampleRate, mode: .center, centerBand: .full))
        let (centerStrikes, _) = runEngine(centerEngine, signal: centerSignal)

        XCTAssertEqual(centerStrikes.count, 1)
        if let result = centerStrikes.first {
            XCTAssertEqual(result.frequency, f01, accuracy: 0.5, "110 Hz rack tom Center mode error exceeded 0.5 Hz")
        }

        let edgeSignal = synthesizeDrumStrike(f01: f01, amp01: 0.25, amp11: 0.65, seed: 202)
        let edgeEngine = DrumDSPEngine(configuration: DSPConfiguration(sampleRate: sampleRate, mode: .edge))
        let (edgeStrikes, _) = runEngine(edgeEngine, signal: edgeSignal)

        XCTAssertEqual(edgeStrikes.count, 1)
        if let result = edgeStrikes.first {
            XCTAssertEqual(result.frequency, f11, accuracy: 0.5, "110 Hz rack tom Edge mode (175.23 Hz) error exceeded 0.5 Hz")
        }
    }

    func testSnare196Hz_CenterAndEdgeModes() {
        let f01 = 196.0
        let f11 = 1.593 * f01 // 312.228 Hz

        let centerSignal = synthesizeDrumStrike(f01: f01, amp01: 0.50, amp11: 0.55, seed: 301)
        let centerEngine = DrumDSPEngine(configuration: DSPConfiguration(sampleRate: sampleRate, mode: .center, centerBand: .midHigh))
        let (centerStrikes, _) = runEngine(centerEngine, signal: centerSignal)

        XCTAssertEqual(centerStrikes.count, 1)
        if let result = centerStrikes.first {
            XCTAssertEqual(result.frequency, f01, accuracy: 0.5, "196 Hz snare Center mode error exceeded 0.5 Hz")
        }

        let edgeSignal = synthesizeDrumStrike(f01: f01, amp01: 0.22, amp11: 0.65, seed: 302)
        let edgeEngine = DrumDSPEngine(configuration: DSPConfiguration(sampleRate: sampleRate, mode: .edge))
        let (edgeStrikes, _) = runEngine(edgeEngine, signal: edgeSignal)

        XCTAssertEqual(edgeStrikes.count, 1)
        if let result = edgeStrikes.first {
            XCTAssertEqual(result.frequency, f11, accuracy: 0.5, "196 Hz snare Edge mode (312.23 Hz) error exceeded 0.5 Hz")
        }
    }

    func testResonantLug395Hz_EdgeMode() {
        // Snare resonant head tapped at lug: (1,1) lug mode = 395.0 Hz -> underlying f01 ≈ 247.96 Hz
        let targetLugHz = 395.0
        let impliedF01 = targetLugHz / 1.593

        let signal = synthesizeDrumStrike(f01: impliedF01, amp01: 0.20, amp11: 0.65, amp21: 0.20, amp02: 0.12, seed: 401)
        let edgeEngine = DrumDSPEngine(configuration: DSPConfiguration(sampleRate: sampleRate, mode: .edge))
        let (strikes, _) = runEngine(edgeEngine, signal: signal)

        XCTAssertEqual(strikes.count, 1)
        if let result = strikes.first {
            XCTAssertEqual(result.frequency, targetLugHz, accuracy: 0.5, "395 Hz resonant lug Edge mode error exceeded 0.5 Hz")
        }
    }

    // MARK: - Filter Lock, Clipping & Noise Gate Tests

    func testFilterLockIsolatesTargetModeFromLouderOvertone() {
        // Even if (1,1) at 312.23 Hz is 4x louder than (0,1) at 196 Hz, Filter Lock around 196 Hz (±15%) must lock to 196 Hz
        let signal = synthesizeDrumStrike(f01: 196.0, amp01: 0.20, amp11: 0.70, seed: 501)
        let config = DSPConfiguration(
            sampleRate: sampleRate,
            mode: .edge,
            filterLockEnabled: true,
            filterLockTargetHz: 196.0
        )
        let engine = DrumDSPEngine(configuration: config)
        let (strikes, _) = runEngine(engine, signal: signal)

        XCTAssertEqual(strikes.count, 1)
        if let result = strikes.first {
            XCTAssertEqual(result.frequency, 196.0, accuracy: 0.5)
        }
    }

    func testClippingDetectorFlagsOverload() {
        var signal = synthesizeDrumStrike(f01: 110.0, amp01: 0.5, amp11: 0.4, seed: 601)
        // Inject a clipped transient sample > 0.98
        signal[1200] = 0.995
        let engine = DrumDSPEngine(configuration: DSPConfiguration(sampleRate: sampleRate))
        let (_, sawClipping) = runEngine(engine, signal: signal)

        XCTAssertTrue(sawClipping, "Clipping detector should flag |sample| > 0.98")
    }

    func testNoiseGateIgnoresQuietAmbientSignal() {
        let quietSamples = [Float](repeating: 0.001, count: Int(0.5 * sampleRate))
        let engine = DrumDSPEngine(configuration: DSPConfiguration(sampleRate: sampleRate, noiseGateDB: -35.0))
        let (strikes, _) = runEngine(engine, signal: quietSamples)

        XCTAssertTrue(strikes.isEmpty, "Noise gate must ignore signals below threshold")
    }

    func testSplitModeDoubletStabilization() {
        // Synthesize a split (1,1) doublet (389 Hz + 399 Hz) on a snare resonant head.
        // Flip which peak is +0.5 dB louder between tap 1 and tap 2; engine must stay stable (< 1.5 Hz swing)
        // instead of jumping 10 Hz back and forth.
        func makeDoublet(ampLow: Double, ampHigh: Double) -> [Float] {
            let totalSamples = Int(0.55 * sampleRate)
            let leadIn = Int(0.020 * sampleRate)
            let stickLen = Int(0.030 * sampleRate)
            var rng = SeededRNG(seed: 909)
            var buf = [Float](repeating: 0.0, count: totalSamples)
            let twoPi = 2.0 * Double.pi
            for i in 0..<totalSamples {
                var s = Double(rng.nextUniform()) * 0.002
                if i >= leadIn {
                    let n = i - leadIn
                    let t = Double(n) / sampleRate
                    if n < stickLen {
                        s += Double(rng.nextUniform()) * 0.65 * exp(-t / 0.012)
                    }
                    s += ampLow * exp(-t / 0.18) * sin(twoPi * 389.0 * t)
                    s += ampHigh * exp(-t / 0.18) * sin(twoPi * 399.0 * t + 0.7)
                }
                buf[i] = Float(max(-0.95, min(0.95, s)))
            }
            return buf
        }

        let config = DSPConfiguration(sampleRate: sampleRate, mode: .edge, filterLockEnabled: true, filterLockTargetHz: 398.0)

        let engine1 = DrumDSPEngine(configuration: config)
        let (strikes1, _) = runEngine(engine1, signal: makeDoublet(ampLow: 0.42, ampHigh: 0.40))

        let engine2 = DrumDSPEngine(configuration: config)
        let (strikes2, _) = runEngine(engine2, signal: makeDoublet(ampLow: 0.40, ampHigh: 0.42))

        guard let r1 = strikes1.first, let r2 = strikes2.first else {
            XCTFail("Expected both doublet strikes to be detected")
            return
        }

        XCTAssertTrue(r1.isSplitModeDetected, "Expected split-mode doublet to be flagged on tap 1")
        XCTAssertTrue(r2.isSplitModeDetected, "Expected split-mode doublet to be flagged on tap 2")
        XCTAssertLessThan(abs(r1.frequency - r2.frequency), 1.5, "Stabilized doublet readings should not jump 10 Hz between taps")
    }

    func testPrecisionFilterLock5PercentRejects365HzOvertone() {
        // Real-world snare resonant head scenario: a louder 365 Hz coupled mode sits 36 Hz below the 401 Hz lug.
        // With ±5% Precision Filter Lock around 398 Hz (378–418 Hz), 365 Hz must be completely ignored.
        let totalSamples = Int(0.55 * sampleRate)
        let leadIn = Int(0.020 * sampleRate)
        let stickLen = Int(0.030 * sampleRate)
        var rng = SeededRNG(seed: 1337)
        var signal = [Float](repeating: 0.0, count: totalSamples)
        let twoPi = 2.0 * Double.pi
        for i in 0..<totalSamples {
            var s = Double(rng.nextUniform()) * 0.002
            if i >= leadIn {
                let n = i - leadIn
                let t = Double(n) / sampleRate
                if n < stickLen {
                    s += Double(rng.nextUniform()) * 0.65 * exp(-t / 0.012)
                }
                s += 0.55 * exp(-t / 0.22) * sin(twoPi * 365.0 * t)
                s += 0.35 * exp(-t / 0.20) * sin(twoPi * 401.0 * t + 0.5)
            }
            signal[i] = Float(max(-0.95, min(0.95, s)))
        }

        let config = DSPConfiguration(
            sampleRate: sampleRate,
            mode: .edge,
            filterLockEnabled: true,
            filterLockTargetHz: 398.0,
            filterLockToleranceRatio: 0.05
        )
        let engine = DrumDSPEngine(configuration: config)
        let (strikes, _) = runEngine(engine, signal: signal)

        XCTAssertEqual(strikes.count, 1)
        if let result = strikes.first {
            XCTAssertEqual(result.frequency, 401.0, accuracy: 0.5, "±5% Precision Filter Lock must isolate 401 Hz and ignore 365 Hz")
        }
    }

    func testFloorTomDetectionWithNarrowFilterLock() {
        // Regression test: at 73 Hz (Center) and 103 Hz (Edge) with ±5% Filter Lock,
        // the search band is only ~7–10 Hz wide (narrower than the Blackman-Harris main lobe).
        // Broadband noise floor estimation must still report high SNR and detect every strike reliably.
        let centerSignal = synthesizeDrumStrike(f01: 73.0, amp01: 0.45, amp11: 0.35, seed: 2001)
        let centerConfig = DSPConfiguration(
            sampleRate: sampleRate,
            mode: .center,
            filterLockEnabled: true,
            filterLockTargetHz: 73.4,
            filterLockToleranceRatio: 0.05
        )
        let centerEngine = DrumDSPEngine(configuration: centerConfig)
        let (centerStrikes, _) = runEngine(centerEngine, signal: centerSignal)

        XCTAssertEqual(centerStrikes.count, 1, "Floor tom 73 Hz Center with ±5% Lock must trigger reliably")
        if let r = centerStrikes.first {
            XCTAssertEqual(r.frequency, 73.0, accuracy: 0.5)
            XCTAssertGreaterThan(r.snrDB, 15.0)
        }

        let lugSignal = synthesizeDrumStrike(f01: 103.0 / 1.593, amp01: 0.25, amp11: 0.50, seed: 2002)
        let edgeConfig = DSPConfiguration(
            sampleRate: sampleRate,
            mode: .edge,
            filterLockEnabled: true,
            filterLockTargetHz: 103.0,
            filterLockToleranceRatio: 0.05
        )
        let edgeEngine = DrumDSPEngine(configuration: edgeConfig)
        let (edgeStrikes, _) = runEngine(edgeEngine, signal: lugSignal)

        XCTAssertEqual(edgeStrikes.count, 1, "Floor tom 103 Hz Edge with ±5% Lock must trigger reliably")
        if let r = edgeStrikes.first {
            XCTAssertEqual(r.frequency, 103.0, accuracy: 0.5)
            XCTAssertGreaterThan(r.snrDB, 15.0)
        }
    }
}
