import AVFoundation
import Foundation
import Observation
import os
import QuartzCore

/// Thread-safe audio session, AVAudioEngine, and background DSP coordinator.
///
/// - Configures `AVAudioSession` in `.playAndRecord` + `.measurement` mode (disables iOS AGC & voice HPF).
/// - Requests 48 kHz sample rate and ~5.3 ms I/O buffer duration.
/// - Transfers audio from `inputNode.installTap` via `LockFreeRingBuffer` (zero heap allocations on audio thread).
/// - Runs `DrumDSPEngine` exclusively on a dedicated `.userInteractive` serial background queue.
@MainActor
@Observable
public final class AudioEngineManager {
    // MARK: - Published UI State

    public private(set) var isRunning: Bool = false
    public private(set) var permissionDenied: Bool = false
    public private(set) var errorMessage: String? = nil
    public private(set) var actualSampleRate: Double = 48_000.0

    // Tuning configuration
    public var tuningMode: TuningMode = .center {
        didSet { pushDSPConfiguration() }
    }
    public var centerBand: CenterFrequencyBand = .full {
        didSet { pushDSPConfiguration() }
    }
    public var noiseGateDB: Float = -35.0 {
        didSet { pushDSPConfiguration() }
    }
    public var transientSkipMs: Double = 35.0 {
        didSet { pushDSPConfiguration() }
    }
    public var filterLockEnabled: Bool = false {
        didSet { pushDSPConfiguration() }
    }
    public var filterLockTargetHz: Double = 196.0 {
        didSet { pushDSPConfiguration() }
    }
    /// Filter Lock search bandwidth ratio: 0.15 (±15% Wide), 0.08 (±8% Tight), 0.05 (±5% Precision).
    public var filterLockToleranceRatio: Double = 0.15 {
        didSet { pushDSPConfiguration() }
    }

    /// When enabled, displays the median of the last 3 rapid strikes to eliminate single-tap outliers.
    public var medianModeEnabled: Bool = true
    public private(set) var recentStrikeFrequencies: [Double] = []
    private var lastStrikeTimestamp: Date? = nil

    // Ref / Delta (Δ) mode
    public var referenceFrequencyHz: Double? = nil

    // Peak Hold / Strike Output
    public private(set) var latestStrike: StrikeAnalysisResult? = nil
    public private(set) var strikeCounter: Int = 0

    // Continuous 60 FPS Telemetry
    public private(set) var inputRmsDB: Float = -90.0
    public private(set) var inputPeakLinear: Float = 0.0
    public private(set) var isClippingWarningActive: Bool = false
    public private(set) var liveSpectrumDB: [Float] = []

    // Tone Generator State
    public private(set) var isTonePlaying: Bool = false
    public var toneFrequencyHz: Double = 196.0 {
        didSet {
            if isTonePlaying {
                toneGenerator.setFrequency(toneFrequencyHz)
            }
        }
    }

    // MARK: - Private Audio & DSP Plumbing

    private final class DSPWorker: @unchecked Sendable {
        let queue = DispatchQueue(label: "com.drumtuner.dsp.queue", qos: .userInteractive)
        let ringBuffer = LockFreeRingBuffer(minimumCapacity: 131_072)
        private let engine = DrumDSPEngine()
        private let drainCapacity = 4_096
        private let drainBuffer: UnsafeMutablePointer<Float>
        private var lastUITelemetryTime: CFTimeInterval = 0.0
        private let micMuteLock = OSAllocatedUnfairLock(initialState: false)
        private var signal: DispatchSourceUserDataAdd?

        init(onOutput: @escaping @Sendable (StrikeAnalysisResult?, LiveAudioTelemetry) -> Void) {
            self.drainBuffer = UnsafeMutablePointer<Float>.allocate(capacity: drainCapacity)
            self.drainBuffer.initialize(repeating: 0.0, count: drainCapacity)

            let source = DispatchSource.makeUserDataAddSource(queue: queue)
            source.setEventHandler { [weak self] in
                self?.drainAndProcess(onOutput: onOutput)
            }
            source.resume()
            self.signal = source
        }

        deinit {
            signal?.cancel()
            drainBuffer.deinitialize(count: drainCapacity)
            drainBuffer.deallocate()
        }

        func notifyNewAudio() {
            signal?.add(data: 1)
        }

        func setMicMuted(_ muted: Bool) {
            micMuteLock.withLock { $0 = muted }
        }

        func updateConfiguration(_ config: DSPConfiguration) {
            queue.async { [weak self] in
                self?.engine.updateConfiguration(config)
            }
        }

        func reset() {
            ringBuffer.reset()
            queue.async { [weak self] in
                self?.engine.reset()
            }
        }

        func scheduleUnmuteAndReset(after delay: TimeInterval) {
            queue.asyncAfter(deadline: .now() + delay) { [weak self] in
                self?.micMuteLock.withLock { $0 = false }
                self?.engine.reset()
            }
        }

