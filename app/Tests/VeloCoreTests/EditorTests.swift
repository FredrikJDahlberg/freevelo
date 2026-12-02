import Foundation
import Testing
@testable import VeloCore

private func roundTrip(_ workout: Workout) throws -> Workout {
    try FITWorkoutDecoder.decode(
        FITWorkoutEncoder.encode(workout), id: workout.id, fallbackName: "fallback")
}

private func step(
    _ name: String, power: PowerTarget? = nil, heartRate: HeartRateTarget? = nil
) -> WorkoutBlock {
    .step(WorkoutStep(name: name, duration: .time(30), power: power, heartRate: heartRate))
}

@Suite struct FITWorkoutEncoderTests {
    @Test(arguments: BuiltInWorkouts.all)
    func builtInWorkoutsSurviveARoundTrip(workout: Workout) throws {
        #expect(try roundTrip(workout) == workout)
    }

    @Test func keepsEveryKindOfTargetAndDuration() throws {
        let steps = [
            WorkoutStep(name: "zone", duration: .time(90), power: .zone(6), intensity: .interval),
            WorkoutStep(
                name: "watts", duration: .distance(2500), power: .watts(200...220),
                cadence: 85...95, intensity: .warmup),
            WorkoutStep(
                name: "percent", duration: .open, power: .percentFTP(88...94),
                heartRate: .zone(3), note: "Håll jämnt", intensity: .rest),
            WorkoutStep(
                name: "bpm", duration: .time(1), cadence: 90...90, heartRate: .bpm(130...145),
                intensity: .recovery),
            WorkoutStep(
                name: "max", duration: .time(60), heartRate: .percentMax(60...70),
                intensity: .cooldown),
            WorkoutStep(name: "cadence", duration: .time(60), cadence: 100...110, intensity: .other),
            WorkoutStep(name: "free", duration: .time(60), intensity: .active),
        ]
        let workout = Workout(id: "x", name: "Everything", steps: steps)
        #expect(try roundTrip(workout) == workout)
    }

    @Test func keepsNestedRepeats() throws {
        let workout = Workout(id: "x", name: "Nested", blocks: [
            step("a"),
            .repeating(times: 3, [
                .repeating(times: 10, [step("b", power: .zone(6)), step("c", power: .zone(1))]),
                step("d"),
            ]),
            .repeating(times: 1, [step("e")]),
        ])
        let decoded = try roundTrip(workout)
        #expect(decoded == workout)
        #expect(decoded.steps.count == 1 + 3 * 21 + 1)
    }

    @Test func shortensLongTextOnACharacterBoundary() throws {
        let long = String(repeating: "å", count: 200)
        let workout = Workout(id: "x", name: long, steps: [
            WorkoutStep(name: long, duration: .time(1), note: long)
        ])
        let decoded = try roundTrip(workout)
        #expect(decoded.name == String(repeating: "å", count: 23))
        #expect(decoded.steps[0].name == String(repeating: "å", count: 23))
        #expect(decoded.steps[0].note == String(repeating: "å", count: 99))
    }

    @Test func theSampleWorkoutSurvivesARoundTrip() throws {
        let sample = URL(filePath: #filePath)
            .deletingLastPathComponent().appending(path: "../../Samples/30-15-zone6.fit")
        let workout = try FITWorkoutDecoder.decode(
            Data(contentsOf: sample.standardized), id: "s", fallbackName: "s")
        #expect(workout.blocks.count == 3)  // warm up, the repeated block, cool down
        #expect(workout.steps.count == 65)
        #expect(!workout.hasUnsupportedFeatures)
        #expect(try roundTrip(workout) == workout)
    }
}

@Suite struct WorkoutDraftTests {
    private func names(_ draft: WorkoutDraft) -> [String] {
        draft.blocks.flatMap(\.block.expanded).map(\.name)
    }

    /// a, 2 × (b, c), d
    private func draft() -> WorkoutDraft {
        WorkoutDraft(Workout(id: "x", name: "Draft", blocks: [
            step("a"), .repeating(times: 2, [step("b"), step("c")]), step("d"),
        ]))
    }

    @Test func aNewWorkoutIsReadyToSave() {
        let draft = WorkoutDraft()
        #expect(draft.problems.isEmpty)
        #expect(draft.workout(id: "n")?.steps.count == 3)
    }

