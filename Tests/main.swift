import Foundation

// Minimal test runner (no Xcode project / XCTest needed). Run: Tests/run.sh
// All data here is synthetic. It checks our parsing and math, not the hardware.

var failures = 0, checks = 0
func check(_ cond: @autoclosure () -> Bool, _ msg: String, line: Int = #line) {
    checks += 1
    if !cond() { failures += 1; print("FAIL line \(line): \(msg)") }
}
func near(_ a: Double, _ b: Double, _ tol: Double) -> Bool { abs(a - b) <= tol }

func put16(_ b: inout [UInt8], _ i: Int, _ v: Int16) {
    let u = UInt16(bitPattern: v); b[i] = UInt8(u & 0xFF); b[i + 1] = UInt8(u >> 8)
}
func put32(_ b: inout [UInt8], _ i: Int, _ v: UInt32) {
    for k in 0..<4 { b[i + k] = UInt8((v >> (8 * UInt32(k))) & 0xFF) }
}

func makeReport(len: Int = 0x3F, counter: UInt32 = 0, buttons: UInt32 = 0, mouse: (UInt16, UInt16) = (0, 0),
                motionTs: UInt32 = 0, accel: (Int16, Int16, Int16) = (0, 0, 0), gyro: (Int16, Int16, Int16) = (0, 0, 0)) -> Data {
    var b = [UInt8](repeating: 0, count: len)
    put32(&b, 0, counter)
    put32(&b, 4, buttons)
    // right stick at 0x0D: x = 0x800, y = 0x7FF
    if len > 0x0F { b[0x0D] = 0x00; b[0x0E] = 0xF8; b[0x0F] = 0x7F }
    if len > 0x13 { put16(&b, 0x10, Int16(bitPattern: mouse.0)); put16(&b, 0x12, Int16(bitPattern: mouse.1)) }
    if len > 0x20 { put16(&b, 0x1F, 3850) }
    if len >= 0x3C {
        put32(&b, 0x2A, motionTs)
        put16(&b, 0x30, accel.0); put16(&b, 0x32, accel.1); put16(&b, 0x34, accel.2)
        put16(&b, 0x36, gyro.0); put16(&b, 0x38, gyro.1); put16(&b, 0x3A, gyro.2)
    }
    return Data(b)
}

// MARK: Decoder

check(Report.parse(Data(repeating: 0, count: 0x21), side: .right) == nil, "short report rejected")

do {
    let r = Report.parse(makeReport(len: 0x22, counter: 7, buttons: 1 << 6, mouse: (0xFFFE, 5)), side: .right)!
    check(r.imu == nil, "0x22 report has no IMU slice")
    check(r.counter == 7, "counter")
    check(r.buttons == 1 << 6, "R bit (6)")
    check(r.mouseX == 0xFFFE && r.mouseY == 5, "optical counters")
    check(r.stickRaw.x == 0x800 && r.stickRaw.y == 0x7FF, "right stick 12-bit unpack, got \(r.stickRaw)")
    check(r.batteryMV == 3850, "battery mV")
}

do {
    let r = Report.parse(makeReport(motionTs: 0xDEADBEEF, accel: (-4096, 12, 4095), gyro: (-32768, 1, 32767)), side: .right)!
    check(r.length == 0x3F, "length kept")
    check(r.imu != nil, "IMU present at len 0x3F")
    check(r.imu!.motionTimestamp == 0xDEADBEEF, "motion timestamp LE")
    check(r.imu!.accel == (-4096, 12, 4095), "accel signed LE, got \(r.imu!.accel)")
    check(r.imu!.gyro == (-32768, 1, 32767), "gyro signed LE extremes, got \(r.imu!.gyro)")
    check(!r.imu!.isAllZero, "non-zero IMU")
    check(Report.parse(makeReport(), side: .right)!.imu!.isAllZero, "all-zero IMU detected")
    check(Report.parse(makeReport(len: 0x3B), side: .right)!.imu == nil, "0x3B is one byte short of gyro z")
}

// MARK: TickRateEstimator

