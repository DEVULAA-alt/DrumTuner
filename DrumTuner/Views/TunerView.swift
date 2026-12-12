import SwiftUI

/// Tab 1: High-contrast Acoustic Drum Tuner legible from 1 meter away.
public struct TunerView: View {
    @Bindable var audioManager: AudioEngineManager

    private var currentPitch: MusicalPitch? {
        guard let freq = audioManager.displayedFrequencyHz else { return nil }
        return PitchUtilities.pitch(for: freq)
    }

    private var meterState: (offset: Double, isInTune: Bool, left: String, center: String, right: String) {
        guard let displayedFreq = audioManager.displayedFrequencyHz else {
            return (0.0, false, "-15 Hz", "READY", "+15 Hz")
        }

        // Priority 1: Delta relative to frozen Ref or Filter Lock target (±1.0 Hz green window)
        if let delta = audioManager.deltaHz {
            let norm = max(-1.0, min(1.0, delta / 15.0))
            let inTune = abs(delta) <= 1.0
            let centerStr = audioManager.referenceFrequencyHz != nil ? "Δ 0.0 Hz" : String(format: "%.1f Hz", audioManager.filterLockTargetHz)
            return (norm, inTune, "-15 Hz", centerStr, "+15 Hz")
        }

        // Priority 2: Musical note cents deviation (±5 cents green window)
        if let pitch = PitchUtilities.pitch(for: displayedFreq) {
            let norm = max(-1.0, min(1.0, pitch.centsDeviation / 50.0))
            let inTune = abs(pitch.centsDeviation) <= 5.0
            return (norm, inTune, "-50¢", pitch.fullName, "+50¢")
        }

        return (0.0, false, "-50¢", "0", "+50¢")
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    if audioManager.permissionDenied {
                        permissionBanner
                    } else if let error = audioManager.errorMessage {
                        errorBanner(error)
                    }

                    // Clipping alert banner
                    if audioManager.isClippingWarningActive {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.yellow)
                            Text("Hit too hard — tap more lightly")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(Color.red.opacity(0.82))
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .transition(.opacity.combined(with: .move(edge: .top)))
                    }

                    // 1. Oversized Readout Card (legible from 1 meter away)
                    readoutCard

                    // 2. Mode Selector: Center (Shell) | Edge (Lug)
                    modeControls

                    // 3. Action Controls: Ref/Delta (Δ) | Filter Lock | Tone Audition
                    actionRow

                    // 4. Filter Lock Target Adjuster (visible when Filter Lock is active)
                    if audioManager.filterLockEnabled {
                        filterLockAdjuster
                    }

