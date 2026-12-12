import Accelerate
import Foundation

/// Configuration parameters for `DrumDSPEngine`.
public struct DSPConfiguration: Equatable, Sendable {
    public var sampleRate: Double
    public var mode: TuningMode
    public var centerBand: CenterFrequencyBand
    public var noiseGateDB: Float
    /// Post-attack transient skip duration in milliseconds (20...60 ms, default 35 ms).
    public var transientSkipMs: Double
    /// Stable resonance capture window duration in milliseconds (200...350 ms, default 280 ms).
    public var captureWindowMs: Double
    /// Debounce refractory period after a strike in milliseconds (default 250 ms).
    public var refractoryMs: Double
    /// Enables ±15% bandpass filter lock around `filterLockTargetHz`.
    public var filterLockEnabled: Bool
    public var filterLockTargetHz: Double
    public var filterLockToleranceRatio: Double
    /// Absolute sample amplitude above which clipping is flagged.
    public var clippingThreshold: Float
    /// Relative dB threshold below global peak used in Center mode to favor the lowest dominant f01 mode.
    public var centerPeakRelativeThresholdDB: Float
    /// Minimum tonal SNR (in dB above band median noise floor) required to accept a strike reading.
    public var minValidSNRDB: Float

    public init(
        sampleRate: Double = 48_000.0,
        mode: TuningMode = .center,
        centerBand: CenterFrequencyBand = .full,
        noiseGateDB: Float = -35.0,
        transientSkipMs: Double = 35.0,
        captureWindowMs: Double = 280.0,
        refractoryMs: Double = 250.0,
        filterLockEnabled: Bool = false,
        filterLockTargetHz: Double = 196.0,
        filterLockToleranceRatio: Double = 0.15,
        clippingThreshold: Float = 0.98,
        centerPeakRelativeThresholdDB: Float = -12.0,
        minValidSNRDB: Float = 8.0
    ) {
        self.sampleRate = sampleRate
        self.mode = mode
        self.centerBand = centerBand
        self.noiseGateDB = noiseGateDB
        self.transientSkipMs = min(max(transientSkipMs, 20.0), 60.0)
        self.captureWindowMs = min(max(captureWindowMs, 200.0), 350.0)
        self.refractoryMs = max(refractoryMs, 50.0)
        self.filterLockEnabled = filterLockEnabled
        self.filterLockTargetHz = filterLockTargetHz
        self.filterLockToleranceRatio = filterLockToleranceRatio
        self.clippingThreshold = clippingThreshold
        self.centerPeakRelativeThresholdDB = centerPeakRelativeThresholdDB
        self.minValidSNRDB = minValidSNRDB
    }
}

/// High-precision acoustic drum DSP engine using Accelerate/vDSP.
///
/// Pipeline:
/// 1. 5 ms RMS envelope onset detector + noise gate + positive-rise hysteresis + 250 ms refractory debounce
/// 2. Clipping detector (`|x| > 0.98`)
/// 3. Post-attack transient skip (default 35 ms) to discard broadband stick-impact noise
/// 4. Stable resonance window capture (default 280 ms ≈ 13,440 samples @ 48 kHz)
/// 5. DC offset removal + 4-term Blackman-Harris window + zero-padding to N = 65,536 (~0.73 Hz/bin)
/// 6. Real FFT (`vDSP_fft_zrip`) + magnitude in dB + parabolic interpolation (~0.1 Hz resolution)
/// 7. Mode-aware peak selection (Center f01, Edge f11, or ±15% Filter Lock) + SNR confidence
public final class DrumDSPEngine {
    // MARK: - Constants

    public static let fftSize: Int = 65_536
    public static let log2N: vDSP_Length = 16
    public static let halfFFTSize: Int = fftSize / 2
    public static let maxCaptureSamples: Int = 16_384

    public static let displaySpectrumMinFreq: Double = 30.0
    public static let displaySpectrumMaxFreq: Double = 600.0
    public static let displaySpectrumBins: Int = 240

    // MARK: - State Machine

    private enum CaptureState {
        case idle
        case skippingTransient(remaining: Int)
        case capturing(collected: Int)
        case refractory(remaining: Int)
    }

    // MARK: - Configuration & State

    public private(set) var config: DSPConfiguration
    private var state: CaptureState = .idle

