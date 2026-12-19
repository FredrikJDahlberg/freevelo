import Foundation

/// The result of a 20 minute FTP test: FTP estimated from the average power of the all-out
/// effort, which is a little above what the rider could hold for an hour.
public struct FTPTestResult: Equatable, Sendable {
    /// The share of the effort's average taken as FTP, as is usual for this test.
    public static let share = 0.95
    /// Less of the effort than this says too little to estimate from.
    public static let shortestEffort = 60

    /// The average power over the effort so far, in watts.
    public var averagePower: Int
    public var estimatedFTP: Int { Self.ftp(averagePower: Double(averagePower)) }

    /// From power readings one second apart, or `nil` for too few of them.
    public init?(watts: [Int]) {
        guard watts.count >= Self.shortestEffort else { return nil }
        averagePower = Int((Double(watts.reduce(0, +)) / Double(watts.count)).rounded())
    }

    public static func ftp(averagePower: Double) -> Int { Int((averagePower * share).rounded()) }

    /// The test's effort in `workout`: its step index and the ride positions where it starts and
    /// ends. `nil` for any other workout.
    public static func effort(in workout: Workout) -> (index: Int, start: TimeInterval, end: TimeInterval)? {
        guard workout.id == BuiltInWorkouts.ftpTest.id,
              let index = workout.steps.firstIndex(where: { $0.intensity == .interval })
        else { return nil }
        let start = workout.steps[..<index].reduce(0) { $0 + $1.estimatedSeconds }
        return (index, start, start + workout.steps[index].estimatedSeconds)
    }

    /// The estimate from the ride so far: `samples` are ride positions with power readings.
    /// Nothing counts before the effort starts, so the warm up does not count.
    public static func estimate(
        in workout: Workout, samples: [(position: TimeInterval, watts: Int)]
    ) -> FTPTestResult? {
        guard let effort = effort(in: workout) else { return nil }
        return FTPTestResult(
            watts: samples.filter { $0.position > effort.start && $0.position <= effort.end }
                .map(\.watts))
    }
}
