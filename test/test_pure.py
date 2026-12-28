#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Runs the pure block of true_hulls.luau (between --[[PURE-BEGIN]] and --[[PURE-END]]) against worked values.

The block is written in a small Luau subset (local functions, if/elseif/else, numeric for, generalized for over
arrays, flat number lists, record tables, math.*), translated here line by line to Python and executed. Nothing else
of the script is run (it needs the game). Usage: python test_pure.py [path-to-script] [--table]
"""
import math as _m
import re
import sys
import types

path = next((a for a in sys.argv[1:] if not a.startswith("--")), None) or str(__import__("pathlib").Path(__file__).parents[1].joinpath("scripts", "true_hulls.luau"))
src = open(path, encoding="utf-8").read()
block = src.split("--[[PURE-BEGIN]]", 1)[1].split("--[[PURE-END]]", 1)[0]


class T(list):
    """A Luau array: 1-based."""
    def __getitem__(self, i):
        return list.__getitem__(self, i - 1)

    def __setitem__(self, i, v):
        list.__setitem__(self, i - 1, v)


N = types.SimpleNamespace
MATH = N(
    min=min, max=max, abs=abs, sqrt=_m.sqrt, floor=lambda x: _m.floor(x), asin=_m.asin, deg=_m.degrees, atan2=_m.atan2,
    clamp=lambda x, lo, hi: max(lo, min(hi, x)), pi=_m.pi, huge=float("inf"), exp=_m.exp, log=_m.log,
)


def translate(text):
    out, depth = [], 0

    def emit(line):
        out.append("    " * depth + line)

    def expr(e):
        e = re.sub(r"--.*$", "", e)
        e = e.replace("~=", "!=").replace("nil", "None").replace("true", "True").replace("false", "False")
        e = re.sub(r"#(\w+)", r"len(\1)", e)
        e = re.sub(r"\{([^{}=]*)\}", lambda m: "T([" + m.group(1) + "])", e)
        e = re.sub(r"\{([^{}]*=[^{}]*)\}", lambda m: "N(" + m.group(1) + ")", e)
        return e.strip()

    for raw in text.splitlines():
        line = re.sub(r"\s*--(?!\[\[).*$", "", raw).strip()
        if not line:
            continue
        m = re.match(r"^if (.+) then (return .+|[\w.]+ [+\-]?= .+) end$", line)
        if m:
            emit(f"if {expr(m.group(1))}:")
            depth += 1
            emit(expr(m.group(2)))
            depth -= 1
            continue
        m = re.match(r"^local function (\w+)\((.*)\)$", line)
        if m:
            emit(f"def {m.group(1)}({m.group(2)}):")
            depth += 1
            continue
        m = re.match(r"^if (.+) then$", line)
        if m:
            emit(f"if {expr(m.group(1))}:")
            depth += 1
            continue
        m = re.match(r"^elseif (.+) then$", line)
        if m:
            depth -= 1
            emit(f"elif {expr(m.group(1))}:")
            depth += 1
            continue
        if line == "else":
            depth -= 1
            emit("else:")
            depth += 1
            continue
        m = re.match(r"^for (\w+) = (.+), (.+) do$", line)
        if m:
            emit(f"for {m.group(1)} in range(int({expr(m.group(2))}), int({expr(m.group(3))}) + 1):")
            depth += 1
            continue
        m = re.match(r"^for _, (\w+) in (\w+) do$", line)
        if m:
            emit(f"for {m.group(1)} in {m.group(2)}:")
            depth += 1
            continue
        if line == "end":
            depth -= 1
            continue
        m = re.match(r"^local (\w+) = (.+)$", line)
        if m:
            emit(f"{m.group(1)} = {expr(m.group(2))}")
            continue
        m = re.match(r"^table\.insert\(([\w.]+), (.+)\)$", line)
        if m:
            emit(f"{m.group(1)}.append({expr(m.group(2))})")
            continue
        m = re.match(r"^return (.+)$", line)
        if m:
            emit("return " + expr(m.group(1)))
            continue
        if line == "return":
            emit("return")
            continue
        emit(expr(line))
    assert depth == 0, depth
    return "\n".join(out)


code = translate(block)
env = {"T": T, "N": N, "math": MATH}
exec(compile(code, "pure_block.py", "exec"), env)
g = env

fails = []


def check(name, got, want, tol=1e-6):
    ok = (got == want) if not isinstance(want, float) else abs(got - want) <= tol * max(1.0, abs(want))
    if not ok:
        fails.append(f"{name}: got {got!r}, wanted {want!r}")


def check_range(name, got, lo, hi):
    if not (lo <= got <= hi):
        fails.append(f"{name}: got {got!r}, wanted {lo}..{hi}")


# ---- smooth, interp, tables
check("smooth 0", g["smooth"](-1), 0)
check("smooth 1", g["smooth"](2), 1)
check("smooth .5", g["smooth"](0.5), 0.5)
check("smooth .25", g["smooth"](0.25), 0.15625)
check("interp end low", g["interp"](g["BOW_UP"], 0.1), 1.0)
check("interp hump", g["interp"](g["BOW_UP"], 1.0), 6.0)
check("interp mid", g["interp"](g["BOW_UP"], 0.9), 5.75)
check("interp top", g["interp"](g["BOW_UP"], 5.0), 2.5)
check("interp share .65", g["interp"](g["SHARE"], 0.65), 0.25)
check("interp point 1.125", g["interp"](g["POINT"], 1.125), 0.09)

# ---- froude, class
check("froude 1", g["froude"](_m.sqrt(9.81 * 0.85 * 4), 4), 1.0)
check("class slow", g["class_gain"](0.4), 0)
check("class mid", g["class_gain"](0.85), 0.5)
check("class fast", g["class_gain"](2.8), 1)

# ---- bow peak and the pitch rules
check("peak big boat", g["peak_deg"](10.5, 3.0, False), 6 + 35 * (3 / 9.81) * (0.3 + 0.067 * 10.5) / 10.5)
check_range("peak big boat range", g["peak_deg"](10.5, 3.0, False), 6.9, 7.1)
check("peak 12 ft strong", g["peak_deg"](3.7, 8.0, False), 11)
check_range("peak 12 ft modest", g["peak_deg"](3.7, 4.0, False), 9.5, 11)
check("peak jetski", g["peak_deg"](3.3, 8.0, True), 3)
check("ceiling hump", g["bow_ceiling"](1.0, 7.0), 7.0)
check("ceiling plane", g["bow_ceiling"](2.8, 7.0), 2.5 * 7 / 6)
check("keep below", g["offset_keep"](3, 6, 7), 1)
check("keep at ceil", g["offset_keep"](6, 6, 7), 1)
check("keep half", g["offset_keep"](6.5, 6, 8), 0.75)
check("keep at ceil+1 cap 7", g["offset_keep"](7, 6, 7), 0)
check("keep none above cap", g["offset_keep"](9, 6, 7), 0)
check("keep bow down", g["offset_keep"](-5, 6, 7), 1)
check("launch keep low", g["launch_keep"](2, 8), 1)
check("launch keep half", g["launch_keep"](7, 8), 0.5)
check("launch keep cap", g["launch_keep"](8, 8), 0)
check("offset slow", g["lift_offset"](0.3, 10.0, 0.25, 0.02), 2.5)
check("offset fast", g["lift_offset"](2.8, 10.0, 0.25, 0.02), 0.2)
check("offset hump", g["lift_offset"](1.0, 10.0, 0.25, 0.02), (0.02 + 0.23 * (0.11 - 0.01) / 0.29) * 10)
check("offset behind end", g["lift_offset"](2.8, 10.0, 0.25, -0.05), -0.5)

# ---- lift by speed, big boat: L 10.5 m, own 16.7 m/s (60 km/h), lift .5, throttle 1, from 0.2
LEN, OWN = 10.5, 16.7
lift = lambda kmh, th=1.0, lf=0.5: g["lift_accel"](kmh / 3.6, LEN, OWN, th, lf, 0.2, OWN * 1.2)
check("lift 0 km/h", lift(0), 0)
check("lift 11 km/h (0.18 of top)", lift(11), 0)
check_range("lift 20 km/h", lift(20), 0.3, 0.6)
check_range("lift 30 km/h", lift(30), 0.9, 1.4)
check_range("lift 40 km/h (lift 0.5)", lift(40), 1.2, 1.5)
check_range("lift 40 km/h (default 0.65)", lift(40, 1.0, 0.65), 1.6, 1.9)
check_range("lift 60 km/h", lift(60), 1.5, 2.0)
check("lift off throttle", lift(40, 0.2), 0)
check("lift slider 0", lift(40, 1.0, 0.0), 0)
check_range("lift slider 1 at 60", lift(60, 1.0, 1.0), 3.0, 4.0)
check("lift slow boat none", g["lift_accel"](5.0, 12.0, 6.0, 1.0, 1.0, 0.2, 7.2), 0)  # F_top = 0.59
check_range("lift slow boat partial", g["lift_accel"](6.0, 12.0, 6.5, 1.0, 1.0, 0.2, 7.8), 0, 0.2)

# ---- launch envelope
check("env start", g["launch_env"](0, 0), 0)
check("env built", g["launch_env"](0.7, 0.2), 1)
check("env hold", g["launch_env"](2, 1.0), 1)
check("env F1.25", g["launch_env"](2, 1.25), 0.5)
check("env F1.5", g["launch_env"](2, 1.5), 0)
check("env safety 6 s", g["launch_env"](6, 0.3), 0)
check_range("env 5.5 s", g["launch_env"](5.5, 0.3), 0.4, 0.6)

# ---- launch state machine, simulated: boat floored from rest, accel 3 m/s2 falling off
def simulate_launch(acc=3.0, own=OWN, hold=10.0, dt=1 / 60):
    st = N(armed=False, ready=True, t=0.0, low=0.0)
    v, t, rows, arm_t, end_t, peak = 0.0, 0.0, [], None, None, 0.0
    while t < hold:
        a = acc * max(0.0, 1 - v / (1.25 * own))
        env = g["launch_update"](st, v, LEN, own, 1.0, dt)
        if st.armed and arm_t is None:
            arm_t = t
        if arm_t is not None and end_t is None and not st.armed:
            end_t = t
        peak = max(peak, env)
        rows.append((round(t, 2), round(v * 3.6, 1), round(env, 2)))
        v += a * dt
        t += dt
    return st, rows, arm_t, end_t, peak


st, rows, arm_t, end_t, peak = simulate_launch()
check_range("launch arms at once", arm_t if arm_t is not None else 99, 0, 0.05)
check_range("launch peak", peak, 0.99, 1.0)
check_range("launch ends by speed", end_t if end_t is not None else 99, 2.0, 6.0)
env_at = lambda sec: min(rows, key=lambda r: abs(r[0] - sec))[2]
check_range("launch env at 0.35 s", env_at(0.35), 0.4, 0.6)
check_range("launch env at 1 s", env_at(1.0), 0.95, 1.0)
# It does not re-arm while moving, and does again after the boat has stopped.
st2 = N(armed=False, ready=True, t=0.0, low=0.0)
g["launch_update"](st2, 0.0, LEN, OWN, 1.0, 0.016)
check("launch armed", st2.armed, True)
for _ in range(30):
    g["launch_update"](st2, 12.0, LEN, OWN, 1.0, 0.016)  # F 1.3: still on
check("launch still armed at F 1.3", st2.armed, True)
g["launch_update"](st2, 16.0, LEN, OWN, 1.0, 0.016)  # F 1.7: over
check("launch ended by speed", st2.armed, False)
g["launch_update"](st2, 5.0, LEN, OWN, 1.0, 0.016)
check("no re-arm at speed", st2.armed, False)
g["launch_update"](st2, 0.5, LEN, OWN, 0.0, 0.016)
g["launch_update"](st2, 0.5, LEN, OWN, 1.0, 0.016)
check("re-arm after stopping", st2.armed, True)
st3 = N(armed=False, ready=True, t=0.0, low=0.0)
g["launch_update"](st3, 0.0, LEN, OWN, 0.65, 0.016)
check("no launch under 70% throttle", st3.armed, False)
g["launch_update"](st3, 0.0, LEN, OWN, 0.75, 0.016)
check("launch from 70% throttle", st3.armed, True)
for _ in range(60):
    g["launch_update"](st3, 1.0, LEN, OWN, 1.0, 0.016)
check("launch: the way to the floor is not counted", st3.floor, 1)
g["launch_update"](st3, 1.0, LEN, OWN, 0.8, 0.016)
check("launch: a throttle let up is", st3.floor, 0.8)
st5 = N(armed=False, ready=True, t=0.0, low=0.0)
g["launch_update"](st5, 4.0, LEN, 12.0, 1.0, 0.016)  # 9 mph in a slow boat (own 12 m/s): 0.15 of own is 1.8
check("launch arms under 10 mph", st5.armed, True)
st6 = N(armed=False, ready=True, t=0.0, low=0.0)
g["launch_update"](st6, 5.5, LEN, 12.0, 1.0, 0.016)  # 12 mph
check("no launch over 10 mph", st6.armed, False)
st7 = N(armed=False, ready=True, t=0.0, low=0.0)
for _ in range(500):  # 8 s floored at 3 m/s (a kayak): one launch, ended at 6 s, then no new one while held
    g["launch_update"](st7, 3.0, LEN, 12.0, 1.0, 0.016)
check("no re-arm while held floored", st7.armed, False)
st4 = N(armed=True, ready=False, t=0.0, low=0.0, floor=1)
for _ in range(40):
    g["launch_update"](st4, 3.0, LEN, OWN, 0.1, 0.016)
check("launch ends when the throttle is let go", st4.armed, False)

# ---- the lift does not grow above 0.85 of the final top speed
top_kmh = OWN * 3.6 * 1.2
check_range("lift at 0.85 of top", lift(0.85 * top_kmh), 1.5, 1.9)
check("lift at 1.0 of top equals 0.85", lift(top_kmh), lift(0.85 * top_kmh))
check("lift above top equals 0.85", lift(1.1 * top_kmh), lift(0.85 * top_kmh))
check("lift still rising just under 0.85", lift(0.7 * top_kmh) < lift(0.85 * top_kmh), True)

# ---- rest factor
check("rest 0", g["rest_factor"](0, 16.7, 0), 1)
check("rest throttle", g["rest_factor"](0, 16.7, 0.5), 0)
check_range("rest half", g["rest_factor"](0.835, 16.7, 0), 0.45, 0.55)
check("rest gone", g["rest_factor"](1.67, 16.7, 0), 0)
check("rest reversing", g["rest_factor"](-0.2, 16.7, 0) > 0, True)

# ---- the boost: the game's rule (a second way to the same numbers: the top speed solved by halving)
def real_top(own, vd, call):
    """The speed at which own / vd x the effective design speed is the speed itself."""
    lo, hi = 0.1, 400.0
    for _ in range(80):
        mid = (lo + hi) / 2
        m = 1 + call / 100
        ve = vd * (1 + (m - 1) * max(0.0, min(1.0, (mid / vd - 0.5) / (m - 0.5))))
        lo, hi = (mid, hi) if own / vd * ve > mid else (lo, mid)
    return lo


BOATS = dict(speeder=(39.97, 36.8), blade=(57.2, 47.5), clarion=(46.6, 38.5), calder=(9.55, 13.4), hemming=(9.85, 18.8), bombora=(15.31, 25.0),
             sedna=(22.19, 36.0), dibnah=(13.69, 44.0), seashark=(22.3, 33.0), level=(20.0, 20.0))
for name, (o, vd) in BOATS.items():
    for extra in (0.05, 0.15, 0.5, 1.0):
        call, got = g["call_for"](o, vd, extra)
        check_range(f"boost {name} {extra}: the call", call, 0, 100)
        check(f"boost {name} {extra}: never more than asked", got <= extra + 1e-9, True)
        v = real_top(o, vd, call)
        check_range(f"boost {name} {extra}: what the boat really does", v / o - 1, got - 0.004, got + 0.004)
        check(f"boost {name} {extra}: the own top comes back", round(g["own_from"](v, vd, call) / o, 3), 1.0)
check("boost 0: no call", g["call_for"](40.0, 36.8, 0.0), (0, 0))
check("boost: a boat under half its design speed gets nothing", g["call_for"](13.69, 44.0, 0.15), (0, 0))
check_range("boost: the hemming can do 2%", g["call_for"](9.85, 18.8, 0.25)[1], 0.02, 0.03)
check("boost: 300% is held to what the game takes", g["call_for"](57.2, 47.5, 3.0), (100, 1.0))
check_range("boost: the Speeder's pair of 0.14 gives its own top", g["own_from"](41.147, 36.8, 2.95), 39.9, 40.05)
check("boost: no call, the own top is the speed", g["own_from"](30.0, 36.8, 0), 30.0)

# ---- plateau detector on an approach curve
def new_plat():
    return g["new_plat"]()


def simulate_plateau(top, tau, dt=1 / 60, noise=0.0, limit=60.0, heading=lambda t: 0.0):
    st = new_plat()
    t, v = 0.0, 0.0
    import random
    rnd = random.Random(7)
    while t < limit:
        v = top * (1 - _m.exp(-t / tau))
        vm = v + rnd.uniform(-noise, noise)
        got = g["plateau_step"](st, vm, heading(t), dt, vm > 0 and t > 0.5, 0)
        if got is not None:
            return got, t
        t += dt
    return None, t


for top, tau, noise in [(16.7, 3.0, 0.0), (16.7, 5.0, 0.0), (28.0, 6.0, 0.0), (16.7, 4.0, 0.3), (9.0, 3.0, 0.0)]:
    got, t = simulate_plateau(top, tau, noise=noise)
    check(f"plateau found top {top} tau {tau} noise {noise}", got is not None, True)
    if got is not None:
        check_range(f"plateau value top {top} tau {tau}", got / top, 0.93, 1.02)
got, t = simulate_plateau(3.0, 3.0)
check("plateau too slow (3 m/s)", got, None)
# A steady turn (heading changes 30 degrees a second) never gives a top speed; the heading wraps at 360.
got, t = simulate_plateau(11.0, 3.0, heading=lambda t: 30.0 * t)
check("plateau not taken in a turn", got, None)
got, t = simulate_plateau(11.0, 3.0, heading=lambda t: 355.0 + 0.5 * t)
check_range("plateau across the 360 wrap, slowly turning", got or 0, 10.0, 11.5)
# Throttle let go for 0.5 s forgets the window.
st = new_plat()
for _ in range(120):
    g["plateau_step"](st, 15.0, 0.0, 1 / 60, True, 0)
check("plateau window running", st.t > 0, True)
for _ in range(40):
    g["plateau_step"](st, 15.0, 0.0, 1 / 60, False, 0)
check("plateau forgotten after 0.4 s without", st.have, False)


def plateau_line(v0, a, held=0.0, secs=12.0, dt=1 / 60):
    """Speed v0 + a t, with `held` m/s2 taken by our own hump drag: the first top speed found, or None."""
    st, t = new_plat(), 0.0
    while t < secs:
        got = g["plateau_step"](st, v0 + a * t, 0.0, dt, True, held * dt)
        if got is not None:
            return got
        t += dt
    return None


check("plateau: a climb we hold back is no top", plateau_line(9.0, 0.05, held=0.8), None)
check("plateau: the same speed without our drag is one", plateau_line(9.0, 0.05) is not None, True)
check("plateau: still slowing down is no top", plateau_line(41.0, -0.2), None)
check("plateau: a slow boat that gains 0.1 m/s2 is not there yet", plateau_line(8.0, 0.1), None)

# ---- the push point is turned with the boat
import math as _mm
for deg, want_xy in [(0, (0.0, 2.6)), (90, (-2.6, 0.0)), (180, (0.0, -2.6)), (270, (2.6, 0.0))]:
    fx, fy = -_mm.sin(_mm.radians(deg)), _mm.cos(_mm.radians(deg))  # heading `deg` counted from +y, turning left
    ox, oy, oz = g["push_offset"](fx, fy, 0.1, 2.6)
    check(f"push offset at {deg} degrees x", round(ox, 6), round(want_xy[0], 6))
    check(f"push offset at {deg} degrees y", round(oy, 6), round(want_xy[1], 6))
    check(f"push offset at {deg} degrees z", round(oz, 6), 0.26)
check("push offset zero", g["push_offset"](0.6, 0.8, 0.0, 0.0), (0.0, 0.0, 0.0))
check("push offset behind", g["push_offset"](0.0, 1.0, 0.0, -0.5), (0.0, -0.5, 0.0))

# ---- the whole speed controller on a simulated boat that follows the game's rule
import random as _rnd


def drive(own_true=16.7, vd=16.5, extra=0.2, kept=None, wave=0.0, wave_period=3.5, slower=None, seconds=300, tau=3.0, turn_until=0.0, dt=1 / 30, seed=3):
    """Full throttle on open water. The boat's speed goes to its real top (the game's rule) with time constant tau; waves are a sine added
    to the speed the script reads. `slower` = (start s, length s, share): something holds the boat back. `vd` None: not in our table."""
    rnd = _rnd.Random(seed)
    real_vd = vd if vd is not None else own_true
    c = g["ctl_new"](kept, vd)
    g["ctl_aim"](c, extra)
    tops, v, t, events, vlog = {}, own_true, 0.0, [], []
    phase_off = rnd.uniform(0, 6.28)
    while t < seconds:
        o = own_true * (1 - slower[2]) if slower and slower[0] <= t < slower[0] + slower[1] else own_true
        if (o, c.mod) not in tops:
            tops[(o, c.mod)] = real_top(o, real_vd, c.mod)
        v += (tops[(o, c.mod)] - v) * min(1.0, dt / tau)
        read = v + wave * _m.sin(2 * _m.pi * t / wave_period + phase_off)
        ev = g["ctl_step"](c, read, 0.0 if t >= turn_until else 40.0 * t, True, extra, dt, 0)
        if ev is not None:
            events.append((round(t, 1), ev.kind, ev))
        vlog.append((t, v, c.mod))
        t += dt
    return c, events, vlog


def tail_mean(vlog, last=60.0):
    end = vlog[-1][0]
    xs = [v for (t, v, m) in vlog if t >= end - last]
    return sum(xs) / len(xs)


TARGET = 16.7 * 1.2
loop_rows = []
for name, kw, lo, hi, most in [
    ("calm, own known", dict(kept=16.7), 0.99, 1.01, 0),
    ("calm, own unknown", dict(), 0.985, 1.015, 3),
    ("waves +-1.0", dict(wave=1.0), 0.97, 1.03, 5),
    ("waves +-2.0", dict(wave=2.0), 0.95, 1.05, 8),
    ("own kept as 11", dict(kept=11.0), 0.985, 1.015, 4),
    ("own kept 5% too low", dict(kept=15.9), 0.985, 1.015, 3),
    ("own kept as 25", dict(kept=25.0), 0.985, 1.015, 5),
    ("own kept 5% too high", dict(kept=17.5), 0.985, 1.015, 4),
    ("measured in a turn first", dict(turn_until=40.0), 0.985, 1.015, 3),
    ("faster than its design speed", dict(vd=14.0), 0.985, 1.015, 3),
    ("slower than its design speed", dict(vd=20.0), 0.985, 1.015, 3),
    ("held back 8% for 30 s", dict(kept=16.7, slower=(60.0, 30.0, 0.08)), 0.99, 1.01, 2),
    ("held back 8% for 70 s, then not", dict(kept=16.7, slower=(60.0, 70.0, 0.08)), 0.985, 1.015, 6),
    ("a boat not in the table", dict(vd=None), 0.985, 1.015, 3),
]:
    c, events, vlog = drive(**kw)
    ratio = tail_mean(vlog) / TARGET
    changes = [e for e in events if e[1] != "fits"]
    loop_rows.append((name, c.mod, tail_mean(vlog), ratio, len(changes)))
    check_range(f"live loop {name}: top over target", ratio, lo, hi)
    check_range(f"live loop {name}: changes", len(changes), 0, most)
c, events, vlog = drive(turn_until=200.0, seconds=150)
check("no own top from a long steady turn", c.own, None)
c, events, vlog = drive(kept=16.7, extra=0.0, slower=(0.0, 60.0, 0.08))
check("extra 0: the call stays off, also when held back", max(m for _, _, m in vlog), 0)

# ---- model size layout
check("size layout 4", g["pick_size"](T([-1.2, -5.0, 1.2, 5.0]), T([0, 0, 0, 0])), (10.0, 2.4))
check("size layout 8", g["pick_size"](T([0, 0, 0, 0]), T([-1.2, -5.0, 1.2, 5.0])), (10.0, 2.4))
check("size neither", g["pick_size"](T([0, 0, 0, 0]), T([0, 0, 0, 0])), (None, None))
check("size absurd", g["pick_size"](T([-100, -500, 100, 500]), T([0, 0, 0, 0])), (None, None))

# ---- before and after planing
check("hump below", g["interp"](g["HUMP"], 0.2), 0.0)
check("hump top", g["interp"](g["HUMP"], 0.8), 1.0)
check("hump gone", g["interp"](g["HUMP"], 1.5), 0.0)
check("planes: slow boat", g["planes"](1.0), 0)
check("planes: fast boat", g["planes"](2.0), 1)
check("trim full", g["trim_accel"](0.8, 1.0, 1.0), 1.2)
check("trim off throttle half", g["trim_accel"](0.8, 0.0, 1.0), 0.6)
check("trim on the plane", g["trim_accel"](1.6, 1.0, 1.0), 0.0)
check("hump drag top", g["hump_drag"](0.8, 1.0, 1.0, 3.0), 1.8)
check("hump drag off throttle", g["hump_drag"](0.8, 0.0, 1.0, 3.0), 0.0)
check("hump drag never all of the pull", g["hump_drag"](0.8, 1.0, 1.0, 3.0) < 3.0, True)
check("glide on throttle", g["glide_accel"](2.0, 1.0, 1.0, 6.0), 0)
check("glide gentle slowing", g["glide_accel"](2.0, 0.0, 1.0, 1.0), 0)
check("glide planing", g["glide_accel"](2.0, 0.0, 1.0, 4.0), 2.8)
check("glide half", g["glide_accel"](2.0, 0.0, 0.5, 4.0), 1.4)
check("glide off the plane", g["glide_accel"](0.9, 0.0, 1.0, 6.0), 0)
check_range("glide fading", g["glide_accel"](1.2, 0.0, 1.0, 4.0), 0.1, 2.7)

# ---- slowing down and the hump, at every frame rate
check("glide: a fast hull's 18 m/s2 is taken back to 1.2", g["glide_accel"](3.5, 0.0, 1.0, 18.0), 16.8)
check("glide at 1 on a 4.9 slowing", g["glide_accel"](2.0, 0.0, 1.0, 4.9), 3.7)
check("glide 5 leaves 0.24 m/s2 of slowing", g["glide_accel"](2.0, 0.0, 5.0, 4.0), 3.76)
check("glide 2 leaves 0.6", g["glide_accel"](2.0, 0.0, 2.0, 3.0), 2.4)
check("glide capped", g["glide_accel"](3.5, 0.0, 5.0, 40.0), 25)
check("glide 5 never speeds the boat up", g["glide_accel"](2.0, 0.0, 5.0, 0.2), 0)
check("hump drag keeps 40% of the game's gain", g["hump_drag"](0.8, 1.0, 1.0, 1.5), 0.9)
check("hump drag: no gain, no drag", g["hump_drag"](0.8, 1.0, 1.0, -2.0), 0.0)
check("hump share 1 = 60%", round(g["hump_share"](1.0), 4), 0.6)
check("hump share 2 = 82%", round(g["hump_share"](2.0), 2), 0.82)
check("hump share 5 = 94%", round(g["hump_share"](5.0), 2), 0.94)
check("hump share never all", g["hump_share"](50.0) <= 0.95, True)
check("hump share 0", g["hump_share"](0.0), 0)

def run_slow(seq):
    st = g["slowing_new"]()
    for fwd, dt, dv, valid in seq:
        g["slowing_step"](st, fwd, dt, dv, valid)
    return st

# Coasting on the plane: 3 m/s2 of slowing at 60 fps, read as 3.
coast = [(20 - 3 * i / 60, 1 / 60, 0, True) for i in range(60)]
st = run_slow(coast)
check_range("slowing: coasting read", -st.acc, 2.8, 3.1)
check("slowing: usable", g["slowing_ok"](st), True)
# Our own push taken out: we add 0.05 m/s per tick, the game slows 3 m/s2: still read as 3.
own = [(20 + (0.05 - 3 / 60) * i, 1 / 60, 0.05 if i else 0, True) for i in range(60)]
check_range("slowing: our push taken out", -run_slow(own).acc, 2.8, 3.1)
# A jump: 1 s in the air (invalid), landing 5 m/s slower: no kick, not usable until 0.3 s of readings.
jump = coast + [(0, 1 / 60, 0, False)] * 60 + [(12, 1 / 60, 0, True)]
st = run_slow(jump)
check("slowing: after a landing, not usable", g["slowing_ok"](st), False)
check("slowing: after a landing, nothing read", st.acc, 0)
# A hitch: one 0.1 s frame with the real dt reads the same slowing.
hitch = coast + [(coast[-1][0] - 0.3, 0.1, 0, True)]
check_range("slowing: a hitch reads the same", -run_slow(hitch).acc, 2.8, 3.1)
# An impact: 3 m/s lost at once at 17 m/s holds the glide off; a wave that takes 0.4 m/s does not; both at every frame rate.
for fps in (24, 60, 120):
    slow = [(20 - 3 * i / fps, 1 / fps, 0, True) for i in range(fps)]
    st = run_slow(slow + [(slow[-1][0] - 3.0, 1 / fps, 0, True)])
    check(f"slowing: impact holds at {fps} fps", g["slowing_ok"](st), False)
    check_range(f"slowing: impact clamped at {fps} fps", -st.acc, 0, 5.5)
    check(f"slowing: a small wave does not at {fps} fps", g["slowing_ok"](run_slow(slow + [(slow[-1][0] - 0.4, 1 / fps, 0, True)])), True)
# The game's own quick stop is not an impact: 0.43 x the speed, from 41 m/s, with the glide pushing back.
def coast_down(v0, length, glide, k=0.43, secs=60.0, dt=1 / 30, skip=None):
    """Off the throttle on open water: the game slows by k x speed; the push is what the script would add."""
    st, v, dv, low, t, rows = g["slowing_new"](), v0, 0.0, None, 0.0, []
    while t < secs:
        g["slowing_step"](st, v, dt, dv, True)
        gl = 0.0
        if g["slowing_ok"](st):
            gl = g["glide_accel"](g["froude"](v, length), 0.0, glide, g["slowing_now"](st))
            if gl > 0.05:
                low = v if low is None else min(low, v)
            if low is not None:
                low = min(low, v)
                gl *= g["glide_keep"](v, low)
        dv = gl * dt
        kk = 0.0 if skip and skip[0] <= t < skip[1] else k
        v = max(0.0, v + dv - kk * v * dt)
        rows.append((t, v, gl, st.hold))
        t += dt
    return rows

def time_to(rows, v):
    return next((t for t, x, _, _ in rows if x <= v), None)

free = coast_down(41.0, 12.8, 0.0)
one = coast_down(41.0, 12.8, 1.0)
check("coast: never taken for an impact", max(r[3] for r in one), 0)
check_range("coast: the game alone, 148 to 60 km/h (s)", time_to(free, 60 / 3.6), 1.8, 2.4)
check_range("coast: glide 100%, 148 to 60 km/h (s)", time_to(one, 60 / 3.6), 10, 20)
check_range("coast: glide 60%, 148 to 60 km/h (s)", time_to(coast_down(41.0, 12.8, 0.6), 60 / 3.6), 3.0, 6.0)
check("coast: the speed never rises", all(b[1] <= a[1] + 1e-9 for a, b in zip(one, one[1:])), True)
check("coast: off the plane it stops fast", time_to(one, 3.0) - time_to(one, 9.0) < 6.0, True)
skip = coast_down(41.0, 12.8, 5.0, skip=(3.0, 3.6))
check_range("coast: a skip off a wave adds little (m/s)", max(b[1] - min(x[1] for x in skip[:i + 1]) for i, b in enumerate(skip)), 0, 1.0)
# A top speed under the own one is not used; the third, each 20 s after the last, is: then the best of them.
c = g["ctl_new"](15.3, 25.0)
g["ctl_aim"](c, 0.0)
one = g["ctl_plateau"](c, 11.8, 0.0)
check("low plateau: not used", (one.kind, c.own), ("low", 15.3))
check("low plateau: the next one too soon says nothing", g["ctl_plateau"](c, 12.4, 0.0), None)
c.low_t = 0
check("low plateau: the second", g["ctl_plateau"](c, 12.0, 0.0).kind, "low")
c.low_t = 0
check("low plateau: the third counts, with the best of them", (g["ctl_plateau"](c, 11.9, 0.0).kind, c.own, c.low), ("lower", 12.4, 0))
c.own = 15.3
g["ctl_plateau"](c, 11.8, 0.0)
check("low plateau: a right one in between starts over", (g["ctl_plateau"](c, 15.2, 0.0).kind, c.low, c.low_t), ("fits", 0, 0))
# Pushes up while the boat rises, the glide under the brake, the most lift.
check("rise: all, half, none", (g["rise_keep"](0.7), round(g["rise_keep"](1.0), 6), g["rise_keep"](1.3)), (1, 0.5, 0))
check("brake: all, half, none", (g["brake_keep"](0.1), round(g["brake_keep"](0.35), 6), g["brake_keep"](0.6)), (1, 0.5, 0))
check("lift: never the boat's weight", g["lift_accel"](50.0, 12.8, 46.6, 1.0, 6.0, 0.3, 50.0), 8)
# The launch keeps the start speed for the pull measurement.
ls = N(armed=False, ready=True, t=0, low=0, v0=0, dv=0)
g["launch_update"](ls, 2.0, 7.0, 15.0, 1.0, 1 / 60)
check("launch: start speed kept", ls.v0, 2.0)

# Nothing before the engine runs.
DT = 1 / 60


def engine(rows, st=None):
    """rows: (seconds, the game says, forward speed or a function of the time, throttle)."""
    st, seen = st or g["engine_new"](), []
    for secs, says, v, th in rows:
        for i in range(int(secs / DT)):
            g["engine_step"](st, says, v(i * DT) if callable(v) else v, th, DT)
            seen.append((st.on, st.k))
    return st, seen


st, seen = engine([(5, False, 0.0, 1.0)])
check("engine: off while it cranks, trigger held", any(on for on, _ in seen) or any(k > 0 for _, k in seen), False)
st, seen = engine([(DT * 1.5, True, 0.0, 1.0)], st)
check("engine: on in the tick the game says so", st.on, True)
st, seen = engine([(0.1, True, 20.0, 1.0), (0.4, False, 20.0, 1.0), (0.2, True, 20.0, 1.0), (0.4, False, 20.0, 1.0)], st)
check("engine: a short gap changes nothing", all(on for on, _ in seen), True)
st, seen = engine([(0.7, False, 20.0, 1.0)], st)
check("engine: off after half a second", (st.on, st.k), (False, 0))
st, seen = engine([(2, True, 0.0, 0.0)])
check_range("engine: the push at rest comes in over a second", seen[29][1], 0.45, 0.55)
check_range("engine: and is whole then", st.k, 0.999, 1.0)
st, seen = engine([(4, False, lambda t: 2.0 * t, 1.0)])
check("engine: a boat that pulls runs, whatever the game says", (st.on, st.ignore), (True, True))
st, seen = engine([(4, False, lambda t: 1.5 + _m.sin(3 * t), 1.0)])
check("engine: bobbing on waves is not pulling", st.ignore, False)
st, seen = engine([(4, False, lambda t: 30.0 - 6 * t, 1.0)])
check("engine: a dead engine at speed is not pulling", (st.on, st.ignore), (False, False))
# The launch with the trigger held while the engine cranks: whole, from the moment it runs.
ls, st, got = N(armed=False, ready=True, t=0, low=0, v0=0, dv=0), g["engine_new"](), []
for i in range(int(5 / DT)):
    t = i * DT
    v = max(0.0, 3.0 * (t - 2.0))
    g["engine_step"](st, t >= 2.0, v, 1.0, DT)
    got.append((t, g["launch_update"](ls, v, 12.8, 45.0, 1.0 if st.on else 0, DT)))
check("launch: nothing while the engine cranks", max(e for t, e in got if t < 2.0), 0)
check_range("launch: whole once it runs", max(e for t, e in got if t >= 2.0), 0.99, 1.0)

if "--table" in sys.argv:
    print("lift m/s2 (lift 0.5, throttle 1, L 10.5 m, own 60 km/h, final top 72): " + ", ".join(f"{k} km/h {lift(k):.2f}" for k in (5, 10, 15, 20, 25, 30, 40, 50, 55, 61.2, 72, 80)))
    print("F at those speeds: " + ", ".join(f"{k} km/h {g['froude'](k / 3.6, LEN):.2f}" for k in (10, 20, 30, 40, 60, 72)))
    print("peak: " + ", ".join(f"L{L} a{a}: {g['peak_deg'](L, a, False):.1f}" for L, a in ((10.5, 3), (10.5, 5), (7, 4), (3.7, 8), (3.7, 4))))
    print("launch envelope (t s, km/h, env): " + "; ".join(f"{r[0]:.1f} s {r[1]:.0f} {r[2]:.2f}" for r in rows if abs(r[0] * 2 - round(r[0] * 2)) < 0.009 and r[0] <= 6.01))
    print("speed controller on a simulated boat (own 16.7 m/s, target 20.04, 300 s of full throttle): " + "; ".join(f"{n}: call {m:.2f}, top {v:.2f} ({(r - 1) * 100:+.1f}%), {e} changes" for n, m, v, r, e in loop_rows))

print("FAILED" if fails else "OK", len(fails), "failures")
for f in fails:
    print("  " + f)
sys.exit(1 if fails else 0)
