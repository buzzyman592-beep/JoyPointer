import Foundation
import simd
import CoreGraphics

// P0-C: air pointer for presentation mode. Pure logic (Foundation + simd),
// driven by Tests/ with synthetic motion; the app only feeds it reports and
// performs the commands it returns.
//
// Measured on hardware (README): accel 4096 counts = 1 g, gyro ≈ 16.4 counts
// per °/s, motion timestamp in µs. Which body axis points at the screen is
// learned per user (point at the ceiling), not assumed.

enum AirConstants {
    static let accelCountsPerG = 4096.0
    static let gyroCountsPerDps = 16.384
}

/// One IMU sample in raw counts.
struct MotionInput {
    var timestamp: UInt32          // µs
    var accel: SIMD3<Double>
    var gyro: SIMD3<Double>

    init(timestamp: UInt32, accel: SIMD3<Double>, gyro: SIMD3<Double>) {
        self.timestamp = timestamp; self.accel = accel; self.gyro = gyro
    }

    init?(_ imu: IMURaw?) {
        guard let m = imu, !m.isAllZero else { return nil }
        timestamp = m.motionTimestamp
        accel = SIMD3(Double(m.accel.x), Double(m.accel.y), Double(m.accel.z))
        gyro = SIMD3(Double(m.gyro.x), Double(m.gyro.y), Double(m.gyro.z))
    }
}

/// dt from the device's µs clock. Duplicates and gaps (> 100 ms) give 0, so a
/// dropout is never integrated as one long rotation.
struct MotionClock {
    private var last: UInt32?
    mutating func reset() { last = nil }
    mutating func dt(_ ts: UInt32) -> Double {
        defer { last = ts }
        guard let l = last else { return 0 }
        let d = Double(ts &- l) / 1_000_000
        return d > 0 && d < 0.1 ? d : 0
    }
}

/// Learns gyro bias from stretches where the Joy-Con is still: every axis stays
/// within `maxRange` counts and |accel| ≈ 1 g for `windowSeconds`.
struct GyroBiasEstimator {
    var bias = SIMD3<Double>(repeating: 0)
    private(set) var hasEstimate = false
    var maxRange = 16.0            // counts (~1 °/s); hardware noise std was 0.9–1.9
    var windowSeconds = 1.0
    var blend = 0.3                // weight of each new window once we have an estimate

    private var sum = SIMD3<Double>(repeating: 0)
    private var lo = SIMD3<Double>(repeating: .infinity)
    private var hi = SIMD3<Double>(repeating: -.infinity)
    private var n = 0
    private var elapsed = 0.0

    mutating func seed(_ b: SIMD3<Double>) { bias = b; hasEstimate = true }

    mutating func add(_ s: MotionInput, dt: Double) {
        let g = simd_length(s.accel) / AirConstants.accelCountsPerG
        lo = simd_min(lo, s.gyro); hi = simd_max(hi, s.gyro)
        guard abs(g - 1) < 0.1, (hi - lo).max() <= maxRange else { resetWindow(); return }
        sum += s.gyro; n += 1; elapsed += dt
        guard elapsed >= windowSeconds, n > 0 else { return }
        let mean = sum / Double(n)
        bias = hasEstimate ? bias + blend * (mean - bias) : mean
        hasEstimate = true
        resetWindow()
    }

    private mutating func resetWindow() {
        sum = .zero; n = 0; elapsed = 0
        lo = SIMD3(repeating: .infinity); hi = SIMD3(repeating: -.infinity)
    }
}

/// Orientation relative to the calibration pose, as yaw/pitch about the real
/// vertical (from gravity at calibration), so holding the Joy-Con rolled does
/// not swap the axes.
struct AirOrientation {
    var forwardBody: SIMD3<Double>          // unit vector in body frame that points at the screen
    private var q = simd_quatd(ix: 0, iy: 0, iz: 0, r: 1)   // body(now) → body(at calibration)
    private var up = SIMD3<Double>(0, 0, 1), fwd = SIMD3<Double>(1, 0, 0), right = SIMD3<Double>(0, -1, 0)
    private var pitch0 = 0.0