    @Test func addsRemovesAndDuplicates() {
        var draft = draft()
        let repeatBlock = draft.blocks[1].id
        draft.addStep(to: repeatBlock)
        #expect(names(draft) == ["a", "b", "c", "Work", "b", "c", "Work", "d"])
        draft.remove(draft.blocks[1].children[2].id)
        draft.duplicate(repeatBlock)
        #expect(names(draft) == ["a", "b", "c", "b", "c", "b", "c", "b", "c", "d"])
        #expect(Set(draft.blocks.map(\.id)).count == 4)
        #expect(draft.blocks[1].children[0].id != draft.blocks[2].children[0].id)
        draft.addRepeat()
        #expect(draft.blocks.last?.children.count == 2)
    }

    @Test func movesAmongSiblingsAndBetweenLevels() {
        var draft = draft()
        let (a, repeatBlock, d) = (draft.blocks[0].id, draft.blocks[1].id, draft.blocks[2].id)
        let b = draft.blocks[1].children[0].id

        draft.move(a, by: -1)  // already first
        draft.move(d, by: -1)
        #expect(names(draft) == ["a", "d", "b", "c", "b", "c"])
        draft.move(d, toEndOf: repeatBlock)
        #expect(names(draft) == ["a", "b", "c", "d", "b", "c", "d"])
        draft.move(b, before: a)
        #expect(names(draft) == ["b", "a", "c", "d", "c", "d"])
        draft.move(a, before: draft.blocks[2].children[0].id)
        #expect(names(draft) == ["b", "a", "c", "d", "a", "c", "d"])
        draft.move(b, toEndOf: nil)
        #expect(names(draft) == ["a", "c", "d", "a", "c", "d", "b"])
    }

    @Test func aBlockCannotBeMovedIntoItself() {
        var draft = draft()
        let original = draft
        let repeatBlock = draft.blocks[1].id
        draft.move(repeatBlock, toEndOf: repeatBlock)
        draft.move(repeatBlock, before: draft.blocks[1].children[0].id)
        draft.move(repeatBlock, before: repeatBlock)
        draft.move(draft.blocks[0].id, toEndOf: draft.blocks[2].id)  // a step is not a container
        draft.move(UUID(), before: repeatBlock)
        #expect(draft == original)
    }

    @Test func editsStepsAndRepeatCounts() {
        var draft = draft()
        let b = draft.blocks[1].children[0].id
        draft.setStep(b, to: WorkoutStep(name: "B", duration: .time(5)))
        draft.setRepeatCount(draft.blocks[1].id, to: 500)
        #expect(draft.stepCount == 2 + 99 * 2)
        draft.setRepeatCount(draft.blocks[1].id, to: 0)
        #expect(names(draft) == ["a", "B", "c", "d"])
    }

    @Test func reportsWhatPreventsSaving() {
        var draft = draft()
        draft.name = "  "
        draft.setStep(draft.blocks[0].id, to: WorkoutStep(name: "a", duration: .time(0)))
        for child in draft.blocks[1].children { draft.remove(child.id) }
        #expect(draft.problems.count == 3)

        var huge = WorkoutDraft()
        var inner = huge.addRepeat()
        for _ in 0..<4 {
            let outer = huge.addRepeat()
            huge.setRepeatCount(outer, to: 99)
            huge.move(inner, toEndOf: outer)
            inner = outer
        }
        #expect(huge.stepCount == Workout.maximumSteps + 1)
        #expect(huge.workout(id: "h") == nil)
        #expect(huge.problems.count == 1)
    }

    @Test func refusesWhatAFileCannotHold() {
        var draft = draft()
        draft.name = String(repeating: "x", count: 48)
        draft.setStep(draft.blocks[0].id, to: WorkoutStep(
            name: "a", duration: .time(1), power: .zone(2), cadence: 80...90,
            heartRate: .zone(2), note: String(repeating: "x", count: 200)))
        #expect(draft.problems.count == 3)
    }

    @Test func changingTheTargetKindConvertsPower() {
        let profile = PowerProfile(ftp: 200)
        var step = WorkoutStep(name: "s", duration: .time(1), power: .zone(2))
        step.setTargetKind(.powerWatts, profile: profile)
        #expect(step.power == .watts(110...150))
        step.setTargetKind(.powerPercent, profile: profile)
        #expect(step.power == .percentFTP(55...75))
        step.setTargetKind(.powerZone, profile: profile)
        #expect(step.power == .zone(2))
        step.setTargetKind(.heartRateBPM, profile: profile)
        #expect(step.power == nil)
        #expect(step.targetKind == .heartRateBPM)
        step.setTargetKind(.none, profile: profile)
        #expect(step.heartRate == nil)
    }
}
