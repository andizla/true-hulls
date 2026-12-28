-- True Hulls 1.0.0: how boats ride, for all boats or per boat model. A script for VISE (https://github.com/letilav0/VISE).
-- Copyright (C) 2026 thereal10
-- SPDX-License-Identifier: AGPL-3.0-or-later
--
-- This program is free software: you can redistribute it and/or modify it under the terms of the GNU Affero General Public
-- License as published by the Free Software Foundation, either version 3 of the License, or (at your option) any later
-- version. It comes without any warranty. See LICENSE, or <https://www.gnu.org/licenses/>.
--
-- What it does, only while you are in a boat that is in the water, in the order of a run:
--   * Top speed: the boat's OWN top speed (measured at full throttle on open water, kept per boat model) plus the extra
--     you set. The game's top-speed call (MODIFY_VEHICLE_TOP_SPEED) is not a percentage of speed; the game's own rule for
--     it gives the call for the extra, and the own top out of every full-speed run, so a wrong one corrects itself.
--   * Getting on the plane (hulls that plane): from a standing start the bow comes up quickly; through the hump (about
--     F 0.3 to 1.3) the bow stays up and the stern squats, on the way up and on the way down; on the throttle the boat
--     is held back there, so it works to get over the hump (never more than 95% of its own pull: it always gets over).
--   * On the plane: a push up ahead of the centre, as a real hull's planing lift (the bow highest around F 1, lower on
--     the plane, the push point sliding back with speed); steadying against porpoising (a turn against the pitching).
--   * Coming off the plane: off the throttle a planing hull carries its speed until it drops off the plane, then
--     slows fast; the game's own quick stop is partly taken back until then. Not when braking, landing or hitting something.
--   * At rest: a very small push down when the boat is nearly still and you are not on the throttle.
--   * Nothing at the bow, the stern or at rest before the engine runs, and nothing at all unless you are at the wheel.
--
-- It changes nothing in the game's own boat data: the top speed is the game's own call, every other push is a small
-- force each tick, so switching it off (or removing this file) leaves no trace. Settings: the boats' own page
-- (LB + D-pad right, or F3), with a slider for each; the VISE menu's page "True Hulls" has them too, with - and +.

local LOG = "true hulls: "
local VERSION = "1.0.0"
local CFG_VERSION = 5 -- the layout of the saved settings; goes up when what they mean changes

-- ---------------------------------------------------------------------------------------------------------------
-- Pure parts: numbers in, numbers out, no game calls. test/test_pure.py runs exactly this block (translated line by
-- line to Python) against worked values.
-- ---------------------------------------------------------------------------------------------------------------
--[[PURE-BEGIN]]
local function smooth(t)
	if t <= 0 then return 0 end
	if t >= 1 then return 1 end
	return t * t * (3 - 2 * t)
end

-- Straight lines through the points of a flat list { x1, y1, x2, y2, ... }, flat beyond the ends.
local function interp(tab, x)
	local n = #tab // 2
	if x <= tab[1] then return tab[2] end
	if x >= tab[2 * n - 1] then return tab[2 * n] end
	for i = 2, n do
		local x1 = tab[2 * i - 1]
		if x <= x1 then
			local x0 = tab[2 * i - 3]
			local y0 = tab[2 * i - 2]
			local y1 = tab[2 * i]
			return y0 + (y1 - y0) * (x - x0) / (x1 - x0)
		end
	end
	return tab[2 * n]
end

-- The planing table of a 35 ft centre console, by Froude number F: worked out with Savitsky's planing formulas and checked
-- against published measurements of real boats (see the README).
local BOW_UP = { 0.3, 1.0, 0.5, 3.5, 0.8, 5.5, 1.0, 6.0, 1.25, 5.0, 1.5, 4.5, 2.0, 3.5, 2.8, 2.5 } -- degrees
local SHARE = { 0.3, 0.0, 0.5, 0.13, 0.8, 0.37, 1.0, 0.55, 1.25, 0.70, 1.5, 0.79, 2.0, 0.89, 2.8, 0.94 } -- weight carried by lift
local POINT = { 0.3, 0.30, 0.5, 0.30, 0.8, 0.18, 1.0, 0.11, 1.25, 0.07, 1.5, 0.04, 2.0, 0.02, 2.8, 0.01 } -- ahead of centre, of length

-- F = speed / sqrt(g * wet length); the wet length is taken as 0.85 of the model's.
local function froude(speed, len)
	return speed / math.sqrt(9.81 * 0.85 * len)
end

-- Boats that top out under F 0.6 cannot plane (no lift); from F 1.1 up they plane fully.
local function class_gain(f_top)
	return math.clamp((f_top - 0.6) / 0.5, 0, 1)
end

-- The highest the bow goes (degrees): 6 for a big boat, more for a small boat with a big engine (acc = its own
-- full-throttle acceleration in m/s2), at most 11; a jetski 3.
local function peak_deg(len, acc, jet)
	if jet then return 3 end
	local p = 6 + 2 * math.clamp((8 - len) / 4, 0, 1) + 35 * (acc / 9.81) * (0.3 + 0.067 * len) / len
	return math.min(p, 11)
end

-- The bow angle the table gives at F, scaled to this boat's peak.
local function bow_ceiling(f, peak)
	return interp(BOW_UP, f) * peak / 6
end

-- How much of the push point's offset is kept, from the bow angle over the water (degrees, smoothed): all of it up
-- to the ceiling, none 2 degrees above it, none from the cap (the peak + 1) up.
local function offset_keep(rel, ceil, cap)
	local a = math.clamp(1 - (rel - ceil) / 2, 0, 1)
	local b = math.clamp(cap - rel, 0, 1)
	return math.min(a, b)
end

-- The launch push keeps going until the cap: full up to 2 degrees under it, none at it.
local function launch_keep(rel, cap)
	return math.clamp((cap - rel) / 2, 0, 1)
end

-- Where the push is applied, in metres ahead of the centre: the table's shape (0.30 of the length when slow, 0.01
-- when fast) stretched between the two sliders, so `finish` may be behind the centre if it is set below 0.
local function lift_offset(f, len, start, finish)
	local shape = math.clamp((interp(POINT, f) - 0.01) / 0.29, 0, 1)
	return (finish + (start - finish) * shape) * len
end

-- The upward push in m/s2 (mass-relative): lift slider 1 = 4 m/s2 at full share. Zero until `plane_from` of the own
-- top, ramping to full over the next 0.15 of it; throttle from 0.3 to 0.7 ramps it in.
-- `top` is the boat's final top speed (own top plus the extra): the lift reaches its full value at 0.85 of it and
-- does not grow above: the bow settles on the plane.
local LIFT_MOST = 8 -- m/s2; the boat's weight is 9.8
local function lift_accel(forward, len, own, throttle, lift, plane_from, top)
	local f = froude(math.min(forward, 0.85 * top), len)
	local share = interp(SHARE, f)
	local gate = smooth((forward - plane_from * own) / (0.15 * own))
	local th = smooth((throttle - 0.3) / 0.4)
	return math.min(4 * lift * share * class_gain(froude(own, len)) * gate * th, LIFT_MOST)
end

-- How much of a push up is left while the boat already rises (m/s): all to 0.7, none from 1.3 (a wave, a jump).
local function rise_keep(vz)
	return 1 - smooth((vz - 0.7) / 0.6)
end

-- How much of the glide is left with the brake pressed: all to 10%, none from 60%.
local function brake_keep(brake)
	return 1 - smooth((brake - 0.1) / 0.5)
end

-- The launch envelope: builds over 0.7 s, holds to F = 1, gone by F = 1.5, and ends by 5 to 6 s as a safety.
local function launch_env(t, f)
	return smooth(t / 0.7) * (1 - smooth((f - 1.0) / 0.5)) * (1 - smooth((t - 5) / 1))
end

-- State: { armed, ready, t, low, v0, dv, floor, read }. Arms when the throttle goes over 70% from under 10 mph (or 0.15 of
-- the own top, if that is more), and the boat has been that slow since the last
-- launch; ends at F 1.5, 6 s, or the throttle let go for half a second. `floor`: the least throttle since 0.3 s after it.
local LAUNCH_ARM_MPS = 4.5
local function launch_update(st, forward, len, own, throttle, dt)
	local f = froude(math.max(forward, 0), len)
	local slow = forward < math.max(LAUNCH_ARM_MPS, 0.15 * own)
	if slow and throttle < 0.5 and not st.armed then -- off the throttle too: no re-arm while held floored
		st.ready = true
	end
	if st.ready and not st.armed and throttle >= 0.7 and slow then
		st.armed = true
		st.ready = false
		st.t = 0
		st.low = 0
		st.v0 = forward -- for the pull measurement: the speed at the start,
		st.dv = 0 -- and the speed our own pushes added or took since
		st.floor = 1
		st.read = false
	end
	if not st.armed then return 0 end
	st.t += dt
	if st.t > 0.3 then st.floor = math.min(st.floor, throttle) end
	if throttle < 0.5 then
		st.low += dt
	else
		st.low = 0
	end
	if f > 1.5 or st.t > 6 or st.low > 0.5 then
		st.armed = false
		return 0
	end
	return launch_env(st.t, f)
end