    init(forwardBody: SIMD3<Double>) { self.forwardBody = simd_normalize(forwardBody) }

    /// Returns false if the pose was degenerate (pointing almost straight up/down);
    /// it still calibrates, using the body axis most perpendicular to gravity.
    @discardableResult
    mutating func calibrate(accel: SIMD3<Double>) -> Bool {
        q = simd_quatd(ix: 0, iy: 0, iz: 0, r: 1)
        up = simd_length(accel) > 1e-6 ? simd_normalize(accel) : SIMD3(0, 0, 1)
        var ok = true
        var h = forwardBody - simd_dot(forwardBody, up) * up
        if simd_length(h) < 0.2 {
            ok = false
            let axes = [SIMD3<Double>(1, 0, 0), SIMD3(0, 1, 0), SIMD3(0, 0, 1)]
            let a = axes.min { abs(simd_dot($0, up)) < abs(simd_dot($1, up)) }!
            h = a - simd_dot(a, up) * up
        }
        fwd = simd_normalize(h)
        right = simd_cross(fwd, up)
        pitch0 = 0
        pitch0 = rawAngles().pitch
        return ok
    }

    mutating func integrate(gyroDps w: SIMD3<Double>, dt: Double) {
        let rad = w * (Double.pi / 180)
        let angle = simd_length(rad) * dt
        guard angle > 0 else { return }
        q = simd_normalize(q * simd_quatd(angle: angle, axis: simd_normalize(rad)))
    }

    private func rawAngles() -> (yaw: Double, pitch: Double) {
        let f = q.act(forwardBody)
        let x = simd_dot(f, fwd), y = simd_dot(f, right), z = simd_dot(f, up)
        let deg = 180 / Double.pi
        return (atan2(y, x) * deg, atan2(z, (x * x + y * y).squareRoot()) * deg)
    }

    /// Degrees from the calibration pose: yaw > 0 = turned right, pitch > 0 = tilted up
    /// (if the IMU axes are right-handed; the app has invert switches for the rest).
    var angles: (yaw: Double, pitch: Double) {
        let a = rawAngles()
        return (a.yaw, a.pitch - pitch0)
    }
}

/// yaw/pitch → screen point (CG global coordinates, y down).
struct ScreenMapping {
    var screen: CGRect
    var halfRangeDegrees = 20.0     // turning this far moves from the centre to the left/right edge
    var invertX = false
    var invertY = false

    var center: CGPoint { CGPoint(x: screen.midX, y: screen.midY) }

    func point(yaw: Double, pitch: Double) -> CGPoint {
        let k = (screen.width / 2) / halfRangeDegrees
        let x = screen.midX + (invertX ? -1 : 1) * k * yaw
        let y = screen.midY - (invertY ? -1 : 1) * k * pitch
        return CGPoint(x: min(max(x, screen.minX), screen.maxX - 1),
                       y: min(max(y, screen.minY), screen.maxY - 1))
    }
}

enum EngineCommand: Equatable {
    case moveTo(CGPoint)
    case nextSlide
    case previousSlide
}

enum PresentationButton { case toggle, aim, next, previous }