    // 5 ms RMS envelope tracking
    private var rmsWindowSamples: Int = 240
    private var rmsAccSumSq: Float = 0.0
    private var rmsAccCount: Int = 0
    private var previousRmsDB: Float = -90.0
    private var armedForOnset: Bool = true
    private var latestRmsDB: Float = -90.0

    // Pre-allocated capture & FFT scratch buffers (zero heap allocations during processing)
    private var captureBuffer: [Float]
    private var dcRemovedBuffer: [Float]
    private var windowedBuffer: [Float]
    private var blackmanHarrisWindow: [Float]
    private var activeWindowLength: Int = 0

    private var realPart: [Float]
    private var imagPart: [Float]
    private var magnitudesSq: [Float]
    private var clampedMagSq: [Float]
    private var magnitudesDB: [Float]
    private var fftSetup: FFTSetup

    // Lightweight 4096-point live preview FFT for continuous ambient spectrum display
    private static let liveFFTSize: Int = 4_096
    private static let liveLog2N: vDSP_Length = 12
    private static let liveHalfFFTSize: Int = liveFFTSize / 2
    private var liveRing: [Float]
    private var liveWritePos: Int = 0
    private var liveSamplesSinceUpdate: Int = 0
    private var liveWindow: [Float]
    private var liveLinearized: [Float]
    private var liveReal: [Float]
    private var liveImag: [Float]
    private var liveMagSq: [Float]
    private var liveClampedMagSq: [Float]
    private var liveMagDB: [Float]
    private var liveFFTSetup: FFTSetup
    private var cachedLiveSpectrumDB: [Float]

    // MARK: - Init / Deinit

    public init(configuration: DSPConfiguration = DSPConfiguration()) {
        self.config = configuration

        self.captureBuffer = [Float](repeating: 0.0, count: Self.maxCaptureSamples)
        self.dcRemovedBuffer = [Float](repeating: 0.0, count: Self.maxCaptureSamples)
        self.windowedBuffer = [Float](repeating: 0.0, count: Self.fftSize)
        self.blackmanHarrisWindow = []

        self.realPart = [Float](repeating: 0.0, count: Self.halfFFTSize)
        self.imagPart = [Float](repeating: 0.0, count: Self.halfFFTSize)
        self.magnitudesSq = [Float](repeating: 0.0, count: Self.halfFFTSize)
        self.clampedMagSq = [Float](repeating: 0.0, count: Self.halfFFTSize)
        self.magnitudesDB = [Float](repeating: -120.0, count: Self.halfFFTSize)
        self.fftSetup = vDSP_create_fftsetup(Self.log2N, FFTRadix(kFFTRadix2))!

        self.liveRing = [Float](repeating: 0.0, count: Self.liveFFTSize)
        self.liveWindow = Self.makeBlackmanHarrisWindow(length: Self.liveFFTSize)
        self.liveLinearized = [Float](repeating: 0.0, count: Self.liveFFTSize)
        self.liveReal = [Float](repeating: 0.0, count: Self.liveHalfFFTSize)
        self.liveImag = [Float](repeating: 0.0, count: Self.liveHalfFFTSize)
        self.liveMagSq = [Float](repeating: 0.0, count: Self.liveHalfFFTSize)
        self.liveClampedMagSq = [Float](repeating: 0.0, count: Self.liveHalfFFTSize)
        self.liveMagDB = [Float](repeating: -120.0, count: Self.liveHalfFFTSize)
        self.liveFFTSetup = vDSP_create_fftsetup(Self.liveLog2N, FFTRadix(kFFTRadix2))!
        self.cachedLiveSpectrumDB = [Float](repeating: -100.0, count: Self.displaySpectrumBins)

        updateDerivedParameters()
    }

    deinit {
        vDSP_destroy_fftsetup(fftSetup)
        vDSP_destroy_fftsetup(liveFFTSetup)
    }

    // MARK: - Public Control

    public func updateConfiguration(_ newConfig: DSPConfiguration) {
        let rateChanged = abs(newConfig.sampleRate - config.sampleRate) > 1.0
        let windowChanged = abs(newConfig.captureWindowMs - config.captureWindowMs) > 0.1
        self.config = newConfig
        if rateChanged || windowChanged {
            updateDerivedParameters()
        }
    }

