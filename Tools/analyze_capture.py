#!/usr/bin/env python3
"""Summarise a JoyPointer capture CSV (Debug > Record Raw Reports).

    python3 Tools/analyze_capture.py ~/Library/Logs/JoyPointer/captures/capture-XXXX.csv
    python3 Tools/analyze_capture.py capture.csv --from 2 --to 12   # only a time window (s)

Standard library only. Prints facts measured from the file; it does not guess
units it cannot measure.
"""
import argparse
import csv
import math
import statistics as st


def fit_rate(xs, ys):
    """Least-squares slope of ys over xs, or None."""
    n = len(xs)
    if n < 10:
        return None
    mx, my = sum(xs) / n, sum(ys) / n
    den = sum((x - mx) ** 2 for x in xs)
    if den <= 0:
        return None
    return sum((x - mx) * (y - my) for x, y in zip(xs, ys)) / den


def unwrap32(vals):
    out, acc, last = [], 0, None
    for v in vals:
        if last is not None:
            acc += (v - last) % (1 << 32)
        out.append(acc)
        last = v
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("csv")
    ap.add_argument("--from", dest="t0", type=float, default=None, help="seconds from capture start")
    ap.add_argument("--to", dest="t1", type=float, default=None)
    a = ap.parse_args()

    with open(a.csv, newline="") as f:
        rows = list(csv.DictReader(f))
    if not rows:
        print("empty capture")
        return 1
    start = float(rows[0]["host_s"])
    for r in rows:
        r["t"] = float(r["host_s"]) - start
    if a.t0 is not None:
        rows = [r for r in rows if r["t"] >= a.t0]
    if a.t1 is not None:
        rows = [r for r in rows if r["t"] <= a.t1]
    if len(rows) < 2:
        print("too few rows in window")
        return 1

    t = [r["t"] for r in rows]
    dur = t[-1] - t[0]
    gaps = [b - x for x, b in zip(t, t[1:])]
    print(f"rows {len(rows)}, {dur:.2f} s, {len(rows) / dur:.1f} pkt/s")
    print(f"host interval ms: median {st.median(gaps) * 1000:.2f}, max {max(gaps) * 1000:.1f}")
    print(f"report lengths: {sorted({int(r['len']) for r in rows})}")

    mx = [int(r["mouse_x"]) for r in rows]
    print(f"optical counter changed in {sum(1 for p, q in zip(mx, mx[1:]) if p != q)} of {len(rows) - 1} steps (x)")

    cr = fit_rate(t, unwrap32([int(r["counter"]) for r in rows]))
    if cr:
        print(f"counter (0x00) ≈ {cr:,.0f} ticks/s")

    imu = [r for r in rows if r["gx"] != ""]
    live = [r for r in imu if any(int(r[k]) for k in ("ax", "ay", "az", "gx", "gy", "gz"))]
    print(f"IMU slice present {len(imu)}/{len(rows)}, non-zero {len(live)}")
    if len(live) < 10:
        print("not enough live IMU rows for statistics")
        return 0

    lt = [r["t"] for r in live]
    mr = fit_rate(lt, unwrap32([int(r["motion_ts"]) for r in live]))
    if mr:
        print(f"motion_ts (0x2A) ≈ {mr:,.0f} ticks/s")
    for k in ("gx", "gy", "gz", "ax", "ay", "az"):
        v = [int(r[k]) for r in live]
        print(f"  {k}: mean {st.mean(v):9.2f}  std {st.pstdev(v):8.2f}  min {min(v):6d}  max {max(v):6d}")
    amag = [math.sqrt(sum(int(r[k]) ** 2 for k in ("ax", "ay", "az"))) for r in live]
    print(f"  |accel| mean {st.mean(amag):.0f} counts (4096 ≈ 1 g if the reference scale holds)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