/// The presentation-mode state machine (spec §2, plus changes from hands-on use, 2026-11-30/12-01):
///   Toggle (R): idle → calibrate to the screen centre and track; tracking → stop and
///     hide the system cursor (it comes back on the next start or when leaving the mode).
///   Aim (Y): idle → start like R; tracking → recalibrate to the centre (never stops).
///   Pen (X held): draws ink along the pointer while tracking (see InkModel).
///   Laser (ZR held): the red dot shows while ZR is held and tracking is on.
///   Leaving presentation mode (C) calls stop(), which also turns the dot off.
/// Callers pass button *press edges* only, so holding Y recalibrates once.
struct PresentationEngine {
    enum State: Equatable { case idle, tracking }
    private(set) var state = State.idle
    private(set) var laserOn = false
    var laserVisible: Bool { state == .tracking && laserOn }
    private(set) var penOn = false
    var penActive: Bool { state == .tracking && penOn }
    /// Set when R stops tracking: the cursor is parked out of sight until tracking restarts.
    private(set) var cursorParked = false
    /// The system cursor should be hidden: parked, or covered by the red dot.
    var wantsCursorHidden: Bool { cursorParked || laserVisible }
    var orientation: AirOrientation
    var mapping: ScreenMapping
    var bias = GyroBiasEstimator()
    var smoothing = 0.5             // 1 = raw, smaller = smoother (EMA weight of each new point)
    var deadzonePixels = 0.3

    private var clock = MotionClock()
    private var accelAvg: SIMD3<Double>?
    private var smoothed: CGPoint?
    private(set) var lastCalibrationDegenerate = false

    init(forwardBody: SIMD3<Double>, screen: CGRect) {
        orientation = AirOrientation(forwardBody: forwardBody)
        mapping = ScreenMapping(screen: screen)
    }

    /// Feed every report (also while idle: it keeps the bias and accel average fresh).
    mutating func motion(_ s: MotionInput) -> [EngineCommand] {
        let dt = clock.dt(s.timestamp)
        accelAvg = accelAvg.map { $0 + 0.3 * (s.accel - $0) } ?? s.accel
        guard state == .tracking else {
            bias.add(s, dt: dt)
            return []
        }
        orientation.integrate(gyroDps: (s.gyro - bias.bias) / AirConstants.gyroCountsPerDps, dt: dt)
        let a = orientation.angles
        let target = mapping.point(yaw: a.yaw, pitch: a.pitch)
        guard let prev = smoothed else { smoothed = target; return [.moveTo(target)] }
        let next = CGPoint(x: prev.x + smoothing * (target.x - prev.x), y: prev.y + smoothing * (target.y - prev.y))
        guard hypot(next.x - prev.x, next.y - prev.y) >= deadzonePixels else { return [] }
        smoothed = next
        return [.moveTo(next)]
    }

    /// `screen` is used when tracking starts (the target screen for this session).
    mutating func press(_ b: PresentationButton, screen: CGRect) -> [EngineCommand] {
        switch b {
        case .toggle:
            if state == .tracking {
                stop()
                cursorParked = true
                return []
            }
            return start(screen)
        case .aim:
            return state == .idle ? start(screen) : recalibrate()
        case .next: return [.nextSlide]
        case .previous: return [.previousSlide]
        }
    }

    /// ZR down / up. Fed from the button state, so a release always hides the dot.
    mutating func setLaser(held: Bool) { laserOn = held }

    /// X down / up, fed from the button state like the laser.
    mutating func setPen(held: Bool) { penOn = held }

    /// Entering presentation mode: hide the cursor until R or Y starts tracking.
    mutating func parkCursor() {
        if state == .idle { cursorParked = true }
    }

    private mutating func start(_ screen: CGRect) -> [EngineCommand] {
        mapping.screen = screen
        state = .tracking
        cursorParked = false
        return recalibrate()
    }

    /// Leaves the cursor where it is (and visible); turns the laser dot off. Used when
    /// leaving presentation mode (C), on disconnect and sleep.
    mutating func stop() {
        state = .idle
        laserOn = false
        penOn = false
        cursorParked = false
        smoothed = nil
    }

    private mutating func recalibrate() -> [EngineCommand] {
        lastCalibrationDegenerate = !orientation.calibrate(accel: accelAvg ?? SIMD3(0, 0, AirConstants.accelCountsPerG))
        let c = mapping.center
        smoothed = c
        return [.moveTo(c)]
    }
}

