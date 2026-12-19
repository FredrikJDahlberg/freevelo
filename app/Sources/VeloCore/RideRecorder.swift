import Foundation

/// One second of riding.
public struct RideSample: Equatable, Sendable {
    public var time: Date
    public var power: Int
    public var cadence: Int
    public var heartRate: Int?
    /// Metres per second.
    public var speed: Double
    /// Metres since the start.
    public var distance: Double
    public var lap: Int
    /// Share of the power from the right pedal, in percent, if the power meter says.
    public var rightBalance: Double? = nil
}

/// A lap covers one workout step.
public struct RideLap: Equatable, Sendable {
    public var start: Date
    public var end: Date
    /// Time spent riding, excluding pauses.
    public var timerSeconds: TimeInterval
    public var distance: Double
}

/// A recorded ride, ready to be saved.
public struct RideActivity: Sendable {
    public struct Event: Equatable, Sendable {
        public var time: Date
        /// True when the timer starts or resumes, false when it pauses or stops.
        public var running: Bool
    }

    public var name: String
    /// True if any of it came from the demo rider.
    public var isDemo: Bool
    public var start: Date
    public var end: Date
    public var timerSeconds: TimeInterval
    public var distance: Double
    public var samples: [RideSample]
    public var laps: [RideLap]
    public var events: [Event]
    /// The power meter on the bike that measured the ride, if the recording knows it. The
    /// trainer's own rides leave it out.
    public var powerMeter: PowerMeter? = nil

    public var statistics: RideStatistics {
        RideStatistics(samples: samples, timerSeconds: timerSeconds, distance: distance)
    }
}

/// Totals over a ride or a lap, from one-second samples.
public struct RideStatistics: Equatable, Sendable {
    public var averagePower = 0
    public var maximumPower = 0
    /// Averaged over the seconds with the pedals turning.
    public var averageCadence: Int?
    public var maximumCadence: Int?
    public var averageHeartRate: Int?
    public var maximumHeartRate: Int?
    public var averageSpeed = 0.0
    public var maximumSpeed = 0.0
    /// Needs at least 30 seconds.
    public var normalizedPower: Int?
    /// Mechanical work in joules.
    public var work = 0
    /// Energy used, taking the usual one kilocalorie per kilojoule of work.
    public var calories: Int { Int((Double(work) / 1000).rounded()) }

    public init(samples: [RideSample], timerSeconds: TimeInterval, distance: Double) {
        func average(_ values: [Int]) -> Int? {
            values.isEmpty
                ? nil : Int((Double(values.reduce(0, +)) / Double(values.count)).rounded())
        }
        let power = samples.map(\.power)
        let cadence = samples.map(\.cadence).filter { $0 > 0 }
        let heartRate = samples.compactMap(\.heartRate)

        averagePower = average(power) ?? 0
        maximumPower = power.max() ?? 0
        averageCadence = average(cadence)
        maximumCadence = cadence.max()
        averageHeartRate = average(heartRate)
        maximumHeartRate = heartRate.max()
        averageSpeed = timerSeconds > 0 ? distance / timerSeconds : 0
        maximumSpeed = samples.map(\.speed).max() ?? 0
        normalizedPower = Self.normalized(power)
        work = Int((Double(averagePower) * timerSeconds).rounded())
    }

    /// The fourth-power mean of the 30 second rolling average power.
    static func normalized(_ power: [Int]) -> Int? {
        let window = 30
        guard power.count >= window else { return nil }
        var sum = power[..<window].reduce(0, +)
        var total = pow(Double(sum) / Double(window), 4)
        for index in window..<power.count {
            sum += power[index] - power[index - window]
            total += pow(Double(sum) / Double(window), 4)
        }
        return Int(pow(total / Double(power.count - window + 1), 0.25).rounded())
    }
}

/// Collects a ride as it happens. Like the engine it has no clock: the caller supplies the time.
public struct RideRecorder: Sendable {
    public struct Moment: Sendable {
        public var time: Date
        /// Time ridden so far, excluding pauses.
        public var timerSeconds: TimeInterval
        public var isRunning: Bool
        public var step: Int
        public var power: Int
        public var cadence: Int
        public var heartRate: Int?
        public var speed: Double
        /// Metres ridden so far.
        public var distance: Double
        /// Share of the power from the right pedal, in percent, if the power meter says.
        public var rightBalance: Double?