    public func reset() {
        state = .idle
        rmsAccSumSq = 0.0
        rmsAccCount = 0
        previousRmsDB = -90.0
        armedForOnset = true
        latestRmsDB = -90.0
        liveWritePos = 0
        liveSamplesSinceUpdate = 0
        vDSP_vclr(&liveRing, 1, vDSP_Length(Self.liveFFTSize))
    }

    /// Processes a contiguous block of mono Float32 PCM audio samples.
    /// Returns the most recent completed `StrikeAnalysisResult` (if a strike finished in this block)
    /// along with continuous `LiveAudioTelemetry` for the VU meter, clipping indicator, and live FFT.
    public func process(samples: UnsafeBufferPointer<Float>) -> (strike: StrikeAnalysisResult?, telemetry: LiveAudioTelemetry) {
        guard let base = samples.baseAddress, samples.count > 0 else {
            return (nil, .silent)
        }

        let count = samples.count
        var blockPeakLinear: Float = 0.0
        vDSP_maxmgv(base, 1, &blockPeakLinear, vDSP_Length(count))
        let isClipping = blockPeakLinear > config.clippingThreshold

        var completedStrike: StrikeAnalysisResult? = nil
        let transientSkipSamples = Int((config.transientSkipMs / 1000.0 * config.sampleRate).rounded())
        let effectiveCaptureMs = (config.mode == .edge)
            ? min(config.captureWindowMs, 200.0)
            : config.captureWindowMs
        let captureTargetSamples = min(
            Int((effectiveCaptureMs / 1000.0 * config.sampleRate).rounded()),
            Self.maxCaptureSamples
        )
        let refractorySamples = Int((config.refractoryMs / 1000.0 * config.sampleRate).rounded())

        var idx = 0
        while idx < count {
            let sample = base[idx]

            // Feed rolling live-spectrum ring buffer
            liveRing[liveWritePos] = sample
            liveWritePos = (liveWritePos + 1) & (Self.liveFFTSize - 1)

            // Update 5 ms RMS envelope continuously
            rmsAccSumSq += sample * sample
            rmsAccCount += 1

            var windowCompleted = false
            var currentWindowRmsDB: Float = latestRmsDB
            if rmsAccCount >= rmsWindowSamples {
                let rms = sqrtf(rmsAccSumSq / Float(rmsWindowSamples))
                currentWindowRmsDB = 20.0 * log10f(max(rms, 1e-7))
                latestRmsDB = currentWindowRmsDB
                rmsAccSumSq = 0.0
                rmsAccCount = 0
                windowCompleted = true

                // Re-arm onset detector once level falls below gate hysteresis (-6 dB)
                if currentWindowRmsDB < (config.noiseGateDB - 6.0) {
                    armedForOnset = true
                }
            }

            switch state {
            case .idle:
                if windowCompleted {
                    let levelCrossed = currentWindowRmsDB >= config.noiseGateDB
                    let sharpRise = (currentWindowRmsDB - previousRmsDB) >= 6.0
                    if levelCrossed && (armedForOnset || sharpRise) {
                        armedForOnset = false
                        if transientSkipSamples > 0 {
                            state = .skippingTransient(remaining: transientSkipSamples)
                        } else {
                            state = .capturing(collected: 0)
                        }
                    }
                    previousRmsDB = currentWindowRmsDB
                }
                idx += 1

            case .skippingTransient(let remaining):
                if windowCompleted {
                    previousRmsDB = currentWindowRmsDB
                }
                let nextRemaining = remaining - 1
                if nextRemaining <= 0 {
                    state = .capturing(collected: 0)
                } else {
                    state = .skippingTransient(remaining: nextRemaining)
                }
                idx += 1

            case .capturing(let collected):
                if windowCompleted {
                    previousRmsDB = currentWindowRmsDB
                }
                captureBuffer[collected] = sample
                let nextCollected = collected + 1
                if nextCollected >= captureTargetSamples {
                    if let result = analyzeCapturedSegment(sampleCount: nextCollected) {
                        completedStrike = result
                    }
                    if refractorySamples > 0 {
                        state = .refractory(remaining: refractorySamples)
                    } else {
                        state = .idle
                    }
                } else {
                    state = .capturing(collected: nextCollected)
                }
                idx += 1

            case .refractory(let remaining):
                if windowCompleted {
                    previousRmsDB = currentWindowRmsDB
                }
                let nextRemaining = remaining - 1
                if nextRemaining <= 0 {
                    state = .idle
                } else {
                    state = .refractory(remaining: nextRemaining)
                }
                idx += 1
            }
        }

        // Refresh lightweight live ambient spectrum every ~32 ms (~30 Hz)
        liveSamplesSinceUpdate += count
        let liveUpdateInterval = max(Int(config.sampleRate * 0.032), 512)
        if liveSamplesSinceUpdate >= liveUpdateInterval {
            liveSamplesSinceUpdate = 0
            computeLivePreviewSpectrum()
        }

        let telemetry = LiveAudioTelemetry(
            rmsDB: latestRmsDB,
            peakLinear: blockPeakLinear,
            isClipping: isClipping,
            liveSpectrumDB: cachedLiveSpectrumDB
        )
        return (completedStrike, telemetry)
    }

