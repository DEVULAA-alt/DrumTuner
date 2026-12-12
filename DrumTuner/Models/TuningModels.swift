import Foundation

/// Measurement mode for drumhead acoustics.
/// - `center`: Tracks the fundamental (0,1) shell/membrane mode.
/// - `edge`: Tracks the primary (1,1) lug overtone mode near the rim.
public enum TuningMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case center = "Center (Shell)"
    case edge = "Edge (Lug)"

    public var id: String { rawValue }

    public var shortTitle: String {
        switch self {
        case .center: return "Center"
        case .edge: return "Edge / Lug"
        }
    }
}

/// Optional sub-band selector when in Center mode to isolate low drums vs. high drums.
public enum CenterFrequencyBand: String, CaseIterable, Identifiable, Codable, Sendable {
    case full = "Auto (40–260 Hz)"
    case low = "Kick / Floor (40–130 Hz)"
    case midHigh = "Tom / Snare (75–260 Hz)"

    public var id: String { rawValue }

    public var range: ClosedRange<Double> {
        switch self {
        case .full: return 40.0...260.0
        case .low: return 40.0...130.0
        case .midHigh: return 75.0...260.0
        }
    }

    public var shortLabel: String {
        switch self {
        case .full: return "Auto"
        case .low: return "Low"
        case .midHigh: return "Mid/High"
        }
    }
}

/// Represents a detected spectral peak in Hz and magnitude (dB).
public struct SpectralPeak: Identifiable, Equatable, Sendable {
    public let id: Int
    public let frequency: Double
    public let magnitudeDB: Float

    public init(binIndex: Int, frequency: Double, magnitudeDB: Float) {
        self.id = binIndex
        self.frequency = frequency
        self.magnitudeDB = magnitudeDB
    }
}

/// Output of a single drum strike spectral analysis.
public struct StrikeAnalysisResult: Equatable, Sendable {
    /// Refined fundamental or lug frequency in Hz (parabolic interpolation).
    public let frequency: Double
    /// Peak magnitude in dB.
    public let peakMagnitudeDB: Float
    /// Estimated signal-to-noise ratio in dB within the search band.
    public let snrDB: Float
    /// Normalized confidence in 0.0...1.0 derived from SNR.
    public let confidence: Double
    /// Downsampled magnitude spectrum (in dB) for 60 FPS Canvas rendering.
    public let spectrumMagnitudesDB: [Float]
    /// Frequency range covered by `spectrumMagnitudesDB`.
    public let spectrumMinFreq: Double
    public let spectrumMaxFreq: Double
    /// Active search band used for peak selection.
    public let activeBandLow: Double
    public let activeBandHigh: Double
    /// Top detected spectral peaks for visual markers.
    public let detectedPeaks: [SpectralPeak]
    /// True when a closely spaced doublet (4–18 Hz, within 4 dB) is detected (e.g. uneven opposite lugs or snare bed).
    public let isSplitModeDetected: Bool
    /// Timestamp of the strike.
    public let timestamp: Date

    public init(
        frequency: Double,
        peakMagnitudeDB: Float,
        snrDB: Float,
        confidence: Double,
        spectrumMagnitudesDB: [Float],
        spectrumMinFreq: Double,
        spectrumMaxFreq: Double,
        activeBandLow: Double,
        activeBandHigh: Double,
        detectedPeaks: [SpectralPeak],
        isSplitModeDetected: Bool = false,
        timestamp: Date = Date()
    ) {
        self.frequency = frequency
        self.peakMagnitudeDB = peakMagnitudeDB
        self.snrDB = snrDB
        self.confidence = confidence
        self.spectrumMagnitudesDB = spectrumMagnitudesDB
        self.spectrumMinFreq = spectrumMinFreq
        self.spectrumMaxFreq = spectrumMaxFreq
        self.activeBandLow = activeBandLow
        self.activeBandHigh = activeBandHigh
        self.detectedPeaks = detectedPeaks
        self.isSplitModeDetected = isSplitModeDetected
        self.timestamp = timestamp
    }
}

/// Lightweight telemetry pushed continuously for the VU meter and live spectrum preview.
public struct LiveAudioTelemetry: Sendable {
    public let rmsDB: Float
    public let peakLinear: Float
    public let isClipping: Bool
    public let liveSpectrumDB: [Float]

    public static let silent = LiveAudioTelemetry(
        rmsDB: -90.0,
        peakLinear: 0.0,
        isClipping: false,
        liveSpectrumDB: []
    )
}

/// Sustain profile used by the Resonance Calculator.
public enum SustainProfile: String, CaseIterable, Identifiable, Codable, Sendable {
    case shortDry = "Short / Dry"
    case mediumPop = "Medium / Pop"
    case openMax = "Open / Max"

    public var id: String { rawValue }

    /// Multiplier from desired fundamental f01 to Batter lug frequency.
    public var batterMultiplier: Double {
        switch self {
        case .shortDry: return 1.35
        case .mediumPop: return 1.40
        case .openMax: return 1.75
        }
    }

    /// Multiplier from desired fundamental f01 to Resonant lug frequency.
    public var resonantMultiplier: Double {
        switch self {
        case .shortDry: return 2.10
        case .mediumPop: return 2.00
        case .openMax: return 1.75
        }
    }

    public var description: String {
        switch self {
        case .shortDry:
            return "Wide head separation (~1.35× batter / ~2.10× reso) for quick decay and dry punch."
        case .mediumPop:
            return "Balanced separation (~1.40× batter / ~2.00× reso) for controlled, focused sustain."
        case .openMax:
            return "Matched heads (~1.75× both) for maximum shell resonance and singing tone."
        }
    }
}

/// Drum category for presets and custom kits.
public enum DrumCategory: String, CaseIterable, Identifiable, Codable, Sendable {
    case snare = "Snare"
    case tom = "Tom"
    case kick = "Kick"

    public var id: String { rawValue }
}

/// A single drum's target tuning specification.
public struct DrumSpec: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var category: DrumCategory
    public var diameterInches: Int
    public var lugCount: Int
    public var fundamentalHz: Double
    public var batterLugHz: Double
    public var resonantLugHz: Double

    public init(
        id: UUID = UUID(),
        name: String,
        category: DrumCategory,
        diameterInches: Int,
        lugCount: Int,
        fundamentalHz: Double,
        batterLugHz: Double,
        resonantLugHz: Double
    ) {
        self.id = id
        self.name = name
        self.category = category
        self.diameterInches = diameterInches
        self.lugCount = lugCount
        self.fundamentalHz = fundamentalHz
        self.batterLugHz = batterLugHz
        self.resonantLugHz = resonantLugHz
    }
}

/// A named drum kit preset or user-saved custom kit.
public struct DrumKit: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var styleDescription: String
    public var drums: [DrumSpec]
    public var isBuiltIn: Bool

    public init(
        id: UUID = UUID(),
        name: String,
        styleDescription: String,
        drums: [DrumSpec],
        isBuiltIn: Bool = false
    ) {
        self.id = id
        self.name = name
        self.styleDescription = styleDescription
        self.drums = drums
        self.isBuiltIn = isBuiltIn
    }
}

/// Which head/target the user wants to load into the Tuner from a DrumSpec.
public enum TargetLoadRole: String, Sendable {
    case fundamental = "Fundamental"
    case batterLug = "Batter Lug"
    case resonantLug = "Resonant Lug"
}
