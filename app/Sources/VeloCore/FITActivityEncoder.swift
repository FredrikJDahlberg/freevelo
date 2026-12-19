import Foundation

/// Writes a ride as a Garmin FIT activity file, for Garmin Connect, Strava and the like.
public enum FITActivityEncoder {
    private typealias Field = FITWriter.Field

    private enum Message {
        static let fileID = 0
        static let session = 18
        static let lap = 19
        static let record = 20
        static let event = 21
        static let activity = 34
        static let deviceInfo = 23
    }

    private static let cycling: UInt8 = 2
    private static let indoorCycling: UInt8 = 6

    public static func encode(_ ride: RideActivity, timeZone: TimeZone = .current) -> Data {
        var file = FITWriter()
        file.write(message: Message.fileID, local: 0, [
            .enumeration(0, 4),  // file type: activity
            .uint16(1, 255),  // manufacturer: development
            .uint16(2, 0),
            .uint32z(3, 1),
            .uint32(4, FITWriter.timestamp(ride.start)),
        ])
        writePowerMeter(ride, to: &file)
        writeTimeline(ride, to: &file)
        writeSession(ride, to: &file)

        let end = FITWriter.timestamp(ride.end)
        file.write(message: Message.activity, local: 5, [
            .uint32(253, end),
            .uint32(0, milliseconds(ride.timerSeconds)),
            .uint16(1, 1),  // sessions
            .enumeration(2, 0),  // manual
            .enumeration(3, 26),  // event: activity
            .enumeration(4, 1),  // event type: stop
            .uint32(5, end + timeZone.secondsFromGMT(for: ride.end)),
        ])
        return file.data
    }

    /// Names the power meter as a Garmin device does, so that the file's meter is known when it
    /// is read back: a bike power sensor, connected over Bluetooth low energy.
    private static func writePowerMeter(_ ride: RideActivity, to file: inout FITWriter) {
        guard case .onBike(let manufacturer, let product)? = ride.powerMeter else { return }
        file.write(message: Message.deviceInfo, local: 6, [
            .uint32(253, FITWriter.timestamp(ride.start)),
            .uint8(0, 1),  // device index
            .uint8(1, Int(GarminActivity.bikePower)),
            .uint16(2, manufacturer),
            .uint16(4, product),
            .enumeration(25, UInt8(GarminActivity.bluetoothLowEnergy)),
        ])
    }

    /// Timer events, one record a second, and each lap after its last record.
    private static func writeTimeline(_ ride: RideActivity, to file: inout FITWriter) {
        var events = ride.events[...]
        var lap = 0

        func writeEvents(through time: Date, includingStops: Bool) {
            while let event = events.first,
                  FITWriter.timestamp(event.time) < FITWriter.timestamp(time)
                    || (FITWriter.timestamp(event.time) == FITWriter.timestamp(time)
                        && (event.running || includingStops)) {
                events.removeFirst()
                // The very last stop closes the timer for good.
                let type: UInt8 = event.running ? 0 : events.isEmpty ? 4 : 1
                file.write(message: Message.event, local: 1, [
                    .uint32(253, FITWriter.timestamp(event.time)),
                    .enumeration(0, 0),  // timer
                    .enumeration(1, type),
                ])
            }
        }

        func writeLaps(before index: Int) {
            while lap < index && lap < ride.laps.count {
                writeLap(ride, lap, to: &file)
                lap += 1
            }
        }

        for sample in ride.samples {
            writeLaps(before: sample.lap)
            writeEvents(through: sample.time, includingStops: false)
            file.write(message: Message.record, local: 2, [
                .uint32(253, FITWriter.timestamp(sample.time)),
                .uint32(5, Int((sample.distance * 100).rounded())),
                .uint16(6, Int((sample.speed * 1000).rounded())),
                .uint16(7, sample.power),
                .uint8(4, sample.cadence),
                .uint8(3, sample.heartRate),
                .uint8(30, sample.rightBalance.map(balanceByte)),
            ])
        }
        writeEvents(through: ride.end, includingStops: true)
        writeLaps(before: ride.laps.count)
    }

    private static func writeLap(_ ride: RideActivity, _ index: Int, to file: inout FITWriter) {
        let lap = ride.laps[index]
        let totals = RideStatistics(
            samples: ride.samples.filter { $0.lap == index },
            timerSeconds: lap.timerSeconds, distance: lap.distance)
        let isLast = index == ride.laps.count - 1
        file.write(message: Message.lap, local: 3, [
            .uint16(254, index),
            .uint32(253, FITWriter.timestamp(lap.end)),
            .enumeration(0, 9),  // event: lap
            .enumeration(1, 1),  // event type: stop
            .uint32(2, FITWriter.timestamp(lap.start)),
            .uint32(7, milliseconds(lap.end.timeIntervalSince(lap.start))),
            .uint32(8, milliseconds(lap.timerSeconds)),
            .uint32(9, Int((lap.distance * 100).rounded())),
            .uint16(11, totals.calories),
            .uint16(13, Int((totals.averageSpeed * 1000).rounded())),
            .uint16(14, Int((totals.maximumSpeed * 1000).rounded())),
            .uint8(15, totals.averageHeartRate),
            .uint8(16, totals.maximumHeartRate),
            .uint8(17, totals.averageCadence),
            .uint8(18, totals.maximumCadence),
            .uint16(19, totals.averagePower),
            .uint16(20, totals.maximumPower),
            .enumeration(24, isLast ? 7 : 0),  // trigger: session end, or manual
            .enumeration(25, cycling),
            .uint16(33, totals.normalizedPower),
            .enumeration(39, indoorCycling),
            .uint32(41, totals.work),
        ])
    }

    private static func writeSession(_ ride: RideActivity, to file: inout FITWriter) {
        let totals = ride.statistics
        file.write(message: Message.session, local: 4, [
            .uint16(254, 0),
            .uint32(253, FITWriter.timestamp(ride.end)),
            .enumeration(0, 8),  // event: session
            .enumeration(1, 1),  // event type: stop
            .uint32(2, FITWriter.timestamp(ride.start)),
            .enumeration(5, cycling),
            .enumeration(6, indoorCycling),
            .uint32(7, milliseconds(ride.end.timeIntervalSince(ride.start))),
            .uint32(8, milliseconds(ride.timerSeconds)),
            .uint32(9, Int((ride.distance * 100).rounded())),
            .uint16(11, totals.calories),
            .uint16(14, Int((totals.averageSpeed * 1000).rounded())),
            .uint16(15, Int((totals.maximumSpeed * 1000).rounded())),
            .uint8(16, totals.averageHeartRate),
            .uint8(17, totals.maximumHeartRate),
            .uint8(18, totals.averageCadence),
            .uint8(19, totals.maximumCadence),
            .uint16(20, totals.averagePower),
            .uint16(21, totals.maximumPower),
            .uint16(25, 0),  // first lap
            .uint16(26, ride.laps.count),
            .enumeration(28, 0),  // trigger: activity end
            .uint16(34, totals.normalizedPower),
            .uint32(48, totals.work),
        ])
    }

    /// Left/right balance as FIT stores it: the right pedal's share in percent, with the top bit
    /// set to say that it is the right one.
    static func balanceByte(_ right: Double) -> Int {
        0x80 | min(max(Int(right.rounded()), 0), 100)
    }

    private static func milliseconds(_ seconds: TimeInterval) -> Int {
        Int((seconds * 1000).rounded())
    }
}