    /// Convenience wrapper accepting a Swift `[Float]` array (useful for unit tests).
    public func process(samples: [Float]) -> (strike: StrikeAnalysisResult?, telemetry: LiveAudioTelemetry) {
        samples.withUnsafeBufferPointer { buffer in
            process(samples: buffer)
        }
    }

    // MARK: - High-Precision Spectral Analysis (vDSP)

    private func analyzeCapturedSegment(sampleCount: Int) -> StrikeAnalysisResult? {
        guard sampleCount >= 512, sampleCount <= Self.maxCaptureSamples else { return nil }

        if activeWindowLength != sampleCount {
            blackmanHarrisWindow = Self.makeBlackmanHarrisWindow(length: sampleCount)
            activeWindowLength = sampleCount
        }

        // 1. Remove DC offset
        var mean: Float = 0.0
        vDSP_meanv(captureBuffer, 1, &mean, vDSP_Length(sampleCount))
        var negMean = -mean
        vDSP_vsadd(captureBuffer, 1, &negMean, &dcRemovedBuffer, 1, vDSP_Length(sampleCount))

        // 2. Zero-pad to N = 65,536 and apply 4-term Blackman-Harris window
        vDSP_vclr(&windowedBuffer, 1, vDSP_Length(Self.fftSize))
        vDSP_vmul(
            dcRemovedBuffer, 1,
            blackmanHarrisWindow, 1,
            &windowedBuffer, 1,
            vDSP_Length(sampleCount)
        )

        // 3. Real FFT (vDSP_fft_zrip)
        realPart.withUnsafeMutableBufferPointer { realPtr in
            imagPart.withUnsafeMutableBufferPointer { imagPtr in
                var splitComplex = DSPSplitComplex(
                    realp: realPtr.baseAddress!,
                    imagp: imagPtr.baseAddress!
                )
                windowedBuffer.withUnsafeBufferPointer { inputPtr in
                    inputPtr.baseAddress!.withMemoryRebound(
                        to: DSPComplex.self,
                        capacity: Self.halfFFTSize
                    ) { complexPtr in
                        vDSP_ctoz(complexPtr, 2, &splitComplex, 1, vDSP_Length(Self.halfFFTSize))
                    }
                }
                vDSP_fft_zrip(
                    fftSetup,
                    &splitComplex,
                    1,
                    Self.log2N,
                    FFTDirection(kFFTDirection_Forward)
                )
                vDSP_zvmags(&splitComplex, 1, &magnitudesSq, 1, vDSP_Length(Self.halfFFTSize))
            }
        }

        // 4. Magnitude spectrum in dB
        var floorPower: Float = 1e-20
        vDSP_vthr(magnitudesSq, 1, &floorPower, &clampedMagSq, 1, vDSP_Length(Self.halfFFTSize))
        var zeroRef: Float = 1.0
        vDSP_vdbcon(clampedMagSq, 1, &zeroRef, &magnitudesDB, 1, vDSP_Length(Self.halfFFTSize), 0)

        // 5. Determine active search band
        let binResolution = config.sampleRate / Double(Self.fftSize)
        let (bandLow, bandHigh) = activeSearchBand()

        let minBin = max(2, Int(floor(bandLow / binResolution)))
        let maxBin = min(Self.halfFFTSize - 2, Int(ceil(bandHigh / binResolution)))
        guard minBin < maxBin else { return nil }

        // 6. Estimate broadband noise floor (median dB across 35–600 Hz).
        // Using the broadband range (instead of `minBin...maxBin`) is critical at low frequencies
        // (e.g. 73 Hz or 103 Hz floor tom with Filter Lock), where a narrow ±5–15% band can be
        // narrower than the Blackman-Harris main lobe and falsely collapse SNR.
        let broadMinBin = max(2, Int(floor(35.0 / binResolution)))
        let broadMaxBin = min(Self.halfFFTSize - 2, Int(ceil(600.0 / binResolution)))
        let broadSlice = Array(magnitudesDB[broadMinBin...broadMaxBin]).sorted()
        let noiseFloorDB = broadSlice[broadSlice.count / 2]

        // 7. Collect local maxima with minimum spacing (~6 Hz) to avoid sidelobe duplicates
        let minPeakSpacingBins = max(4, Int((6.0 / binResolution).rounded()))
        var rawPeaks: [SpectralPeak] = []
        var globalMaxDB: Float = -Float.greatestFiniteMagnitude

        for k in minBin...maxBin {
            let val = magnitudesDB[k]
            if val > globalMaxDB {
                globalMaxDB = val
            }
            if val > magnitudesDB[k - 1] && val >= magnitudesDB[k + 1] {
                let refinedFreq = parabolicInterpolatedFrequency(bin: k, binResolution: binResolution)
                rawPeaks.append(SpectralPeak(binIndex: k, frequency: refinedFreq, magnitudeDB: val))
            }
        }

        guard !rawPeaks.isEmpty else { return nil }

        // Non-maximum suppression: keep strongest peaks separated by minPeakSpacingBins
        let sortedByMag = rawPeaks.sorted { $0.magnitudeDB > $1.magnitudeDB }
        var distinctPeaks: [SpectralPeak] = []
        for candidate in sortedByMag {
            let tooClose = distinctPeaks.contains { abs($0.id - candidate.id) < minPeakSpacingBins }
            if !tooClose {
                distinctPeaks.append(candidate)
            }
            if distinctPeaks.count >= 12 {
                break
            }
        }

        // 8. Mode-aware peak selection
        let selectedPeak: SpectralPeak
        if config.filterLockEnabled {
            // Filter Lock: strongest peak inside the ±15% locked window
            selectedPeak = distinctPeaks[0]
        } else {
            switch config.mode {
            case .center:
                // Center Mode (Fundamental f01):
                // Favor the lowest-frequency significant peak within relative threshold (e.g. -12 dB)
                // of the global band peak AND at least +8 dB above the noise floor.
                let minAllowedDB = max(
                    globalMaxDB + config.centerPeakRelativeThresholdDB,
                    noiseFloorDB + 8.0
                )
                let significantPeaks = distinctPeaks
                    .filter { $0.magnitudeDB >= minAllowedDB }
                    .sorted { $0.frequency < $1.frequency }
                selectedPeak = significantPeaks.first ?? distinctPeaks[0]

            case .edge:
                // Edge / Lug Mode (1,1 overtone):
                // Track the primary energy peak in the 90–480 Hz search band.
                selectedPeak = distinctPeaks[0]
            }
        }

        // 8b. Split-Mode Doublet Stabilization (Edge / Filter Lock)
        // On high-tension or unevenly tensioned heads (especially snare resonant heads near the snare bed),
        // the degenerate (1,1) mode splits into two closely spaced peaks ~5-15 Hz apart.
        // Without stabilization, tiny stick-position differences flip which peak is +0.2 dB louder,
        // causing 10 Hz jumps between taps. Computing the power-weighted centroid across the doublet
        // yields a smooth, monotonic reading while flagging `isSplitModeDetected`.
        var finalFrequency = selectedPeak.frequency
        var isSplitModeDetected = false

        if config.mode == .edge || config.filterLockEnabled {
            let doubletNeighbors = distinctPeaks.filter { candidate in
                let sep = abs(candidate.frequency - selectedPeak.frequency)
                let dbDiff = selectedPeak.magnitudeDB - candidate.magnitudeDB
                return sep >= 4.0 && sep <= 18.0 && dbDiff >= 0.0 && dbDiff <= 4.0
            }

            if !doubletNeighbors.isEmpty {
                isSplitModeDetected = true
                let cluster = [selectedPeak] + doubletNeighbors
                let refDB = Double(selectedPeak.magnitudeDB)
                var weightedFreqSum = 0.0
                var weightSum = 0.0
                for peak in cluster {
                    let linearPower = pow(10.0, (Double(peak.magnitudeDB) - refDB) / 10.0)
                    weightedFreqSum += peak.frequency * linearPower
                    weightSum += linearPower
                }
                if weightSum > 0.0 {
                    finalFrequency = weightedFreqSum / weightSum
                }
            }
        }

        // 9. SNR-based confidence (0.0...1.0) & non-tonal rejection
        let snrDB = max(0.0, selectedPeak.magnitudeDB - noiseFloorDB)
        guard snrDB >= config.minValidSNRDB else {
            return nil
        }
        let confidence = Double(min(max((snrDB - 6.0) / 20.0, 0.0), 1.0))

        // 10. Downsample spectrum for 60 FPS Canvas rendering (30–600 Hz)
        let displaySpectrum = downsampleSpectrum(
            sourceDB: magnitudesDB,
            binResolution: binResolution,
            minFreq: Self.displaySpectrumMinFreq,
            maxFreq: Self.displaySpectrumMaxFreq,
            targetBins: Self.displaySpectrumBins
        )

        let topMarkers = Array(distinctPeaks.prefix(6)).sorted { $0.frequency < $1.frequency }

        return StrikeAnalysisResult(
            frequency: finalFrequency,
            peakMagnitudeDB: selectedPeak.magnitudeDB,
            snrDB: snrDB,
            confidence: confidence,
            spectrumMagnitudesDB: displaySpectrum,
            spectrumMinFreq: Self.displaySpectrumMinFreq,
            spectrumMaxFreq: Self.displaySpectrumMaxFreq,
            activeBandLow: bandLow,
            activeBandHigh: bandHigh,
            detectedPeaks: topMarkers,
            isSplitModeDetected: isSplitModeDetected,
            timestamp: Date()
        )
    }

