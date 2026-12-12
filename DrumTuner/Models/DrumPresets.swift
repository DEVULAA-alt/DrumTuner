import Foundation

/// Built-in acoustic drum kit tuning presets (Pop, Rock, Jazz, Funk, Metal).
/// Frequencies are grounded in real percussion acoustics:
/// - Fundamental (f01): shell/center pitch
/// - Batter Lug: (1,1) edge frequency on the top head
/// - Resonant Lug: (1,1) edge frequency on the bottom head
public enum DrumPresets {
    public static let builtInKits: [DrumKit] = [
        popKit,
        rockKit,
        jazzKit,
        funkKit,
        metalKit
    ]

    public static let popKit = DrumKit(
        id: UUID(uuidString: "10000000-0000-0000-0000-000000000001")!,
        name: "Pop",
        styleDescription: "Balanced, punchy studio tuning with controlled medium sustain (~1.4× batter / ~2.0× reso).",
        drums: [
            DrumSpec(name: "14\" Snare", category: .snare, diameterInches: 14, lugCount: 10, fundamentalHz: 196.0, batterLugHz: 266.0, resonantLugHz: 398.0),
            DrumSpec(name: "10\" Rack Tom", category: .tom, diameterInches: 10, lugCount: 6, fundamentalHz: 146.8, batterLugHz: 206.0, resonantLugHz: 294.0),
            DrumSpec(name: "12\" Rack Tom", category: .tom, diameterInches: 12, lugCount: 6, fundamentalHz: 116.5, batterLugHz: 163.0, resonantLugHz: 233.0),
            DrumSpec(name: "16\" Floor Tom", category: .tom, diameterInches: 16, lugCount: 8, fundamentalHz: 77.8, batterLugHz: 109.0, resonantLugHz: 156.0),
            DrumSpec(name: "22\" Kick", category: .kick, diameterInches: 22, lugCount: 10, fundamentalHz: 55.0, batterLugHz: 77.0, resonantLugHz: 110.0)
        ],
        isBuiltIn: true
    )

    public static let rockKit = DrumKit(
        id: UUID(uuidString: "10000000-0000-0000-0000-000000000002")!,
        name: "Rock",
        styleDescription: "Deep, full-bodied low-end with fat snare crack and resonant floor toms.",
        drums: [
            DrumSpec(name: "14\" Snare", category: .snare, diameterInches: 14, lugCount: 10, fundamentalHz: 174.6, batterLugHz: 245.0, resonantLugHz: 370.0),
            DrumSpec(name: "12\" Rack Tom", category: .tom, diameterInches: 12, lugCount: 6, fundamentalHz: 110.0, batterLugHz: 158.0, resonantLugHz: 215.0),
            DrumSpec(name: "13\" Rack Tom", category: .tom, diameterInches: 13, lugCount: 6, fundamentalHz: 92.5, batterLugHz: 132.0, resonantLugHz: 185.0),
            DrumSpec(name: "16\" Floor Tom", category: .tom, diameterInches: 16, lugCount: 8, fundamentalHz: 73.4, batterLugHz: 105.0, resonantLugHz: 147.0),
            DrumSpec(name: "22\" Kick", category: .kick, diameterInches: 22, lugCount: 10, fundamentalHz: 49.0, batterLugHz: 70.0, resonantLugHz: 98.0)
        ],
        isBuiltIn: true
    )

    public static let jazzKit = DrumKit(
        id: UUID(uuidString: "10000000-0000-0000-0000-000000000003")!,
        name: "Jazz",
        styleDescription: "High, open bop tuning with matched heads (~1.75×) for maximum singing resonance.",
        drums: [
            DrumSpec(name: "14\" Snare", category: .snare, diameterInches: 14, lugCount: 8, fundamentalHz: 220.0, batterLugHz: 320.0, resonantLugHz: 400.0),
            DrumSpec(name: "12\" Rack Tom", category: .tom, diameterInches: 12, lugCount: 6, fundamentalHz: 164.8, batterLugHz: 288.0, resonantLugHz: 288.0),
            DrumSpec(name: "14\" Floor Tom", category: .tom, diameterInches: 14, lugCount: 8, fundamentalHz: 123.5, batterLugHz: 216.0, resonantLugHz: 216.0),
            DrumSpec(name: "18\" Kick", category: .kick, diameterInches: 18, lugCount: 8, fundamentalHz: 82.4, batterLugHz: 144.0, resonantLugHz: 144.0)
        ],
        isBuiltIn: true
    )

    public static let funkKit = DrumKit(
        id: UUID(uuidString: "10000000-0000-0000-0000-000000000004")!,
        name: "Funk",
        styleDescription: "Crisp, high-pitched 13\" snare pop with tight, articulate toms and punchy 20\" kick.",
        drums: [
            DrumSpec(name: "13\" Snare", category: .snare, diameterInches: 13, lugCount: 8, fundamentalHz: 233.1, batterLugHz: 330.0, resonantLugHz: 420.0),
            DrumSpec(name: "8\" Rack Tom", category: .tom, diameterInches: 8, lugCount: 4, fundamentalHz: 196.0, batterLugHz: 274.0, resonantLugHz: 392.0),
            DrumSpec(name: "10\" Rack Tom", category: .tom, diameterInches: 10, lugCount: 6, fundamentalHz: 155.6, batterLugHz: 218.0, resonantLugHz: 311.0),
            DrumSpec(name: "14\" Floor Tom", category: .tom, diameterInches: 14, lugCount: 8, fundamentalHz: 98.0, batterLugHz: 137.0, resonantLugHz: 196.0),
            DrumSpec(name: "20\" Kick", category: .kick, diameterInches: 20, lugCount: 8, fundamentalHz: 61.7, batterLugHz: 86.0, resonantLugHz: 123.0)
        ],
        isBuiltIn: true
    )

    public static let metalKit = DrumKit(
        id: UUID(uuidString: "10000000-0000-0000-0000-000000000005")!,
        name: "Metal",
        styleDescription: "High-attack, short-decay tuning for rapid double-kick clarity and cutting snare.",
        drums: [
            DrumSpec(name: "14\" Snare", category: .snare, diameterInches: 14, lugCount: 10, fundamentalHz: 207.7, batterLugHz: 315.0, resonantLugHz: 415.0),
            DrumSpec(name: "10\" Rack Tom", category: .tom, diameterInches: 10, lugCount: 6, fundamentalHz: 130.8, batterLugHz: 177.0, resonantLugHz: 275.0),
            DrumSpec(name: "12\" Rack Tom", category: .tom, diameterInches: 12, lugCount: 6, fundamentalHz: 103.8, batterLugHz: 140.0, resonantLugHz: 218.0),
            DrumSpec(name: "14\" Floor Tom", category: .tom, diameterInches: 14, lugCount: 8, fundamentalHz: 82.4, batterLugHz: 111.0, resonantLugHz: 173.0),
            DrumSpec(name: "16\" Floor Tom", category: .tom, diameterInches: 16, lugCount: 8, fundamentalHz: 65.4, batterLugHz: 88.0, resonantLugHz: 137.0),
            DrumSpec(name: "22\" Kick", category: .kick, diameterInches: 22, lugCount: 10, fundamentalHz: 51.9, batterLugHz: 70.0, resonantLugHz: 109.0)
        ],
        isBuiltIn: true
    )
}
