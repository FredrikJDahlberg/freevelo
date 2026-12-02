public enum BuiltInWorkouts {
    public static let all: [Workout] = [
        trainerCheck, rampTest, powerCheck, connectionCheck, sweetSpot, vo2max, endurance,
        freeRide,
    ]

    /// Riding with no workout to follow: one step without a target, which lasts until the rider
    /// ends it. In ERG mode the app holds a power the rider chooses.
    public static let freeRide = Workout(id: "builtin.freeride", name: "Free Ride", steps: [
        WorkoutStep(
            name: "Free ride", duration: .open,
            note: "Adjust with ↑ and ↓. Press End to finish.")
    ])

    static let trainerCheck = Workout(id: "builtin.check", name: "Trainer Check (5 min)", steps: [
        step("Easy", 60, 50, .warmup),
        step("Steady", 60, 75, .active),
        step("Hard", 60, 95, .interval),
        step("Free ride", 60, nil, .active),
        step("Cool down", 60, 45, .cooldown),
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
                note: "Hold on as long as you can. When you cannot, stop pedaling and press End.",
                intensity: .interval)
        } + [
            WorkoutStep(
                name: "Cool down", duration: .time(300), power: .watts(100...100),
                intensity: .cooldown)
        ])

    /// For comparing the trainer's power with a power meter's, as set out in `TESTPLAN.md`.
    /// The targets are in watts, so that runs can be compared whatever the FTP.
    public static let powerCheck = Workout(id: "builtin.powercheck", name: "Power Check", steps: [
        check("Warm up", 10, 120, nil, "Middle gear: small chainring, middle sprocket.", .warmup),
        check("A 100", 3, 100, 90, "Middle gear."),
        check("A 150", 3, 150, 90, "Middle gear."),
        check("A 200", 3, 200, 90, "Middle gear."),
        check("A 230", 3, 230, 90, "Middle gear."),
        check("Easy", 2, 100, nil, "Middle gear.", .recovery),
        check("B slow flywheel", 3, 120, 90, "Small chainring, large sprocket."),
        check("B fast flywheel", 3, 120, 90, "Large chainring, small sprocket."),
        check("C 70 rpm", 2, 200, 70, "Middle gear."),
        check("C 90 rpm", 2, 200, 90, "Middle gear."),
        check("C 100 rpm", 2, 200, 100, "Middle gear."),
        check("D 0 %", 3, nil, 90, "Switch to Resistance and set 0 %. Middle gear."),
        check("D 2 %", 3, nil, 90, "Set resistance to 2 %. Same gear."),
        check("D 5 %", 3, nil, 90, "Set resistance to 5 %. Same gear."),
    ])

    /// Walks through the trainer checks listed in `ISSUES.md`: ERG, resistance mode, auto-pause,
    /// reconnection, Bluetooth off and on, another app taking control, and release on quit.
    /// Steps that need the rider to do something last until Next is pressed.
    public static let connectionCheck = Workout(
        id: "builtin.connectioncheck", name: "Connection Check",
        steps: [
            guided("Warm up", .time(180), 100,
                   "Check that power and cadence show. Note it if cadence does not.", .warmup),
            guided("ERG up", .time(60), 180, "The resistance should rise. Keep your cadence steady."),
            guided("ERG down", .time(60), 120, "The resistance should drop."),
            guided("Resistance mode", .open, nil,
                   "Switch to Resistance; shift gears and use ↑ and ↓. Back to ERG, then press Next."),
            guided("Auto-pause", .open, 120,
                   "Stop pedaling: it should pause after 3 s. Pedal: it should go on after 2 s. "
                       + "Then press Next."),
            guided("Unplug the trainer", .open, 120,
                   "Unplug the trainer's power, wait 10 s, plug it in. The ride should pause, then "
                       + "go on when you pedal. Then press Next."),
            guided("Mac Bluetooth off and on", .open, 120,
                   "Turn the Mac's Bluetooth off, then on. The trainer should reconnect; pedal to "
                       + "go on. Then press Next."),
            guided("Disconnect", .open, 120,
                   "In Devices, disconnect and at once reconnect the trainer, then the strap. "
                       + "Then press Next."),
            guided("Another app", .open, 120,
                   "Optional: connect the Tacx app; a warning should show. Close it: ERG should "
                       + "work within 5 s. Then press Next."),
            guided("Quit", .time(180), 180,
                   "Quit with ⌘Q and save: the resistance should drop. On reopening, the trainer "
                       + "should connect by itself.", .cooldown),
        ])

    /// A step whose note tells the rider what to do and what should happen.
    private static func guided(
        _ name: String, _ duration: StepDuration, _ watts: Double?, _ note: String,
        _ intensity: Intensity = .active
    ) -> WorkoutStep {
        WorkoutStep(
            name: name, duration: duration, power: watts.map { .watts($0...$0) }, note: note,
            intensity: intensity)
    }

    /// A step of the power check, with a cadence to hold within 5 rpm.
    private static func check(
        _ name: String, _ minutes: Double, _ watts: Double?, _ cadence: Int?, _ note: String,
        _ intensity: Intensity = .active
    ) -> WorkoutStep {
        WorkoutStep(
            name: name, duration: .time(minutes * 60), power: watts.map { .watts($0...$0) },
            cadence: cadence.map { ($0 - 5)...($0 + 5) }, note: note, intensity: intensity)
    }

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