    /// Quadratic (parabolic) interpolation on the dB magnitudes of bins `k-1`, `k`, `k+1`.
    private func parabolicInterpolatedFrequency(bin k: Int, binResolution: Double) -> Double {
        guard k > 0 && k < Self.halfFFTSize - 1 else {
            return Double(k) * binResolution
        }
        let alpha = Double(magnitudesDB[k - 1])
        let beta = Double(magnitudesDB[k])
        let gamma = Double(magnitudesDB[k + 1])

        let denom = alpha - 2.0 * beta + gamma
        let delta: Double
        if abs(denom) > 1e-9 {
            let rawDelta = 0.5 * (alpha - gamma) / denom
            delta = min(max(rawDelta, -0.5), 0.5)
        } else {
            delta = 0.0
        }
        return (Double(k) + delta) * binResolution
    }

    public func activeSearchBand() -> (low: Double, high: Double) {
        if config.filterLockEnabled {
            let target = max(30.0, config.filterLockTargetHz)
            let tol = config.filterLockToleranceRatio
            return (max(30.0, target * (1.0 - tol)), min(1000.0, target * (1.0 + tol)))
        }
        switch config.mode {
        case .center:
            let range = config.centerBand.range
            return (range.lowerBound, range.upperBound)
        case .edge:
            return (90.0, 480.0)
        }
    }

