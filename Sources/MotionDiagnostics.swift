import Foundation

// P0-A measurement helpers. Pure logic (Foundation only) so Tests/ can drive
// them with synthetic packets. Nothing here moves the pointer.

/// Fits deviceTicks = a + rate * hostSeconds by least squares, to learn the
/// unit of a device timestamp (e.g. ~1_000_000 → microseconds).
struct TickRateEstimator {
    private(set) var n = 0
    private var t0: Double?
    private var d0: UInt32 = 0
    private var unwrapped: Double = 0
    private var lastRaw: UInt32 = 0
    private var sx = 0.0, sy = 0.0, sxx = 0.0, sxy = 0.0

    mutating func add(hostTime: Double, deviceTicks: UInt32) {
        if t0 == nil { t0 = hostTime; d0 = deviceTicks; lastRaw = deviceTicks }
        unwrapped += Double(deviceTicks &- lastRaw)   // wrapping difference handles 32-bit rollover
        lastRaw = deviceTicks
        let x = hostTime - t0!, y = unwrapped
        n += 1; sx += x; sy += y; sxx += x * x; sxy += x * y
    }

    /// Device ticks per host second, nil until there is enough spread.
    var ticksPerSecond: Double? {
        let nn = Double(n)
        let den = nn * sxx - sx * sx
        guard n >= 10, den > 1e-9 else { return nil }
        let rate = (nn * sxy - sx * sy) / den
        return rate > 0 ? rate : nil
    }
}

/// Running mean / standard deviation (Welford).
struct RunningStats {
    private(set) var count = 0
    private(set) var mean = 0.0
    private var m2 = 0.0
    mutating func add(_ x: Double) {
        count += 1
        let d = x - mean
        mean += d / Double(count)
        m2 += d * (x - mean)
    }
    var std: Double { count > 1 ? (m2 / Double(count - 1)).squareRoot() : 0 }
}

struct Vec3Stats {
    var x = RunningStats(), y = RunningStats(), z = RunningStats()
    mutating func add(_ v: (Double, Double, Double)) { x.add(v.0); y.add(v.1); z.add(v.2) }
    var count: Int { x.count }
}

/// Integrates raw gyro counts over host time. Rotate the Joy-Con by a known
/// angle, then counts / degrees gives the scale without trusting either reference.
struct RotationIntegrator {
    private(set) var sum = (x: 0.0, y: 0.0, z: 0.0)   // count·seconds
    private(set) var duration = 0.0
    var bias = (x: 0.0, y: 0.0, z: 0.0)               // subtract a rest-test mean, if known
    private var lastTime: Double?

    mutating func add(hostTime: Double, gyro: (x: Int16, y: Int16, z: Int16)) {
        defer { lastTime = hostTime }
        guard let last = lastTime else { return }
        let dt = hostTime - last
        guard dt > 0, dt < 0.1 else { return }        // skip gaps (dropouts) rather than smear them
        sum.x += (Double(gyro.x) - bias.x) * dt
        sum.y += (Double(gyro.y) - bias.y) * dt
        sum.z += (Double(gyro.z) - bias.z) * dt
        duration += dt
    }

    /// The axis that moved most, and its counts-per-(deg/s) if the rotation was `degrees`.
    func scale(forDegrees degrees: Double) -> (axis: String, countsPerDps: Double) {
        let axes = [("x", sum.x), ("y", sum.y), ("z", sum.z)]
        let best = axes.max { abs($0.1) < abs($1.1) }!
        return (best.0, abs(best.1) / degrees)
    }
}

/// Per-window packet health, logged every few seconds.
struct PacketWindow {
    private(set) var packets = 0
    private(set) var imuPresent = 0
    private(set) var imuNonZero = 0
    private(set) var opticalChanged = 0
    private(set) var lengths: Set<Int> = []
    private var lastCounter: UInt32?
    private var lastOptical: (UInt16, UInt16)?
    private(set) var counterSteps = RunningStats()

    mutating func add(_ r: Report) {
        packets += 1
        lengths.insert(r.length)
        if let imu = r.imu { imuPresent += 1; if !imu.isAllZero { imuNonZero += 1 } }
        if let o = lastOptical, o != (r.mouseX, r.mouseY) { opticalChanged += 1 }
        lastOptical = (r.mouseX, r.mouseY)
        if let c = lastCounter {
            let step = Double(r.counter &- c)
            counterSteps.add(step)
        }
        lastCounter = r.counter
    }

    func summary(seconds: Double) -> String {
        let rate = seconds > 0 ? Double(packets) / seconds : 0
        let imu: String
        if imuPresent == 0 { imu = "IMU absent (report shorter than 0x3C)" }
        else if imuNonZero == 0 { imu = "IMU all zero (enable did not take?)" }
        else { imu = "IMU live \(imuNonZero)/\(packets)" }
        return String(format: "%.1f pkt/s, len %@, %@, optical changed in %d, counter step mean %.1f",
                      rate, lengths.sorted().map(String.init).joined(separator: "/"), imu, opticalChanged, counterSteps.mean)
    }
}
