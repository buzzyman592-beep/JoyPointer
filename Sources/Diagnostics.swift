import Foundation

/// P0-A: watches the report stream and logs what the hardware actually sends.
/// Results go to ~/Library/Logs/JoyPointer.log (menu: Show Log); captures to
/// ~/Library/Logs/JoyPointer/captures/.
final class Diagnostics {
    static let captureDir = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/JoyPointer/captures")

    private struct DeviceState {
        var window = PacketWindow()
        var windowStart: Double
        var motionTicks = TickRateEstimator()
        var counterTicks = TickRateEstimator()
        var lastIMUState: String?
        var lastTime: Double
    }
    private var devices: [UUID: DeviceState] = [:]
    private(set) var recorder: DebugRecorder?

    private var restEnd: Double?
    private var restSeconds = 0.0
    private var restGyro = Vec3Stats(), restAccel = Vec3Stats()
    private(set) var lastBias: (x: Double, y: Double, z: Double)?

    private var rotation: RotationIntegrator?

    var onChange: () -> Void = {}

    // MARK: status for the menu

    private(set) var imuStatus = "IMU: no data yet"
    private(set) var rateStatus = ""
    var recording: Bool { recorder != nil }
    var restRunning: Bool { restEnd != nil }
    var rotationRunning: Bool { rotation != nil }

    // MARK: feed

    func feed(id: UUID, side: Side, report r: Report, raw: Data, hostTime t: Double) {
        recorder?.write(hostTime: t, side: side, report: r, raw: raw)

        // A gap (disconnect, sleep) starts fresh, so rate fits don't span it.
        var d = devices[id].flatMap { t - $0.lastTime < 2 ? $0 : nil } ?? DeviceState(windowStart: t, lastTime: t)
        d.lastTime = t
        d.window.add(r)
        d.counterTicks.add(hostTime: t, deviceTicks: r.counter)
        if let imu = r.imu, !imu.isAllZero { d.motionTicks.add(hostTime: t, deviceTicks: imu.motionTimestamp) }

        let state = r.imu == nil ? "absent (len \(r.length))" : (r.imu!.isAllZero ? "all zero" : "live")
        if state != d.lastIMUState {
            log("\(side.rawValue) IMU state → \(state)")
            d.lastIMUState = state
            imuStatus = "IMU: \(state)"
            onChange()
        }

        if t - d.windowStart >= 5 {
            let secs = t - d.windowStart
            var line = "[diag \(side.rawValue)] " + d.window.summary(seconds: secs)
            if let c = d.counterTicks.ticksPerSecond { line += String(format: ", counter ≈ %.0f ticks/s", c) }
            if let m = d.motionTicks.ticksPerSecond { line += String(format: ", motion_ts ≈ %.0f ticks/s", m) }
            log(line)
            rateStatus = String(format: "%.0f packets/s", Double(d.window.packets) / secs)
            d.window = PacketWindow()
            d.windowStart = t
            onChange()
        }
        devices[id] = d

        if let imu = r.imu, !imu.isAllZero {
            feedRest(imu, t)
            rotation?.add(hostTime: t, gyro: imu.gyro)
        }
    }

    // MARK: recording

    func toggleRecording() {
        if let r = recorder {
            r.close()
            log("capture stopped: \(r.rows) rows → \(r.url.path)")
            recorder = nil
        } else {
            do {
                recorder = try DebugRecorder(directory: Self.captureDir)
                log("capture started → \(recorder!.url.path)")
            } catch { log("capture failed: \(error)") }
        }
        onChange()
    }

    // MARK: rest test (bias, noise, uncorrected drift)

    func startRestTest(seconds: Double, now: Double) {
        restGyro = Vec3Stats(); restAccel = Vec3Stats()
        restSeconds = seconds
        restEnd = now + seconds
        log(String(format: "rest test: keep the Joy-Con still on the desk for %.0f s", seconds))
        onChange()
    }

    private func feedRest(_ imu: IMURaw, _ t: Double) {
        guard let end = restEnd else { return }
        restGyro.add((Double(imu.gyro.x), Double(imu.gyro.y), Double(imu.gyro.z)))
        restAccel.add((Double(imu.accel.x), Double(imu.accel.y), Double(imu.accel.z)))
        guard t >= end else { return }
        restEnd = nil
        let g = restGyro, a = restAccel
        lastBias = (g.x.mean, g.y.mean, g.z.mean)
        log(String(format: "rest test done (%d samples, %.0f s)", g.count, restSeconds))
        log(String(format: "  gyro mean (bias, counts): x %.2f  y %.2f  z %.2f", g.x.mean, g.y.mean, g.z.mean))
        log(String(format: "  gyro std  (noise, counts): x %.2f  y %.2f  z %.2f", g.x.std, g.y.std, g.z.std))
        let amag = (a.x.mean * a.x.mean + a.y.mean * a.y.mean + a.z.mean * a.z.mean).squareRoot()
        log(String(format: "  accel mean (counts): x %.0f  y %.0f  z %.0f  |a| = %.0f (expect ≈ %.0f for 1 g)",
                   a.x.mean, a.y.mean, a.z.mean, amag, IMUScale.accelCountsPerG))
        let worst = max(abs(g.x.mean), abs(g.y.mean), abs(g.z.mean))
        for c in IMUScale.gyroCandidates {
            log(String(format: "  if scale is %@: uncorrected bias drift ≈ %.2f° over %.0f s",
                       c.name, worst / c.countsPerDps * restSeconds, restSeconds))
        }
        log("  (bias saved; the next rotation test subtracts it)")
        onChange()
    }

    // MARK: rotation test (gyro scale)

    func toggleRotationTest() {
        if let r = rotation {
            rotation = nil
            log(String(format: "rotation test stopped after %.1f s; integrated counts·s: x %.0f  y %.0f  z %.0f",
                       r.duration, r.sum.x, r.sum.y, r.sum.z))
            for deg in [90.0, 180.0, 360.0] {
                let s = r.scale(forDegrees: deg)
                log(String(format: "  if you turned %.0f°: axis %@, %.2f counts per °/s", deg, s.axis, s.countsPerDps))
            }
            for c in IMUScale.gyroCandidates { log(String(format: "  reference: %@ = %.2f counts per °/s", c.name, c.countsPerDps)) }
        } else {
            var r = RotationIntegrator()
            if let b = lastBias { r.bias = b }
            rotation = r
            log("rotation test started: lay the Joy-Con flat, turn it exactly 360° about the vertical axis, then stop the test"
                + (lastBias == nil ? " (no rest test yet, bias not subtracted)" : ""))
        }
        onChange()
    }
}
