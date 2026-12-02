import Foundation

/// Writes a cycling workout as a Garmin FIT file.
public enum FITWorkoutEncoder {
    static let maximumNameBytes = 47
    static let maximumNoteBytes = 199

    private typealias Field = FITWriter.Field

    public static func encode(_ workout: Workout, created: Date = Date()) -> Data {
        var steps: [StepRecord] = []
        flatten(workout.blocks, into: &steps)

        var file = FITWriter()
        file.write(message: 0, local: 0, [
            .enumeration(0, 5),  // file type: workout
            .uint16(1, 255),  // manufacturer: development
            .uint16(2, 0),
            .uint32z(3, 1),
            .uint32(4, FITWriter.timestamp(created)),
        ])

        let name = bytes(workout.name, limit: maximumNameBytes)
        file.write(message: 26, local: 1, [
            .enumeration(4, 2),  // sport: cycling
            .uint16(6, steps.count),
            .string(8, name, size: name.count + 1),
        ])

        // All step messages share one definition, so their strings share one size.
        let names = steps.map { bytes($0.name, limit: maximumNameBytes) }
        let notes = steps.map { bytes($0.note ?? "", limit: maximumNoteBytes) }
        let nameSize = (names.map(\.count).max() ?? 0) + 1
        let noteSize = (notes.map(\.count).max() ?? 0) + 1
        let hasNotes = noteSize > 1
        let hasSecondary = steps.contains { $0.targets.count > 1 }

        for (index, step) in steps.enumerated() {
            let primary = step.targets.first ?? .open
            var fields: [Field] = [
                .uint16(254, index),
                .string(0, names[index], size: nameSize),
                .enumeration(1, step.durationType),
                .uint32(2, step.durationValue),
                .enumeration(3, primary.type),
                .uint32(4, primary.value),
                .uint32(5, primary.low),
                .uint32(6, primary.high),
                .enumeration(7, step.intensity),
            ]
            if hasNotes {
                fields.append(.string(8, notes[index], size: noteSize))
            }
            if hasSecondary {
                let secondary = step.targets.count > 1 ? step.targets[1] : .open
                fields += [
                    .enumeration(19, secondary.type),
                    .uint32(20, secondary.value),
                    .uint32(21, secondary.low),
                    .uint32(22, secondary.high),
                ]
            }
            file.write(message: 27, local: 2, fields)
        }

        return file.data
    }

    // MARK: - Steps

    private struct Target {
        var type: UInt8
        var value = 0
        var low = 0
        var high = 0

        static let open = Target(type: 2)
    }

    private struct StepRecord {
        var name = ""
        var note: String?
        var durationType: UInt8
        var durationValue: Int
        var targets: [Target] = []
        var intensity: UInt8
    }

    /// FIT stores a repeat block as a step after its contents that points back to the first one.
    private static func flatten(_ blocks: [WorkoutBlock], into records: inout [StepRecord]) {
        for block in blocks {
            switch block {
            case .step(let step):
                records.append(record(step))
            case .repeating(let times, let children):
                let first = records.count
                flatten(children, into: &records)
                guard records.count > first else { continue }
                records.append(StepRecord(
                    durationType: 6, durationValue: first,
                    targets: [Target(type: 2, value: times)], intensity: 0xFF))
            }
        }
    }

    private static func record(_ step: WorkoutStep) -> StepRecord {
        let duration: (type: UInt8, value: Int) =
            switch step.duration {
            case .time(let seconds): (0, Int((seconds * 1000).rounded()))
            case .distance(let metres): (1, Int((metres * 100).rounded()))
            case .open: (5, 0)
            }
        let intensity: UInt8 =
            switch step.intensity {
            case .active: 0
            case .rest: 1
            case .warmup: 2
            case .cooldown: 3
            case .recovery: 4
            case .interval: 5
            case .other: 6
            }

        // A step holds two targets. Power comes first, then heart rate, then cadence.
        var targets: [Target] = []
        switch step.power {
        case .zone(let zone):
            targets.append(Target(type: 4, value: zone))
        case .percentFTP(let range):
            // Values up to 1000 are percent of FTP.
            targets.append(Target(
                type: 4, low: Int(range.lowerBound.rounded()),
                high: Int(range.upperBound.rounded())))
        case .watts(let range):
            // Watts are stored with 1000 added.
            targets.append(Target(
                type: 4, low: Int(range.lowerBound.rounded()) + 1000,
                high: Int(range.upperBound.rounded()) + 1000))
        case nil:
            break
        }
        switch step.heartRate {
        case .zone(let zone):
            targets.append(Target(type: 1, value: zone))
        case .percentMax(let range):
            targets.append(Target(type: 1, low: range.lowerBound, high: range.upperBound))
        case .bpm(let range):
            // Beats per minute are stored with 100 added.
            targets.append(Target(
                type: 1, low: range.lowerBound + 100, high: range.upperBound + 100))
        case nil:
            break
        }
        if let cadence = step.cadence {
            targets.append(Target(type: 3, low: cadence.lowerBound, high: cadence.upperBound))
        }

        return StepRecord(
            name: step.name, note: step.note, durationType: duration.type,
            durationValue: duration.value, targets: targets, intensity: intensity)
    }

    // MARK: - Text

    /// UTF-8 bytes cut at a character boundary.
    private static func bytes(_ text: String, limit: Int) -> [UInt8] {
        var result: [UInt8] = []
        for character in text {
            let next = Array(String(character).utf8)
            if result.count + next.count > limit { break }
            result += next
        }
        return result
    }
}