/// Learns which body axis points forward: hold the Joy-Con pointing straight up,
/// and gravity's reaction (what the accelerometer reads) lies along that axis.
struct PointingAxisLearner {
    private var sum = SIMD3<Double>(repeating: 0)
    private var samples: [SIMD3<Double>] = []

    mutating func add(_ accel: SIMD3<Double>) { samples.append(accel); sum += accel }

    /// Unit vector, or nil with a reason if the Joy-Con was moving or not vertical-ish.
    func result() -> Result<SIMD3<Double>, LearnError> {
        guard samples.count >= 10 else { return .failure(.tooFewSamples) }
        let mean = sum / Double(samples.count)
        let g = simd_length(mean) / AirConstants.accelCountsPerG
        guard abs(g - 1) < 0.15 else { return .failure(.moving) }
        let spread = samples.map { simd_length($0 - mean) }.max()! / AirConstants.accelCountsPerG
        guard spread < 0.2 else { return .failure(.moving) }
        return .success(simd_normalize(mean))
    }

    enum LearnError: Error, Equatable { case tooFewSamples, moving }
}

/// Pen strokes in CG global coordinates. A stroke starts when the pen becomes active,
/// grows with each pointer position, and ends when the pen lifts (or tracking stops).
struct InkModel {
    private(set) var strokes: [[CGPoint]] = []
    private var drawing = false
    var minStep: CGFloat = 1.0          // px between stored points

    var isEmpty: Bool { strokes.isEmpty }

    /// Returns true if the strokes changed (the overlay needs a redraw).
    @discardableResult
    mutating func update(penActive: Bool, point: CGPoint?) -> Bool {
        guard penActive, let p = point else {
            drawing = false
            return false
        }
        if !drawing {
            strokes.append([p])
            drawing = true
            return true
        }
        guard let last = strokes[strokes.count - 1].last, hypot(p.x - last.x, p.y - last.y) >= minStep else { return false }
        strokes[strokes.count - 1].append(p)
        return true
    }

    mutating func clear() {
        strokes.removeAll()
        drawing = false
    }
}

/// Which screen the air pointer uses when tracking starts.
/// auto: an external display if one is connected (the projector), else the built-in one.
/// underCursor: the screen the cursor is on. named: a specific display by name, falling
/// back to auto when it isn't connected.
enum ScreenPreference: Equatable {
    case auto, underCursor, named(String)
}

struct DisplayInfo: Equatable {
    var id: UInt32
    var bounds: CGRect
    var isBuiltin: Bool
    var name: String
}

enum ScreenChooser {
    static func choose(_ displays: [DisplayInfo], cursorDisplay: UInt32?, preference: ScreenPreference) -> DisplayInfo? {
        guard !displays.isEmpty else { return nil }
        let underCursor = displays.first { $0.id == cursorDisplay }
        switch preference {
        case .underCursor:
            return underCursor ?? displays[0]
        case .named(let n):
            if let d = displays.first(where: { $0.name == n }) { return d }
            return choose(displays, cursorDisplay: cursorDisplay, preference: .auto)
        case .auto:
            let external = displays.filter { !$0.isBuiltin }
            if external.isEmpty { return underCursor ?? displays[0] }
            // Several externals: the one under the cursor if any, else the largest.
            if let u = underCursor, !u.isBuiltin { return u }
            return external.max { $0.bounds.width * $0.bounds.height < $1.bounds.width * $1.bounds.height }
        }
    }

    /// Where the cursor goes when leaving presentation mode: the centre of the built-in
    /// display, or nil (stay put) if the cursor is already on it or there is none (lid closed).
    static func returnPoint(_ displays: [DisplayInfo], cursorDisplay: UInt32?) -> CGPoint? {
        guard let b = displays.first(where: { $0.isBuiltin }), b.id != cursorDisplay else { return nil }
        return CGPoint(x: b.bounds.midX, y: b.bounds.midY)
    }
}
