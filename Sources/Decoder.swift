import Foundation

// Pure parsing of Joy-Con 2 input report 0x05. Foundation only, so the test
// runner (Tests/run.sh) can compile it without the app.
//
// Layout sources (all community reverse engineering, none from Nintendo):
//   buttons/sticks/optical/battery: JoyMouse (WaveBird, ndeadly research)
//   0x00..0x03 counter, 0x2A..0x2D motion timestamp: joy2-rs controller.rs
//   0x30..0x35 accel, 0x36..0x3B gyro (int16 LE): joy2-rs, JoyCon2Mac, joycon2cpp
// UNVERIFIED on our hardware until P0-A capture: whether optical and IMU are
// populated together, timestamp units, gyro scale and axis directions.

enum Side: String, Codable { case left = "L", right = "R" }

struct StickCal {
    var nX: Int, nY: Int, maxX: Int, maxY: Int, minX: Int, minY: Int

    // 9 bytes at 0x28 of the 0x40-byte flash block, packed 12-bit pairs.
    static func parse(_ block: Data) -> StickCal? {
        let b = Array(block)
        guard b.count >= 0x28 + 9 else { return nil }
        let o = 0x28
        func pair(_ i: Int) -> (Int, Int) {
            (Int(b[i]) | (Int(b[i + 1] & 0x0F) << 8), Int(b[i + 1] >> 4) | (Int(b[i + 2]) << 4))
        }
        let n = pair(o), mx = pair(o + 3), mn = pair(o + 6)
        let cal = StickCal(nX: n.0, nY: n.1, maxX: mx.0, maxY: mx.1, minX: mn.0, minY: mn.1)
        return [cal.nX, cal.nY, cal.maxX, cal.maxY, cal.minX, cal.minY].contains(0) ? nil : cal
    }

    // -1...1
    func axis(_ raw: Int, _ neutral: Int, _ above: Int, _ below: Int) -> Double {
        let d = raw - neutral
        let v = d >= 0 ? Double(d) / Double(above) : Double(d) / Double(below)
        return max(-1, min(1, v))
    }
}

/// Raw IMU block. Values are left in sensor counts on purpose: the two
/// reference projects disagree on the gyro scale (see IMUScale).
struct IMURaw: Equatable {
    var motionTimestamp: UInt32          // 0x2A..0x2D, unit unknown (estimated at runtime)
    var accel: (x: Int16, y: Int16, z: Int16)
    var gyro: (x: Int16, y: Int16, z: Int16)

    var isAllZero: Bool {
        accel.x == 0 && accel.y == 0 && accel.z == 0 && gyro.x == 0 && gyro.y == 0 && gyro.z == 0
    }

    static func == (a: IMURaw, b: IMURaw) -> Bool {
        a.motionTimestamp == b.motionTimestamp && a.accel == b.accel && a.gyro == b.gyro
    }
}

enum IMUScale {
    /// Both references agree: 4096 counts = 1 g.
    static let accelCountsPerG = 4096.0
    /// Candidates, counts per (deg/s). They differ by 8x; the rotation test decides.
    static let gyroCandidates: [(name: String, countsPerDps: Double)] = [
        ("JoyCon2Mac/joycon2cpp (48000 = 360°/s)", 48000.0 / 360.0),
        ("joy2-rs (6048 = 360°/s)", 6048.0 / 360.0),
    ]
}

struct Report {
    static let minLength = 0x22
    static let imuEnd = 0x3C

    var length: Int
    var counter: UInt32                  // 0x00..0x03
    var buttons: UInt32
    var stickRaw: (x: Int, y: Int)
    var mouseX: UInt16
    var mouseY: UInt16
    var batteryMV: Int
    var imu: IMURaw?                     // nil when the report is too short to hold it

    static func parse(_ data: Data, side: Side) -> Report? {
        let b = Array(data)
        guard b.count >= minLength else { return nil }
        func u16(_ i: Int) -> UInt16 { UInt16(b[i]) | UInt16(b[i + 1]) << 8 }
        func i16(_ i: Int) -> Int16 { Int16(bitPattern: u16(i)) }
        func u32(_ i: Int) -> UInt32 { UInt32(u16(i)) | UInt32(u16(i + 2)) << 16 }

        let s = side == .left ? 0x0A : 0x0D
        let sx = Int(b[s]) | (Int(b[s + 1] & 0x0F) << 8)
        let sy = Int(b[s + 1] >> 4) | (Int(b[s + 2]) << 4)
        var imu: IMURaw?
        if b.count >= imuEnd {
            imu = IMURaw(motionTimestamp: u32(0x2A),
                         accel: (i16(0x30), i16(0x32), i16(0x34)),
                         gyro: (i16(0x36), i16(0x38), i16(0x3A)))
        }
        return Report(
            length: b.count,
            counter: u32(0x00),
            buttons: u32(0x04),
            stickRaw: (sx, sy),
            mouseX: u16(0x10),
            mouseY: u16(0x12),
            batteryMV: Int(u16(0x1F)),
            imu: imu
        )
    }
}