        private func drainAndProcess(onOutput: @escaping @Sendable (StrikeAnalysisResult?, LiveAudioTelemetry) -> Void) {
            let muted = micMuteLock.withLock { $0 }

            while true {
                let readCount = ringBuffer.read(into: drainBuffer, maxCount: drainCapacity)
                if readCount <= 0 { break }
                if muted { continue }

                let bufferPtr = UnsafeBufferPointer(start: drainBuffer, count: readCount)
                let (strike, telemetry) = engine.process(samples: bufferPtr)

                let now = CACurrentMediaTime()
                let shouldPushTelemetry = (now - lastUITelemetryTime) >= (1.0 / 60.0)

                if strike != nil || shouldPushTelemetry {
                    if shouldPushTelemetry {
                        lastUITelemetryTime = now
                    }
                    onOutput(strike, telemetry)
                }
            }
        }
    }

    private let audioEngine = AVAudioEngine()
    private let toneGenerator = ToneGenerator(sampleRate: 48_000.0)
    private var dspWorker: DSPWorker!
    private var clippingClearTask: Task<Void, Never>? = nil
    private var isTapInstalled: Bool = false
    private var isToneNodeAttached: Bool = false
    nonisolated(unsafe) private var interruptionObserver: NSObjectProtocol?

    // MARK: - Computed Helpers

    /// Active search frequency band for Canvas rendering even before the first strike.
    public var activeSearchBand: (low: Double, high: Double) {
        if filterLockEnabled {
            let target = max(30.0, filterLockTargetHz)
            let tol = filterLockToleranceRatio
            return (max(30.0, target * (1.0 - tol)), min(1000.0, target * (1.0 + tol)))
        }
        switch tuningMode {
        case .center:
            let r = centerBand.range
            return (r.lowerBound, r.upperBound)
        case .edge:
            return (90.0, 480.0)
        }
    }

    /// Stabilized frequency shown in the Tuner: median of the last 3 rapid strikes when `medianModeEnabled` is active,
    /// eliminating single-tap outliers while remaining responsive when switching lugs (resets after 3.5 s pause).
    public var displayedFrequencyHz: Double? {
        guard let latest = latestStrike?.frequency else { return nil }
        if medianModeEnabled && recentStrikeFrequencies.count >= 2 {
            let sorted = recentStrikeFrequencies.sorted()
            if sorted.count == 2 {
                return (sorted[0] + sorted[1]) * 0.5
            }
            return sorted[sorted.count / 2]
        }
        return latest
    }

    /// Signed offset in Hz relative to either the frozen Reference frequency or Filter Lock target.
    public var deltaHz: Double? {
        guard let measured = displayedFrequencyHz else { return nil }
        if let ref = referenceFrequencyHz {
            return measured - ref
        }
        if filterLockEnabled {
            return measured - filterLockTargetHz
        }
        return nil
    }

    // MARK: - Lifecycle

