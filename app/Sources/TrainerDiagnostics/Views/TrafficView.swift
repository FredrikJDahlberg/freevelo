import DiagnosticsCore
import SwiftUI

/// Everything that passes between the app and the trainer, as in the log file.
struct TrafficView: View {
    let session: DiagnosticSession

    @State private var showsPackets = false
    @State private var isFollowing = true
    @State private var filter = ""

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text("Traffic").font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                TextField("Filter", text: $filter).frame(width: 160)
                Toggle("Data Packets", isOn: $showsPackets)
                    .help("Show power, cadence and signal readings too")
                Toggle("Follow", isOn: $isFollowing).help("Scroll to the newest line")
                Button("Clear") { session.clearTraffic() }
                    .help("Empties this list; the log file keeps everything")
            }
            .controlSize(.small)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            Divider()
            lines
        }
        .background(Color.black.opacity(0.25))
    }

    private var lines: some View {
        let entries = entries
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(entries) { TrafficLine(entry: $0) }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
            }
            .onChange(of: entries.last?.id, initial: true) { _, last in
                if isFollowing, let last { proxy.scrollTo(last, anchor: .bottom) }
            }
            .onChange(of: isFollowing) {
                if isFollowing, let last = entries.last?.id { proxy.scrollTo(last, anchor: .bottom) }
            }
        }
    }

    private var entries: [TrafficEntry] {
        // Both lists are in the order of their numbers.
        var entries = session.traffic
        if showsPackets { entries = (entries + session.packets).sorted { $0.id < $1.id } }
        guard !filter.isEmpty else { return entries }
        return entries.filter { $0.line.localizedCaseInsensitiveContains(filter) }
    }
}

private struct TrafficLine: View {
    let entry: TrafficEntry

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(entry.time.formatted(
                Date.VerbatimFormatStyle(
                    format: "\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits):\(second: .twoDigits).\(secondFraction: .fractional(3))",
                    timeZone: .current, calendar: .current)))
                .foregroundStyle(.tertiary)
            Text(entry.line).foregroundStyle(color).textSelection(.enabled)
        }
        .font(.caption.monospaced())
    }

    private var color: Color {
        switch entry.kind {
        case .sent: .cyan
        case .received: .green
        case .data: .secondary
        case .event: .primary
        case .problem: .orange
        }
    }
}
