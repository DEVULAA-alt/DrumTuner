import Foundation

/// Musical pitch representation relative to A4 = 440 Hz equal temperament.
public struct MusicalPitch: Equatable, Sendable {
    public let noteName: String
    public let octave: Int
    public let midiNote: Int
    public let centsDeviation: Double
    public let exactFrequency: Double

    public var fullName: String {
        "\(noteName)\(octave)"
    }

    public var formattedCents: String {
        let rounded = Int(centsDeviation.rounded())
        if rounded > 0 {
            return "+\(rounded)¢"
        } else if rounded < 0 {
            return "\(rounded)¢"
        } else {
            return "0¢"
        }
    }

    public var displayString: String {
        "\(fullName) \(formattedCents)"
    }
}

/// Equal-temperament pitch conversion and star-pattern lug ordering utilities.
public enum PitchUtilities {
    public static let noteNames: [String] = [
        "C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"
    ]

    /// Converts a frequency in Hz to the nearest musical note and cents deviation (A4 = 440 Hz).
    public static func pitch(for frequency: Double, referenceA4: Double = 440.0) -> MusicalPitch? {
        guard frequency > 16.0 && frequency.isFinite else { return nil }

        let exactMidi = 69.0 + 12.0 * log2(frequency / referenceA4)
        let nearestMidi = Int(exactMidi.rounded())
        let cents = (exactMidi - Double(nearestMidi)) * 100.0
        let exactFreq = frequencyForMidi(nearestMidi, referenceA4: referenceA4)

        let noteIndex = ((nearestMidi % 12) + 12) % 12
        let octave = (nearestMidi / 12) - 1

        return MusicalPitch(
            noteName: noteNames[noteIndex],
            octave: octave,
            midiNote: nearestMidi,
            centsDeviation: cents,
            exactFrequency: exactFreq
        )
    }

    /// Returns the exact frequency in Hz for a given MIDI note number.
    public static func frequencyForMidi(_ midiNote: Int, referenceA4: Double = 440.0) -> Double {
        referenceA4 * pow(2.0, Double(midiNote - 69) / 12.0)
    }

    /// Computes signed cents difference from `referenceHz` to `measuredHz`.
    public static func centsOffset(from referenceHz: Double, to measuredHz: Double) -> Double {
        guard referenceHz > 0, measuredHz > 0 else { return 0.0 }
        return 1200.0 * log2(measuredHz / referenceHz)
    }

    /// Returns a human-friendly list of selectable fundamental notes for drums (C1 to F4).
    public static var drumSelectableMidiNotes: [Int] {
        Array(24...65) // C1 (~32.7 Hz) to F4 (~349.2 Hz)
    }

    public static func noteLabel(for midiNote: Int) -> String {
        let noteIndex = ((midiNote % 12) + 12) % 12
        let octave = (midiNote / 12) - 1
        return "\(noteNames[noteIndex])\(octave)"
    }

    /// Computes the opposite-lug crisscross "Star Pattern" tensioning order (0-based lug indices).
    /// Supports 4, 6, 8, 10, and 12 lugs.
    public static func starPatternOrder(lugCount: Int) -> [Int] {
        switch lugCount {
        case 4:
            return [0, 2, 1, 3]
        case 6:
            return [0, 3, 1, 4, 2, 5]
        case 8:
            return [0, 4, 2, 6, 1, 5, 3, 7]
        case 10:
            return [0, 5, 2, 7, 4, 9, 1, 6, 3, 8]
        case 12:
            return [0, 6, 3, 9, 1, 7, 4, 10, 2, 8, 5, 11]
        default:
            guard lugCount > 0 else { return [] }
            let half = lugCount / 2
            var order: [Int] = []
            var visited = Set<Int>()
            for i in 0..<half {
                let a = i
                let b = (i + half) % lugCount
                if visited.insert(a).inserted { order.append(a) }
                if visited.insert(b).inserted { order.append(b) }
            }
            for i in 0..<lugCount where !visited.contains(i) {
                order.append(i)
            }
            return order
        }
    }
}