-- ---- Before and after planing. The hump: the speed band where a planing hull climbs its own bow wave. Its
-- bow rises, its stern squats, and it pulls hard for little gain; slowing down it goes through the same band again.
-- 0 below F 0.3, full from F 0.7 to 0.95, gone by F 1.3 (the real hull's bow angle peaks at F 1.0, BOW_UP).
local HUMP = { 0.3, 0.0, 0.5, 0.6, 0.7, 1.0, 0.95, 1.0, 1.3, 0.0 }

-- How much of the steadying works: all of it above 0.35 of the own top; below only with the throttle, from 1 to 3 m/s.
local function steady_share(forward, own, throttle)
	return math.max(smooth((forward / own - 0.25) / 0.1), smooth((forward - 1) / 2) * smooth((throttle - 0.5) / 0.4))
end

-- How much a boat is a planing hull, from its own top speed: none for boats that top out under F 1.2 (they would sit
-- in the hump at full speed), all from F 1.6.
local function planes(f_top)
	return smooth((f_top - 1.2) / 0.4)
end

-- The hump trim: a turn, bow up and stern down (m/s2 at each end), from the speed alone so it also comes when slowing
-- down. Off the throttle half of it. Setting 1 (100%) = 1.2 m/s2 at full hump and throttle.
local function trim_accel(f, throttle, trim)
	return 1.2 * trim * interp(HUMP, f) * (0.5 + 0.5 * smooth(throttle / 0.6))
end

-- The hump drag (m/s2 against the motion): only on the throttle, as a share of what the game itself gains this moment
-- (`gain`, m/s2, from the reading below). The share held back at the top of the hump: 60% at setting 1, 82% at 2,
-- 94% at 5, never more than 95%: the boat always keeps 5% of its own gain, so it can be slowed through the hump but
-- never stopped in it, on any boat (a straight 0.6 x setting would stall it from 1.67 up).
local HUMP_MOST = 0.95
local function hump_share(drag)
	if drag <= 0 then return 0 end
	return HUMP_MOST * (1 - math.exp(drag * math.log(1 - 0.6 / HUMP_MOST)))
end
local function hump_drag(f, throttle, drag, gain)
	return hump_share(drag) * math.max(gain, 0) * interp(HUMP, f) * smooth((throttle - 0.3) / 0.4)
end

-- ---- What the game alone does to the forward speed (m/s2). State { acc, last, warm, hold }. `dv`: the forward speed
-- our own push added since the last tick (m/s); `dt`: the real frame time (not the clamped one: the speed changed over
-- the real frame). `valid` false (out of the water, in the air, no reading) starts it over, so a speed from before a
-- jump is never differenced against one after it. A slowing over impact_decel is an impact or a
-- landing: it holds the glide off for a quarter of a second. Off the throttle the game itself slows a boat by about
-- 0.43 x its speed (measured: 3 to 18 m/s2 from 25 to 148 km/h), so the limit grows with the speed: with a fixed
-- 5 m/s2, 24 of 33 glides were taken for impacts and ended at once.
local function impact_decel(forward)
	return math.max(15, 1.2 * math.abs(forward))
end

-- `quick` is the same reading over 0.08 s: a boat that skips off a wave stops being slowed at once. `hit` is that one
-- without a limit: an impact is a loss of speed over 0.08 s, not over one frame, so it is the same at every frame rate.
local function slowing_new()
	return { acc = 0, quick = 0, hit = 0, last = nil, warm = 0, hold = 0 }
end

local function slowing_step(st, forward, dt, dv, valid)
	st.hold = math.max(0, st.hold - dt)
	if not valid or dt <= 0 then
		st.last = nil
		st.warm = 0
		st.acc = 0
		st.quick = 0
		st.hit = 0
		return
	end
	if st.last ~= nil then
		local a = (forward - st.last - dv) / dt
		local most = impact_decel(st.last)
		st.hit += (a - st.hit) * math.min(1, dt / 0.08)
		if st.hit < -most then
			st.hold = 0.25 -- longer, and from 120 km/h the game's own quick stop takes half the speed in that time
		end
		a = math.clamp(a, -most, 10)
		st.acc += (a - st.acc) * math.min(1, dt / 0.3)
		st.quick += (a - st.quick) * math.min(1, dt / 0.08)
		st.warm += dt
	end
	st.last = forward
end

-- How much the game slows the boat now (m/s2, 0 when it gains): the smaller of the two readings.
local function slowing_now(st)
	return math.max(0, math.min(-st.acc, -st.quick))
end

-- The reading can be used: 0.3 s of ticks in a row and no impact in the last half second.
local function slowing_ok(st)
	return st.warm >= 0.3 and st.hold <= 0
end

-- Gliding on the plane: off the throttle the game stops a boat in a few seconds; a planing hull runs on until it drops
-- off the plane, then slows fast. A push forward takes back part of the game's slowing over GLIDE_DECEL (m/s2): `glide`
-- 1 = all of it, at most GLIDE_MAX. Full from F 1.4 up, none from F 1.0 down (off the plane the game's slowing is right).
-- After an impact the caller gives none (slowing_ok).
-- Above 1 (1.0: up to 5), the slowing left over is GLIDE_DECEL / glide (5: 0.24 m/s2): the push never makes the boat
-- go faster off the throttle, and stays under GLIDE_MAX.
-- The most the launch pushes at the bow (m/s2): launch x trim at 5 x 5 would be 100.
local LAUNCH_MOST = 20
local GLIDE_DECEL = 1.2
local GLIDE_MAX = 25 -- the game's own slowing at 200 km/h; the push is always GLIDE_DECEL / glide under it
local function glide_accel(f, throttle, glide, game_decel)
	local floor = GLIDE_DECEL / math.max(1, glide)
	if throttle > 0.15 or game_decel <= floor then return 0 end
	local fade = smooth((f - 1.0) / 0.4)
	local push = game_decel - floor
	if glide <= 1 then
		push = (game_decel - GLIDE_DECEL) * glide
	end
	return math.clamp(push * fade, 0, GLIDE_MAX)
end

-- The push may never make the boat go faster off the throttle: none while it is over the lowest speed of this glide
-- (a wave behind it, or a reading that lags when the hull skips).
local function glide_keep(forward, lowest)
	return 1 - smooth((forward - lowest - 0.2) / 0.6)
end

-- Sitting lower: only almost still (under 0.1 of the own top) and off the throttle, gone by 0.1.
local function rest_factor(forward, own, throttle)
	if throttle > 0.05 then return 0 end
	return 1 - smooth(math.abs(forward) / (0.1 * own))
end

-- ---- The boost. The game's own rule for the call on a boat: with vd
-- the boat's design speed in the game's data and m = 1 + call / 100, the design speed is raised by the share below. So the
-- call does nothing under half of the design speed, and all of it only at m times the design speed.
local CALL_MOST = 100 -- the game takes no more
local function call_gain(v, vd, call)
	if call <= 0 then return 0 end
	local m = 1 + call / 100
	return (m - 1) * math.clamp((v / vd - 0.5) / (m - 0.5), 0, 1)
end

-- The boat's own top from a top speed `v` reached with the call on.
local function own_from(v, vd, call)
	return v / (1 + call_gain(v, vd, call))
end

-- The most the call can add to a boat's own top (a share of it): little for a boat far slower than its design speed.
local function most_gain(own, vd)
	local u = own / vd
	if u >= 1 then return CALL_MOST / 100 end
	local a = (CALL_MOST / 100) / (CALL_MOST / 100 + 0.5)
	return math.clamp(a * (u - 0.5) / (1 - a * u), 0, CALL_MOST / 100)
end

-- The call for an extra, and the extra it gives (less than asked when the boat cannot reach it). Rounded to 0.05.
local function call_for(own, vd, extra)
	if extra <= 0.005 then return 0, 0 end
	local most = most_gain(own, vd)
	if most < 0.005 then return 0, 0 end
	if extra >= most then return CALL_MOST, most end
	local q = own / vd * (1 + extra) - 0.5
	local m = math.max(1 + extra, (q - 0.5 * extra) / (q - extra))
	return math.floor(math.clamp((m - 1) * 100, 0, CALL_MOST) * 20 + 0.5) / 20, extra
end

-- Plateau detector. State { ema, base, sum, t, have, bad, h0, held }. Fed every tick with the speed along the water and the
-- heading in degrees; `good` is false when the throttle is not floored, the boat is not in the water or it is rising
-- or falling fast; `held` is the speed our own hump drag took in this tick: it counts as gained, so a slow climb over the
-- hump is not a top speed. The mean speed of 3 s (waves cancel out in it) is compared with that of the 3 s before (`base`,
-- -1: none yet): the top speed when it gained under 0.5 m/s (2% for a slow boat) and did not fall either, and is at least
-- 5 m/s. A window in which the heading turned more than 10 degrees is thrown away (a steady turn is not the top speed).
local function new_plat()
	return { ema = 0, base = -1, sum = 0, t = 0, have = false, bad = 0, h0 = 0, held = 0 }
end

local function plateau_step(st, forward, heading, dt, good, held)
	if not good then
		st.bad += dt
		if st.bad > 0.4 then
			st.have = false
			st.t = 0
		end
		return nil
	end
	st.bad = 0
	if not st.have then
		st.have = true
		st.ema = forward
		st.base = -1
		st.sum = 0
		st.h0 = heading
		st.t = 0
		st.held = 0
		return nil
	end
	local turned = math.abs((heading - st.h0 + 180) % 360 - 180)
	st.ema += (forward - st.ema) * math.min(1, dt / 0.5)
	if turned > 10 or st.ema < 5 then
		st.have = false
		st.t = 0
		return nil
	end
	st.t += dt
	st.sum += forward * dt
	st.held += held
	if st.t < 3 then return nil end
	local mean = st.sum / st.t
	local gained = mean - st.base + st.held
	local first = st.base < 0
	local most = math.min(0.5, 0.02 * mean)
	st.t = 0
	st.sum = 0
	st.base = mean
	st.held = 0
	if not first and gained < most and gained > -0.6 * most then return mean end
	return nil
end

-- The push's point as the game wants it: metres along the world's axes from the entity's position (the offset is not
-- turned with the boat by the game), so the boat's forward vector times the distance ahead of the centre.
local function push_offset(fx, fy, fz, off)
	return fx * off, fy * off, fz * off
end

-- ---- The speed controller. `c` is the boat's record: own (its own top, m/s, or nil), vd (its design speed, or nil for a
-- boat we have no number for), mod (the call wanted), got (the extra that call gives), low, low_best, low_t (top speeds
-- under the own one), plat, settle (seconds until the next plateau may be measured). Whenever the code outside changes the
-- extra or the own top, it calls ctl_aim. Events come back as records: own (measured for the first time), higher and lower
-- (the own top kept was wrong), low (one top speed under it, not used), fits (it is right).
local SETTLE_S = 5.0
local LOW_GAP_S = 20.0

local function ctl_changed(c)
	c.settle = SETTLE_S
	c.plat = new_plat()
end

local function ctl_new(own, vd)
	return { own = own, vd = vd, mod = 0, got = 0, low = 0, low_best = 0, low_t = 0, plat = new_plat(), settle = 0 }
end

-- The call for the extra, from the own top. A boat without a design speed is taken to be built for its own top.
local function ctl_aim(c, extra)
	local was = c.mod
	if c.own == nil then
		c.mod = 0
		c.got = 0
	else
		c.mod, c.got = call_for(c.own, c.vd or c.own, extra)
	end
	if c.mod ~= was then
		ctl_changed(c)
	end
end

-- A top speed was reached. 1.5% over the own top kept: that one was too low. 4% under it: something may hold the boat (a wake,
-- shallow water), so only the third one counts, each at least 20 s after the last; then the best of them is the own top.
local function ctl_plateau(c, v, extra)
	local own = v
	if c.vd ~= nil then
		own = own_from(v, c.vd, c.mod)
	elseif c.mod > 0 then
		return nil
	end
	local kind = "fits"
	if c.own == nil then
		kind = "own"
	elseif own > c.own * 1.015 then
		kind = "higher"
	elseif own < c.own * 0.96 then
		c.low_best = math.max(c.low_best, own)
		if c.low_t > 0 then return nil end
		c.low_t = LOW_GAP_S
		c.low += 1
		if c.low < 3 then
			return { kind = "low", v = v, own = own, was = c.own }
		end
		own = c.low_best
		kind = "lower"
	end
	c.low = 0
	c.low_best = 0
	c.low_t = 0
	local was = c.own
	if kind ~= "fits" then
		c.own = own
		ctl_aim(c, extra)
	end
	return { kind = kind, v = v, own = own, was = was }
end

-- One tick. `good`: throttle floored, in the water, not rising or falling fast. Returns an event or nil.
local function ctl_step(c, forward, heading, good, extra, dt, held)
	c.settle = math.max(0, c.settle - dt)
	c.low_t = math.max(0, c.low_t - dt)
	if c.settle > 0 then
		c.plat.have = false
		return nil
	end
	local v = plateau_step(c.plat, forward, heading, dt, good, held)
	if v == nil then return nil end
	c.plat = new_plat()
	return ctl_plateau(c, v, extra)
end

-- Which layout the two vectors from GET_MODEL_DIMENSIONS have: 3 floats 4 bytes apart, or 8 bytes apart. Gives the
-- length and width of the first layout that looks like a boat (length 1.5 to 40 m, width 0.5 to 12 m), else nil.
-- a = { min x, min y, max x, max y } read 4 apart; b = the same read 8 apart.
local function pick_size(a, b)
	local wa = a[3] - a[1]
	local la = a[4] - a[2]
	local wb = b[3] - b[1]
	local lb = b[4] - b[2]
	if la >= 1.5 and la <= 40 and wa >= 0.5 and wa <= 12 then return la, wa end
	if lb >= 1.5 and lb <= 40 and wb >= 0.5 and wb <= 12 then return lb, wb end
	return nil, nil
end
-- The engine: nothing is pushed before it runs. On at once when the
-- game says that it runs; off only after half a second without it, so a short gap at speed changes nothing. `k` brings the
-- push at rest in over a second. A boat that gains 4 m/s on the throttle has an engine that runs, whatever the game says.
local ENGINE_GAP_S = 0.5
local function engine_new()
	return { on = false, gap = 0, k = 0, low = 1000, ignore = false }
