import SwiftUI

/// Live 60 FPS mini FFT spectrum rendered via SwiftUI `Canvas`.
/// Shows:
/// - Live ambient spectrum (subtle cyan curve)
/// - Frozen high-resolution strike spectrum (amber/emerald curve + gradient fill)
/// - Highlighted active search / Filter Lock band
/// - Detected spectral peak dots
/// - Vertical marker on the locked/detected frequency
public struct SpectrumCanvasView: View {
    public let strikeSpectrumDB: [Float]
    public let liveSpectrumDB: [Float]
    public let minFreq: Double
    public let maxFreq: Double
    public let activeBandLow: Double
    public let activeBandHigh: Double
    public let detectedPeaks: [SpectralPeak]
    public let lockedFrequency: Double?
    public let filterLockEnabled: Bool

    public init(
        strikeSpectrumDB: [Float],
        liveSpectrumDB: [Float],
        minFreq: Double = DrumDSPEngine.displaySpectrumMinFreq,
        maxFreq: Double = DrumDSPEngine.displaySpectrumMaxFreq,
        activeBandLow: Double,
        activeBandHigh: Double,
        detectedPeaks: [SpectralPeak],
        lockedFrequency: Double?,
        filterLockEnabled: Bool
    ) {
        self.strikeSpectrumDB = strikeSpectrumDB
        self.liveSpectrumDB = liveSpectrumDB
        self.minFreq = minFreq
        self.maxFreq = maxFreq
        self.activeBandLow = activeBandLow
        self.activeBandHigh = activeBandHigh
        self.detectedPeaks = detectedPeaks
        self.lockedFrequency = lockedFrequency
        self.filterLockEnabled = filterLockEnabled
    }

    public var body: some View {
        VStack(spacing: 4) {
            Canvas { context, size in
                let w = size.width
                let h = size.height
                let span = max(1.0, maxFreq - minFreq)

                func xForFreq(_ f: Double) -> CGFloat {
                    let norm = (f - minFreq) / span
                    return CGFloat(max(0.0, min(1.0, norm))) * w
                }

                // 1. Subtle frequency grid lines (100, 200, 300, 400, 500 Hz)
                for gridFreq in stride(from: 100.0, through: 500.0, by: 100.0) {
                    let x = xForFreq(gridFreq)
                    var line = Path()
                    line.move(to: CGPoint(x: x, y: 0))
                    line.addLine(to: CGPoint(x: x, y: h))
                    context.stroke(line, with: .color(.white.opacity(0.08)), lineWidth: 1)
                }

                // 2. Active search band / Filter Lock shaded region
                let bandX0 = xForFreq(activeBandLow)
                let bandX1 = xForFreq(activeBandHigh)
                let bandRect = CGRect(x: bandX0, y: 0, width: max(2, bandX1 - bandX0), height: h)
                let bandColor: Color = filterLockEnabled
                    ? Color.orange.opacity(0.16)
                    : Color.cyan.opacity(0.11)
                context.fill(Path(bandRect), with: .color(bandColor))

                // Band boundary lines
                for bx in [bandX0, bandX1] {
                    var edge = Path()
                    edge.move(to: CGPoint(x: bx, y: 0))
                    edge.addLine(to: CGPoint(x: bx, y: h))
                    context.stroke(
                        edge,
                        with: .color(filterLockEnabled ? .orange.opacity(0.55) : .cyan.opacity(0.35)),
                        style: StrokeStyle(lineWidth: 1, dash: [4, 3])
                    )
                }

                // Helper to draw a spectrum array normalized to its dynamic range
                func drawSpectrum(_ bins: [Float], stroke: Color, fill: Color?, lineWidth: CGFloat) {
                    guard bins.count > 1 else { return }
                    let maxDB = bins.max() ?? 0.0
                    let topDB = max(maxDB, -20.0)
                    let floorDB = topDB - 65.0
                    let dbRange = max(10.0, topDB - floorDB)

                    var curve = Path()
                    for i in 0..<bins.count {
                        let x = CGFloat(i) / CGFloat(bins.count - 1) * w
                        let normY = CGFloat(max(0.0, min(1.0, (bins[i] - floorDB) / dbRange)))
                        let y = h - normY * (h - 10) - 4
                        if i == 0 {
                            curve.move(to: CGPoint(x: x, y: y))
                        } else {
                            curve.addLine(to: CGPoint(x: x, y: y))
                        }
                    }

                    if let fillColor = fill {
                        var closed = curve
                        closed.addLine(to: CGPoint(x: w, y: h))
                        closed.addLine(to: CGPoint(x: 0, y: h))
                        closed.closeSubpath()
                        context.fill(
                            closed,
                            with: .linearGradient(
                                Gradient(colors: [fillColor.opacity(0.40), fillColor.opacity(0.02)]),
                                startPoint: CGPoint(x: 0, y: 0),
                                endPoint: CGPoint(x: 0, y: h)
                            )
                        )
                    }

                    context.stroke(curve, with: .color(stroke), lineWidth: lineWidth)
                }

                // 3. Live ambient spectrum (background)
                drawSpectrum(liveSpectrumDB, stroke: Color.cyan.opacity(0.45), fill: nil, lineWidth: 1.1)

                // 4. High-res strike spectrum (foreground)
                drawSpectrum(
                    strikeSpectrumDB,
                    stroke: Color(red: 0.25, green: 0.92, blue: 0.58),
                    fill: Color(red: 0.15, green: 0.85, blue: 0.48),
                    lineWidth: 1.8
                )

                // 5. Detected peak dots
                if !strikeSpectrumDB.isEmpty {
                    let maxDB = strikeSpectrumDB.max() ?? 0.0
                    let topDB = max(maxDB, -20.0)
                    let floorDB = topDB - 65.0
                    let dbRange = max(10.0, topDB - floorDB)

                    for peak in detectedPeaks where peak.frequency >= minFreq && peak.frequency <= maxFreq {
                        let px = xForFreq(peak.frequency)
                        let normY = CGFloat(max(0.0, min(1.0, (peak.magnitudeDB - floorDB) / dbRange)))
                        let py = h - normY * (h - 10) - 4
                        let dotRect = CGRect(x: px - 3, y: py - 3, width: 6, height: 6)
                        context.fill(Path(ellipseIn: dotRect), with: .color(.yellow.opacity(0.9)))
                    }
                }

                // 6. Locked / selected frequency vertical marker
                if let locked = lockedFrequency, locked >= minFreq && locked <= maxFreq {
                    let lx = xForFreq(locked)
                    var marker = Path()
                    marker.move(to: CGPoint(x: lx, y: 0))
                    marker.addLine(to: CGPoint(x: lx, y: h))
                    context.stroke(
                        marker,
                        with: .color(Color(red: 0.12, green: 0.95, blue: 0.50)),
                        lineWidth: 2.0
                    )
                }
            }
            .frame(height: 112)
            .background(Color(white: 0.08))
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(Color.white.opacity(0.12), lineWidth: 1)
            )

            // Frequency axis labels
            HStack {
                Text("30 Hz")
                Spacer()
                Text("150 Hz")
                Spacer()
                Text("300 Hz")
                Spacer()
                Text("450 Hz")
                Spacer()
                Text("600 Hz")
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.secondary)
            .padding(.horizontal, 4)
        }
    }
}
