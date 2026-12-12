import SwiftUI

/// Smooth, high-contrast horizontal tuning bar & needle rendered via SwiftUI `Canvas`.
/// - Displays green when within ±1.0 Hz (when tracking a target/ref) or ±5 cents (musical note mode).
/// - Displays orange for moderate deviation and red for large deviation.
public struct TuningMeterView: View {
    /// Normalized needle position in `-1.0 ... 1.0` (0 = dead center).
    public let normalizedOffset: Double
    /// Whether the current reading is considered "in tune" (within ±1 Hz or ±5 cents).
    public let isInTune: Bool
    /// Whether a valid strike reading is currently active.
    public let hasReading: Bool
    /// Left / Center / Right scale labels.
    public let leftLabel: String
    public let centerLabel: String
    public let rightLabel: String

    public init(
        normalizedOffset: Double,
        isInTune: Bool,
        hasReading: Bool,
        leftLabel: String = "FLAT",
        centerLabel: String = "0",
        rightLabel: String = "SHARP"
    ) {
        self.normalizedOffset = normalizedOffset
        self.isInTune = isInTune
        self.hasReading = hasReading
        self.leftLabel = leftLabel
        self.centerLabel = centerLabel
        self.rightLabel = rightLabel
    }

    private var indicatorColor: Color {
        guard hasReading else { return .gray.opacity(0.45) }
        if isInTune { return Color(red: 0.12, green: 0.88, blue: 0.45) }
        return abs(normalizedOffset) < 0.45 ? .orange : Color(red: 0.96, green: 0.28, blue: 0.28)
    }

    public var body: some View {
        VStack(spacing: 6) {
            Canvas { context, size in
                let width = size.width
                let height = size.height
                let midX = width * 0.5
                let trackY = height * 0.52
                let trackHeight: CGFloat = 10

                // Background rail
                let railRect = CGRect(x: 8, y: trackY - trackHeight / 2, width: width - 16, height: trackHeight)
                context.fill(
                    Path(roundedRect: railRect, cornerRadius: trackHeight / 2),
                    with: .color(Color.white.opacity(0.10))
                )

                // Green center sweet-spot band (±10% of rail width)
                let sweetWidth = (width - 16) * 0.16
                let sweetRect = CGRect(
                    x: midX - sweetWidth / 2,
                    y: trackY - trackHeight / 2,
                    width: sweetWidth,
                    height: trackHeight
                )
                context.fill(
                    Path(roundedRect: sweetRect, cornerRadius: trackHeight / 2),
                    with: .color(Color(red: 0.12, green: 0.88, blue: 0.45).opacity(isInTune && hasReading ? 0.45 : 0.18))
                )

                // Scale ticks
                let tickCount = 20
                for i in 0...tickCount {
                    let frac = CGFloat(i) / CGFloat(tickCount)
                    let x = 8 + frac * (width - 16)
                    let isCenter = i == tickCount / 2
                    let isMajor = i % 5 == 0
                    let tickH: CGFloat = isCenter ? 24 : (isMajor ? 16 : 9)
                    var tickPath = Path()
                    tickPath.move(to: CGPoint(x: x, y: trackY - tickH / 2))
                    tickPath.addLine(to: CGPoint(x: x, y: trackY + tickH / 2))
                    context.stroke(
                        tickPath,
                        with: .color(isCenter ? Color.white.opacity(0.85) : Color.white.opacity(isMajor ? 0.35 : 0.18)),
                        lineWidth: isCenter ? 2.5 : 1.2
                    )
                }

                // Active deviation bar + needle
                if hasReading {
                    let clamped = max(-1.0, min(1.0, normalizedOffset))
                    let needleX = midX + CGFloat(clamped) * ((width - 24) * 0.5)

                    // Glow fill from center to needle
                    let barStart = min(midX, needleX)
                    let barWidth = max(2, abs(needleX - midX))
                    let fillRect = CGRect(
                        x: barStart,
                        y: trackY - trackHeight / 2,
                        width: barWidth,
                        height: trackHeight
                    )
                    context.fill(
                        Path(roundedRect: fillRect, cornerRadius: 4),
                        with: .color(indicatorColor.opacity(0.8))
                    )

                    // High-contrast needle capsule
                    let needleRect = CGRect(x: needleX - 4, y: 4, width: 8, height: height - 8)
                    context.fill(
                        Path(roundedRect: needleRect, cornerRadius: 4),
                        with: .color(indicatorColor)
                    )
                    context.stroke(
                        Path(roundedRect: needleRect, cornerRadius: 4),
                        with: .color(.white.opacity(0.85)),
                        lineWidth: 1.0
                    )
                }
            }
            .frame(height: 44)
            .animation(.spring(response: 0.22, dampingFraction: 0.78), value: normalizedOffset)

            HStack {
                Text(leftLabel)
                Spacer()
                Text(centerLabel)
                    .foregroundStyle(isInTune && hasReading ? Color(red: 0.12, green: 0.88, blue: 0.45) : .secondary)
                    .fontWeight(.semibold)
                Spacer()
                Text(rightLabel)
            }
            .font(.caption2.monospaced())
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
        }
    }
}
