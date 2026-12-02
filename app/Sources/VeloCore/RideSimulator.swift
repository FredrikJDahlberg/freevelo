/// Virtual speed from power, with the same physics and constants as the web prototype.
public struct RideSimulator: Sendable {
    public private(set) var speed = 0.0  // m/s
    public private(set) var distance = 0.0  // m

    public init() {}

    public mutating func resetDistance() {
        distance = 0
    }

    /// Advances by `dt` seconds on a flat road and returns the metres covered.
    @discardableResult
    public mutating func step(watts: Double, riderMass: Double, dt: Double) -> Double {
        let mass = riderMass + 8
        let gravity = 9.81
        let start = distance
        var remaining = dt
        // Small steps keep the integration stable when ticks are far apart.
        while remaining > 0 {
            let h = min(remaining, 0.1)
            let rolling = speed > 0 ? 0.004 * mass * gravity : 0
            let drag = 0.5 * 1.225 * 0.32 * speed * speed
            let propulsion = watts * 0.97 / max(speed, 1.5)
            speed = max(0, speed + (propulsion - rolling - drag) / mass * h)
            if watts == 0 && speed < 0.2 { speed = 0 }
            distance += speed * h
            remaining -= h
        }
        return distance - start
    }
}
