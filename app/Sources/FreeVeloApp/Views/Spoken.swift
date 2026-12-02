import Foundation
import VeloCore

/// Values in words, for VoiceOver, which would read "0:45" and "W" badly.
enum Spoken {
    /// The app is in English, whatever the system's language.
    private static let locale = Locale(identifier: "en_US")

    static func time(_ seconds: TimeInterval) -> String {
        Duration.seconds(Int(max(seconds, 0))).formatted(
            .units(allowed: [.hours, .minutes, .seconds], width: .wide).locale(locale))
    }

    static func distance(_ metres: Double) -> String {
        metres < 1000
            ? "\(Int(metres.rounded())) metres"
            : "\((metres / 1000).formatted(.number.precision(.fractionLength(2)).locale(locale))) "
                + "kilometres"
    }

    static func duration(_ duration: StepDuration) -> String {
        switch duration {
        case .time(let seconds): time(seconds)
        case .distance(let metres): distance(metres)
        case .open: "until Next is pressed"
        }
    }

    static func watts(_ range: ClosedRange<Double>) -> String {
        let (low, high) = (Int(range.lowerBound.rounded()), Int(range.upperBound.rounded()))
        return low == high ? "\(low) watts" : "\(low) to \(high) watts"
    }

    static func status(_ status: TargetStatus) -> String {
        switch status {
        case .below: "below target"
        case .onTarget: "on target"
        case .above: "above target"
        }
    }
}
