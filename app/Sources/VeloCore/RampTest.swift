import Foundation

/// The result of a ramp test: FTP estimated from the best minute of a ride whose target rises
/// until the rider cannot hold it.
public struct RampTestResult: Equatable, Sendable {
    /// The share of the best minute taken as FTP, as is usual for this test.
    public static let share = 0.75
    /// The warm up and the first minute of the ramp say nothing yet.
    public static let firstTellingStep = 2

    /// The highest average power over 60 seconds, in watts.
    public var bestMinute: Int
    public var estimatedFTP: Int { Int((Double(bestMinute) * Self.share).rounded()) }

    /// From power readings one second apart, or `nil` for less than a minute of them.
    public init?(watts: [Int]) {
        let window = 60
        guard watts.count >= window else { return nil }
        var sum = watts[..<window].reduce(0, +)
        var best = sum
        for index in window..<watts.count {
            sum += watts[index] - watts[index - window]
            best = max(best, sum)
        }
        bestMinute = Int((Double(best) / Double(window)).rounded())
    }

    /// The FTP this test would give if the rider's best minute were at `watts`.
    public static func ftp(atRamp watts: Double) -> Int { Int((watts * share).rounded()) }
}
