import Foundation
import simd
import CoreGraphics

// P0-C tests: synthetic IMU streams through the presentation engine.
// Body frame used here: up (gravity reaction) = +x, pointing axis = +y, so
// right = fwd × up = -z. Real Joy-Con axes are learned at runtime instead.

private let up = SIMD3<Double>(1, 0, 0)
private let fwdAxis = SIMD3<Double>(0, 1, 0)
private let rightAxis = simd_cross(fwdAxis, up)         // (0, 0, -1)
private let oneG = up * AirConstants.accelCountsPerG
private let screen = CGRect(x: 0, y: 0, width: 1920, height: 1080)
private let rate = 100.0                                  // Hz

/// Streams samples rotating at `dps` about `axis` (body frame) for `seconds`.
private func spin(_ e: inout PresentationEngine, ts: inout UInt32, axis: SIMD3<Double>, dps: Double, seconds: Double,
                  accel: SIMD3<Double> = oneG, offset: SIMD3<Double> = .zero) -> [EngineCommand] {
    var out: [EngineCommand] = []
    for _ in 0..<Int((seconds * rate).rounded()) {
        ts &+= UInt32(1_000_000 / rate)
        out += e.motion(MotionInput(timestamp: ts, accel: accel, gyro: axis * dps * AirConstants.gyroCountsPerDps + offset))
    }
    return out
}

private func lastPoint(_ cmds: [EngineCommand]) -> CGPoint? {
    for c in cmds.reversed() { if case .moveTo(let p) = c { return p } }
    return nil
}

private func freshEngine() -> PresentationEngine {
    var e = PresentationEngine(forwardBody: fwdAxis, screen: screen)
    e.smoothing = 1          // exact positions; smoothing has its own test
    e.deadzonePixels = 0
    return e
}

