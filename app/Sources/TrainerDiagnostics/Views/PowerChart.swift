import Charts
import DiagnosticsCore
import SwiftUI

/// The power of the last two minutes, with the targets the trainer accepted.
struct PowerChart: View {
    let session: DiagnosticSession

    private static let span: TimeInterval = 120
    private static let powerColor = Color(red: 0x33 / 255, green: 0x8C / 255, blue: 0xED / 255)
    private static let targetColor = Color(white: 0.75)
    /// Data this far apart is drawn with a break.
    private static let gap: TimeInterval = 3

    private struct Point: Identifiable {
        let id: Int
        let x: TimeInterval
        let sample: Sample
        /// Counts the breaks before this point.
        let run: Int
    }

    private struct Target: Identifiable {
        let id: Int
        let from: TimeInterval
        let to: TimeInterval
        let watts: Int
    }

    @State private var hovered: TimeInterval?

    var body: some View {
        // Drawn by the clock rather than by the data, so that silence shows as a gap.
        TimelineView(.periodic(from: .now, by: 0.5)) { _ in
            chart(now: session.now)
        }
    }

    private func chart(now: TimeInterval) -> some View {
        let points = points(now: now)
        let targets = targets(now: now)
        let top = max(150, (points.map(\.sample.power) + targets.map { Double($0.watts) }).max() ?? 0)
        let hit = hovered.flatMap { x in points.min { abs($0.x - x) < abs($1.x - x) } }

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 14) {
                key("Power", Self.powerColor, dash: [])
                key("Target", Self.targetColor, dash: [4, 3])
                Spacer()
                if let hit {
                    Text("\(Self.label(hit.x)): \(Int(hit.sample.power.rounded())) W"
                        + (hit.sample.cadence.map { ", \(Int($0.rounded())) rpm" } ?? ""))
                        .monospacedDigit()
                }
            }
            .font(.caption)
            Chart {
                ForEach(targets) { target in
                    ForEach([target.from, target.to], id: \.self) { x in
                        LineMark(x: .value("Time", x), y: .value("Power", target.watts),
                                 series: .value("Line", "target \(target.id)"))
                    }
                    .foregroundStyle(Self.targetColor)
                    .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                }
                ForEach(points) { point in
                    LineMark(x: .value("Time", point.x), y: .value("Power", point.sample.power),
                             series: .value("Line", "power \(point.run)"))
                }
                .foregroundStyle(Self.powerColor)
                .lineStyle(StrokeStyle(lineWidth: 2, lineJoin: .round))
                if let hit {
                    RuleMark(x: .value("Time", hit.x)).foregroundStyle(.secondary)
                        .lineStyle(StrokeStyle(lineWidth: 1))
                    PointMark(x: .value("Time", hit.x), y: .value("Power", hit.sample.power))
                        .foregroundStyle(Self.powerColor)
                }
            }
            .chartXScale(domain: -Self.span...0)
            .chartYScale(domain: 0...(top * 1.15))
            .chartXAxis {
                AxisMarks(values: Array(stride(from: -Self.span, through: 0, by: 30))) { value in
                    let x = value.as(Double.self) ?? 0
                    // The label at the right edge would not fit centered on it.
                    AxisValueLabel(anchor: x == 0 ? .topTrailing : .top, collisionResolution: .disabled) {
                        Text(Self.label(x))
                    }
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                    AxisGridLine().foregroundStyle(.white.opacity(0.1))
                    AxisValueLabel { Text("\(value.as(Int.self) ?? 0) W") }
                }
            }
            .chartOverlay { proxy in
                GeometryReader { geometry in
                    Rectangle().fill(.clear).contentShape(Rectangle())
                        .onContinuousHover { phase in
                            guard case .active(let location) = phase, let frame = proxy.plotFrame else {
                                hovered = nil
                                return
                            }
                            hovered = proxy.value(atX: location.x - geometry[frame].minX)
                        }
                }
            }
            .overlay {
                if points.isEmpty { Text("No power readings").foregroundStyle(.secondary) }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Power over the last two minutes")
        .accessibilityValue(spoken(points, targets))
    }

    private func key(_ name: String, _ color: Color, dash: [CGFloat]) -> some View {
        HStack(spacing: 5) {
            Path { path in
                path.move(to: CGPoint(x: 0, y: 5))
                path.addLine(to: CGPoint(x: 18, y: 5))
            }
            .stroke(color, style: StrokeStyle(lineWidth: 2, dash: dash))
            .frame(width: 18, height: 10)
            Text(name).foregroundStyle(.secondary)
        }
    }

    private static func label(_ x: TimeInterval) -> String {
        let seconds = Int((-x).rounded())
        return seconds == 0 ? "now" : String(format: "−%d:%02d", seconds / 60, seconds % 60)
    }

    private func points(now: TimeInterval) -> [Point] {
        var points: [Point] = []
        var run = 0
        var last: TimeInterval?
        let samples = session.samples
        // Found from the end, as the older ones are not shown.
        let start = samples.lastIndex { $0.time < now - Self.span }.map { $0 + 1 } ?? 0
        for (index, sample) in samples[start...].enumerated() {
            if let last, sample.time - last > Self.gap { run += 1 }
            last = sample.time
            points.append(Point(id: index, x: min(sample.time - now, 0), sample: sample, run: run))
        }
        return points
    }

    private func targets(now: TimeInterval) -> [Target] {
        let changes = session.targets
        // After a lost connection no target holds any longer.
        let end = session.link == .ready ? now : session.samples.last?.time ?? now
        return changes.indices.compactMap { index in
            guard let watts = changes[index].watts else { return nil }
            let to = (index + 1 < changes.count ? changes[index + 1].time : end) - now
            let from = max(changes[index].time - now, -Self.span)
            guard to > from else { return nil }
            return Target(id: index, from: from, to: to, watts: watts)
        }
    }

    private func spoken(_ points: [Point], _ targets: [Target]) -> String {
        guard let last = points.last else { return "No readings" }
        let powers = points.map(\.sample.power)
        let target = targets.last.map { ", last target \($0.watts) watts" } ?? ""
        return "Now \(Int(last.sample.power)) watts, between \(Int(powers.min() ?? 0)) and "
            + "\(Int(powers.max() ?? 0)) watts\(target)"
    }
}