    public init() {
        self.dspWorker = DSPWorker { [weak self] strike, telemetry in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                self.inputRmsDB = telemetry.rmsDB
                self.inputPeakLinear = telemetry.peakLinear
                if !telemetry.liveSpectrumDB.isEmpty {
                    self.liveSpectrumDB = telemetry.liveSpectrumDB
                }
                if telemetry.isClipping {
                    self.triggerClippingWarning()
                }
                if let newStrike = strike {
                    let now = newStrike.timestamp
                    if let last = self.lastStrikeTimestamp, now.timeIntervalSince(last) > 3.5 {
                        self.recentStrikeFrequencies.removeAll()
                    }
                    self.lastStrikeTimestamp = now
                    self.recentStrikeFrequencies.append(newStrike.frequency)
                    if self.recentStrikeFrequencies.count > 3 {
                        self.recentStrikeFrequencies.removeFirst()
                    }
                    self.latestStrike = newStrike
                    self.strikeCounter += 1
                }
            }
        }
        observeAudioInterruptions()
    }

    deinit {
        if let observer = interruptionObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    // MARK: - Start / Stop Audio Pipeline

    public func requestPermissionAndStart() async {
        let granted: Bool
        switch AVAudioApplication.shared.recordPermission {
        case .granted:
            granted = true
        case .denied:
            granted = false
        case .undetermined:
            granted = await AVAudioApplication.requestRecordPermission()
        @unknown default:
            granted = false
        }

        permissionDenied = !granted
        guard granted else {
            errorMessage = "Microphone access is required to measure acoustic drum pitch."
            return
        }

        startEngine()
    }

    public func startEngine() {
        guard !isRunning else { return }
        errorMessage = nil

        do {
            let session = AVAudioSession.sharedInstance()
            // CRITICAL: `.measurement` disables iOS AGC, dynamic range compression, and voice HPF.
            try session.setCategory(
                .playAndRecord,
                mode: .measurement,
                options: [.defaultToSpeaker, .allowBluetoothA2DP]
            )
            try session.setPreferredSampleRate(48_000.0)
            try session.setPreferredIOBufferDuration(256.0 / 48_000.0) // ~5.33 ms
            try session.setActive(true)

            let hardwareRate = session.sampleRate > 8_000 ? session.sampleRate : 48_000.0
            actualSampleRate = hardwareRate
            toneGenerator.updateSampleRate(hardwareRate)

            let inputNode = audioEngine.inputNode
            let inputFormat = inputNode.outputFormat(forBus: 0)
            let tapSampleRate = inputFormat.sampleRate > 8_000 ? inputFormat.sampleRate : hardwareRate
            actualSampleRate = tapSampleRate

            if !isToneNodeAttached {
                let outputFormat = AVAudioFormat(standardFormatWithSampleRate: hardwareRate, channels: 1)
                audioEngine.attach(toneGenerator.sourceNode)
                audioEngine.connect(toneGenerator.sourceNode, to: audioEngine.mainMixerNode, format: outputFormat)
                isToneNodeAttached = true
            }

            if isTapInstalled {
                inputNode.removeTap(onBus: 0)
                isTapInstalled = false
            }

            let workerRef = dspWorker!

            // Real-time audio tap: ZERO heap allocations, copies raw floats into lock-free ring buffer.
            inputNode.installTap(onBus: 0, bufferSize: 512, format: inputFormat) { buffer, _ in
                guard let channelData = buffer.floatChannelData else { return }
                let frameLength = Int(buffer.frameLength)
                guard frameLength > 0 else { return }
                workerRef.ringBuffer.write(from: channelData[0], count: frameLength)
                workerRef.notifyNewAudio()
            }
            isTapInstalled = true

            pushDSPConfiguration()
            dspWorker.reset()

            audioEngine.prepare()
            try audioEngine.start()
            isRunning = true
        } catch {
            errorMessage = "Audio Engine failed to start: \(error.localizedDescription)"
            isRunning = false
        }
    }

    public func stopEngine() {
        stopTone()
        if isTapInstalled {
            audioEngine.inputNode.removeTap(onBus: 0)
            isTapInstalled = false
        }
        if audioEngine.isRunning {
            audioEngine.stop()
        }
        isRunning = false
    }

    // MARK: - User Actions

    public func toggleReferenceDelta() {
        if referenceFrequencyHz != nil {
            referenceFrequencyHz = nil
        } else if let freq = displayedFrequencyHz {
            referenceFrequencyHz = freq
        } else if filterLockEnabled {
            referenceFrequencyHz = filterLockTargetHz
        }
    }

    public func toggleFilterLock() {
        if !filterLockEnabled {
            if let current = displayedFrequencyHz {
                filterLockTargetHz = current
            }
            filterLockEnabled = true
        } else {
            filterLockEnabled = false
        }
    }

    public func clearPeakHold() {
        latestStrike = nil
        referenceFrequencyHz = nil
        recentStrikeFrequencies.removeAll()
        lastStrikeTimestamp = nil
    }

    /// Loads a preset or calculated target into the Tuner and activates Filter Lock.
    public func loadTarget(frequencyHz: Double, mode: TuningMode, enableFilterLock: Bool = true) {
        tuningMode = mode
        filterLockTargetHz = frequencyHz
        filterLockEnabled = enableFilterLock
        toneFrequencyHz = frequencyHz
        referenceFrequencyHz = nil
        recentStrikeFrequencies.removeAll()
        lastStrikeTimestamp = nil
    }

    public func toggleTone(frequency: Double? = nil) {
        if let f = frequency {
            toneFrequencyHz = f
        }
        if isTonePlaying {
            stopTone()
        } else {
            startTone(frequency: toneFrequencyHz)
        }
    }

    public func startTone(frequency: Double) {
        if !isRunning {
            startEngine()
        }
        toneFrequencyHz = frequency
        dspWorker.setMicMuted(true)
        toneGenerator.start(frequency: frequency)
        isTonePlaying = true
    }

    public func stopTone() {
        toneGenerator.stop()
        isTonePlaying = false
        // Brief 150 ms release before re-enabling onset detection so speaker tail doesn't trigger
        dspWorker.scheduleUnmuteAndReset(after: 0.15)
    }

    // MARK: - Helpers

    private func triggerClippingWarning() {
        isClippingWarningActive = true
        clippingClearTask?.cancel()
        clippingClearTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.6))
            guard !Task.isCancelled else { return }
            self?.isClippingWarningActive = false
        }
    }

    private func pushDSPConfiguration() {
        let snapshot = DSPConfiguration(
            sampleRate: actualSampleRate,
            mode: tuningMode,
            centerBand: centerBand,
            noiseGateDB: noiseGateDB,
            transientSkipMs: transientSkipMs,
            filterLockEnabled: filterLockEnabled,
            filterLockTargetHz: filterLockTargetHz,
            filterLockToleranceRatio: filterLockToleranceRatio
        )
        dspWorker?.updateConfiguration(snapshot)
    }

    private func observeAudioInterruptions() {
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let info = notification.userInfo,
                  let typeRaw = info[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: typeRaw) else {
                return
            }
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                switch type {
                case .began:
                    self.stopEngine()
                case .ended:
                    if let optionsRaw = info[AVAudioSessionInterruptionOptionKey] as? UInt {
                        let options = AVAudioSession.InterruptionOptions(rawValue: optionsRaw)
                        if options.contains(.shouldResume) {
                            self.startEngine()
                        }
                    }
                @unknown default:
                    break
                }
            }
        }
    }
}
