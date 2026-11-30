# JoyPointer

English · [繁體中文](README.zh-TW.md)

Turn a right **Nintendo Switch 2 Joy-Con 2** into a Mac mouse **and** a presentation remote: slide it on the desk like a mouse, or lift it, aim at the screen and use it as an air pointer with a red laser dot and an on-screen pen.

A small macOS menu bar app. No drivers, no SIP changes, no root: it talks to the Joy-Con over Bluetooth LE and posts ordinary mouse and keyboard events.

Built on [JoyMouse](https://github.com/myles-dean/joymouse) (MIT), whose Bluetooth protocol code is adapted from [WaveBird](https://github.com/murphyjt/wavebird) (MIT). See [Credits](#credits-and-disclaimer).

## Features

- **Desktop mouse**: the Joy-Con 2's optical sensor moves the pointer (from JoyMouse), with remappable buttons.
- **Presentation mode** (press **C**):
  - **Air pointer**: aim at the screen centre and press **R**; the pointer jumps to the centre and follows the Joy-Con. Yaw and pitch are measured against real gravity, so a tilted grip doesn't skew the motion.
  - **Laser dot**: hold **ZR** for a red dot drawn above every app, with the system cursor hidden.
  - **Pen**: hold **X** to draw red ink on screen; press the stick to clear it.
  - **Slides**: **A** / **B** send → / ← (Keynote, PowerPoint, PDF viewers, browser slides).
  - **Recentre** any time with **Y**; press **R** again to stop and hide the cursor.
- **Connections off**: tell the Mac to ignore the Joy-Con without forgetting its pairing.
- **Diagnostics**: IMU capture to CSV, rest and rotation tests (used to measure the hardware, see [Measured on hardware](#measured-on-hardware)).

## Requirements

- macOS 14 Sonoma or later (Apple Silicon or Intel; only tested on Apple Silicon)
- A right Joy-Con 2 (presentation mode uses the right Joy-Con only)

## Install

### Prebuilt app

Unzip `JoyPointer-<version>.zip` and move **JoyPointer.app** to Applications. The app is self-signed and not notarized, so macOS blocks the first launch: open **System Settings → Privacy & Security** and click **Open Anyway**.

### Build from source

Needs the Xcode Command Line Tools (Swift 5.9+). No Xcode project, no dependencies.

```bash
./build.sh
```

```bash
ARCHS="arm64 x86_64" ./build.sh
```

```bash
Tests/run.sh
```

The first command builds `build/JoyPointer.app` for this Mac, the second a universal build, the third runs the test suite on synthetic data (no Joy-Con needed).

## First-time setup

1. Open JoyPointer. It lives in the **menu bar** only (no window, no Dock icon). On a notched MacBook a full menu bar can hide it behind the notch.
2. Allow **Bluetooth**, then add JoyPointer under **System Settings → Privacy & Security → Accessibility** (needed to move the pointer and press keys).
   With the default ad-hoc signature, every rebuild invalidates this permission: remove JoyPointer from the list with **−** and add it again. Building with `SIGN_IDENTITY="<your code-signing identity>"` avoids that.
3. **Pair**: turn off the Switch 2 (or put it in airplane mode), choose **Sync Joy-Con 2…**, then immediately hold the small sync button on the Joy-Con's rail until the lights sweep. After that, any button press reconnects it.
4. **Learn the pointing direction**: **Presentation → Learn Pointing Direction…**, then within 3 seconds point the end of the Joy-Con you aim with **straight at the ceiling** and hold still until it buzzes twice. It is saved for later launches.

Only one app can use a Joy-Con at a time, so quit JoyMouse or similar apps first.

## Presentation mode

Press **C** to switch modes (the Joy-Con buzzes). In presentation mode the menu bar icon shows a dot next to the pointer, and the cursor stays hidden until you press R or Y.

| Button | Desktop mode (default) | Presentation mode |
|---|---|---|
| C | Switch to presentation mode (cursor hidden until R or Y) | Stop tracking, show the cursor, clear the ink, back to desktop mode |
| R | Left click | Start at the screen centre and track; press again to stop and **hide the cursor** |
| Y | Space | Start like R; while tracking, recentre on the current aim (keeps tracking) |
| X (hold) | Mission Control | Pen: draw red ink along the pointer while tracking |
| Stick press | Middle click | Clear all ink |
| ZR (hold) | Right click | Red laser dot while tracking, cursor hidden |
| A | Return | Next slide (→) |
| B | Escape | Previous slide (←) |
| Slide on desk / stick | Move / scroll | Off |

**Typical flow**: C → aim at the centre → R → present (A/B, hold ZR to point, hold X to draw, stick press to clear) → Y if the pointer drifts → R to park the cursor out of sight → C when done.

**External displays**: entering presentation mode moves the cursor to the presentation screen, which by default is the external display (projector or monitor) when one is connected, otherwise the built-in one. Leaving with C moves it back to the built-in display (unless it's already there, or the lid is closed). The pointer stays on that screen until you leave the mode.

Slide keys go to the frontmost app, so click the slideshow once before presenting. Presentation mode has no click; switch back with C to click a link or a video.

### Tuning (menu → Presentation)

| Setting | Options | Effect |
|---|---|---|
| Presentation Screen | Auto (default), Screen Under the Cursor, or a specific display | Auto picks an external display if one is connected (the largest, or the one under the cursor if there are several) |
| Range | ±10°, ±15°, ±20° (default), ±30° | How far you turn from the centre to reach the screen edge; smaller = more sensitive |
| Smoothing | Off, Light (default), Strong | Steadier pointer vs. less lag |
| Invert Horizontal / Vertical | on / off | Flip a direction if it moves the wrong way |
| Learn Pointing Direction… | | Redo after changing grip, or if motion looks diagonal |

## Connections off

**Turn Connections Off** stops scanning, drops the connection, and ignores the Joy-Con's wake adverts (even ones addressed to this Mac) until you turn connections back on. The pairing is kept: **Turn Connections On** and press any button to reconnect, no re-sync needed.

The Joy-Con does **not** reconnect to the Switch 2 by itself afterwards (tested 2026-12-01); attach it to the console to re-pair.

## How it works

The air pointer lives in [Sources/PointerEngine.swift](Sources/PointerEngine.swift), pure Swift + simd, covered by the tests.

- The gyro is integrated into a quaternion (bias removed), with `dt` from the Joy-Con's own microsecond timestamp. Gaps over 100 ms are skipped rather than integrated.
- At calibration, gravity defines "up"; yaw and pitch are angles about the true vertical and horizontal, relative to the calibration pose.
- `x = centre + k·yaw`, `y = centre − k·pitch`, where `k` comes from the Range setting; the pointer is clamped to the screen.
- Gyro bias is re-estimated whenever the Joy-Con is still for 1 s (every axis within 16 counts and |accel| ≈ 1 g), in desktop mode and while the pointer is idle.
- A light low-pass filter and a 0.3 px dead zone steady the output.
- In presentation mode, turning the Joy-Con faster than about 1.5 °/s counts as activity, so the 5-minute idle disconnect doesn't trigger while you are presenting. Lying on the table doesn't count.
- There is no magnetometer, so yaw drifts over long sessions; press Y to recentre.

The laser dot ([Sources/LaserOverlay.swift](Sources/LaserOverlay.swift)) and ink ([Sources/InkOverlay.swift](Sources/InkOverlay.swift)) are click-through overlay windows that join every Space and float above full-screen apps. The system cursor is always drawn above every window, so to keep it from covering the dot JoyPointer hides it, which a background app can only do through the **undocumented** WindowServer property `SetsCursorInBackground`. It is looked up at runtime; if a future macOS removes it, the dot still works and the cursor simply stays visible.

## Measured on hardware

Right Joy-Con 2 on macOS 27.2, 2026-11-30. These settle values that existing projects disagree on.

| What | Result |
|---|---|
| Feature mask | `0x17` (buttons, sticks, IMU, optical) streams **IMU and optical together** |
| Report | 63 bytes (0x3F), about 67 reports/s (~15 ms apart) |
| Counter at 0x00 | ≈ 1,000 ticks/s: milliseconds |
| Motion timestamp at 0x2A | ≈ 996,000 ticks/s: microseconds |
| Accelerometer at 0x30 | 4096 counts = 1 g (measured \|a\| = 4108 at rest) |
| Gyroscope at 0x36 | ≈ 16 counts per °/s (one 360° turn measured 15.87; 16.384 used, the common ±2000 °/s range). This rules out the 133.3 used by JoyCon2Mac |
| Gyro bias at rest (10 s) | up to 14 counts (≈ 0.87 °/s): about 9° of drift in 10 s if not removed |
| Gyro noise | 0.9 to 1.9 counts std (≈ 0.06 to 0.11 °/s) |

The gyro scale comes from a single hand-turned rotation, so it has a few percent of uncertainty.

## Diagnostics

The **Debug (P0-A)** menu was used to take the measurements above:

- IMU state (absent / all zero / live) and packet rate
- **Feature Mask**: `0x13`, `0x17` (default), `0x37`, `0x3F`, `0xFF`, re-sent to a connected Joy-Con immediately
- **Record Raw Reports (CSV)** to `~/Library/Logs/JoyPointer/captures/`, analysed with [Tools/analyze_capture.py](Tools/analyze_capture.py) (Python standard library only)
- **Rest Test 10 s / 60 s**: gyro bias, noise, accelerometer magnitude
- **Rotation Test**: integrates the gyro over a known turn to get its scale

Results go to **Show Log** (`~/Library/Logs/JoyPointer.log`).

## Status and limitations

- Hands-on tested by the author with a right Joy-Con 2 on an Apple Silicon Mac. The test suite (108 checks on synthetic data) covers the decoder, diagnostics, the presentation state machine and the pointer maths.
- Tested in **PowerPoint full-screen slideshow** (2026-12-01): the air pointer, laser dot and pen all work on top of it.
- Tested with an external display (2026-12-01), moving the cursor there by hand; the automatic move to and from it was added afterwards and is not yet tested on hardware.
- Not systematically tested yet: Keynote full-screen playback, sleep/wake reconnects, long sessions, Intel Macs.
- Ink is an overlay on the screen, not saved into the slides, and is not cleared automatically on slide change.
- Presentation mode supports the right Joy-Con only.
- The app is self-signed and not notarized.

## Compared with existing projects

Using a Joy-Con 2 as a Mac desk mouse, or a Joy-Con as a slide clicker, is already well covered. JoyPointer doesn't redo those; it combines them into a presentation tool. Survey of GitHub and the web, 2026-12-01; it may have missed something.

| Feature | Existing projects | JoyPointer |
|---|---|---|
| Joy-Con 2 optical mouse on macOS | [JoyMouse](https://github.com/myles-dean/joymouse), [NX2mac](https://github.com/Infinite00857/NX2mac), [deskpuck](https://github.com/Pyronewbic/deskpuck), [joyglide](https://github.com/opsthomaz/joyglide) | Reuses JoyMouse |
| Joy-Con 2 gyro pointer on macOS | NX2mac (lift to use, hold to centre), [JoyCon2Mac](https://github.com/OZORDI/JoyCon2Mac) (needs SIP disabled) | One press calibrates to the screen centre; gravity-referenced yaw/pitch; no SIP changes |
| Joy-Con slide clicker | [ukyo-clicker](https://github.com/rafalkrol-xyz/ukyo-clicker), [joycon2click](https://github.com/mscherer/joycon2click) and others | A / B |
| Laser pointer | [joy-presenter](https://github.com/maruta/joy-presenter), [Joycon_Presentation_Remote](https://github.com/leoshome/Joycon_Presentation_Remote) (original Joy-Con, Windows / PowerPoint) | Joy-Con 2 on macOS; a system-wide overlay that doesn't depend on the slideshow app, with the cursor hidden |
| On-screen pen | None found for Joy-Con | Hold X to draw, stick press to clear |
| Protocol measurements | Gyro scales in existing projects disagree | See [Measured on hardware](#measured-on-hardware) |

## Credits and disclaimer

- Based on [myles-dean/joymouse](https://github.com/myles-dean/joymouse) (MIT), whose Bluetooth protocol code is adapted from [WaveBird](https://github.com/murphyjt/wavebird) (MIT). See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
- Protocol research: [ndeadly/switch2_controller_research](https://github.com/ndeadly/switch2_controller_research), [joy2-rs](https://github.com/2vincentLin/joy2-rs), [JoyCon2Mac](https://github.com/OZORDI/JoyCon2Mac). No code was copied from the latter two.
- JoyPointer is not affiliated with or endorsed by Nintendo. Joy-Con and Nintendo Switch are trademarks of Nintendo.

## License

MIT, see [LICENSE](LICENSE).
