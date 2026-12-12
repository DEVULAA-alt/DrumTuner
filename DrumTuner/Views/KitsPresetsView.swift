import SwiftUI

/// Tab 3: Built-in Kit Presets, Resonance Calculator, Custom Kit Persistence, and Tone Audition.
public struct KitsPresetsView: View {
    @Bindable var audioManager: AudioEngineManager
    @Bindable var kitStore: KitStore
    public let onSelectTunerTab: () -> Void

    // Resonance Calculator state
    @State private var selectedMidiNote: Int = 45 // A2 = 110 Hz
    @State private var sustainProfile: SustainProfile = .mediumPop
    @State private var showingNewKitSheet: Bool = false
    @State private var newKitName: String = ""
    @State private var newKitDescription: String = ""

    public init(
        audioManager: AudioEngineManager,
        kitStore: KitStore,
        onSelectTunerTab: @escaping () -> Void
    ) {
        self.audioManager = audioManager
        self.kitStore = kitStore
        self.onSelectTunerTab = onSelectTunerTab
    }

    private var calcFundamentalHz: Double {
        PitchUtilities.frequencyForMidi(selectedMidiNote)
    }

    private var calcBatterLugHz: Double {
        calcFundamentalHz * sustainProfile.batterMultiplier
    }

    private var calcResonantLugHz: Double {
        calcFundamentalHz * sustainProfile.resonantMultiplier
    }

