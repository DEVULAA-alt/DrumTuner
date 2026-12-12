import SwiftUI

/// Tab 2: Interactive circular drumhead lug map with Star Pattern tensioning guide.
public struct LugMapView: View {
    @Bindable var audioManager: AudioEngineManager
    public let isActiveTab: Bool

    @State private var lugCount: Int = 8
    @State private var lugFrequencies: [Int: Double] = [:]
    @State private var selectedLugIndex: Int = 0
    @State private var starPatternEnabled: Bool = true
    @State private var autoAdvanceEnabled: Bool = true
    @State private var useCustomTarget: Bool = false
    @State private var customTargetHz: Double = 266.0

    private let supportedLugCounts = [4, 6, 8, 10, 12]
    private let matchToleranceHz: Double = 1.5

    public init(audioManager: AudioEngineManager, isActiveTab: Bool) {
        self.audioManager = audioManager
        self.isActiveTab = isActiveTab
    }

    private var starOrder: [Int] {
        PitchUtilities.starPatternOrder(lugCount: lugCount)
    }

    /// Reference frequency used to color-code lugs:
    /// Custom target -> Filter Lock target (if active) -> Average of measured lugs.
    private var referenceFrequency: Double? {
        if useCustomTarget {
            return customTargetHz
        }
        if audioManager.filterLockEnabled {
            return audioManager.filterLockTargetHz
        }
        let values = lugFrequencies.values
        guard !values.isEmpty else { return nil }
        return values.reduce(0.0, +) / Double(values.count)
    }

    private var averageFrequency: Double? {
        let values = lugFrequencies.values
        guard !values.isEmpty else { return nil }
        return values.reduce(0.0, +) / Double(values.count)
    }

