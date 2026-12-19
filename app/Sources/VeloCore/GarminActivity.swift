import Foundation

/// Reads from an activity file recorded by a Garmin device what the power estimate needs.
public enum GarminActivity {
    private enum Message {
        static let fileID = 0
        static let session = 18
        static let record = 20
        static let deviceInfo = 23
    }

    private static let activityFileType: UInt32 = 4
    private static let cycling: UInt32 = 2
    /// A device info's source type and ANT+ device types.
    private static let antPlus: UInt32 = 1
    static let bluetoothLowEnergy: UInt32 = 3
    static let bikePower: UInt32 = 11
    private static let fitnessEquipment: UInt32 = 17

    public struct Ride: Sendable {
        public var start: Date
        public var meter: PowerMeter
        /// Power readings by the second.
        public var points: [(second: Int, power: Int?)]
        /// Metres.
        public var distance: Double
        /// `nil` for a ride without power.
        public var efforts: RideEfforts?
    }

    private static func meter(_ messages: [FITWorkoutDecoder.Record]) -> PowerMeter {
        let sensors = messages.filter {
            $0.number == Message.deviceInfo
                && [antPlus, bluetoothLowEnergy].contains($0.uint(25) ?? antPlus)
        }
        let powerMeters = sensors.filter { $0.uint(1) == bikePower }.compactMap { sensor in
            sensor.uint(2).map {
                PowerMeter.listed(manufacturer: Int($0), product: Int(sensor.uint(4) ?? 0))
            }
        }
        return .from(
            powerMeters: Set(powerMeters),
            hasTrainer: sensors.contains { $0.uint(1) == fitnessEquipment })
    }

    /// The cycling sessions of an activity file. Other sports give nothing.
    public static func cyclingRides(
        in data: Data, source: RideEfforts.Source = .garmin
    ) throws -> [Ride] {
        let messages = try FITWorkoutDecoder.readMessages([UInt8](data))
        guard messages.first(where: { $0.number == Message.fileID })?.uint(0) == activityFileType
        else { throw FITError.notActivity }
        let records = messages.filter { $0.number == Message.record }
        let meter = meter(messages)

        return messages.filter { $0.number == Message.session && $0.uint(5) == cycling }
            .compactMap { session in
                guard let start = session.uint(2), let end = session.uint(253) else { return nil }
                let points: [(second: Int, power: Int?)] = records.compactMap { record in
                    guard let time = record.uint(253), time >= start, time <= end else {
                        return nil
                    }
                    let second = Int(FITWriter.date(Int(time)).timeIntervalSince1970)
                    return (second, record.uint(7).map(Int.init))
                }
                let distance = Double(session.uint(9) ?? 0) / 100
                let began = FITWriter.date(Int(start))
                return Ride(
                    start: began, meter: meter, points: points, distance: distance,
                    efforts: RideEfforts(
                        source: source, meter: meter, start: began,
                        timerSeconds: Double(session.uint(8) ?? 0) / 1000, distance: distance,
                        points: points))
            }
    }
}