func runPointerTests() {
    let k = 960.0 / 20       // px per degree with the default ±20° half range

    // MotionClock
    do {
        var c = MotionClock()
        check(c.dt(UInt32.max - 4_999) == 0, "first sample has no dt")
        check(near(c.dt(5_000), 0.01, 1e-9), "µs dt across 32-bit wrap")
        check(c.dt(5_000) == 0, "duplicate timestamp → 0")
        check(c.dt(305_000) == 0, "300 ms gap → 0 (not integrated)")
    }

    // Idle: motion never moves the cursor; X starts at centre
    do {
        var e = freshEngine(); var ts: UInt32 = 0
        check(spin(&e, ts: &ts, axis: up, dps: -90, seconds: 0.5).isEmpty, "idle: no pointer output")
        let start = e.press(.aim, screen: screen)
        check(e.state == .tracking && start == [.moveTo(CGPoint(x: 960, y: 540))], "X from idle: centre and track, got \(start)")
    }

    // Yaw right / pitch up map to x / y
    do {
        var e = freshEngine(); var ts: UInt32 = 0
        _ = spin(&e, ts: &ts, axis: up, dps: 0, seconds: 0.1)
        _ = e.press(.aim, screen: screen)
        let p = lastPoint(spin(&e, ts: &ts, axis: up, dps: -50, seconds: 0.2))!     // turn right 10°
        check(near(p.x, 960 + 10 * k, 2) && near(p.y, 540, 1), "yaw right 10° → +\(10 * k) px, got \(p)")
        let q = lastPoint(spin(&e, ts: &ts, axis: rightAxis, dps: 25, seconds: 0.2))! // then tilt up 5°
        check(near(q.y, 540 - 5 * k, 3), "pitch up 5° → y up, got \(q)")
        check(near(q.x, p.x, 6), "pitch does not change x much, got \(q.x) vs \(p.x)")
        let r = lastPoint(spin(&e, ts: &ts, axis: up, dps: -100, seconds: 1))!       // far past the edge
        check(r.x == 1919, "clamped to screen edge, got \(r.x)")
    }

    // Rolled grip: gravity tilted 30° in the body frame; yaw about true vertical stays horizontal
    do {
        var e = freshEngine(); var ts: UInt32 = 0
        let tiltedUp = simd_normalize(SIMD3<Double>(cos(Double.pi / 6), 0, sin(Double.pi / 6)))
        let g = tiltedUp * AirConstants.accelCountsPerG
        _ = spin(&e, ts: &ts, axis: up, dps: 0, seconds: 0.1, accel: g)
        _ = e.press(.aim, screen: screen)
        let p = lastPoint(spin(&e, ts: &ts, axis: tiltedUp, dps: -50, seconds: 0.2, accel: g))!
        check(near(p.x, 960 + 10 * k, 3) && near(p.y, 540, 3), "rolled grip: pure yaw stays horizontal, got \(p)")
    }

    // Only stop() (leaving the mode with C) ends tracking; restart recalibrates to the (new) screen centre
    do {
        var e = freshEngine(); var ts: UInt32 = 0
        _ = spin(&e, ts: &ts, axis: up, dps: 0, seconds: 0.1)
        _ = e.press(.aim, screen: screen)
        _ = spin(&e, ts: &ts, axis: up, dps: -50, seconds: 0.2)
        e.stop()
        check(e.state == .idle, "stop() (C) ends tracking")
        check(spin(&e, ts: &ts, axis: up, dps: 50, seconds: 0.2).isEmpty, "stopped: motion ignored")
        let second = CGRect(x: 1920, y: -200, width: 2560, height: 1440)
        check(e.press(.aim, screen: second) == [.moveTo(CGPoint(x: 3200, y: 520))], "X after C: centre of the new target screen")
        let p = lastPoint(spin(&e, ts: &ts, axis: up, dps: 0, seconds: 0.2))
        check(p == nil || p == CGPoint(x: 3200, y: 520), "old pose not reused after restart, got \(String(describing: p))")
    }

    // X while tracking recentres from the current pose, on the session's screen, and keeps tracking
    do {
        var e = freshEngine(); var ts: UInt32 = 0
        _ = spin(&e, ts: &ts, axis: up, dps: 0, seconds: 0.1)
        _ = e.press(.aim, screen: screen)
        _ = spin(&e, ts: &ts, axis: up, dps: -50, seconds: 0.2)
        let other = CGRect(x: 1920, y: 0, width: 1000, height: 1000)
        check(e.press(.aim, screen: other) == [.moveTo(CGPoint(x: 960, y: 540))] && e.state == .tracking,
              "second X recentres (does not stop)")
        let p = lastPoint(spin(&e, ts: &ts, axis: up, dps: -25, seconds: 0.2))!   // 5° more
        check(near(p.x, 960 + 5 * k, 2), "tracking continues relative to the new pose, got \(p)")
    }

    // R toggles: start at centre → stop and park (hide) the cursor → start again, cursor back
    do {
        var e = freshEngine(); var ts: UInt32 = 0
        _ = spin(&e, ts: &ts, axis: up, dps: 0, seconds: 0.1)
        check(e.press(.toggle, screen: screen) == [.moveTo(CGPoint(x: 960, y: 540))] && e.state == .tracking, "R: centre and track")
        check(!e.wantsCursorHidden, "cursor visible while tracking (no laser)")
        _ = spin(&e, ts: &ts, axis: up, dps: -50, seconds: 0.2)
        check(e.press(.toggle, screen: screen).isEmpty && e.state == .idle, "second R stops, no move")
        check(e.cursorParked && e.wantsCursorHidden, "second R hides the cursor")
        check(spin(&e, ts: &ts, axis: up, dps: 50, seconds: 0.2).isEmpty, "stopped: motion ignored")
        let third = e.press(.toggle, screen: screen)
        check(third == [.moveTo(CGPoint(x: 960, y: 540))] && e.state == .tracking && !e.wantsCursorHidden,
              "third R: recalibrate at centre, cursor shown again")
        let p = lastPoint(spin(&e, ts: &ts, axis: up, dps: 0, seconds: 0.2))
        check(p == nil || p == CGPoint(x: 960, y: 540), "old pose not reused")
        _ = e.press(.toggle, screen: screen)
        _ = e.press(.aim, screen: screen)
        check(e.state == .tracking && !e.cursorParked, "Y from a parked stop also starts and shows the cursor")
        _ = e.press(.toggle, screen: screen)
        e.stop()
        check(!e.wantsCursorHidden, "C (stop) always gives the cursor back")
    }

    // Pen (X held): active only while held AND tracking; stop() lifts it
    do {
        var e = freshEngine()
        e.setPen(held: true)
        check(!e.penActive, "X held while idle: not drawing")
        _ = e.press(.toggle, screen: screen)
        check(e.penActive, "draws once tracking")
        e.setPen(held: false)
        check(!e.penActive, "release lifts the pen")
        e.setPen(held: true)
        e.stop()
        check(!e.penOn && !e.penActive, "C lifts the pen")
    }

    // Ink model: strokes start on pen-down, grow, end on lift; stick press clears
    do {
        var ink = InkModel()
        check(!ink.update(penActive: false, point: CGPoint(x: 1, y: 1)) && ink.isEmpty, "no ink while pen is up")
        check(ink.update(penActive: true, point: CGPoint(x: 10, y: 10)), "pen-down starts a stroke")
        check(ink.update(penActive: true, point: CGPoint(x: 20, y: 10)), "move extends it")
        check(!ink.update(penActive: true, point: CGPoint(x: 20.4, y: 10)), "sub-pixel move ignored")
        check(!ink.update(penActive: true, point: nil), "no point: nothing drawn")
        _ = ink.update(penActive: false, point: CGPoint(x: 30, y: 10))
        _ = ink.update(penActive: true, point: CGPoint(x: 100, y: 100))
        check(ink.strokes.count == 2, "lift then press = a new stroke, got \(ink.strokes.count)")
        check(ink.strokes[0] == [CGPoint(x: 10, y: 10), CGPoint(x: 20, y: 10)], "first stroke points, got \(ink.strokes[0])")
        ink.clear()
        check(ink.isEmpty, "clear removes everything")
        check(ink.update(penActive: true, point: CGPoint(x: 5, y: 5)) && ink.strokes.count == 1, "still held after clear: starts fresh")
    }

    // Presentation screen choice
    do {
        let laptop = DisplayInfo(id: 1, bounds: CGRect(x: 0, y: 0, width: 1512, height: 982), isBuiltin: true, name: "Built-in Retina Display")
        let projector = DisplayInfo(id: 2, bounds: CGRect(x: 1512, y: 0, width: 1920, height: 1080), isBuiltin: false, name: "EPSON PJ")
        let monitor = DisplayInfo(id: 3, bounds: CGRect(x: -2560, y: 0, width: 2560, height: 1440), isBuiltin: false, name: "DELL U2723QE")
        check(ScreenChooser.choose([laptop], cursorDisplay: 1, preference: .auto) == laptop, "auto, laptop only: built-in")
        check(ScreenChooser.choose([laptop, projector], cursorDisplay: 1, preference: .auto) == projector, "auto: external even with the cursor on the laptop")
        check(ScreenChooser.choose([laptop, projector, monitor], cursorDisplay: 1, preference: .auto) == monitor, "auto, two externals, cursor on laptop: the largest")
        check(ScreenChooser.choose([laptop, projector, monitor], cursorDisplay: 2, preference: .auto) == projector, "auto, two externals: the one under the cursor")
        check(ScreenChooser.choose([laptop, projector], cursorDisplay: 1, preference: .underCursor) == laptop, "under cursor")
        check(ScreenChooser.choose([laptop, projector], cursorDisplay: 1, preference: .named("EPSON PJ")) == projector, "named")
        check(ScreenChooser.choose([laptop], cursorDisplay: 1, preference: .named("EPSON PJ")) == laptop, "named but unplugged: falls back to auto")
        check(ScreenChooser.choose([], cursorDisplay: nil, preference: .auto) == nil, "no displays")
        check(ScreenChooser.returnPoint([laptop, projector], cursorDisplay: 2) == CGPoint(x: 756, y: 491), "leaving: back to the built-in centre")
        check(ScreenChooser.returnPoint([laptop, projector], cursorDisplay: 1) == nil, "leaving: already on the built-in, stay")
        check(ScreenChooser.returnPoint([projector, monitor], cursorDisplay: 2) == nil, "leaving: lid closed (no built-in), stay")
    }

    // Entering presentation mode hides the cursor until R or Y starts tracking
    do {
        var e = freshEngine()
        e.parkCursor()
        check(e.wantsCursorHidden && e.state == .idle, "entering: cursor hidden")
        _ = e.press(.next, screen: screen)
        check(e.wantsCursorHidden, "A/B don't bring it back")
        _ = e.press(.toggle, screen: screen)
        check(!e.wantsCursorHidden && e.state == .tracking, "R shows it and starts")
        e.parkCursor()
        check(!e.wantsCursorHidden, "parking ignored while tracking")
        e.stop(); e.parkCursor()
        _ = e.press(.aim, screen: screen)
        check(!e.wantsCursorHidden, "Y shows it too")
        e.stop(); e.parkCursor(); e.stop()
        check(!e.wantsCursorHidden, "C (stop) shows it")
    }

    // Laser dot (ZR held): visible only while held AND tracking; stop() (C) clears it
    do {
        var e = freshEngine()
        e.setLaser(held: true)
        check(!e.laserVisible, "ZR held while idle: hidden")
        _ = e.press(.aim, screen: screen)
        check(e.laserVisible, "shown once tracking while still held")
        check(e.wantsCursorHidden, "dot hides the cursor")
        _ = e.press(.aim, screen: screen)
        check(e.laserVisible, "recentre keeps it while held")
        e.setLaser(held: false)
        check(!e.laserVisible, "release hides it")
        e.setLaser(held: true)
        check(e.laserVisible, "press again shows it")
        e.stop()
        check(!e.laserOn && !e.laserVisible, "C clears it")
    }

    // Slide keys
    do {
        var e = freshEngine()
        check(e.press(.next, screen: screen) == [.nextSlide] && e.press(.previous, screen: screen) == [.previousSlide], "A/B")
        check(e.state == .idle, "slide keys don't start tracking")
    }

    // Bias: learned while still, then no drift while tracking
    do {
        let offset = SIMD3<Double>(-2.55, -14.28, 11.96)          // the bias measured on hardware
        var e = freshEngine(); var ts: UInt32 = 0
        _ = spin(&e, ts: &ts, axis: up, dps: 0, seconds: 2.5, offset: offset)
        check(e.bias.hasEstimate && simd_length(e.bias.bias - offset) < 0.01, "bias learned: \(e.bias.bias)")
        _ = e.press(.aim, screen: screen)
        let p = lastPoint(spin(&e, ts: &ts, axis: up, dps: 0, seconds: 10, offset: offset))
        check(p == nil || hypot(p!.x - 960, p!.y - 540) < 1, "10 s still: no drift, got \(String(describing: p))")

        var raw = freshEngine(); var ts2: UInt32 = 0
        _ = raw.press(.aim, screen: screen)                    // no bias estimate yet
        let d = lastPoint(spin(&raw, ts: &ts2, axis: up, dps: 0, seconds: 10, offset: offset))!
        check(hypot(d.x - 960, d.y - 540) > 100, "without bias the same 10 s drifts (control), got \(d)")
    }

    // Bias window rejects motion and non-1 g
    do {
        var b = GyroBiasEstimator()
        var ts: UInt32 = 0, clock = MotionClock()
        for i in 0..<300 {   // 3 s of 30-count wobble: never still
            ts &+= 10_000
            b.add(MotionInput(timestamp: ts, accel: oneG, gyro: SIMD3(i % 2 == 0 ? 15 : -15, 0, 0)), dt: clock.dt(ts))
        }
        check(!b.hasEstimate, "wobble is not 'still'")
        for _ in 0..<300 {
            ts &+= 10_000
            b.add(MotionInput(timestamp: ts, accel: oneG * 1.5, gyro: .zero), dt: clock.dt(ts))
        }
        check(!b.hasEstimate, "1.5 g (moving) is not 'still'")
    }

    // Smoothing and deadzone
    do {
        var e = PresentationEngine(forwardBody: fwdAxis, screen: screen)   // default smoothing 0.5
        var ts: UInt32 = 0
        _ = spin(&e, ts: &ts, axis: up, dps: 0, seconds: 0.1)
        _ = e.press(.aim, screen: screen)
        let first = lastPoint(spin(&e, ts: &ts, axis: up, dps: -500, seconds: 0.02))!  // 10° in 2 samples
        check(first.x < 960 + 10 * k - 50, "smoothing lags a fast jump, got \(first.x)")
        let settled = lastPoint(spin(&e, ts: &ts, axis: up, dps: 0, seconds: 0.3))!
        check(near(settled.x, 960 + 10 * k, 1), "then settles, got \(settled.x)")
        check(spin(&e, ts: &ts, axis: up, dps: 0.05, seconds: 0.05).isEmpty, "sub-deadzone motion emits nothing")
    }

    // Pointing-axis learner
    do {
        var l = PointingAxisLearner()
        for i in 0..<30 { l.add(SIMD3(0, AirConstants.accelCountsPerG, 0) + SIMD3(Double(i % 3), 0, 0)) }
        if case .success(let v) = l.result() { check(simd_length(v - SIMD3(0, 1, 0)) < 0.01, "learned +y") }
        else { check(false, "learner should succeed") }
        var m = PointingAxisLearner()
        for i in 0..<30 { m.add(SIMD3(0, AirConstants.accelCountsPerG * (i % 2 == 0 ? 1.6 : 0.4), 0)) }
        check(m.result() == .failure(.moving), "shaking rejected")
        check(PointingAxisLearner().result() == .failure(.tooFewSamples), "empty rejected")
    }

    // Straight-up calibration is flagged but still usable
    do {
        var e = freshEngine(); var ts: UInt32 = 0
        _ = spin(&e, ts: &ts, axis: up, dps: 0, seconds: 0.1, accel: fwdAxis * AirConstants.accelCountsPerG)
        _ = e.press(.aim, screen: screen)
        check(e.lastCalibrationDegenerate, "pointing at the ceiling is flagged")
    }
}