end
local function engine_step(st, says, forward, throttle, dt)
	if says or throttle < 0.5 then
		st.low = math.max(forward, 3)
	else
		st.low = math.max(math.min(st.low, forward), 3)
		if forward > st.low + 4 then st.ignore = true end
	end
	if says or st.ignore then
		st.on = true
		st.gap = 0
	else
		st.gap += dt
		if st.gap > ENGINE_GAP_S then st.on = false end
	end
	if st.on then
		st.k = math.min(1, st.k + dt)
	else
		st.k = 0
	end
end
--[[PURE-END]]
-- ---------------------------------------------------------------------------------------------------------------

-- ---- The settings, in one table: key (the storage key), group, label, help, step, least, most, default, in the order of a run; `advanced` ones are not on the menu page.
-- Shown as percent (value x 100). V holds the values in use: the general ones, or in a boat with its own, that model's.
local SETTINGS = {
	{ key = "speed_extra", group = "Top speed", label = "Extra top speed", step = 0.05, lo = 0, hi = 1, default = 0.15,
		help = "Added to the boat's own top speed, which is measured once per kind of boat",
		short = "Added to the boat's own top speed." },
	{ key = "launch", group = "Getting going", label = "Bow rise from a standstill", step = 0.1, lo = 0, hi = 5, default = 0.5,
		help = "The push up under the bow when you floor it at a standstill",
		short = "The push up under the bow when you floor it." },
	{ key = "trim", group = "Getting going", label = "Bow up, stern down", step = 0.1, lo = 0, hi = 5, default = 1.0,
		help = "Before the boat planes the bow comes up and the stern digs down; also when slowing down",
		short = "The bow comes up before the boat planes." },
	{ key = "hump", group = "Getting going", label = "Slower to get planing", step = 0.1, lo = 0, hi = 5, default = 0.4,
		help = "The boat works harder to get up on the water (it always gets there)",
		short = "Holds the boat back on its way up. It always gets there." },
	{ key = "lift", group = "Planing", label = "Lift", step = 0.05, lo = 0, hi = 6, default = 0.3,
		help = "A push up ahead of the middle, as a fast hull gets from the water",
		short = "A push up ahead of the middle." },
	{ key = "plane_from", group = "Planing", label = "Lift starts at", step = 0.05, lo = 0.02, hi = 0.95, default = 0.3,
		help = "The speed the lift starts at, as a share of the boat's own top speed",
		short = "The speed where the lift starts." },
	{ key = "bow_end", group = "Planing", label = "Bow height", step = 0.01, lo = -0.3, hi = 0.5, default = 0.3,
		help = "How far ahead of the middle the lift pushes at speed; below 0 it pushes the bow down",
		short = "How far ahead the lift pushes at speed. Below 0 the bow goes down." },
	{ key = "damp", group = "Planing", label = "Steadier bow", step = 0.1, lo = 0, hi = 6, default = 0.5,
		help = "Works against the bow bobbing up and down",
		short = "Works against the bow bobbing." },
	{ key = "glide", group = "Slowing down", label = "Glide when you let go", step = 0.1, lo = 0, hi = 5, default = 0.6,
		help = "Off the throttle a planing boat runs on until it drops off the plane",
		short = "Off the throttle a planing boat runs on." },
	{ key = "lower", group = "At rest", label = "Sits lower", step = 0.1, lo = 0, hi = 6, default = 1.0,
		help = "A small push down when nearly still and off the throttle",
		short = "A small push down when nearly still." },
	{ key = "bow_start", group = "Advanced", label = "Lift point when slow", step = 0.05, lo = -0.2, hi = 0.5, default = 0.45,
		help = "Where the lift pushes while slow, of the length ahead of the middle",
		short = "How far ahead the lift pushes while slow.", advanced = true },
}
local GROUPS = { "Top speed", "Getting going", "Planing", "Slowing down", "At rest", "Advanced" }
local SETTING: { [string]: any } = {}
local V: { [string]: number } = {}
for _, st in SETTINGS do
	SETTING[st.key] = st
	V[st.key] = st.default
end
local enabled = true

local MAX_DOWN_MPS = -0.5 -- no push down while it already sinks faster than this
local LOWER_MPS2 = 3.0
local FALLBACK_LEN = 7.0 -- metres, when the model's size cannot be read
local DEFAULT_ACC = 3.0 -- m/s2, until a launch has measured the boat's own
local PROV_TOP = 20.0 -- m/s, the provisional top of a boat without a design speed (raised by any faster floored speed)
local PROV_SHARE = 0.7 -- of the design speed: the provisional top of the others, until theirs is measured

local function load(key: string, fallback: number, lo: number, hi: number): number
	local v = vise.storage.get(key)
	if type(v) == "number" and v == v then
		return math.clamp(v, lo, hi)
	end
	return fallback
end

local function log(m: string)
	vise.log(LOG .. m)
end

-- Every value is stored through this: when VISE cannot save, the log says so, once.
local save_failed = false
local function save(key: string, v: any)
	local ok, done = pcall(vise.storage.set, key, v)
	if (not ok or done == false) and not save_failed then
		save_failed = true
		log("a setting could not be saved (" .. key .. "): changes last only until the game is closed")
	end
end

do
	local v = vise.storage.get("enabled")
	if type(v) == "boolean" then
		enabled = v
	end
	for _, st in SETTINGS do
		V[st.key] = load(st.key, st.default, st.lo, st.hi)
	end
end

local warned: { [string]: boolean } = {}
local function call(name: string, sig: string, ...: any): (boolean, any, any, any)
	local ok, a, b, c = pcall(vise.native.call, name, sig, ...)
	if not ok and not warned[name] then
		warned[name] = true
		log(name .. " failed: " .. tostring(a))
	end
	return ok, a, b, c
end

-- What the panel shows (the panel makes no game calls).
local st_in_boat = false
local st_speed = 0.0
local st_own = 0.0
local st_target = 0.0
local st_pitch = 0.0
local st_off = 0.0
local st_peak = 0.0
local st_len = 0.0
local st_jet = false
local st_note = "not in a boat"
local vel_index: number? = -1 -- which index GET_ENTITY_VELOCITY wants for the whole boat (-1 so far; checked once over 3 m/s, 0 is tried if it does not match)
local vel_checked = false

-- The boat being driven.
local boat: any = nil
local bow_ok = true -- the push at an offset (APPLY_FORCE_TO_ENTITY) works; if it fails 3 times the centre push is used
local bow_fail = 0
local remeasure_req = false -- set by the menu: forget this boat's measurements and start over

-- Puts the call the controller wants on the boat (b.mod), if it is not on it yet.
local function apply_mod(b: any)
	if b.applied == b.mod then
		return
	end
	local ok = call("VEHICLE::MODIFY_VEHICLE_TOP_SPEED", "h,f32->", b.veh, b.mod)
	if ok then
		b.applied = b.mod
	end
end

-- A tick without a usable reading: nothing from before it is compared with anything after it.
local function no_reading(b: any, note: string, dt: number)
	st_note = note
	plateau_step(b.plat, 0, 0, dt, false, 0) -- a moment is only left out; after 0.4 s the measuring starts over
	b.pitch_last = nil
	slowing_step(b.slow, 0, 0, 0, false)
end

-- The boat's velocity. The index that gives the whole entity's velocity is found once, against GET_ENTITY_SPEED.
local function velocity(veh: string, speed: number): (number?, number?, number?)
	if vel_index ~= nil and (vel_checked or speed < 3) then
		local ok, x, y, z = call("ENTITY::GET_ENTITY_VELOCITY", "h,i32->v3", veh, vel_index)
		if ok and type(x) == "number" and type(y) == "number" and type(z) == "number" then
			return x, y, z
		end
		return nil, nil, nil
	end
	for _, index in { -1, 0 } do
		local ok, x, y, z = call("ENTITY::GET_ENTITY_VELOCITY", "h,i32->v3", veh, index)
		if ok and type(x) == "number" and type(y) == "number" and type(z) == "number" then
			local m = math.sqrt(x * x + y * y + z * z)
			if math.abs(m - speed) <= 0.15 * speed then
				vel_index = index
				vel_checked = true
				log(string.format("velocity index %d matches the boat's speed (%.1f against %.1f m/s)", index, m, speed))
				return x, y, z
			end
		end
	end
	if not warned.vel then
		warned.vel = true
		log("no velocity index matches the boat's speed: nothing is changed")
	end
	return nil, nil, nil
end

-- The model's length: GET_MODEL_DIMENSIONS writes two vectors into buffers; their layout is not known, so both are
-- tried and the one that looks like a boat is taken.
local function model_size(hex: string): (number?, number?)
	local ok_b, bmin = pcall(buffer.create, 64)
	local ok_c, bmax = pcall(buffer.create, 64)
	if not ok_b or not ok_c then
		return nil, nil
	end
	local ok = call("MISC::GET_MODEL_DIMENSIONS", "u64,buf,buf->", hex, bmin, bmax)
	if not ok then
		return nil, nil
	end
	local function rd(b: any, off: number): number
		return buffer.readf32(b, off)
	end
	local a = { rd(bmin, 0), rd(bmin, 4), rd(bmax, 0), rd(bmax, 4) }
	local b = { rd(bmin, 0), rd(bmin, 8), rd(bmax, 0), rd(bmax, 8) }
	return pick_size(a, b)
end

local function key_of(prefix: string, b: any): string
	return prefix .. b.hex
end

-- Nothing is stored for a boat whose model could not be read (every such boat would share one key).
local function store(b: any, prefix: string, v: any)
	if b.hex ~= "?" then
		save(key_of(prefix, b), v)
	end
end

-- ---- The game's boats: the name for the menu, and the design speed (m/s) from the game's own data, which
-- its rule for the top-speed call needs (call_gain). No number: a boat without an engine.
local SPAWN_BOATS = {
	{ "airgator", "Airgator Airboat 09" }, { "azure", "Seashark Azure" }, { "blade500", "Blade 500" },
	{ "bombora", "Bombora S23 CCS" }, { "calder", "Calder CB69" }, { "clarion", "Clarion" },
	{ "coastguard", "Dingus Garda (coastguard)" }, { "cretacean", "Rugger Cretacean" },
	{ "dibnah", "Calder Dibnah" }, { "dinghy", "Dingus Como" }, { "flatdeck", "Hulls Flatdeck" },
	{ "fortune", "Rugger Fortune" }, { "hemming", "Rugger Hemming" }, { "inflatableflamingo", "Inflatable Flamingo" },
	{ "inflatabletowring", "Inflatable Towring" }, { "kayak", "Crest Kayak" },
	{ "lurepredator", "L35P" }, { "marquis", "Calder Marquis" }, { "nepa", "Dingus Nepa" },
	{ "pontoon", "Hulls Pontoon" }, { "rhode", "Rugger Rhode" }, { "seacab", "Hulls Seacab" },
	{ "seaenchantress", "Sea Enchantress" }, { "seashark", "Hydroblast" }, { "sedna", "Seashark Sedna" },
	{ "shasa", "Calder Shasa" }, { "skivvy", "Lure Predator L20S" }, { "speeder700gt", "Speeder 700 GT" },
	{ "squalo", "Shitzu Squalo" }, { "tao", "Nagasaki Tao" }, { "torlan", "Calder Torlan" },
	{ "yakuruna", "Calder Yakuruna" },
}
local DESIGN = {
	airgator = 32.0, azure = 28.5, blade500 = 47.5, bombora = 25.0, calder = 13.4, clarion = 38.5, coastguard = 24.5, cretacean = 14.0,
	dibnah = 44.0, dinghy = 21.5, flatdeck = 12.0, fortune = 10.0, hemming = 18.8, lurepredator = 24.2, marquis = 14.5, nepa = 28.5,
	pontoon = 8.0, rhode = 27.5, seacab = 17.9, seaenchantress = 17.8, seashark = 33.0, sedna = 36.0, shasa = 16.5, skivvy = 18.0,
	speeder700gt = 36.8, squalo = 17.8, tao = 16.8, torlan = 17.9, yakuruna = 19.0,
}
local function same_case(hex: string): string
	return "0x" .. string.upper(string.sub(hex, 3))
