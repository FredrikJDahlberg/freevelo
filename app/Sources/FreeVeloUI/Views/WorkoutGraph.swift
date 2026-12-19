import SwiftUI
import VeloCore

/// The workout as blocks of power over time, coloured by zone. During a ride it also shows
/// progress and the power actually ridden.
struct WorkoutGraph: View {
    let workout: Workout
    let profile: PowerProfile
    var intensity = 100
    /// Position on the estimated timeline, or `nil` outside a ride.
    var position: TimeInterval?
    var trace: [AppModel.Sample] = []
    /// The ramp test's result so far, which sets its FTP line once there is one.
    var rampResult: RampTestResult?
    var showsFTP = false
    /// The meter whose watts FTP is in, named beside it.
    var ftpMeter: PowerMeter = .trainer
    /// Draws a workout with many short steps wider than the view, and moves along with `position`.
    var scrolls = false
    /// Each step's length when lap-button steps have run past their estimates.
    var stepLengths: [TimeInterval]?

    var body: some View {
        Group {
            if scrolls {
                GeometryReader { geometry in scrollingGraph(geometry.size) }
            } else {
                graph()
            }
        }
        // A drawing says nothing to VoiceOver by itself.
        .accessibilityElement()
        .accessibilityLabel("Workout graph")
        .accessibilityValue(summary)
        .accessibilityAddTraits(.isImage)
    }

    @ViewBuilder
    private func scrollingGraph(_ size: CGSize) -> some View {
        // Past its estimate (an open last step) the scale stays and the graph grows.
        let layout = GraphScroll(
            stepSeconds: workout.steps.map(\.estimatedSeconds), viewWidth: size.width)
            .extended(estimate: workout.estimatedSeconds, to: length)
        if layout.scrolls {
            let cursor = (position ?? 0) / max(length, 1) * layout.contentWidth
            let offset = layout.offset(cursor: cursor)
            // Only the ride moves the graph, so this is no scroll view.
            graph(labelsFTP: false)
                .frame(width: layout.contentWidth, height: size.height)
                .offset(x: -offset)
                .animation(.easeInOut, value: offset)
                .frame(width: size.width, alignment: .leading)
                .clipped()
                // Outside the moving graph, so that it stays in sight.
                .overlay {
                    if showsFTP { ftpLabel }
                }
        } else {
            graph()
        }
    }

    private var ftpLabel: some View {
        Canvas { context, size in
            drawFTPLabel(
                &context, width: size.width,
                y: size.height * (1 - Double(ftp) / top))
        }
        .allowsHitTesting(false)
    }

    /// The ramp and FTP tests are about this line, so they show it larger.
    private var isFTPTest: Bool {
        workout.id == BuiltInWorkouts.rampTest.id || FTPTestResult.effort(in: workout) != nil
    }

    private func drawFTPLabel(_ context: inout GraphicsContext, width: Double, y: Double) {
        context.draw(
            Text("FTP \(ftp) W · \(ftpMeter.name)").font(isFTPTest ? .title3 : .caption)
                .foregroundStyle(.white.opacity(isFTPTest ? 0.85 : 0.6)),
            at: CGPoint(x: width - 4, y: y - 4), anchor: .bottomTrailing)
    }

    /// Each step's target in watts, with intensity applied.
    private var targets: [Double?] {
        let scale = Double(intensity) / 100
        return workout.steps.map { step in
            step.power.map { power in
                let range = power.wattRange(profile)
                return (range.lowerBound + range.upperBound) / 2 * scale
            }
        }
    }

    private static let rampTestStart = 75

    /// The FTP the line shows: the rider's, or in the ramp test the estimate so far, as in the
    /// final result, from the first minute of riding, and 75 W before that.
    private var ftp: Int {
        if FTPTestResult.effort(in: workout) != nil {
            // Calculated from the start of the effort; the set FTP before that.
            let estimate = FTPTestResult.estimate(
                in: workout, samples: trace.map { ($0.position, $0.watts) })
            return estimate?.estimatedFTP ?? profile.ftp
        }
        guard workout.id == BuiltInWorkouts.rampTest.id else { return profile.ftp }
        // From the first minute of riding; the result itself waits for the ramps.
        let estimate = rampResult ?? RampTestResult(watts: trace.map(\.watts))
        return estimate?.estimatedFTP ?? Self.rampTestStart
    }