    public var body: some View {
        NavigationStack {
            List {
                // Section 1: Resonance Calculator
                Section {
                    resonanceCalculatorCard
                        .listRowInsets(EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12))
                        .listRowBackground(Color(white: 0.11))
                } header: {
                    Label("Resonance Calculator", systemImage: "function")
                        .foregroundStyle(.cyan)
                }

                // Section 2: Custom Kits (UserDefaults JSON persistence)
                Section {
                    if kitStore.customKits.isEmpty {
                        Text("No custom kits yet. Tap + or duplicate a preset below to save your own kit.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(kitStore.customKits) { kit in
                            NavigationLink {
                                KitDetailView(
                                    kit: kit,
                                    audioManager: audioManager,
                                    kitStore: kitStore,
                                    onLoadInTuner: loadInTuner
                                )
                            } label: {
                                kitRow(kit)
                            }
                        }
                        .onDelete { offsets in
                            for idx in offsets {
                                kitStore.deleteKit(id: kitStore.customKits[idx].id)
                            }
                        }
                    }
                } header: {
                    HStack {
                        Label("My Custom Kits", systemImage: "star.fill")
                            .foregroundStyle(.orange)
                        Spacer()
                        Button {
                            newKitName = ""
                            newKitDescription = ""
                            showingNewKitSheet = true
                        } label: {
                            Label("New Kit", systemImage: "plus.circle.fill")
                                .font(.caption.bold())
                        }
                    }
                }

                // Section 3: Built-in Studio Presets (Pop, Rock, Jazz, Funk, Metal)
                Section {
                    ForEach(kitStore.builtInKits) { kit in
                        NavigationLink {
                            KitDetailView(
                                kit: kit,
                                audioManager: audioManager,
                                kitStore: kitStore,
                                onLoadInTuner: loadInTuner
                            )
                        } label: {
                            kitRow(kit)
                        }
                    }
                } header: {
                    Label("Built-In Presets", systemImage: "music.note.list")
                        .foregroundStyle(.green)
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(Color.black.ignoresSafeArea())
            .navigationTitle("Kits & Calculator")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if audioManager.isTonePlaying {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            audioManager.stopTone()
                        } label: {
                            Label("Stop Tone", systemImage: "speaker.slash.fill")
                                .foregroundStyle(.green)
                        }
                    }
                }
            }
            .sheet(isPresented: $showingNewKitSheet) {
                newKitSheet
            }
        }
    }

    // MARK: - Resonance Calculator Card

    private var resonanceCalculatorCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Target Fundamental")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Picker("Fundamental Note", selection: $selectedMidiNote) {
                    ForEach(PitchUtilities.drumSelectableMidiNotes, id: \.self) { midi in
                        let freq = PitchUtilities.frequencyForMidi(midi)
                        Text(String(format: "%@ (%.1f Hz)", PitchUtilities.noteLabel(for: midi), freq))
                            .tag(midi)
                    }
                }
                .pickerStyle(.menu)
                .tint(.cyan)
            }

            Picker("Sustain Profile", selection: $sustainProfile) {
                ForEach(SustainProfile.allCases) { profile in
                    Text(profile.rawValue).tag(profile)
                }
            }
            .pickerStyle(.segmented)

            Text(sustainProfile.description)
                .font(.caption)
                .foregroundStyle(.secondary)

            Divider().overlay(Color.white.opacity(0.12))

            // Calculated outputs with 1-tap Audition & Load in Tuner
            calcOutputRow(
                title: "Fundamental (Center)",
                frequency: calcFundamentalHz,
                mode: .center,
                accent: .cyan
            )
            calcOutputRow(
                title: "Batter Lug (Top)",
                frequency: calcBatterLugHz,
                mode: .edge,
                accent: .green
            )
            calcOutputRow(
                title: "Resonant Lug (Bottom)",
                frequency: calcResonantLugHz,
                mode: .edge,
                accent: .orange
            )
        }
    }

    private func calcOutputRow(title: String, frequency: Double, mode: TuningMode, accent: Color) -> some View {
        let noteStr = PitchUtilities.pitch(for: frequency)?.fullName ?? "—"
        let isPlayingThis = audioManager.isTonePlaying && abs(audioManager.toneFrequencyHz - frequency) < 0.3

        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                HStack(spacing: 6) {
                    Text(String(format: "%.1f Hz", frequency))
                        .font(.headline.monospacedDigit().bold())
                        .foregroundStyle(accent)
                    Text(noteStr)
                        .font(.caption.bold())
                        .foregroundStyle(.white.opacity(0.75))
                }
            }

            Spacer()

            Button {
                if isPlayingThis {
                    audioManager.stopTone()
                } else {
                    audioManager.startTone(frequency: frequency)
                }
            } label: {
                Image(systemName: isPlayingThis ? "stop.circle.fill" : "speaker.wave.2.fill")
                    .font(.title3)
                    .foregroundStyle(isPlayingThis ? .green : .secondary)
            }
            .buttonStyle(.plain)

            Button("Load") {
                loadInTuner(frequency: frequency, mode: mode)
            }
            .font(.caption.bold())
            .buttonStyle(.borderedProminent)
            .tint(accent.opacity(0.85))
        }
    }

    private func kitRow(_ kit: DrumKit) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(kit.name)
                    .font(.headline)
                    .foregroundStyle(.white)
                Spacer()
                Text("\(kit.drums.count) drums")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Text(kit.styleDescription)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
        .padding(.vertical, 4)
    }

    private var newKitSheet: some View {
        NavigationStack {
            Form {
                Section("Kit Info") {
                    TextField("Kit Name (e.g. Studio Maple)", text: $newKitName)
                    TextField("Notes / Description", text: $newKitDescription)
                }
                Section {
                    Text("Starts with a standard 5-piece template that you can customize with your exact drum frequencies.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("New Custom Kit")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { showingNewKitSheet = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") {
                        let name = newKitName.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !name.isEmpty else { return }
                        let kit = DrumKit(
                            name: name,
                            styleDescription: newKitDescription.isEmpty ? "Custom acoustic kit" : newKitDescription,
                            drums: DrumPresets.popKit.drums.map {
                                DrumSpec(
                                    name: $0.name,
                                    category: $0.category,
                                    diameterInches: $0.diameterInches,
                                    lugCount: $0.lugCount,
                                    fundamentalHz: $0.fundamentalHz,
                                    batterLugHz: $0.batterLugHz,
                                    resonantLugHz: $0.resonantLugHz
                                )
                            },
                            isBuiltIn: false
                        )
                        kitStore.addKit(kit)
                        showingNewKitSheet = false
                    }
                    .disabled(newKitName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func loadInTuner(frequency: Double, mode: TuningMode) {
        audioManager.loadTarget(frequencyHz: frequency, mode: mode, enableFilterLock: true)
        onSelectTunerTab()
    }
}

// MARK: - Kit Detail View

private struct KitDetailView: View {
    @State var kit: DrumKit
    @Bindable var audioManager: AudioEngineManager
    @Bindable var kitStore: KitStore
    let onLoadInTuner: (Double, TuningMode) -> Void

    @State private var showingAddDrum: Bool = false
    @State private var drumName: String = "12\" Tom"
    @State private var drumCategory: DrumCategory = .tom
    @State private var drumDiameter: Int = 12
    @State private var drumLugs: Int = 6
    @State private var drumFundamental: Double = 110.0
    @State private var drumBatter: Double = 154.0
    @State private var drumResonant: Double = 220.0

    var body: some View {
        List {
            Section {
                Text(kit.styleDescription)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                if kit.isBuiltIn {
                    Button {
                        let saved = kitStore.duplicateAsCustom(kit)
                        kit = saved
                    } label: {
                        Label("Save Copy as Editable Custom Kit", systemImage: "doc.on.doc")
                    }
                    .tint(.cyan)
                }
            }

            ForEach(kit.drums) { drum in
                Section {
                    targetRow(label: "Fundamental (Center)", hz: drum.fundamentalHz, mode: .center, color: .cyan)
                    targetRow(label: "Batter Lug (Top)", hz: drum.batterLugHz, mode: .edge, color: .green)
                    targetRow(label: "Resonant Lug (Bottom)", hz: drum.resonantLugHz, mode: .edge, color: .orange)
                } header: {
                    HStack {
                        Text("\(drum.name) • \(drum.lugCount) lugs")
                            .font(.subheadline.bold())
                            .foregroundStyle(.white)
                        Spacer()
                        Text(drum.category.rawValue.uppercased())
                            .font(.caption2.bold())
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Color.black.ignoresSafeArea())
        .navigationTitle(kit.name)
        .toolbar {
            if !kit.isBuiltIn {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showingAddDrum = true
                    } label: {
                        Image(systemName: "plus")
                    }
                }
            }
        }
        .sheet(isPresented: $showingAddDrum) {
            addDrumSheet
        }
    }

    private func targetRow(label: String, hz: Double, mode: TuningMode, color: Color) -> some View {
        let note = PitchUtilities.pitch(for: hz)?.fullName ?? "—"
        let isPlayingThis = audioManager.isTonePlaying && abs(audioManager.toneFrequencyHz - hz) < 0.3

        return HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack(spacing: 6) {
                    Text(String(format: "%.1f Hz", hz))
                        .font(.headline.monospacedDigit())
                        .foregroundStyle(color)
                    Text(note)
                        .font(.caption.bold())
                        .foregroundStyle(.white.opacity(0.75))
                }
            }

            Spacer()

            Button {
                if isPlayingThis {
                    audioManager.stopTone()
                } else {
                    audioManager.startTone(frequency: hz)
                }
            } label: {
                Image(systemName: isPlayingThis ? "stop.circle.fill" : "speaker.wave.2.fill")
                    .font(.title3)
                    .foregroundStyle(isPlayingThis ? .green : .secondary)
            }
            .buttonStyle(.plain)
            .padding(.trailing, 8)

            Button("Load in Tuner") {
                onLoadInTuner(hz, mode)
            }
            .font(.caption.bold())
            .buttonStyle(.borderedProminent)
            .tint(color.opacity(0.85))
        }
    }

    private var addDrumSheet: some View {
        NavigationStack {
            Form {
                TextField("Drum Name", text: $drumName)
                Picker("Category", selection: $drumCategory) {
                    ForEach(DrumCategory.allCases) { cat in
                        Text(cat.rawValue).tag(cat)
                    }
                }
                Stepper("Diameter: \(drumDiameter)\"", value: $drumDiameter, in: 8...24)
                Picker("Lugs", selection: $drumLugs) {
                    ForEach([4, 6, 8, 10, 12], id: \.self) { n in
                        Text("\(n) lugs").tag(n)
                    }
                }
                Stepper(String(format: "Fundamental: %.0f Hz", drumFundamental), value: $drumFundamental, in: 40...300, step: 1)
                Stepper(String(format: "Batter Lug: %.0f Hz", drumBatter), value: $drumBatter, in: 60...480, step: 1)
                Stepper(String(format: "Resonant Lug: %.0f Hz", drumResonant), value: $drumResonant, in: 60...520, step: 1)
            }
            .navigationTitle("Add Drum")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { showingAddDrum = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let newDrum = DrumSpec(
                            name: drumName.isEmpty ? "\(drumDiameter)\" \(drumCategory.rawValue)" : drumName,
                            category: drumCategory,
                            diameterInches: drumDiameter,
                            lugCount: drumLugs,
                            fundamentalHz: drumFundamental,
                            batterLugHz: drumBatter,
                            resonantLugHz: drumResonant
                        )
                        kit.drums.append(newDrum)
                        kitStore.updateKit(kit)
                        showingAddDrum = false
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}
