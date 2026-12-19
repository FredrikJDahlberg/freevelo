public enum BuiltInWorkouts {
    public static let all: [Workout] = [sweetSpot, vo2max, endurance, rampTest, ftpTest, freeRide]

    /// Riding with no workout to follow: one step without a target, which lasts until the rider
    /// ends it. In ERG mode the app holds a power the rider chooses.
    public static let freeRide = Workout(id: "builtin.freeride", name: "Free Ride", steps: [
        WorkoutStep(
            name: "Free ride", duration: .open,
            note: "Adjust with ↑ and ↓. Press End to finish.")
    ])

    /// Targets in watts, so that the test does not depend on the FTP it is there to find.
    public static let rampTest = Workout(
        id: "builtin.ramptest", name: "Ramp Test",
        steps: [
            WorkoutStep(
                name: "Warm up", duration: .time(300), power: .watts(100...100),
                note: "After this the target rises by 20 W every minute.", intensity: .warmup)
        ] + stride(from: 120.0, through: 500, by: 20).enumerated().map { index, watts in
            WorkoutStep(
                name: "Ramp \(index + 1)", duration: .time(60), power: .watts(watts...watts),
                note: "Hold on as long as you can. When you cannot, stop pedaling: the test ends by itself.",
                intensity: .interval)
        } + [
            WorkoutStep(
                name: "Cool down", duration: .time(300), power: .watts(100...100),
                intensity: .cooldown)
        ])

    /// A 20 minute test of FTP. The effort has no target, so that the trainer stays a flat road
    /// and the rider paces it; `FTPTestResult` takes 95 % of its average.
    public static let ftpTest = Workout(id: "builtin.ftptest", name: "FTP Test", steps: [
        step("Warm up", 600, 55, .warmup),
        step("Primer", 60, 90, .warmup),
        step("Easy", 120, 50, .recovery),
        step("Primer", 60, 90, .warmup),
        step("Easy", 300, 50, .recovery),
        WorkoutStep(
            name: "FTP test", duration: .time(1200),
            note: "Ride as hard as you can, evenly: pace it so you can still push at the end. "
                + "Choose your own gear.",
            intensity: .interval),
        step("Cool down", 600, 45, .cooldown),
    ])

    static let sweetSpot = Workout(
        id: "builtin.sweetspot", name: "Sweet Spot 3 × 10",
        blocks: warmUp.map(WorkoutBlock.step) + [
            repeated(3, [step("Sweet spot", 600, 90, .interval), step("Recover", 300, 55, .recovery)]),
            .step(step("Cool down", 300, 45, .cooldown)),
        ])

    static let vo2max = Workout(
        id: "builtin.vo2max", name: "VO2max 5 × 3",
        blocks: warmUp.map(WorkoutBlock.step) + [
            repeated(5, [step("VO2max", 180, 115, .interval), step("Recover", 180, 50, .recovery)]),
            .step(step("Cool down", 420, 45, .cooldown)),
        ])

    static let endurance = Workout(id: "builtin.endurance", name: "Endurance 45", steps: [
        step("Warm up", 300, 55, .warmup),
        step("Endurance", 900, 65, .active),
        step("Tempo", 600, 78, .active),
        step("Endurance", 600, 65, .active),
        step("Cool down", 300, 45, .cooldown),
    ])

    private static let warmUp = [
        step("Warm up", 180, 45, .warmup),
        step("Warm up", 180, 55, .warmup),
        step("Warm up", 180, 65, .warmup),
        step("Primer", 60, 85, .warmup),
        step("Easy", 120, 55, .recovery),
    ]

    private static func step(
        _ name: String, _ seconds: Double, _ percent: Double?, _ intensity: Intensity
    ) -> WorkoutStep {
        WorkoutStep(
            name: name, duration: .time(seconds),
            power: percent.map { .percentFTP($0...$0) }, intensity: intensity)
    }

    private static func repeated(_ times: Int, _ steps: [WorkoutStep]) -> WorkoutBlock {
        .repeating(times: times, steps.map(WorkoutBlock.step))
    }
}