    /// The power at the top of the graph.
    private var top: Double {
        // A high percentile of the ride keeps one sprint from flattening the graph.
        let ridden = trace.map(\.watts).sorted()
        let peak = ridden.isEmpty ? 0 : Double(ridden[Int(Double(ridden.count - 1) * 0.98)])
        return max((targets.compactMap { $0 }.max() ?? 0) * 1.15, peak * 1.05,
                   Double(profile.ftp) * 1.25)
    }

    private func graph(labelsFTP: Bool = true) -> some View {
        Canvas { context, size in
            let total = max(length, 1)
            let targets = targets
            let top = top

            func x(_ seconds: TimeInterval) -> Double { seconds / total * size.width }
            func y(_ watts: Double) -> Double { size.height * (1 - min(watts / top, 1)) }

            var start: TimeInterval = 0
            for (index, (step, target)) in zip(workout.steps, targets).enumerated() {
                let end = start + (stepLengths?[index] ?? step.estimatedSeconds)
                // Steps without a power target are drawn as low grey blocks.
                let watts = target ?? Double(profile.ftp) * 0.4
                let colour = target.map { ZoneStyle.colour(watts: $0, profile: profile) } ?? .gray
                // A narrow block keeps its whole width.
                let gap = x(end) - x(start) > 4 ? 1.0 : 0
                let block = CGRect(
                    x: x(start), y: y(watts),
                    width: max(x(end) - x(start) - gap, 0.5), height: size.height - y(watts))
                let done = position.map { end <= $0 } ?? false
                context.fill(
                    Path(roundedRect: block, cornerRadius: 2),
                    with: .color(colour.opacity(target == nil ? 0.35 : done ? 0.4 : 0.85)))
                start = end
            }

            if showsFTP {
                var line = Path()
                line.move(to: CGPoint(x: 0, y: y(Double(ftp))))
                line.addLine(to: CGPoint(x: size.width, y: y(Double(ftp))))
                context.stroke(
                    line, with: .color(.white.opacity(0.35)),
                    style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                if labelsFTP {
                    drawFTPLabel(&context, width: size.width, y: y(Double(ftp)))
                }
            }

            if trace.count > 1 {
                var path = Path()
                var previous = -TimeInterval.infinity
                for (position, watts) in Self.smoothed(trace) {
                    let sample = (position: position, watts: watts)
                    let point = CGPoint(x: x(sample.position), y: y(sample.watts))
                    // A skipped part of the workout leaves a gap in the line.
                    if sample.position - previous > 5 {
                        path.move(to: point)
                    } else {
                        path.addLine(to: point)
                    }
                    previous = sample.position
                }
                context.stroke(path, with: .color(.white), lineWidth: 1.5)
            }

            if let position {
                let cursor = CGRect(x: x(position) - 1, y: 0, width: 2, height: size.height)
                context.fill(Path(cursor), with: .color(.white))
            }
        }
    }

    /// The power drawn is the average of the last 3 s, so the line shows the level held and not
    /// each reading. Only the drawing is smoothed; the ride keeps what was measured.
    static let smoothingSeconds: TimeInterval = 3

    static func smoothed(_ trace: [AppModel.Sample]) -> [(TimeInterval, Double)] {
        var result: [(TimeInterval, Double)] = []
        result.reserveCapacity(trace.count)
        var first = 0
        var sum = 0.0
        for (index, sample) in trace.enumerated() {
            sum += Double(sample.watts)
            // A jump in position (a skipped part) starts the average afresh.
            if index > 0, sample.position - trace[index - 1].position > 5 {
                first = index
                sum = Double(sample.watts)
            }
            while trace[first].position <= sample.position - smoothingSeconds {
                sum -= Double(trace[first].watts)
                first += 1
            }
            result.append((sample.position, sum / Double(index - first + 1)))
        }
        return result
    }

    /// The time the graph spans: the workout's estimate, or the ride once it has gone past it.
    private var length: TimeInterval { max(stepLengths?.reduce(0, +) ?? workout.estimatedSeconds, position ?? 0) }

    /// The graph in words: its length, its range of targets and how far the ride has come.
    private var summary: String {
        let count = workout.steps.count
        var parts = [
            "\(count) \(count == 1 ? "step" : "steps")",
            (workout.hasExactDuration ? "" : "about ") + Spoken.time(length),
        ]
        let targets = targets.compactMap { $0 }
        if let low = targets.min(), let high = targets.max() {
            parts.append("targets \(Spoken.watts(low...high))")
        } else {
            parts.append("no power targets")
        }
        if showsFTP { parts.append("FTP \(ftp) \(ftpMeter.name) watts") }
        if let position { parts.append("\(Spoken.time(position)) in") }
        return parts.joined(separator: ", ")
    }
}
