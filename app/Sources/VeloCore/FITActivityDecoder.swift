import Foundation

/// Reads back the activity files written by `FITActivityEncoder`, to show a saved ride. It relies
/// on their layout: each lap follows its records. Times are whole seconds.
public enum FITActivityDecoder {
    private enum Message {
        static let fileID = 0
        static let session = 18
        static let lap = 19
        static let record = 20
        static let event = 21
        static let deviceInfo = 23
    }

    private static let activityFileType: UInt32 = 4

    /// The file holds neither the ride's name nor whether it was a demo, so the caller says.
    public static func decode(_ data: Data, name: String, isDemo: Bool) throws -> RideActivity {
        let messages = try FITWorkoutDecoder.readMessages([UInt8](data))
        guard messages.first(where: { $0.number == Message.fileID })?.uint(0) == activityFileType,
              let session = messages.first(where: { $0.number == Message.session }),
              let start = date(session, 2), let end = date(session, 253)
        else { throw FITError.notActivity }

        var samples: [RideSample] = []
        var laps: [RideLap] = []
        var events: [RideActivity.Event] = []
        for message in messages {
            switch message.number {
            case Message.record:
                guard let time = date(message, 253) else { continue }
                samples.append(RideSample(
                    time: time, power: integer(message, 7) ?? 0,
                    cadence: integer(message, 4) ?? 0, heartRate: integer(message, 3),
                    speed: scaled(message, 6, by: 1000), distance: scaled(message, 5, by: 100),
                    lap: laps.count, rightBalance: balance(message)))
            case Message.lap:
                guard let lapStart = date(message, 2), let lapEnd = date(message, 253)
                else { continue }
                laps.append(RideLap(
                    start: lapStart, end: lapEnd, timerSeconds: scaled(message, 8, by: 1000),
                    distance: scaled(message, 9, by: 100)))
            case Message.event:
                // Timer events: type 0 starts it, the others stop it.
                guard message.uint(0) == 0, let time = date(message, 253),
                      let type = message.uint(1)
                else { continue }
                events.append(RideActivity.Event(time: time, running: type == 0))
            default:
                break
            }
        }
        let sensor = messages.first {
            $0.number == Message.deviceInfo && $0.uint(1) == GarminActivity.bikePower
        }
        let meter = sensor.flatMap { sensor in
            sensor.uint(2).map {
                PowerMeter.listed(manufacturer: Int($0), product: Int(sensor.uint(4) ?? 0))
            }
        }
        return RideActivity(
            name: name, isDemo: isDemo, start: start, end: end,
            timerSeconds: scaled(session, 8, by: 1000), distance: scaled(session, 9, by: 100),
            samples: samples, laps: laps, events: events, powerMeter: meter)
    }

    /// The right pedal's share in percent. Without the top bit the value is the left pedal's.
    private static func balance(_ message: FITWorkoutDecoder.Record) -> Double? {
        guard let value = message.uint(30), value != 0xFF else { return nil }
        let percent = Double(value & 0x7F)
        return value & 0x80 != 0 ? percent : 100 - percent
    }

    private static func integer(_ message: FITWorkoutDecoder.Record, _ field: Int) -> Int? {
        message.uint(field).map(Int.init)
    }

    private static func scaled(
        _ message: FITWorkoutDecoder.Record, _ field: Int, by scale: Double
    ) -> Double {
        Double(message.uint(field) ?? 0) / scale
    }

    private static func date(_ message: FITWorkoutDecoder.Record, _ field: Int) -> Date? {
        message.uint(field).map { FITWriter.date(Int($0)) }
    }
}