    private var spreadHz: Double? {
        let values = lugFrequencies.values
        guard values.count >= 2, let minVal = values.min(), let maxVal = values.max() else { return nil }
        return maxVal - minVal
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    // Top configuration bar: Lug Count Picker
                    VStack(spacing: 10) {
                        HStack {
                            Text("LUGS")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Picker("Lug Count", selection: $lugCount) {
                                ForEach(supportedLugCounts, id: \.self) { count in
                                    Text("\(count)").tag(count)
                                }
                            }
                            .pickerStyle(.segmented)
                            .frame(maxWidth: 260)
                        }

                        HStack(spacing: 16) {
                            Toggle("Star Pattern", isOn: $starPatternEnabled)
                                .toggleStyle(.switch)
                                .tint(.cyan)
                                .font(.subheadline.weight(.medium))

                            Toggle("Auto-Next", isOn: $autoAdvanceEnabled)
                                .toggleStyle(.switch)
                                .tint(.green)
                                .font(.subheadline.weight(.medium))
                        }
                    }
                    .padding(12)
                    .background(Color(white: 0.11))
                    .clipShape(RoundedRectangle(cornerRadius: 14))

                    // Summary Stats Row
                    summaryBar

                    // Interactive Circular Drumhead Diagram
                    drumheadDiagram
                        .frame(height: 330)
                        .padding(.vertical, 6)

                    // Legend & Selected Lug Action Hint
                    legendBar

                    // Optional Target Frequency Override
                    targetControlCard
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
            .background(Color.black.ignoresSafeArea())
            .navigationTitle("Lug Map")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        audioManager.tuningMode = (audioManager.tuningMode == .edge) ? .center : .edge
                    } label: {
                        Text(audioManager.tuningMode == .edge ? "Edge Mode ✓" : "Center Mode")
                            .font(.caption.bold())
                            .foregroundStyle(audioManager.tuningMode == .edge ? .green : .orange)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Clear") {
                        lugFrequencies.removeAll()
                        selectedLugIndex = starPatternEnabled ? (starOrder.first ?? 0) : 0
                    }
                    .tint(.red)
                }
            }
            .onChange(of: lugCount) { _, _ in
                lugFrequencies.removeAll()
                selectedLugIndex = starPatternEnabled ? (starOrder.first ?? 0) : 0
            }
            .onChange(of: audioManager.strikeCounter) { _, _ in
                guard isActiveTab, let strike = audioManager.latestStrike else { return }
                recordStrikeForSelectedLug(strike.frequency)
            }
        }
    }

    // MARK: - Subviews

    private var summaryBar: some View {
        HStack(spacing: 10) {
            statTile(
                title: "TARGET / REF",
                value: referenceFrequency.map { String(format: "%.1f Hz", $0) } ?? "—",
                color: .cyan
            )
            statTile(
                title: "AVERAGE",
                value: averageFrequency.map { String(format: "%.1f Hz", $0) } ?? "—",
                color: .white
            )
            statTile(
                title: "SPREAD",
                value: spreadHz.map { String(format: "%.1f Hz", $0) } ?? "—",
                color: (spreadHz ?? 99) <= 3.0 ? Color(red: 0.15, green: 0.94, blue: 0.50) : .orange
            )
        }
    }

    private func statTile(title: String, value: String, color: Color) -> some View {
        VStack(spacing: 3) {
            Text(title)
                .font(.caption2.weight(.bold))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.headline.monospacedDigit().weight(.bold))
                .foregroundStyle(color)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(Color(white: 0.11))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private var drumheadDiagram: some View {
        GeometryReader { geo in
            let size = min(geo.size.width, geo.size.height)
            let center = CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)
            let shellRadius = size * 0.36
            let lugRingRadius = size * 0.42

            ZStack {
                // Drum shell & hoop Canvas
                Canvas { context, _ in
                    // Outer metal hoop
                    let hoopRect = CGRect(
                        x: center.x - shellRadius - 8,
                        y: center.y - shellRadius - 8,
                        width: (shellRadius + 8) * 2,
                        height: (shellRadius + 8) * 2
                    )
                    context.stroke(
                        Path(ellipseIn: hoopRect),
                        with: .color(Color.white.opacity(0.28)),
                        lineWidth: 6
                    )

                    // Drumhead surface
                    let headRect = CGRect(
                        x: center.x - shellRadius,
                        y: center.y - shellRadius,
                        width: shellRadius * 2,
                        height: shellRadius * 2
                    )
                    context.fill(
                        Path(ellipseIn: headRect),
                        with: .radialGradient(
                            Gradient(colors: [Color(white: 0.18), Color(white: 0.10)]),
                            center: center,
                            startRadius: 4,
                            endRadius: shellRadius
                        )
                    )

                    // Star Pattern crisscross guide lines
                    if starPatternEnabled && starOrder.count >= 4 {
                        var starPath = Path()
                        for (idx, lugIdx) in starOrder.enumerated() {
                            let pt = lugPoint(index: lugIdx, count: lugCount, center: center, radius: shellRadius * 0.85)
                            if idx == 0 {
                                starPath.move(to: pt)
                            } else {
                                starPath.addLine(to: pt)
                            }
                        }
                        context.stroke(
                            starPath,
                            with: .color(Color.cyan.opacity(0.22)),
                            style: StrokeStyle(lineWidth: 1.5, dash: [5, 5])
                        )
                    }
                }

                // Center drum readout (selected lug info)
                VStack(spacing: 4) {
                    let stepLabel: String = {
                        if starPatternEnabled, let step = starOrder.firstIndex(of: selectedLugIndex) {
                            return "STEP \(step + 1) • LUG \(selectedLugIndex + 1)"
                        }
                        return "LUG \(selectedLugIndex + 1)"
                    }()
                    Text(stepLabel)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.cyan)

                    if let freq = lugFrequencies[selectedLugIndex] {
                        Text(String(format: "%.1f Hz", freq))
                            .font(.title2.weight(.heavy).monospacedDigit())
                            .foregroundStyle(.white)
                        if let ref = referenceFrequency {
                            let diff = freq - ref
                            let hint = abs(diff) <= matchToleranceHz
                                ? "MATCHED"
                                : (diff < 0 ? "TIGHTEN ↑" : "LOOSEN ↓")
                            Text(hint)
                                .font(.caption.weight(.heavy))
                                .foregroundStyle(colorForLug(freq: freq, ref: ref))
                        }
                    } else {
                        Text("Tap Near Lug")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                }
                .position(center)

                // Interactive Lug Nodes positioned around the hoop
                ForEach(0..<lugCount, id: \.self) { index in
                    let pt = lugPoint(index: index, count: lugCount, center: center, radius: lugRingRadius)
                    lugNode(for: index)
                        .position(pt)
                }
            }
        }
    }

    private func lugNode(for index: Int) -> some View {
        let isSelected = index == selectedLugIndex
        let freq = lugFrequencies[index]
        let ref = referenceFrequency
        let statusColor = colorForLug(freq: freq, ref: ref)
        let starStep = starOrder.firstIndex(of: index).map { $0 + 1 }

        let arrowSymbol: String? = {
            guard let f = freq, let r = ref else { return nil }
            let diff = f - r
            if abs(diff) <= matchToleranceHz { return "checkmark" }
            return diff < 0 ? "arrow.up" : "arrow.down"
        }()

        return Button {
            selectedLugIndex = index
        } label: {
            ZStack {
                Circle()
                    .fill(freq != nil ? statusColor.opacity(0.28) : Color(white: 0.16))
                    .frame(width: 56, height: 56)
                    .overlay(
                        Circle()
                            .stroke(
                                isSelected ? Color.white : statusColor,
                                lineWidth: isSelected ? 3.0 : 2.0
                            )
                    )
                    .shadow(color: isSelected ? statusColor.opacity(0.6) : .clear, radius: 6)

                VStack(spacing: 1) {
                    if let f = freq {
                        Text(String(format: "%.0f", f))
                            .font(.caption.weight(.heavy).monospacedDigit())
                            .foregroundStyle(.white)
                        if let sym = arrowSymbol {
                            Image(systemName: sym)
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(statusColor)
                        }
                    } else {
                        Text(starPatternEnabled ? "#\(starStep ?? (index + 1))" : "L\(index + 1)")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(isSelected ? .white : .secondary)
                    }
                }

                // Star order badge in corner when measured
                if starPatternEnabled, freq != nil, let step = starStep {
                    Text("\(step)")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.black)
                        .frame(width: 16, height: 16)
                        .background(Color.cyan)
                        .clipShape(Circle())
                        .offset(x: 20, y: -20)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private var legendBar: some View {
        HStack(spacing: 16) {
            legendItem(color: Color(red: 0.25, green: 0.62, blue: 1.0), icon: "arrow.up", text: "Low (Tighten)")
            legendItem(color: Color(red: 0.15, green: 0.90, blue: 0.48), icon: "checkmark", text: "±1.5 Hz")
            legendItem(color: Color(red: 0.96, green: 0.30, blue: 0.30), icon: "arrow.down", text: "High (Loosen)")
        }
        .font(.caption2.weight(.semibold))
        .padding(.vertical, 8)
        .padding(.horizontal, 12)
        .background(Color(white: 0.11))
        .clipShape(Capsule())
    }

    private func legendItem(color: Color, icon: String, text: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .foregroundStyle(color)
            Text(text)
                .foregroundStyle(.secondary)
        }
    }

    private var targetControlCard: some View {
        VStack(spacing: 8) {
            Toggle("Lock Target Frequency", isOn: $useCustomTarget)
                .tint(.orange)
                .font(.subheadline.weight(.semibold))

            if useCustomTarget {
                HStack {
                    Button("-5") { customTargetHz = max(50, customTargetHz - 5) }
                        .buttonStyle(.bordered)
                    Button("-1") { customTargetHz = max(50, customTargetHz - 1) }
                        .buttonStyle(.bordered)
                    Spacer()
                    Text(String(format: "%.1f Hz", customTargetHz))
                        .font(.headline.monospacedDigit())
                        .foregroundStyle(.orange)
                    Spacer()
                    Button("+1") { customTargetHz = min(550, customTargetHz + 1) }
                        .buttonStyle(.bordered)
                    Button("+5") { customTargetHz = min(550, customTargetHz + 5) }
                        .buttonStyle(.bordered)
                }
                .tint(.orange)
            }
        }
        .padding(12)
        .background(Color(white: 0.11))
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    // MARK: - Helpers

    private func lugPoint(index: Int, count: Int, center: CGPoint, radius: CGFloat) -> CGPoint {
        let angle = (2.0 * Double.pi * Double(index) / Double(count)) - (Double.pi / 2.0)
        return CGPoint(
            x: center.x + CGFloat(cos(angle)) * radius,
            y: center.y + CGFloat(sin(angle)) * radius
        )
    }

    private func colorForLug(freq: Double?, ref: Double?) -> Color {
        guard let f = freq else { return Color.white.opacity(0.28) }
        guard let r = ref else { return .cyan }
        let diff = f - r
        if abs(diff) <= matchToleranceHz {
            return Color(red: 0.15, green: 0.90, blue: 0.48) // Green
        }
        return diff < 0
            ? Color(red: 0.25, green: 0.62, blue: 1.0) // Blue (too low -> tighten)
            : Color(red: 0.96, green: 0.30, blue: 0.30) // Red (too high -> loosen)
    }

    private func recordStrikeForSelectedLug(_ frequency: Double) {
        lugFrequencies[selectedLugIndex] = frequency

        guard autoAdvanceEnabled else { return }
        if starPatternEnabled {
            let order = starOrder
            if let currentPos = order.firstIndex(of: selectedLugIndex) {
                let nextPos = (currentPos + 1) % order.count
                selectedLugIndex = order[nextPos]
            }
        } else {
            selectedLugIndex = (selectedLugIndex + 1) % lugCount
        }
    }
}