        public init(
            time: Date, timerSeconds: TimeInterval, isRunning: Bool, step: Int, power: Int,
            cadence: Int, heartRate: Int?, speed: Double, distance: Double,
            rightBalance: Double? = nil
        ) {
            self.time = time
            self.timerSeconds = timerSeconds
            self.isRunning = isRunning
            self.step = step
            self.power = power
            self.cadence = cadence
            self.heartRate = heartRate
            self.speed = speed
            self.distance = distance
            self.rightBalance = rightBalance
        }
    }

    public let name: String
    public let start: Date
    public var isDemo = false
    /// The power meter on the bike, once known, written into the ride.
    public var powerMeter: PowerMeter?

    private var samples: [RideSample] = []
    private var laps: [RideLap] = []
    private var events: [RideActivity.Event]
    private var lapStart: (time: Date, timer: TimeInterval, distance: Double)
    private var step: Int
    private var latest: Moment

    /// Starts a recording at a moment when the workout is running.
    public init(name: String, first moment: Moment) {
        self.name = name
        start = moment.time
        events = [RideActivity.Event(time: moment.time, running: true)]
        lapStart = (moment.time, 0, 0)
        step = moment.step
        latest = moment
        latest.isRunning = true
        update(moment)
    }

    /// Carries on a ride that was saved and then interrupted, as read back by
    /// `FITActivityDecoder`. The time since its last record counts as a pause. The ride's last
    /// lap is opened again and continues, whatever step `moment` is on, so it suits a ride with
    /// a single step.
    public init?(resuming ride: RideActivity, first moment: Moment) {
        guard let last = ride.laps.last, !ride.samples.isEmpty else { return nil }
        name = ride.name
        start = ride.start
        isDemo = ride.isDemo
        powerMeter = ride.powerMeter
        samples = ride.samples
        laps = Array(ride.laps.dropLast())
        events = ride.events
        lapStart = (
            last.start, ride.timerSeconds - last.timerSeconds, ride.distance - last.distance)
        step = moment.step
        // Not running, so that the update below records the timer starting again.
        latest = moment
        latest.isRunning = false
        update(moment)
    }

    /// False once an update has reported that the ride is paused or over.
    public var isRunning: Bool { latest.isRunning }

    public mutating func update(_ moment: Moment) {
        if moment.step != step {
            // A step skipped without being ridden does not make a lap.
            if samples.last?.lap == laps.count {
                laps.append(lap(endingAt: moment))
                lapStart = (moment.time, moment.timerSeconds, moment.distance)
            }
            step = moment.step
        }
        if moment.isRunning != latest.isRunning {
            events.append(RideActivity.Event(time: moment.time, running: moment.isRunning))
        }
        latest = moment

        // File timestamps are whole seconds, and each sample needs its own.
        let second = moment.time.timeIntervalSince1970.rounded(.down)
        let previous = samples.last?.time.timeIntervalSince1970 ?? -.infinity
        if moment.isRunning && second > previous {
            samples.append(RideSample(
                time: Date(timeIntervalSince1970: second), power: moment.power,
                cadence: moment.cadence, heartRate: moment.heartRate, speed: moment.speed,
                distance: moment.distance, lap: laps.count, rightBalance: moment.rightBalance))
        }
    }

    /// The ride so far, closed off at the latest moment, or `nil` if nothing has been ridden.
    public var activity: RideActivity? {
        guard !samples.isEmpty, latest.timerSeconds > 0 else { return nil }
        var allLaps = laps
        if samples.last?.lap == laps.count { allLaps.append(lap(endingAt: latest)) }
        var allEvents = events
        if latest.isRunning {
            allEvents.append(RideActivity.Event(time: latest.time, running: false))
        }
        return RideActivity(
            name: name, isDemo: isDemo, start: start, end: latest.time,
            timerSeconds: latest.timerSeconds, distance: latest.distance,
            samples: samples, laps: allLaps, events: allEvents, powerMeter: powerMeter)
    }

    private func lap(endingAt moment: Moment) -> RideLap {
        RideLap(
            start: lapStart.time, end: moment.time,
            timerSeconds: max(moment.timerSeconds - lapStart.timer, 0),
            distance: max(moment.distance - lapStart.distance, 0))
    }
}