do {
    var e = TickRateEstimator()
    check(e.ticksPerSecond == nil, "no estimate before samples")
    // 1 MHz device clock that wraps through UInt32.max, sampled at ~120 Hz with jitter
    let start: UInt32 = UInt32.max - 300_000
    for i in 0..<600 {
        let host = Double(i) / 120 + (i % 3 == 0 ? 0.0015 : -0.001)
        let ticks = start &+ UInt32(Double(i) / 120 * 1_000_000)
        e.add(hostTime: 100 + host, deviceTicks: ticks)
    }
    let rate = e.ticksPerSecond ?? 0
    check(near(rate, 1_000_000, 5_000), "1 MHz across wrap, got \(rate)")
}

// MARK: RunningStats

do {
    var s = RunningStats()
    for x in [2.0, 4, 4, 4, 5, 5, 7, 9] { s.add(x) }
    check(near(s.mean, 5, 1e-9), "mean")
    check(near(s.std, 2.138, 1e-3), "sample std, got \(s.std)")
}

// MARK: RotationIntegrator

do {
    var r = RotationIntegrator()
    r.bias = (0, 0, 10)
    // 2 s at 120 Hz of z = 1010 counts (bias 10) → 1000 counts·s
    for i in 0...240 { r.add(hostTime: Double(i) / 120, gyro: (0, 3, 1010)) }
    check(near(r.duration, 2, 1e-9), "duration")
    check(near(r.sum.z, 2000, 1e-6), "bias-corrected integral, got \(r.sum.z)")
    let s = r.scale(forDegrees: 360)
    check(s.axis == "z" && near(s.countsPerDps, 2000.0 / 360, 1e-9), "scale on dominant axis")
    // a 0.5 s dropout is skipped, not integrated
    r.add(hostTime: 2.5, gyro: (0, 0, 1010))
    check(near(r.duration, 2, 1e-9), "gap skipped")
}

// MARK: PacketWindow

do {
    var w = PacketWindow()
    w.add(Report.parse(makeReport(len: 0x22), side: .right)!)
    check(w.summary(seconds: 1).contains("IMU absent"), "absent")
    var z = PacketWindow()
    z.add(Report.parse(makeReport(), side: .right)!)
    check(z.summary(seconds: 1).contains("all zero"), "all zero")
    var l = PacketWindow()
    for i in 0..<10 {
        l.add(Report.parse(makeReport(counter: UInt32(i * 2), mouse: (UInt16(i), 0), gyro: (1, 2, 3)), side: .right)!)
    }
    let s = l.summary(seconds: 1)
    check(s.contains("IMU live 10/10") && s.contains("10.0 pkt/s") && s.contains("optical changed in 9"), "live summary: \(s)")
    check(near(l.counterSteps.mean, 2, 1e-9), "counter step")
}

// MARK: DebugRecorder

do {
    let r = Report.parse(makeReport(counter: 9, motionTs: 42, accel: (1, -2, 3), gyro: (-4, 5, -6)), side: .right)!
    let raw = makeReport(counter: 9, motionTs: 42, accel: (1, -2, 3), gyro: (-4, 5, -6))
    let row = DebugRecorder.row(hostTime: 1.5, side: .right, report: r, raw: raw)
    let cols = row.split(separator: ",", omittingEmptySubsequences: false)
    check(cols.count == DebugRecorder.header.split(separator: ",").count, "column count matches header")
    check(cols[7] == "42" && cols[8] == "1" && cols[9] == "-2" && cols[13] == "-6", "IMU columns: \(row)")
    let short = Report.parse(makeReport(len: 0x22), side: .right)!
    let srow = DebugRecorder.row(hostTime: 0, side: .left, report: short, raw: makeReport(len: 0x22))
    check(srow.split(separator: ",", omittingEmptySubsequences: false).count == cols.count, "empty IMU columns keep width")

    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("joypointer-test-\(UUID().uuidString)")
    let rec = try! DebugRecorder(directory: dir)
    rec.write(hostTime: 1, side: .right, report: r, raw: raw)
    rec.close()
    let text = try! String(contentsOf: rec.url, encoding: .utf8)
    check(text.split(separator: "\n").count == 2 && text.hasPrefix("host_s,"), "file has header + 1 row")
    try? FileManager.default.removeItem(at: dir)
}

runPointerTests()

print("\(checks - failures)/\(checks) checks passed")
exit(failures == 0 ? 0 : 1)