end
local BOATS: { [string]: any } = {} -- by model: { name, vd }
for _, row in SPAWN_BOATS do
	local ok, hex = pcall(vise.mm3_64, row[1])
	if ok and type(hex) == "string" then
		BOATS[same_case(hex)] = { name = row[2], vd = DESIGN[row[1]] }
	end
end
local function boat_name(model: string): string
	local known = BOATS[same_case(model)]
	return if known ~= nil then known.name else "unknown boat " .. model
end

-- ---- Values per boat model. A model's own value is stored as "<key>@<model>"; one it does not have is the general
-- value (or the model's default below). Changed in the menu while in a boat: that model's; on foot: the general ones.
local general: { [string]: number } = {}
for k, v in V do
	general[k] = v
end
local values_model = "?" -- whose values are in use: a model, or "?" for the general ones

-- What a boat starts with where that is not the common setting, tuned by hand in the game. The game gives its fast boats
-- no prow raise (fProwRaiseMult 0 in their handling), so nothing lifts their bow with speed: the lift acts further
-- forward on them at speed (bow_end), steadied against porpoising (damp). A value set in a menu wins.
local TUNED: { [string]: { [string]: number } } = {
	azure = { launch = 0, lift = 1, bow_end = 0.21, damp = 0, bow_start = 0 },
	blade500 = { speed_extra = 0.05, launch = 0.8, trim = 1.6, hump = 2.8, lift = 1, bow_end = 0.12, damp = 0.7, glide = 0.8, lower = 3 },
	bombora = { speed_extra = 0.04, launch = 0.55, trim = 1.1, hump = 0.8, glide = 0.8 },
	calder = { launch = 0.05, trim = 0.1, lift = 1.1, bow_end = 0.12, damp = 0.7, glide = 1.6 },
	clarion = { speed_extra = 0, launch = 0.49, trim = 0.7, hump = 2, lift = 1.85, plane_from = 0.2, bow_end = 0.3, damp = 0.6, glide = 0.8, lower = 1.5, bow_start = 0.45 },
	coastguard = { speed_extra = 0.09, launch = 0.3, trim = 0.6, hump = 0.8, lift = 1.5, damp = 0.4, glide = 1.5, lower = 0 },
	dibnah = { speed_extra = 0, launch = 0.2, lift = 1, bow_end = 0.3, damp = 0.6, bow_start = 0.45 },
	dinghy = { speed_extra = 0, launch = 0.35, trim = 0.5, hump = 1.2, lift = 0.75, plane_from = 0.25, bow_end = 0.19, damp = 0.1, glide = 0.8, lower = 1.6, bow_start = 0.45 },
	hemming = { speed_extra = 0.25, launch = 0.25, trim = 0.5, lift = 0.35, damp = 0 },
	lurepredator = { speed_extra = 0, launch = 0.3, trim = 0.5, hump = 1.3, lift = 1, bow_end = 0.3, damp = 0.3, lower = 1.5 },
	nepa = { speed_extra = 0.08, launch = 0.6, lift = 0.8, plane_from = 0.2, bow_end = 0.23, damp = 0.2, bow_start = 0.45 },
	rhode = { speed_extra = 0.1, launch = 0.24, trim = 0.6, hump = 1, lift = 0, damp = 0.1, glide = 2.5, lower = 2.8 },
	seaenchantress = { speed_extra = 0, launch = 0.3, lift = 1, bow_end = 0.3, damp = 0.1 },
	sedna = { launch = 0, lift = 0.35, bow_end = 0.3, damp = 0, bow_start = 0 },
	shasa = { speed_extra = 0.11, launch = 0.15, trim = 0.3, hump = 2.1, lift = 0.75, bow_end = 0.12, damp = 0.1, glide = 2.1 },
	skivvy = { speed_extra = 0, launch = 0.2, trim = 0.4, hump = 0.7, lift = 0.8, damp = 0.1, glide = 1.1 },
	speeder700gt = { speed_extra = 0.03, launch = 0.6, trim = 0.6, lift = 1.3, bow_end = 0.06, damp = 0.1, glide = 2.1, bow_start = 0.45 },
	squalo = { speed_extra = 0.11, launch = 0.4, lift = 1, bow_end = 0.3, damp = 0.4, bow_start = 0.45 },
	tao = { bow_end = 0.12, damp = 0.7 },
	torlan = { speed_extra = 0, launch = 0.1, lift = 1, bow_end = 0.3, damp = 0.4, lower = 0.5 },
	yakuruna = { speed_extra = 0, launch = 0.4, lift = 1, bow_end = 0.3, damp = 0.3, lower = 0.5, bow_start = 0.45 },
}
local MODEL_DEFAULTS: { [string]: { [string]: number } } = {}
local TUNED_FOR: { [string]: number } = {} -- by setting: how many boats start with a value of their own
for name, values in TUNED do
	local ok, hex = pcall(vise.mm3_64, name)
	if ok and type(hex) == "string" then
		MODEL_DEFAULTS[same_case(hex)] = values
		for key, _ in values do
			TUNED_FOR[key] = (TUNED_FOR[key] or 0) + 1
		end
	end
end

local function model_default(key: string, model: string): number?
	local d = MODEL_DEFAULTS[same_case(model)]
	return if d ~= nil then d[key] else nil
end

local function own_value(key: string, model: string): number?
	if model == "?" then
		return nil
	end
	local v = vise.storage.get(key .. "@" .. model)
	if type(v) == "number" and v == v then
		return math.clamp(v, SETTING[key].lo, SETTING[key].hi)
	end
	return nil
end

-- How many values this model has of its own.
local function own_count(model: string): number
	local n = 0
	for _, st in SETTINGS do
		if own_value(st.key, model) ~= nil then
			n += 1
		end
	end
	return n
end

local on_values_changed = function() end -- the menu's labels; set further down

-- Values changed on the page and not stored yet.
local unsaved: { [string]: boolean } = {}
local unsaved_t = 0.0
local function save_values()
	for key, _ in unsaved do
		save(if values_model == "?" then key else key .. "@" .. values_model, V[key])
	end
	table.clear(unsaved)
end

-- The values of a model in use ("?": the general ones).
local function use_values(model: string)
	save_values()
	values_model = model
	for _, st in SETTINGS do
		V[st.key] = own_value(st.key, model) or model_default(st.key, model) or general[st.key]
	end
	on_values_changed()
end

-- A value changed in a menu: for the model in use, else for all boats. `later`: a slider that may still move, stored
-- when it has rested for a moment (page_step) or before anything else touches the values.
local function set_value(key: string, v: number, later: boolean?)
	if SETTING[key] == nil then
		log("no setting " .. key)
		return
	end
	V[key] = v
	if values_model == "?" then
		general[key] = v
	end
	unsaved[key] = true
	unsaved_t = 0.4
	if not later then
		save_values()
	end
end

-- One value back to what this kind of boat has without its own; on foot to what the mod came with.
local function clear_value(key: string)
	if values_model == "?" then
		set_value(key, SETTING[key].default)
		return
	end
	unsaved[key] = nil
	vise.storage.remove(key .. "@" .. values_model)
	V[key] = model_default(key, values_model) or general[key]
end

-- The model in use goes back to what it starts with.
local function forget_own(model: string)
	if model == "?" then
		return
	end
	table.clear(unsaved)
	for _, st in SETTINGS do
		vise.storage.remove(st.key .. "@" .. model)
	end
	local had = {}
	for _, st in SETTINGS do
		table.insert(had, string.format("%s %.2f", st.key, V[st.key]))
	end
	use_values(model)
	log(boat_name(model) .. ": back to default (it had " .. table.concat(had, ", ") .. ")")
end

local function settings_line(b: any): string
	local parts = {}
	for _, st in SETTINGS do
		table.insert(parts, string.format("%s %.2f", st.key, V[st.key]))
	end
	return table.concat(parts, ", ") .. string.format(", bow cap %.1f deg", b.peak + 1)
end

-- The general values back to the shipped ones; boats with values of their own keep them.
local function reset_general(from: string)
	save_values()
	local was = values_model
	values_model = "?"
	for _, st in SETTINGS do
		set_value(st.key, st.default)
	end
	use_values(was)
	log("general values put back to the defaults (" .. from .. ")")
end

local function enter_boat(veh: string): any
	local b: any = ctl_new(nil, nil)
	b.veh = veh
	b.applied = 0
	b.hex = "?"
	b.len = FALLBACK_LEN
	b.len_note = "length not read (assumed)"
	b.jet = false
	b.cg_y = 0
	b.cg_note = "centre of mass not read"
	b.launch = { armed = false, ready = true, t = 0, low = 0, v0 = 0, dv = 0, floor = 1, read = false }
	b.engine = engine_new()
	b.sat = 0 -- seconds in this boat until its engine ran, for the log
	b.slow = slowing_new() -- what the game alone does to the forward speed
	b.dv_last = 0 -- the forward speed our own push added on the last tick
	b.held_last = 0 -- and what the hump drag alone took
	b.rest_k = 0 -- how much of the push at rest is on: in over a second, out over half a second
	b.away = 0 -- seconds without the player at the wheel
	b.real_time = false -- the game's own step could not be used
	b.glide = nil -- { t, from, quiet, why, on, game, push, lowest } while gliding, for the log
	b.climb = nil -- { t, held } while climbing over the hump, for the log
	b.acc = DEFAULT_ACC
	b.acc_known = false
	b.peak = 6
	b.rel = 0
	b.rel_init = false
	b.rel_fast = 0
	b.cal_extra = V.speed_extra
	b.did = {}
	local ok_m, hex = call("ENTITY::GET_ENTITY_MODEL", "h->u64", veh)
	if ok_m and type(hex) == "string" then
		b.hex = hex
	end
	b.name = boat_name(b.hex)
	local known = BOATS[same_case(b.hex)]
	b.vd = if known ~= nil then known.vd else nil
	b.no_engine = known ~= nil and known.vd == nil
	use_values(b.hex)
	local own_n = own_count(b.hex)
	local len, wid = nil, nil
	if b.hex ~= "?" then
		len, wid = model_size(b.hex)
		local ok_j, jet = call("VEHICLE::_IS_THIS_MODEL_A_JETSKI", "u64->b", b.hex)
		if ok_j and jet == true then
			b.jet = true
		end
	end
	if len ~= nil then
		b.len = len
		b.len_note = string.format("length %.1f m, width %.1f m", len, wid or 0)
	end
	-- The push point is measured from the model's origin, not from the centre of mass: where the game says the centre
	-- of mass is (a local point), its distance ahead of the origin is added to the push point if it is credible.
	local ok_cg, cgx, cgy, cgz = call("PHYSICS::GET_CGOFFSET", "h->v3", veh)
	if ok_cg and type(cgy) == "number" and cgy == cgy then
		b.cg_note = string.format("centre of mass offset %.2f, %.2f, %.2f", cgx or 0, cgy, cgz or 0)
		if math.abs(cgy) < 0.25 * b.len then
			b.cg_y = cgy
		else
			b.cg_note = b.cg_note .. " (not credible: ignored)"
		end
	end
	local own = vise.storage.get(key_of("own_", b))
	if type(own) == "number" and own > 3 and own < 200 then
		b.own = own
	end
	local acc = vise.storage.get(key_of("acc_", b))
	if type(acc) == "number" and acc > 0.5 and acc < 30 then
		b.acc = acc
		b.acc_known = true
	end
	b.peak = peak_deg(b.len, b.acc, b.jet)
	-- Until its own top is measured: a share of the design speed. (The game's estimate is the same number for every boat.)
	b.prov = if b.vd ~= nil then PROV_SHARE * b.vd else PROV_TOP
	b.cal_extra = V.speed_extra
	ctl_aim(b, V.speed_extra)
	apply_mod(b)
	log(string.format(
		"entered a boat: %s (%s), %s%s, %s; %s; %s; %d setting(s) of its own; %s",
		b.name, b.hex, b.len_note, if b.jet then ", a jetski" else "", b.cg_note,
		if b.vd ~= nil then string.format("design speed %.1f m/s", b.vd) else "no design speed known",
		if b.own ~= nil then string.format("own top %.1f m/s (%.0f km/h), %+.0f%% with the call at %.2f", b.own, b.own * 3.6, b.got * 100, b.mod) else string.format("own top not measured yet, taken as %.1f m/s: hold full throttle on open water", b.prov),
		own_n, settings_line(b)
	))
	return b
end

-- The boat is left or the script is switched off: the call goes back to 0 for this boat.
local function leave_boat(why: string)
	local b = boat
	boat = nil
	remeasure_req = false
	if values_model ~= "?" then
		use_values("?")
	end
	if b ~= nil and b.applied ~= 0 then
		if vise.native.handle_valid(b.veh) then
			call("VEHICLE::MODIFY_VEHICLE_TOP_SPEED", "h,f32->", b.veh, 0)
			log("top speed call put back to 0 (" .. why .. ")")
		end
	end
end

-- What the speed controller found: logged, the own top stored, and the call put on the boat.
local function handle_event(b: any, ev: any)
	local at = string.format("%s: %.1f m/s (%.0f km/h) with the call at %.2f", b.name, ev.v, ev.v * 3.6, b.applied)
	if ev.kind == "fits" then
		if not b.did.fits then
			b.did.fits = true
			log(string.format("%s; its own top by the rule %.1f, kept %.1f: right", at, ev.own, b.own))
		end
		return
	elseif ev.kind == "low" then
		log(string.format("%s; that is an own top of %.1f, under the %.1f kept: not used (the third one is)", at, ev.own, b.own))
		return
	end
	store(b, "own_", b.own)
	local more = most_gain(b.own, b.vd or b.own)
	log(string.format("%s; own top speed %s: %.1f m/s (%.0f km/h); %+.0f%% with the call at %.2f%s", at,
		if ev.kind == "own" then "measured" else string.format("%s than the %.1f kept", ev.kind, ev.was), b.own, b.own * 3.6, b.got * 100, b.mod,
		if V.speed_extra > more + 0.005 then string.format(" (%+.0f%% asked, %.0f%% is all this boat can do)", V.speed_extra * 100, more * 100) else ""))
	apply_mod(b)
	on_values_changed() -- the menu shows km/h from the own top
end

-- ---------------------------------------------------------------------------------------------------------------
-- The page in VISE's menu ("Extensions & Custom Menus"): it draws pages from scripts that use menu_bridge, which has
-- actions and switches but no sliders. Every setting has a minus and a plus action with the value in its label. The
-- page with the sliders is further down.
-- ---------------------------------------------------------------------------------------------------------------
local bridge: any = nil
local page: any = nil
local last_status = ""
local status_t = 0.0
local poll_t = 0.0
local asked: { [string]: number } = {} -- a row that wants a second press: seconds left

-- Settings that do nothing on the boat you are in: a jet ski and a boat that never planes have no hump and no glide.
local function applies(key: string): boolean
	if boat == nil then
		return true
	end
	if key == "launch" or key == "bow_end" or key == "bow_start" then -- a jet ski's push point is fixed
		return not boat.jet
	end
	if key == "trim" or key == "hump" or key == "glide" then
		return not boat.jet and planes(froude(boat.own or boat.prov, boat.len)) > 0
	end
	return true
end

local function value_text(st: any): string
	local v = V[st.key]
	local own = if boat ~= nil then boat.own else nil
	if not applies(st.key) then
		return "not on this boat"
	elseif own ~= nil and st.key == "speed_extra" then
		local _, got = call_for(own, boat.vd or own, v)
		if got < v - 0.005 then
			return string.format("%.0f%%; this boat can do %.0f%%", v * 100, got * 100)
		end
		return string.format("%.0f%% = %.0f km/h", v * 100, own * (1 + got) * 3.6)
	elseif own ~= nil and st.key == "plane_from" then
		return string.format("%.0f%% = %.0f km/h", v * 100, own * v * 3.6)
	end
	return string.format("%.0f%%", v * 100)
end

local function label_of(st: any, sign: string): string
	return string.format("%s %s   (%s)", st.label, sign, value_text(st))
end

local function row_labels()
	local name = if values_model == "?" then nil else boat_name(values_model)
	page:set_label("editing", "Settings for: " .. (if name == nil then "every boat" else "every " .. name))
	page:set_label("general", if asked.general ~= nil then "Press again to forget the settings of the " .. (name or "boat") else (name or "This boat") .. ": back to default")
	page:set_label("defaults", if asked.defaults ~= nil then "Press again to put the common settings back" else "Common settings: back to default")
	for _, st in SETTINGS do
		if not st.advanced then
			page:set_label(st.key .. "_minus", label_of(st, "-"))
			page:set_label(st.key .. "_plus", label_of(st, "+"))
		end
	end
	bridge:sync(true)
end

-- True on the second press within 5 seconds; the first one only changes the row's text.
local function sure(id: string): boolean
	if asked[id] ~= nil then
		asked[id] = nil
		return true
	end
	asked[id] = 5
	row_labels()
	return false
end

-- Every tick, with real time: presses (13 times a second), the rows that wait for a second press, the status every 3 s.
local function menu_step(dt: number)
	if bridge == nil or page == nil then
		return
	end
	poll_t += dt
	if poll_t >= 0.075 then
		poll_t = 0
		bridge:poll()
	end
	for _, id in { "general", "defaults" } do
		if asked[id] ~= nil then
			asked[id] -= dt
			if asked[id] <= 0 then
				asked[id] = nil
				row_labels()
			end
		end
	end
	status_t += dt
	if status_t < 3.0 then
		return
	end
	status_t = 0
	local text = "Status: " .. st_note
	if st_in_boat and boat ~= nil then
		if boat.own ~= nil then
			text = string.format("%s: %.0f of %.0f km/h, %s", boat.name, st_speed * 3.6, st_target * 3.6, st_note)
		else
			text = string.format("%s: %.0f km/h, %s", boat.name, st_speed * 3.6, if string.sub(st_note, 1, 9) == "measuring" then st_note else "top speed not measured yet")
		end
	end
	if text ~= last_status then
		last_status = text
		page:set_label("status", text)
	end
	if bridge:is_dirty() then
		bridge:sync()
	end
end

do
	local ok, MenuBridge = pcall(require, "menu_bridge")
	if not ok then
		log("menu_bridge could not be loaded (" .. tostring(MenuBridge) .. "): no page in the VISE menu")
	else
		bridge = MenuBridge.new()
		page = bridge:add_menu("true_hulls", "True Hulls", "How boats ride: top speed, getting going, planing, slowing down, at rest")
		page:add_action("status", "Status: not in a boat", "Live, every 3 seconds", function() end)
		page:add_toggle("enabled", "On", "Switch the whole script on or off", enabled, function(on: boolean)
			enabled = on
			save("enabled", on)
		end)
		page:add_action("sliders", "Sliders: LB + D-pad right, or F3", "The boats' own page, with a slider for every setting. Close this menu first", function() end)
		page:add_action("editing", "Settings for: every boat", "In a boat the settings below are for every boat of that kind; on foot they are the common ones, for every kind without its own", function() end)
		-- In the order of a run.
		for gi, group in GROUPS do
			if group ~= "Advanced" then
				page:add_action("group_" .. gi, "---- " .. group .. " ----", "", function() end)
				for _, st in SETTINGS do
					if st.group == group and not st.advanced then
						local key = st.key
						-- To the next whole step that way, also from a value between two steps.
						local function step(dir: number)
							local n = V[key] / st.step
							local to = if dir > 0 then math.floor(n + 0.01) + 1 else math.ceil(n - 0.01) - 1
							set_value(key, math.clamp(to * st.step, st.lo, st.hi))
							row_labels()
						end
						local by = string.format(" by %.0f%%", st.step * 100)
						page:add_action(key .. "_minus", label_of(st, "-"), st.help .. ": lower" .. by, function() step(-1) end)
						page:add_action(key .. "_plus", label_of(st, "+"), st.help .. ": raise" .. by, function() step(1) end)
					end
				end
			end
		end
		page:add_action("group_more", "---- More ----", "", function() end)
		page:add_action("remeasure", "Measure top speed again", "Forget the top speed measured for this kind of boat and measure it again (full throttle on open water, going straight)", function()
			if boat ~= nil then
				remeasure_req = true
			else
				log("measure again: not in a boat")
			end
		end)
		page:add_action("general", "This boat: back to default", "Forgets what you set for this kind of boat: it goes back to what the mod came with for it, and to the common settings for the rest", function()
			if values_model == "?" then
				log("back to default: not in a boat (on foot the settings are the common ones)")
			elseif sure("general") then
				forget_own(values_model)
			end
		end)
		page:add_action("defaults", "Common settings: back to default", "Puts the common settings back to what the mod came with; boats with values of their own keep them", function()
			if sure("defaults") then
				reset_general("menu")
			end
		end)
		on_values_changed = row_labels
		on_values_changed()
	end
end

-- ---- Spawn a boat. The VISE menu has the boats but files three under cars (clarion: sedans, tao: compacts,
-- blade500: motorbikes); this page lists every boat in one place. The boat is made 10 m ahead of the player, on the
-- water there when the game knows water there, and the player is put at the wheel. Labels: the VISE menu's.
local SPAWN_DIST = 10.0
local spawning: any = nil
local spawn_clock = 0.0
local water_buf = buffer.create(4)

local function spawn_done(s: any, text: string)
	log("spawn: " .. text)
	call("STREAMING::SET_MODEL_AS_NO_LONGER_NEEDED", "u64->", s.hex)
	spawning = nil
end

-- Where the boat goes: `dist` m ahead of the player, at the water's height + 0.5 m when the game knows water there.
local function spawn_place(s: any, dist: number): boolean
	local ok_o, x, y, z = call("ENTITY::GET_OFFSET_FROM_ENTITY_IN_WORLD_COORDS", "h,v3->v3", s.ped, 0, dist, 0)
	local ok_h, h = call("ENTITY::GET_ENTITY_HEADING", "h->f32", s.ped)
	if not ok_o or not ok_h or type(x) ~= "number" then
		return false
	end
	local ok_w, wet = call("WATER::GET_WATER_HEIGHT", "v3,buf->b", x, y, z + 2, water_buf)
	s.wet = ok_w and wet == true
	if s.wet then
		z = buffer.readf32(water_buf, 0) + 0.5
	end
	s.x, s.y, s.z, s.h = x, y, z, h
	return true
end

local function start_spawn(key: string, label: string)
	if spawning ~= nil then
		log("spawn: still making " .. spawning.label)
		return
	end
	local hex = vise.mm3_64(key)
	local ok_p, ped = call("PLAYER::PLAYER_PED_ID", "->h")
	if not ok_p or not vise.native.handle_valid(ped) then
		log("spawn: no player")
		return
	end
	local ok_m, is_veh = call("STREAMING::IS_MODEL_A_VEHICLE", "u64->b", hex)
	if not ok_m or is_veh ~= true then
		log("spawn: " .. key .. " is not a vehicle model in this game")
		return
	end
	local s: any = { key = key, label = label, hex = hex, ped = ped, phase = "load", until_t = spawn_clock + 10 }
	if not spawn_place(s, SPAWN_DIST) then
		log("spawn: could not read where the player is")
		return
	end
	call("STREAMING::REQUEST_MODEL", "u64->", hex)
	spawning = s
	log(string.format("spawn: %s (%s), %s", label, key, if s.wet then "on the water ahead" else "ahead (no water there)"))
end

local function spawn_step(dt: number)
	spawn_clock += dt
	local s = spawning
	if s == nil then
		return
	end
	if s.phase == "load" then
		local ok, loaded = call("STREAMING::HAS_MODEL_LOADED", "u64->b", s.hex)
		if ok and loaded == true then
			-- Big boats: their centre 10 m + half their length ahead, so the hull clears the player.
			local len = model_size(s.hex)
			if type(len) == "number" and len > 0 and len < 200 then
				spawn_place(s, SPAWN_DIST + len / 2)
			end
			s.phase = "create"
			s.until_t = spawn_clock + 5
		elseif spawn_clock > s.until_t then
			spawn_done(s, s.key .. " did not load in 10 s")
		end
	elseif s.phase == "create" then
		local ok, r = call("VISE::_CREATE_VEHICLE", "u64,v3,f32->i32", s.hex, s.x, s.y, s.z, s.h)
		if ok and r == 1 then
			s.phase = "find"
			s.until_t = spawn_clock + 5
		elseif not ok or spawn_clock > s.until_t then
			spawn_done(s, "the game did not make " .. s.key .. " (" .. tostring(r) .. ")")
		end
	elseif s.phase == "find" then
		-- Which flags find a boat depends on its class: try each.
		local ok, v = false, nil
		for _, flags in { 70, 127, 12294 } do
			ok, v = call("VEHICLE::GET_CLOSEST_VEHICLE", "v3,f32,u64,i32->h", s.x, s.y, s.z, 25.0, s.hex, flags)
			if ok and vise.native.handle_valid(v) then
				if flags ~= 70 then
					log("spawn: found with flags " .. flags)
				end
				break
			end
		end
		if ok and vise.native.handle_valid(v) then
			call("PED::SET_PED_INTO_VEHICLE", "h,h,i32->", s.ped, v, -1)
			spawn_done(s, s.label .. " made; you are at the wheel")
		elseif spawn_clock > s.until_t then
			spawn_done(s, s.key .. " was made but not found near the spot")
		end
	end
end

if bridge ~= nil then
	local spawn_page = bridge:add_menu("true_hulls_spawn", "True Hulls: spawn a boat", "All 32 boats in the game; made 10 m ahead of you, on the water if there is water there, with you at the wheel")
	for _, row in SPAWN_BOATS do
		local key, label = row[1], row[2]
		spawn_page:add_action("spawn_" .. key, label, "Spawn " .. label .. " (" .. key .. ")", function()
			start_spawn(key, label)
		end)
	end
	bridge:sync(true)
end

-- ---------------------------------------------------------------------------------------------------------------
-- The boats' own page, drawn as the game's Settings (VISE's ui_kit): a slider for every setting, and under them what the
-- chosen one does and what it comes to on this boat. It takes the left third of the screen, so the boat stays in view, and
-- the triggers stay the game's: the throttle can be held while a slider moves. LB + D-pad right, or F3.
-- The game shows 400 of these pieces a frame, the kit stops at 360, and every letter is one: hence two tabs of sliders and
-- short texts.
-- ---------------------------------------------------------------------------------------------------------------
local page_step = function(_: number) end
do
	local ok, UI = pcall(require, "ui_kit")
	if not ok then
		log("ui_kit could not be loaded (" .. tostring(UI) .. "): no page with sliders")
	else
		local KEY, PAD = "F3", { "LB", "DPAD_RIGHT" }
		local HEADLIGHT = 0xF1301666 -- vise-validate: control hash; D-pad right in a vehicle
		local Look, Parts, Draw = UI.look, UI.parts, UI.draw
		-- Every script has its own copy of the kit: these places are this page's alone. The game's page is as wide as the
		-- screen; this one ends at `edge`.
		local u = Look.u
		local G = Look.page
		local edge = u(712)
		G.list_w = u(640)
		G.rb_x, G.tabs_right = u(642), u(628)
		G.slider_w = u(164) -- room for "300%" beside it
		G.list_top, G.list_bottom = u(124), u(854)
		G.thumb_top, G.thumb_bottom = u(130), u(850)
		G.counter_cap_top = -1000 -- no "3 / 11" under the list: the help is there
		local HELP_LOW, HELP_W = u(900), u(630)

		local boats_page: any = nil
		local live: { [string]: any } = {} -- the page's rows by id (the kit makes its own from ours)
		local opened_for = "" -- the kind of boat the page was opened for

		-- The kit takes the left stick for the four directions too. At the wheel it steers: only these move the page then.
		local WAYS = { up = { "DPAD_UP", "UP" }, down = { "DPAD_DOWN", "DOWN" }, left = { "DPAD_LEFT", "LEFT" }, right = { "DPAD_RIGHT", "RIGHT" } }
		local function no_stick(way: string): boolean
			return vise.input.pad_is_down(WAYS[way][1]) or vise.input.is_down(WAYS[way][2])
		end

		local function percent(v: number): number
			return math.floor(v * 100 + 0.5)
		end
		-- What a setting comes to on this boat, where the percentage does not say it.
		local function comes_to(st: any): string
			local own = if boat ~= nil then boat.own else nil
			if boat == nil and values_model == "?" and TUNED_FOR[st.key] ~= nil then
				return "\nNot for " .. TUNED_FOR[st.key] .. " tuned boats."
			elseif not applies(st.key) then
				return "\nIt does nothing on this boat."
			elseif own ~= nil and st.key == "speed_extra" then
				local _, got = call_for(own, boat.vd or own, V.speed_extra)
				return string.format("\n%.0f km/h%s", own * (1 + got) * 3.6, if got < V.speed_extra - 0.005 then string.format(": all it can do (%.0f%%)", got * 100) else "")
			elseif own ~= nil and st.key == "plane_from" then
				return string.format("\n%.0f km/h", own * V.plane_from * 3.6)
			end
			return ""
		end

		-- The sliders and texts as things are now.
		local function refresh()
			boats_page.title = if values_model == "?" then "Every boat" elseif BOATS[same_case(values_model)] == nil then "Unknown boat" else boat_name(values_model)
			for _, st in SETTINGS do
				live[st.key].value = percent(V[st.key])
				live[st.key].disabled = not applies(st.key)
			end
			live.on.value = enabled
			local here = st_in_boat and boat ~= nil
			live.speed.text = if here then string.format("%.0f km/h", st_speed * 3.6) else "-"
			live.own.text = if here then (if boat.own ~= nil then string.format("%.0f km/h", boat.own * 3.6) else "not measured") else "-"
			live.extra.text = if here and boat.own ~= nil then string.format("%.0f km/h", st_target * 3.6) else "-"
			live.bow.text = if here then string.format("%.1f of %.1f deg", st_pitch, st_peak) else "-"
			live.now.text = st_note
		end

		local speed_rows, planing_rows = {}, {}
		for _, st in SETTINGS do
			local key = st.key
			local step = math.max(percent(st.step), 1)
			table.insert(if st.group == "Planing" or st.advanced then planing_rows else speed_rows, UI.slider(st.label, {
				id = key, min = math.ceil(percent(st.lo) / step) * step, max = percent(st.hi), step = step,
				value = percent(V[key]), format = "%d%%",
			}, function(v: number)
				-- One press goes to the next whole step, also from a value between two steps (3% to 5%, not to 10%).
				local n, to = V[key] / st.step, v / 100
				if math.abs(n - math.floor(n + 0.5)) > 0.01 then
					to = math.clamp((if to > V[key] then math.floor(n) + 1 else math.ceil(n) - 1) * st.step, st.lo, st.hi)
					live[key].value = percent(to)
				end
				set_value(key, to, true)
			end))
		end

		local boat_rows = {
			UI.info("Speed", "-", { id = "speed" }), UI.info("Its own top speed", "-", { id = "own" }), UI.info("With the extra", "-", { id = "extra" }),
			UI.info("Bow", "-", { id = "bow" }), UI.info("Now", "-", { id = "now" }),
			UI.toggle("Boat handling", enabled, function(on: boolean)
				enabled = on
				save("enabled", on)
				if page ~= nil then
					page:set_toggle("enabled", on)
				end
			end, { id = "on", help = "The whole boat mod, on or off." }),
			UI.action("Measure the top speed again", function()
				if boat ~= nil then
					remeasure_req = true
				end
			end, { help = "Full throttle, straight ahead." }),
			UI.action("This boat: default", function()
				local model = values_model
				if model ~= "?" then
					UI.confirm(boat_name(model), "Forget what you set for this kind of boat?", function(yes: boolean)
						if yes then
							forget_own(model)
						end
					end)
				end
			end, { help = "Forgets what was set for this kind of boat." }),
			UI.action("Common settings: default", function()
				UI.confirm("Common settings", "Put the common settings back to what the mod came with? Boats with settings of their own keep them.", function(yes: boolean)
					if yes then
						reset_general("page")
					end
				end)
			end, { help = "Boats with settings of their own keep them." }),
		}

		local spawn_rows = {}
		for _, row in SPAWN_BOATS do
			local key, label = row[1], row[2]
			table.insert(spawn_rows, UI.action(label, function()
				boats_page:close()
				start_spawn(key, label)
			end, { help = "On the water ahead of you, with you at the wheel." }))
		end

		boats_page = UI.page({
			title = "Boats", backdrop = false,
			tabs = { { name = "Speed", rows = speed_rows }, { name = "Planing", rows = planing_rows },
				{ name = "Boat", rows = boat_rows }, { name = "Spawn", rows = spawn_rows } },
			hints = { { "extra", "Default" } },
			on_key = function(_, action: string, r: any)
				if action == "extra" and r.kind == "slider" and not r.disabled then
					clear_value(r.id)
					refresh()
				end
			end,
			on_open = function()
				opened_for = values_model
				refresh()
			end,
			on_close = function()
				save_values()
				if page ~= nil then
					row_labels() -- the VISE menu shows the same numbers
				end
			end,
		})
		for _, tab in boats_page.tabs do
			for _, r in tab.list.rows do
				if r.id ~= nil then
					live[r.id] = r
				end
			end
		end

		-- Behind and under the list: the panel, and what the chosen row does. The kit calls this after it has read the
		-- buttons and before the page uses them.
		UI.hud(function(_: number)
			if not boats_page.is_open then
				return
			end
			-- At any wheel, also with the boat handling off or in a car: there the stick steers.
			local _, ped = call("PLAYER::PLAYER_PED_ID", "->h")
			local ok_r, riding = call("PED::IS_PED_IN_ANY_VEHICLE", "h,b->b", ped, false)
			if boat ~= nil or (ok_r and riding == true) then
				for way, _ in WAYS do
					if not no_stick(way) then
						UI.input.consume(way)
					end
				end
			end
			Draw.backdrop(0, 0, edge, Draw.height()) -- the game's own page colours
			local list = boats_page:list()
			local r = list:current()
			local st = if r ~= nil and r.kind == "slider" then SETTING[r.id] else nil
			local text = if st ~= nil then st.short .. comes_to(st)
				elseif r ~= nil then r.help
				else nil
			if text ~= nil then
				Parts.body(text, G.text_x, math.min(G.list_top + #list.rows * G.pitch + u(46), HELP_LOW), HELP_W)
			end
		end)

		local before = on_values_changed
		on_values_changed = function()
			before()
			-- Out of the boat, or in another kind: the sliders would now be another one's. (Not for the switch on this page.)
			if boats_page.is_open and enabled and opened_for ~= "?" and opened_for ~= values_model then
				boats_page:close()
			end
			opened_for = values_model
			refresh()
		end

		local run = 5.0 -- seconds the kit still runs: at the start, so its pictures load then and not when the page opens
		local live_t = 0.0
		page_step = function(dt: number)
			if unsaved_t > 0 then
				unsaved_t -= dt
				if unsaved_t <= 0 then
					save_values()
				end
			end
			if vise.input.pad_is_down("LB") then
				-- The kit must run to see LB let go again; else D-pad right alone opened the page.
				run = math.max(run, 0.25)
				-- LB held in a boat: D-pad right is for the page, not for the lights.
				if boat ~= nil then
					call("PAD::DISABLE_CONTROL_ACTION", "i32,u32,b->", 0, HEADLIGHT, false)
				end
			end
			if UI.input.combo("boats", KEY, PAD) and (boat == nil or no_stick("right") or vise.input.is_down(KEY)) then
				UI.toggle_open(boats_page)
			end
			if UI.busy() then
				run = 1.0
				live_t += dt
				if live_t >= 0.25 then
					live_t = 0
					refresh()
				end
			end
			if run > 0 then
				run -= dt
				UI.tick(dt)
			end
		end
	end
end

local function first_did(b: any, what: string, text: string)
	if not b.did[what] then
		b.did[what] = true
		log(string.format("first %s on this boat: %s", what, text))
	end
end

-- What had the boat sit lower fades over half a second when you step off, too: gone in one frame, the boat jumped up under you.
local pressed: any = nil
local function let_up(dt: number)
	local p = pressed
	if p == nil then
		return
	elseif p.now then
		p.now = false
		return
	end
	-- In the game's own time, as the push itself: in the pause menu nothing is pushed.
	local ok, step = call("MISC::GET_FRAME_TIME", "->f32")
	if ok and type(step) == "number" and step >= 0 and step <= 0.2 and not p.real_time then
		if step <= 0 then
			return
		end
		dt = step
	end
	p.k -= 2 * dt
	if p.k <= 0 or not vise.native.handle_valid(p.veh) then
		pressed = nil
	else
		call("ENTITY::APPLY_FORCE_TO_ENTITY_CENTER_OF_MASS", "h,i32,v3,u64,b,b,b->", p.veh, 1, 0, 0, -p.a * p.k * dt, 0, false, true, false)
	end
end

local function tick(dt: number)
	menu_step(dt) -- first: they read what the last tick found
	page_step(dt)
	st_in_boat = false
	spawn_step(dt)
	if not enabled then
		st_note = "off"
		if boat ~= nil then
			leave_boat("switched off")
		end
		return
	end
	local ok_p, ped = call("PLAYER::PLAYER_PED_ID", "->h")
	if not ok_p or not vise.native.handle_valid(ped) then
		st_note = "no player"
		return
	end
	local ok_b, in_boat = call("PED::IS_PED_IN_ANY_BOAT", "h->b", ped)
	if not ok_b or in_boat ~= true then
		st_note = "not in a boat"
		if boat ~= nil then
			leave_boat("left the boat")
		end
		return
	end
	local ok_v, veh = call("PED::GET_VEHICLE_PED_IS_USING", "h,b->h", ped, false)
	if not ok_v or not vise.native.handle_valid(veh) then
		st_note = "no boat found"
		return
	end
	-- Only with the player at the wheel: the trigger is not the throttle otherwise (it may be a gun).
	local ok_d, driver = call("VEHICLE::GET_PED_IN_VEHICLE_SEAT", "h,i32->h", veh, -1)
	if ok_d and driver ~= ped then
		local ok_y, you = false, nil
		if vise.native.handle_valid(driver) then
			ok_y, you = call("PED::IS_PED_A_PLAYER", "h->b", driver)
		end
		if not (ok_y and you == true) then
			st_note = if ok_y then "someone else drives" else "nobody at the wheel"
			if boat ~= nil then
				no_reading(boat, st_note, dt)
				boat.away += dt
				if boat.away > 0.5 then
					leave_boat(st_note)
				end
			end
			return
		end
	end
	if boat == nil or boat.veh ~= veh then
		if boat ~= nil then
			leave_boat("another boat")
		end
		boat = enter_boat(veh)
		on_values_changed() -- once more: now the menu knows the boat
	end
	local b = boat
	b.away = 0
	st_in_boat = true
	-- The extra was changed in the menu.
	if V.speed_extra ~= b.cal_extra then
		b.cal_extra = V.speed_extra
		if b.own ~= nil then
			ctl_aim(b, V.speed_extra)
			apply_mod(b)
			log(string.format("%s: extra top speed %+.0f%%: the call is %.2f for %+.0f%%", b.name, V.speed_extra * 100, b.mod, b.got * 100))
		end
	end
	local ok_s, speed = call("ENTITY::GET_ENTITY_SPEED", "h->f32", veh)
	if not ok_s or type(speed) ~= "number" then
		no_reading(b, "no speed", dt)
		return
	end
	-- From here on time is the game's own: its step is shorter than the script's when it runs slow, and 0 while it stands
	-- still. A step of 0 with a boat that changes its speed is not to be believed.
	local ok_g, step = call("MISC::GET_FRAME_TIME", "->f32")
	if ok_g and type(step) == "number" and step >= 0 and step <= 0.2 and not b.real_time then
		first_did(b, "game step", string.format("%.4f s, the script's %.4f s", step, dt))
		if step <= 0 then
			b.stood = b.stood or speed
			if math.abs(speed - b.stood) > 2 then
				b.real_time = true
				log("the game's own time stands still while the boat moves: the script's time is used for this boat")
			end
			return
		end
		b.stood = nil
		dt = step
	end
	st_speed = speed
	st_own = b.own or 0
	st_target = if b.own ~= nil then b.own * (1 + b.got) else 0
	local ok_w, wet = call("ENTITY::IS_ENTITY_IN_WATER", "h->b", veh)
	if not ok_w or wet ~= true then
		no_reading(b, "out of the water", dt)
		return
	end
	local ok_f, fx, fy, fz = call("ENTITY::GET_ENTITY_FORWARD_VECTOR", "h->v3", veh)
	local vx, vy, vz = velocity(veh, speed)
	if not ok_f or type(fx) ~= "number" or type(fy) ~= "number" or type(fz) ~= "number" or vx == nil or vy == nil or vz == nil then
		no_reading(b, "waiting for speed", dt)
		return
	end
	-- Forward along the water, whatever the bow's pitch.
	local fl = math.sqrt(fx * fx + fy * fy)
	if fl < 0.2 then
		no_reading(b, "standing on end", dt)
		return
	end
	local hx, hy = fx / fl, fy / fl
	local forward = vx * hx + vy * hy
	local throttle = math.max(vise.input.pad_axis("RT"), if vise.input.is_down("W") then 1 else 0)
	-- Before the engine runs the trigger moves nothing, so for all below it is not pressed.
	local ok_e, running = call("VEHICLE::GET_IS_VEHICLE_ENGINE_RUNNING", "h->b", veh)
	local ran, trusted = b.engine.on, not b.engine.ignore
	engine_step(b.engine, not ok_e or running == true, forward, throttle, dt)
	if not b.engine.on then
		throttle = 0
		b.sat += dt
	elseif not ran then
		log(string.format("the engine runs (%.1f s without it)", b.sat))
		b.sat = 0
	end
	if trusted and b.engine.ignore then
		log("the game says the engine is off, but the boat pulls: not asked again for this boat")
	end
	-- What the game alone does to the forward speed: over the whole step, with what our push of the last tick added taken
	-- out; not while bouncing or in the air. The pushes use the limited time.
	slowing_step(b.slow, forward, dt, b.dv_last, math.abs(vz) < 3)
	b.dv_last = 0
	local whole = math.max(dt, 0.0001)
	dt = math.clamp(dt, 0, 0.07) -- the game moves at most 1/15 s in a frame

	-- The bow angle over the water: the nose's pitch minus the angle the boat is travelling at, smoothed over about a second.
	local pitch = math.deg(math.asin(math.clamp(fz, -1, 1)))
	local hspeed = math.sqrt(vx * vx + vy * vy)
	local path = if hspeed > 2 then math.deg(math.atan2(vz, hspeed)) else 0
	local rel_raw = pitch - path
	-- How fast the nose pitches (degrees a second), smoothed over a tenth of a second: what porpoising is.
	if b.pitch_last == nil then
		b.pitch_last = pitch
		b.pitch_rate = 0
	else
		b.pitch_rate += ((pitch - b.pitch_last) / whole - b.pitch_rate) * math.min(1, whole / 0.1)
		b.pitch_last = pitch
	end
	if not b.rel_init then
		b.rel_init = true
		b.rel = rel_raw
	else
		b.rel += (rel_raw - b.rel) * math.min(1, dt / 0.5)
	end
	-- A quicker bow angle for the trim's ceiling (0.15 s): the 0.5 s one lets a strong trim overshoot.
	b.rel_fast += (rel_raw - b.rel_fast) * math.min(1, dt / 0.15)
	st_pitch = b.rel
	st_peak = b.peak
	st_len = b.len
	st_jet = b.jet

	-- "Measure top speed again" (from the menu): what was measured for this model is forgotten.
	if remeasure_req then
		remeasure_req = false
		if b.hex ~= "?" then
			vise.storage.remove(key_of("own_", b))
			vise.storage.remove(key_of("acc_", b))
		end
		log(string.format("measuring this boat again: %s, own top %s until now: the call is at 0 until it is known", b.name, if b.own ~= nil then string.format("%.1f m/s", b.own) else "not measured"))
		b.own = nil
		b.low = 0
		b.low_best = 0
		b.did.fits = nil
		b.acc_known = false
		b.acc = DEFAULT_ACC
		b.peak = peak_deg(b.len, b.acc, b.jet)
		ctl_aim(b, V.speed_extra)
		ctl_changed(b)
		apply_mod(b)
		on_values_changed()
	end

	-- Top speed: every full-speed run (5 s after a change of the call, not in a turn) gives the boat's own top.
	local good = throttle >= 0.9 and forward > 0 and math.abs(vz) < 1.5
	local heading = math.deg(math.atan2(hy, hx))
	local f = froude(math.max(forward, 0), b.len)
	-- How much this boat is a planing hull: from its own top, or until that is measured from its design speed; a boat with
	-- neither gets nothing until measured (a pontoon is not a planing hull). Not jet skis.
	local pl = 0.0
	if not b.jet and (b.own ~= nil or b.vd ~= nil) then
		pl = planes(froude(b.own or b.prov, b.len))
	end
	local ev = ctl_step(b, forward, heading, good, V.speed_extra, dt, b.held_last)
	b.held_last = 0
	if ev ~= nil then
		handle_event(b, ev)
	end
	apply_mod(b)

	-- Until the boat's own top is measured, a provisional one, raised by any faster floored speed. Everything works
	-- meanwhile; only the extra top speed waits for the measurement.
	local own = b.own
	local learning = own == nil
	if own == nil then
		if good and forward > b.prov then
			b.prov = forward
		end
		own = b.prov
	end

	local ceil = bow_ceiling(f, b.peak)
	local cap = b.peak + 1
	local keep = offset_keep(b.rel_fast, ceil, cap) -- the slow angle was late here too: the lift alone made the nose buck (12-24)
	local lift_a = 0.0
	local up_k = rise_keep(vz)
	if V.lift > 0 and throttle > 0.3 then
		-- While learning the call is 0 and `got` too: lift reaches full at the boat's own top.
		lift_a = lift_accel(forward, b.len, own, throttle, V.lift, V.plane_from, own * (1 + b.got)) * up_k
	end
	local launch_a = 0.0
	local lk = 0.0
	-- The standing start.
	local env = launch_update(b.launch, forward, b.len, own, throttle, dt)
	if V.launch > 0 and not b.jet then
		lk = launch_keep(b.rel_fast, cap) -- the slow angle is 0.35 s late: with it the nose throws itself up to twice the cap
		launch_a = math.min(4 * V.launch * env * lk, LAUNCH_MOST) * up_k * smooth(throttle / 0.9)
	end
	-- The boat's own full-throttle pull: the speed gained over the first 2 s of a floored start from a standstill, with what
	-- our own pushes added or took (the hump drag) given back. The best one counts: a wake or a wave only takes from it.
	if b.launch.armed and not b.launch.read and b.launch.t >= 2.0 then
		b.launch.read = true
		local acc = math.clamp((forward - b.launch.v0 - b.launch.dv) / b.launch.t, 0.5, 30)
		if b.launch.floor >= 0.9 and math.abs(b.launch.v0) < 1 and (not b.acc_known or acc > b.acc * 1.05) then
			log(string.format("own acceleration measured: %.1f m/s2 (%s, %s before), bow peak %.1f deg before, now %.1f", acc, b.name, if b.acc_known then string.format("%.1f", b.acc) else "not known", b.peak, peak_deg(b.len, acc, b.jet)))
			b.acc_known = true
			b.acc = acc
			store(b, "acc_", b.acc)
			b.peak = peak_deg(b.len, b.acc, b.jet)
		end
	end
	local sink = 0.0
	-- In over a second once the engine runs, out over half a second when the throttle is touched: no jump either way.
	b.rest_k = math.clamp(b.rest_k + (if b.engine.on and throttle <= 0.05 then 1 else -2) * dt, 0, 1)
	if V.lower > 0 and vz > MAX_DOWN_MPS then
		sink = LOWER_MPS2 * V.lower * rest_factor(forward, own, 0) * b.rest_k
	end

	-- Against porpoising: a pure turn against the pitching (up at one end, the same down at the other), so it does
	-- not change how high the boat rides. On the throttle from walking pace on (the climb is where the nose bucked: Clarion,
	-- 12-24, spread of the bow 5 to 6 degrees without it and 0.6 with it); off it only from 0.25 to 0.35 of the own top.
	if bow_ok and V.damp > 0 and own > 0 and forward > 1 and math.abs(vz) < 4 then
		local d = math.clamp(-0.6 * V.damp * b.pitch_rate, -3, 3) * steady_share(forward, own, throttle)
		if math.abs(d) > 0.05 then
			local arm = 0.35 * b.len
			local ax, ay, az = push_offset(fx, fy, fz, arm + b.cg_y)
			local bx, by, bz = push_offset(fx, fy, fz, -arm + b.cg_y)
			call("ENTITY::APPLY_FORCE_TO_ENTITY", "h,i32,v3,v3,i32,b,b,b,b,b->", veh, 1, 0, 0, d * dt, ax, ay, az, 0, false, false, true, false, false)
			call("ENTITY::APPLY_FORCE_TO_ENTITY", "h,i32,v3,v3,i32,b,b,b,b,b->", veh, 1, 0, 0, -d * dt, bx, by, bz, 0, false, false, true, false, false)
			first_did(b, "steadying", string.format("%.0f km/h, pitching %.1f deg/s, %.2f m/s2 at bow and stern", forward * 3.6, b.pitch_rate, d))
		end
	end

	-- ---- Before and after planing: hulls that plane (pl), going forward, not bouncing or in the air.
	local brake = math.max(vise.input.pad_axis("LT"), if vise.input.is_down("S") then 1 else 0)
	local gliding = false
	if pl > 0 and forward > 0.5 and math.abs(vz) < 3 then
		-- The trim: a turn, bow up and stern down, under the same bow ceiling as the lift (read with the quick angle).
		local tr = trim_accel(f, throttle, V.trim) * pl * offset_keep(b.rel_fast, ceil, cap)
		if bow_ok and tr > 0.05 and b.engine.on then
			local arm = 0.35 * b.len
			local ax, ay, az = push_offset(fx, fy, fz, arm + b.cg_y)
			local bx, by, bz = push_offset(fx, fy, fz, -arm + b.cg_y)
			call("ENTITY::APPLY_FORCE_TO_ENTITY", "h,i32,v3,v3,i32,b,b,b,b,b->", veh, 1, 0, 0, tr * dt, ax, ay, az, 0, false, false, true, false, false)
			call("ENTITY::APPLY_FORCE_TO_ENTITY", "h,i32,v3,v3,i32,b,b,b,b,b->", veh, 1, 0, 0, -tr * dt, bx, by, bz, 0, false, false, true, false, false)
			first_did(b, "trim", string.format("%.0f km/h, F %.2f, %.2f m/s2 up at the bow and down at the stern (throttle %.1f)", forward * 3.6, f, tr, throttle))
		end
		-- The hump drag and the glide, along the water at the centre of mass; what they add is taken out of the next
		-- reading of the game's own change of speed.
		local push = 0.0
		local read_ok = slowing_ok(b.slow)
		local gain = if read_ok then b.slow.acc else 0
		local drag = hump_drag(f, throttle, V.hump, gain) * pl
		if drag > 0.05 then
			push -= drag
			if b.climb ~= nil then
				b.climb.held += drag * dt
			end
			first_did(b, "hump drag", string.format("%.0f km/h, F %.2f, %.2f m/s2 held back of the game's %.2f", forward * 3.6, f, drag, gain))
		end
		-- Not while braking or reversing (LT, S): that slowing is the player's. A light touch takes it away bit by bit, and
		-- never more is pushed than before it (the brake's own slowing is not taken back).
		local gl = if read_ok then glide_accel(f, throttle, V.glide, slowing_now(b.slow)) * pl else 0
		if brake > 0.1 then
			gl = if b.glide ~= nil then math.min(gl, b.glide.free) * brake_keep(brake) else 0
		end
		if b.glide ~= nil then
			b.glide.lowest = math.min(b.glide.lowest, forward)
			gl *= glide_keep(forward, b.glide.lowest)
			if brake <= 0.1 then
				b.glide.free = gl
			end
		end
		if gl > 0.05 then
			push += gl
			gliding = true
			if b.glide == nil then
				b.glide = { t = 0, from = forward, quiet = 0, why = "", on = 0, game = 0, push = 0, lowest = forward, free = gl }
			end
			b.glide.on += dt
			b.glide.game += slowing_now(b.slow) * dt
			b.glide.push += gl * dt
			first_did(b, "glide", string.format("%.0f km/h, F %.2f, the game slows %.1f m/s2, %.2f taken back", forward * 3.6, f, slowing_now(b.slow), gl))
		end
		if math.abs(push) > 0.01 then
			call("ENTITY::APPLY_FORCE_TO_ENTITY_CENTER_OF_MASS", "h,i32,v3,u64,b,b,b->", veh, 1, hx * push * dt, hy * push * dt, 0, 0, false, true, false)
			b.dv_last = push * dt
			b.held_last = drag * dt
			if b.launch.armed then
				b.launch.dv += push * dt
			end
		end
	end
	-- One line per climb over the hump: the time from F 0.5 to F 1.3 on the throttle, and what was held back.
	if pl <= 0 or throttle < 0.8 then
		b.climb = nil
	elseif b.climb == nil then
		if f < 0.5 then
			b.climb = { t = 0, held = 0 }
		end
	elseif f >= 0.5 then
		b.climb.t += dt
		if f >= 1.3 then
			log(string.format("over the hump: %.1f s from F 0.5 to 1.3, %.1f m/s held back (setting %.1f)", b.climb.t, b.climb.held, V.hump))
			b.climb = nil
		end
	end
	-- One line per glide: how long the boat ran on, and why it ended (half a second without its push).
	if b.glide ~= nil then
		b.glide.t += dt
		if gliding then
			b.glide.quiet = 0
			b.glide.why = ""
		else
			if b.glide.why == "" then
				b.glide.why = if throttle > 0.15 then "throttle back on"
					elseif brake > 0.1 then "braking"
					elseif b.slow.hold > 0 then "an impact or a landing"
					elseif math.abs(vz) >= 3 then "in the air"
					elseif f < 1.0 then "off the plane"
					elseif b.slow.quick < -3 then "slowed down hard"
					else "the game slows gently"
			end
			b.glide.quiet += dt
			if b.glide.quiet >= 0.5 then
				local on = math.max(b.glide.on, 0.001)
				log(string.format("glide: %.0f to %.0f km/h in %.1f s (%s); the game slowed %.1f m/s2, %.1f taken back (setting %.1f)", b.glide.from * 3.6, forward * 3.6, b.glide.t, b.glide.why, b.glide.game / on, b.glide.push / on, V.glide))
				b.glide = nil
			end
		end
	end

	local up = lift_a + launch_a
	local off = 0.0
	if up > 0 then
		-- Each part at its own point: the lift where the table puts it (sliding back with speed, kept by the pitch
		-- rule), the launch push at the bow end of the slider; one call at the force-weighted point.
		local p_start = V.bow_start
		local p_end = V.bow_end
		if b.jet then
			p_start = 0.02 -- a jetski's push point stays at 0.02 of its length (a jet ski hardly raises its bow)
			p_end = 0.02
		end
		local off_l = lift_offset(f, b.len, p_start, p_end) * keep
		local off_b = math.max(p_start, 0) * b.len * lk -- never behind the centre: that would push the bow down, uncapped
		off = (lift_a * off_l + launch_a * off_b) / up + b.cg_y
	end
	st_off = off
	if up > 0 then
		local done = false
		if bow_ok then
			-- A push added to the game's own forces (type 1, world direction, scaled by the boat's mass: metres per
			-- second gained by this call), at a point `off` metres ahead of the centre (local to the boat).
			-- The game adds the offset to the boat's world position as it is, so it is the forward vector times the distance.
			local ox, oy, oz = push_offset(fx, fy, fz, off)
			local ok = call("ENTITY::APPLY_FORCE_TO_ENTITY", "h,i32,v3,v3,i32,b,b,b,b,b->", veh, 1, 0, 0, up * dt, ox, oy, oz, 0, false, false, true, false, false)
			if ok then
				done = true
				bow_fail = 0
			else
				bow_fail += 1
				if bow_fail >= 3 then
					bow_ok = false
					log("the push at an offset failed 3 times: from now on the push is at the centre (no bow rise)")
				end
			end
		end
		if not done then
			call("ENTITY::APPLY_FORCE_TO_ENTITY_CENTER_OF_MASS", "h,i32,v3,u64,b,b,b->", veh, 1, 0, 0, up * dt, 0, false, true, false)
		end
		if lift_a > 0 then
			first_did(b, "lift", string.format("%.0f km/h, F %.2f, %.2f m/s2 at %.2f m ahead (bow %.1f deg over the water, ceiling %.1f, cap %.1f)", forward * 3.6, f, lift_a, off, b.rel, ceil, cap))
		end
		if launch_a > 0 then
			first_did(b, "launch", string.format("%.0f km/h, F %.2f, %.2f m/s2 at the bow (bow %.1f deg, cap %.1f)", forward * 3.6, f, launch_a, b.rel, cap))
		end
	end
	if sink > 0.01 then
		call("ENTITY::APPLY_FORCE_TO_ENTITY_CENTER_OF_MASS", "h,i32,v3,u64,b,b,b->", veh, 1, 0, 0, -sink * dt, 0, false, true, false)
		pressed = { veh = veh, a = sink, k = 1, now = true, real_time = b.real_time }
		first_did(b, "sit lower", string.format("%.1f km/h, %.2f m/s2 down", forward * 3.6, sink))
	elseif pressed ~= nil and pressed.veh == veh then
		pressed = nil -- it sinks by itself just now: not pressed on into the trough
	end
	st_note = if b.no_engine then "no engine"
		elseif not b.engine.on then "waiting for the engine"
		elseif b.glide ~= nil then "gliding"
		elseif launch_a > 0 then "starting"
		elseif learning and good then "measuring its top speed"
		elseif sink > 0 then "at rest"
		elseif pl > 0 and f >= 1.3 then "planing"
		elseif pl > 0 and f >= 0.5 then "almost planing"
		else "under way"
end

vise.on_tick(function(dt: number)
	tick(dt)
	let_up(dt)
end)

vise.on_unload(function(reason: string)
	save_values()
	if boat ~= nil then
		leave_boat("script " .. reason)
	end
end)

save("cfg_version", CFG_VERSION)
log("version " .. VERSION .. " loaded")