    // MARK: - Live Preview Spectrum (4096-point)

    private func computeLivePreviewSpectrum() {
        // Linearize circular liveRing in chronological order
        let n = Self.liveFFTSize
        let firstPart = n - liveWritePos
        liveRing.withUnsafeBufferPointer { ringPtr in
            liveLinearized.withUnsafeMutableBufferPointer { linPtr in
                linPtr.baseAddress!.update(from: ringPtr.baseAddress!.advanced(by: liveWritePos), count: firstPart)
                if liveWritePos > 0 {
                    linPtr.baseAddress!.advanced(by: firstPart).update(from: ringPtr.baseAddress!, count: liveWritePos)
                }
            }
        }

        // Apply Blackman-Harris window into liveLinearized via elementwise multiply
        for i in 0..<n {
            liveLinearized[i] *= liveWindow[i]
        }

        liveReal.withUnsafeMutableBufferPointer { realPtr in
            liveImag.withUnsafeMutableBufferPointer { imagPtr in
                var split = DSPSplitComplex(realp: realPtr.baseAddress!, imagp: imagPtr.baseAddress!)
                liveLinearized.withUnsafeBufferPointer { inputPtr in
                    inputPtr.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: Self.liveHalfFFTSize) { complexPtr in
                        vDSP_ctoz(complexPtr, 2, &split, 1, vDSP_Length(Self.liveHalfFFTSize))
                    }
                }
                vDSP_fft_zrip(liveFFTSetup, &split, 1, Self.liveLog2N, FFTDirection(kFFTDirection_Forward))
                vDSP_zvmags(&split, 1, &liveMagSq, 1, vDSP_Length(Self.liveHalfFFTSize))
            }
        }

