import SwiftUI
import VeloCore

enum ZoneStyle {
    private static let colours: [Color] = [
        Color(red: 0.55, green: 0.60, blue: 0.68),  // 1 recovery
        Color(red: 0.22, green: 0.60, blue: 0.95),  // 2 endurance
        Color(red: 0.20, green: 0.78, blue: 0.50),  // 3 tempo
        Color(red: 0.98, green: 0.80, blue: 0.20),  // 4 threshold
        Color(red: 0.98, green: 0.55, blue: 0.20),  // 5 VO2max
        Color(red: 0.94, green: 0.30, blue: 0.35),  // 6 anaerobic
        Color(red: 0.68, green: 0.42, blue: 0.95),  // 7 neuromuscular
    ]

    static func colour(watts: Double, profile: PowerProfile) -> Color {
        colour(zone: profile.zone(watts: watts))
    }

    static func colour(zone: Int) -> Color {
        colours[min(max(zone, 1), 7) - 1]
    }
}

enum Format {
    /// How the trainer reads against the reference, such as "reads 5.3 % lower".
    static func difference(_ conversion: PowerConversion) -> String {
        let percent = conversion.trainerPercent
        let size = abs(percent).formatted(
            .number.precision(.fractionLength(1)).locale(Locale(identifier: "en_US")))
        return "reads \(size) % \(percent < 0 ? "lower" : "higher")"
    }

    /// `m:ss`, or `h:mm:ss` from an hour up.
    static func clock(_ seconds: TimeInterval) -> String {
        let total = Int(max(seconds, 0))
        let (h, m, s) = (total / 3600, total / 60 % 60, total % 60)
        return h > 0
            ? String(format: "%d:%02d:%02d", h, m, s)
            : String(format: "%d:%02d", m, s)
    }

    static func minutes(_ seconds: TimeInterval) -> String {
        "\(Int((seconds / 60).rounded())) min"
    }

    static func distance(_ metres: Double) -> String {
        metres < 1000
            ? "\(Int(metres.rounded())) m"
            : String(format: "%.2f km", metres / 1000)
    }

    static func duration(_ duration: StepDuration) -> String {
        switch duration {
        case .time(let seconds): clock(seconds)
        case .distance(let metres): distance(metres)
        case .open: "Open"
        }
    }

    static func target(_ range: ClosedRange<Double>) -> String {
        let (low, high) = (Int(range.lowerBound.rounded()), Int(range.upperBound.rounded()))
        return low == high ? "\(low) W" : "\(low)–\(high) W"
    }
}

struct Panel: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(14)
            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14))
    }
}

extension View {
    func panel() -> some View { modifier(Panel()) }
}

/// A large rounded button, easy to hit in the middle of an effort.
struct BigButtonStyle: ButtonStyle {
    /// The fill when not pressed.
    var fill: Color = .white.opacity(0.12)
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.title2.weight(.semibold))
            .padding(.horizontal, 18)
            .frame(minWidth: 64, minHeight: 52)
            .background(
                fill.opacity(configuration.isPressed ? 0.6 : 1),
                in: RoundedRectangle(cornerRadius: 12))
            .contentShape(RoundedRectangle(cornerRadius: 12))
            .opacity(isEnabled ? 1 : 0.4)
    }
}