                    // 5. Live Mini FFT Spectrum (Canvas)
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("SPECTRUM (65K FFT)")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            let band = audioManager.activeSearchBand
                            Text(String(format: "Band: %.0f–%.0f Hz", band.low, band.high))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(audioManager.filterLockEnabled ? .orange : .cyan)
                        }

                        SpectrumCanvasView(
                            strikeSpectrumDB: audioManager.latestStrike?.spectrumMagnitudesDB ?? [],
                            liveSpectrumDB: audioManager.liveSpectrumDB,
                            activeBandLow: audioManager.activeSearchBand.low,
                            activeBandHigh: audioManager.activeSearchBand.high,
                            detectedPeaks: audioManager.latestStrike?.detectedPeaks ?? [],
                            lockedFrequency: audioManager.latestStrike?.frequency,
                            filterLockEnabled: audioManager.filterLockEnabled
                        )
                    }
                    .padding(12)
                    .background(Color(white: 0.11))
                    .clipShape(RoundedRectangle(cornerRadius: 14))

                    // 6. Compact Noise Gate & Live Input VU Meter
                    inputMeterCard
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
            .background(Color.black.ignoresSafeArea())
            .navigationTitle("DrumTuner")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        audioManager.clearPeakHold()
                    } label: {
                        Label("Clear", systemImage: "arrow.counterclockwise")
                            .font(.subheadline)
                    }
                    .tint(.secondary)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        if audioManager.isRunning {
                            audioManager.stopEngine()
                        } else {
                            Task { await audioManager.requestPermissionAndStart() }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(audioManager.isRunning ? Color.green : Color.red)
                                .frame(width: 8, height: 8)
                            Text(audioManager.isRunning ? "LIVE" : "PAUSED")
                                .font(.caption.bold())
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Color(white: 0.16))
                        .clipShape(Capsule())
                    }
                    .tint(.white)
                }
            }
            .animation(.easeInOut(duration: 0.18), value: audioManager.isClippingWarningActive)
        }
    }

    // MARK: - Subviews

    private var readoutCard: some View {
        let state = meterState
        let primaryColor: Color = {
            guard audioManager.latestStrike != nil else { return .white.opacity(0.45) }
            if state.isInTune { return Color(red: 0.15, green: 0.94, blue: 0.50) }
            return .white
        }()

        return VStack(spacing: 10) {
            // Top badge row: Mode + Confidence SNR
            HStack {
                Text(audioManager.tuningMode.rawValue.uppercased())
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.cyan)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.cyan.opacity(0.14))
                    .clipShape(Capsule())

                Spacer()

                if let strike = audioManager.latestStrike {
                    HStack(spacing: 6) {
                        if strike.isSplitModeDetected {
                            Text("SPLIT PEAK")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.orange)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(Color.orange.opacity(0.16))
                                .clipShape(Capsule())
                        }
                        confidenceBadge(confidence: strike.confidence, snrDB: strike.snrDB)
                    }
                } else {
                    Text("STRIKE DRUM")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            }

            // Oversized Frequency Readout
            if let displayedFreq = audioManager.displayedFrequencyHz {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(String(format: "%.1f", displayedFreq))
                        .font(.system(size: 72, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(primaryColor)
                        .minimumScaleFactor(0.6)
                        .lineLimit(1)
                    Text("Hz")
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(.secondary)
                }

                // Recent 3-tap repeatability strip + 3-Tap Median toggle
                HStack(spacing: 8) {
                    Button {
                        audioManager.medianModeEnabled.toggle()
                    } label: {
                        Text(audioManager.medianModeEnabled ? "3-TAP MED ✓" : "1-TAP RAW")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(audioManager.medianModeEnabled ? .cyan : .secondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(audioManager.medianModeEnabled ? Color.cyan.opacity(0.15) : Color.white.opacity(0.06))
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)

                    if !audioManager.recentStrikeFrequencies.isEmpty {
                        Text(audioManager.recentStrikeFrequencies.map { String(format: "%.1f", $0) }.joined(separator: " · "))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            } else {
                Text("---.- Hz")
                    .font(.system(size: 64, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.28))
            }

            // Nearest Musical Note + Cents OR Signed Delta (Δ)
            HStack(spacing: 14) {
                if let pitch = currentPitch {
                    Text(pitch.displayString)
                        .font(.title2.weight(.bold).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.92))
                } else {
                    Text("— —")
                        .font(.title2.weight(.bold))
                        .foregroundStyle(.secondary)
                }

                if let delta = audioManager.deltaHz {
                    let sign = delta >= 0 ? "+" : ""
                    let deltaColor: Color = abs(delta) <= 1.0
                        ? Color(red: 0.15, green: 0.94, blue: 0.50)
                        : (delta > 0 ? Color(red: 0.98, green: 0.35, blue: 0.35) : Color(red: 0.32, green: 0.68, blue: 1.0))

                    Text(String(format: "Δ %@%.1f Hz", sign, delta))
                        .font(.title3.weight(.heavy).monospacedDigit())
                        .foregroundStyle(deltaColor)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(deltaColor.opacity(0.16))
                        .clipShape(Capsule())
                }
            }

            // Smooth Canvas Tuning Needle
            TuningMeterView(
                normalizedOffset: state.offset,
                isInTune: state.isInTune,
                hasReading: audioManager.latestStrike != nil,
                leftLabel: state.left,
                centerLabel: state.center,
                rightLabel: state.right
            )
            .padding(.top, 4)
        }
        .padding(16)
        .background(Color(white: 0.11))
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .overlay(
            RoundedRectangle(cornerRadius: 18)
                .stroke(
                    state.isInTune && audioManager.latestStrike != nil
                        ? Color(red: 0.15, green: 0.94, blue: 0.50).opacity(0.6)
                        : Color.white.opacity(0.12),
                    lineWidth: 1.5
                )
        )
    }

    private func confidenceBadge(confidence: Double, snrDB: Float) -> some View {
        let color: Color = confidence >= 0.7 ? .green : (confidence >= 0.35 ? .orange : .red)
        return HStack(spacing: 4) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(String(format: "SNR %.0f dB", snrDB))
                .font(.caption2.monospacedDigit().weight(.semibold))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Color.white.opacity(0.06))
        .clipShape(Capsule())
    }

    private var modeControls: some View {
        VStack(spacing: 8) {
            Picker("Mode", selection: $audioManager.tuningMode) {
                ForEach(TuningMode.allCases) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .pickerStyle(.segmented)

            if audioManager.tuningMode == .center && !audioManager.filterLockEnabled {
                Picker("Center Band", selection: $audioManager.centerBand) {
                    ForEach(CenterFrequencyBand.allCases) { band in
                        Text(band.shortLabel).tag(band)
                    }
                }
                .pickerStyle(.segmented)
            }
        }
    }

    private var actionRow: some View {
        HStack(spacing: 10) {
            // Ref / Delta (Δ) Button
            Button {
                audioManager.toggleReferenceDelta()
            } label: {
                VStack(spacing: 3) {
                    Image(systemName: audioManager.referenceFrequencyHz != nil ? "scope" : "plusminus.circle")
                        .font(.title3)
                    Text(audioManager.referenceFrequencyHz != nil
                         ? String(format: "Ref %.1f", audioManager.referenceFrequencyHz!)
                         : "Ref / Δ")
                        .font(.caption.weight(.bold))
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(audioManager.referenceFrequencyHz != nil ? Color.blue.opacity(0.32) : Color(white: 0.14))
                .foregroundStyle(audioManager.referenceFrequencyHz != nil ? .cyan : .white)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(audioManager.referenceFrequencyHz != nil ? Color.cyan : Color.white.opacity(0.12), lineWidth: 1)
                )
            }

            // Filter Lock Button
            Button {
                audioManager.toggleFilterLock()
            } label: {
                VStack(spacing: 3) {
                    Image(systemName: audioManager.filterLockEnabled ? "lock.fill" : "lock.open")
                        .font(.title3)
                    Text(audioManager.filterLockEnabled
                         ? String(format: "Lock %.0f Hz", audioManager.filterLockTargetHz)
                         : "Filter Lock")
                        .font(.caption.weight(.bold))
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(audioManager.filterLockEnabled ? Color.orange.opacity(0.28) : Color(white: 0.14))
                .foregroundStyle(audioManager.filterLockEnabled ? .orange : .white)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(audioManager.filterLockEnabled ? Color.orange : Color.white.opacity(0.12), lineWidth: 1)
                )
            }

            // Audition Tone Button
            Button {
                let target = audioManager.filterLockEnabled
                    ? audioManager.filterLockTargetHz
                    : (audioManager.referenceFrequencyHz ?? audioManager.latestStrike?.frequency ?? audioManager.toneFrequencyHz)
                audioManager.toggleTone(frequency: target)
            } label: {
                VStack(spacing: 3) {
                    Image(systemName: audioManager.isTonePlaying ? "speaker.wave.3.fill" : "waveform")
                        .font(.title3)
                    Text(audioManager.isTonePlaying ? "Stop Tone" : "Tone")
                        .font(.caption.weight(.bold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(audioManager.isTonePlaying ? Color.green.opacity(0.28) : Color(white: 0.14))
                .foregroundStyle(audioManager.isTonePlaying ? Color(red: 0.2, green: 0.95, blue: 0.5) : .white)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(audioManager.isTonePlaying ? Color.green : Color.white.opacity(0.12), lineWidth: 1)
                )
            }
        }
    }

    private var filterLockAdjuster: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: "lock.fill")
                    .foregroundStyle(.orange)
                Text(String(format: "Lock ±%.0f%%", audioManager.filterLockToleranceRatio * 100.0))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                Spacer()

                Button("-5") {
                    audioManager.filterLockTargetHz = max(35, audioManager.filterLockTargetHz - 5)
                }
                .buttonStyle(.bordered)
                .tint(.orange)

                Button("-1") {
                    audioManager.filterLockTargetHz = max(35, audioManager.filterLockTargetHz - 1)
                }
                .buttonStyle(.bordered)
                .tint(.orange)

                Text(String(format: "%.1f Hz", audioManager.filterLockTargetHz))
                    .font(.subheadline.bold().monospacedDigit())
                    .foregroundStyle(.orange)
                    .frame(minWidth: 64)

                Button("+1") {
                    audioManager.filterLockTargetHz = min(600, audioManager.filterLockTargetHz + 1)
                }
                .buttonStyle(.bordered)
                .tint(.orange)

                Button("+5") {
                    audioManager.filterLockTargetHz = min(600, audioManager.filterLockTargetHz + 5)
                }
                .buttonStyle(.bordered)
                .tint(.orange)
            }

            HStack(spacing: 8) {
                Text("Window:")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                ForEach([(0.15, "±15% Wide"), (0.08, "±8% Tight"), (0.05, "±5% Precision")], id: \.0) { ratio, label in
                    let isSelected = abs(audioManager.filterLockToleranceRatio - ratio) < 0.001
                    Button(label) {
                        audioManager.filterLockToleranceRatio = ratio
                    }
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(isSelected ? Color.orange.opacity(0.32) : Color.white.opacity(0.06))
                    .foregroundStyle(isSelected ? .orange : .secondary)
                    .clipShape(Capsule())
                    .buttonStyle(.plain)
                }
                Spacer()
            }
        }
        .font(.caption.bold())
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.orange.opacity(0.10))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private var inputMeterCard: some View {
        VStack(spacing: 10) {
            // Live VU Meter bar + Noise Gate marker
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text("INPUT LEVEL")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(String(format: "%.0f dBFS", max(-90, audioManager.inputRmsDB)))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(audioManager.isClippingWarningActive ? .red : .secondary)
                    if audioManager.isClippingWarningActive {
                        Text("CLIP")
                            .font(.caption2.bold())
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.red)
                            .foregroundStyle(.white)
                            .clipShape(Capsule())
                    }
                }

                GeometryReader { geo in
                    let minDB: Float = -70.0
                    let maxDB: Float = 0.0
                    let levelNorm = CGFloat(max(0, min(1, (audioManager.inputRmsDB - minDB) / (maxDB - minDB))))
                    let gateNorm = CGFloat(max(0, min(1, (audioManager.noiseGateDB - minDB) / (maxDB - minDB))))

                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 4)
                            .fill(Color.white.opacity(0.10))

                        RoundedRectangle(cornerRadius: 4)
                            .fill(
                                LinearGradient(
                                    colors: [.green, .yellow, .red],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            .frame(width: geo.size.width * levelNorm)

                        // Noise Gate vertical threshold marker
                        Rectangle()
                            .fill(Color.white)
                            .frame(width: 2.5, height: 14)
                            .offset(x: geo.size.width * gateNorm - 1.25)
                    }
                }
                .frame(height: 10)
            }

            // Noise Gate Slider
            HStack(spacing: 10) {
                Text("Gate")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 34, alignment: .leading)

                Slider(value: $audioManager.noiseGateDB, in: -60...(-10), step: 1)
                    .tint(.cyan)

                Text(String(format: "%.0f dB", audioManager.noiseGateDB))
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 48, alignment: .trailing)
            }

            // Post-attack transient skip slider (20–60 ms)
            HStack(spacing: 10) {
                Text("Skip")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 34, alignment: .leading)

                Slider(value: $audioManager.transientSkipMs, in: 20...60, step: 1)
                    .tint(.purple)

                Text(String(format: "%.0f ms", audioManager.transientSkipMs))
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 48, alignment: .trailing)
            }
        }
        .padding(12)
        .background(Color(white: 0.11))
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private var permissionBanner: some View {
        VStack(spacing: 8) {
            Label("Microphone Access Required", systemImage: "mic.slash.fill")
                .font(.headline)
                .foregroundStyle(.red)
            Text("Enable Microphone permission in iOS Settings to measure drum resonance.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding()
        .frame(maxWidth: .infinity)
        .background(Color.red.opacity(0.15))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private func errorBanner(_ message: String) -> some View {
        Text(message)
            .font(.caption)
            .foregroundStyle(.orange)
            .padding(10)
            .frame(maxWidth: .infinity)
            .background(Color.orange.opacity(0.14))
            .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}