        var floorPower: Float = 1e-20
        vDSP_vthr(liveMagSq, 1, &floorPower, &liveClampedMagSq, 1, vDSP_Length(Self.liveHalfFFTSize))
        var zeroRef: Float = 1.0
        vDSP_vdbcon(liveClampedMagSq, 1, &zeroRef, &liveMagDB, 1, vDSP_Length(Self.liveHalfFFTSize), 0)

        let liveBinRes = config.sampleRate / Double(Self.liveFFTSize)
        cachedLiveSpectrumDB = downsampleSpectrum(
            sourceDB: liveMagDB,
            binResolution: liveBinRes,
            minFreq: Self.displaySpectrumMinFreq,
            maxFreq: Self.displaySpectrumMaxFreq,
            targetBins: Self.displaySpectrumBins
        )
    }

    // MARK: - Helpers

    private func updateDerivedParameters() {
        rmsWindowSamples = max(32, Int((0.005 * config.sampleRate).rounded()))
        let targetCapture = min(
            Int((config.captureWindowMs / 1000.0 * config.sampleRate).rounded()),
            Self.maxCaptureSamples
        )
        if activeWindowLength != targetCapture {
            blackmanHarrisWindow = Self.makeBlackmanHarrisWindow(length: targetCapture)
            activeWindowLength = targetCapture
        }
    }

    /// Generates an exact 4-term Blackman-Harris window (-92 dB sidelobe attenuation).
    private static func makeBlackmanHarrisWindow(length: Int) -> [Float] {
        guard length > 1 else { return [1.0] }
        let a0: Double = 0.35875
        let a1: Double = 0.48829
        let a2: Double = 0.14128
        let a3: Double = 0.01168
        let denom = Double(length - 1)
        let twoPi = 2.0 * Double.pi

        var window = [Float](repeating: 0.0, count: length)
        for n in 0..<length {
            let phase = twoPi * Double(n) / denom
            let w = a0 - a1 * cos(phase) + a2 * cos(2.0 * phase) - a3 * cos(3.0 * phase)
            window[n] = Float(w)
        }
        return window
    }

    /// Downsamples a dB magnitude array into `targetBins` across `[minFreq, maxFreq]` using max-pooling
    /// so narrow drum resonance peaks remain clearly visible on screen.
    private func downsampleSpectrum(
        sourceDB: [Float],
        binResolution: Double,
        minFreq: Double,
        maxFreq: Double,
        targetBins: Int
    ) -> [Float] {
        var result = [Float](repeating: -100.0, count: targetBins)
        let span = maxFreq - minFreq
        let maxSrcIndex = sourceDB.count - 1

        for i in 0..<targetBins {
            let f0 = minFreq + span * Double(i) / Double(targetBins)
            let f1 = minFreq + span * Double(i + 1) / Double(targetBins)
            let b0 = min(max(1, Int(floor(f0 / binResolution))), maxSrcIndex)
            let b1 = min(max(b0, Int(ceil(f1 / binResolution))), maxSrcIndex)

            var peakVal: Float = -120.0
            for b in b0...b1 {
                if sourceDB[b] > peakVal {
                    peakVal = sourceDB[b]
                }
            }
            result[i] = peakVal
        }
        return result
    }
}
