--!strict
-- Pure daily weather schedule (no require, no Roblox APIs), covered by tests/WeatherSchedule.spec.luau.
-- WeatherService feeds it the generated Weather table (Config/Generated/Weather.luau) and os.time().
--
-- Every server computes the same schedule from the UTC day number alone, so they agree without messaging.
--
--   * A UTC day (00:00 to 24:00) is split into `schedule.slotsPerDay` slots of `schedule.slotHours` hours
--     (12 x 2 h). Slot 0 starts at 00:00 UTC.
--   * Normal weathers: a bag holding each enabled weather `perDay` times (4 Aurora, 4 Comix, 2 Eclipse,
--     2 Blood Moon = 12) is shuffled with a PRNG seeded from the day number. Slot i gets bag[i]; if the bag is
--     smaller than the slot count, the leftover slots stay clear (and if it is bigger, the extras are dropped).
--     The weather runs for its `duration` (30 min) from the start of its slot.
--   * Doomsday (the weather row whose id is DOOMSDAY_ID) is not in the bag. It follows `doomsday`: the day is cut
--     into `doomsday.perDay` equal parts (2 halves of 6 slots) and each part gets one Doomsday in a slot drawn by
--     the same PRNG. A Doomsday ends at the end of its slot (so it runs 1:00 to 2:00 into the slot, after the
--     slot's 30-min normal weather), and its warning comes `schedule.doomsdayWarning` (5 min) before its start.
--   * Doomsday preempts: if a normal window overlaps a Doomsday (only possible if the sheet lengthens a duration),
--     the normal window is cut short at the Doomsday start, starts again after its end, or is dropped.
--     With the current sheet nothing overlaps, so every weather hits its perDay count exactly.
--   * A disabled weather (`enabled[id] ~= true`) is never scheduled; its slots stay clear. `enabled = nil` enables
--     every weather.

local WeatherSchedule = {}

WeatherSchedule.DAY_SECONDS = 86400
WeatherSchedule.DOOMSDAY_ID = "Doomsday"

-- The parts of the generated Weather table this module reads.
export type Data = {
	weathers: { { id: string, perDay: number, duration: number } },
	schedule: { slotsPerDay: number, slotHours: number, doomsdayWarning: number },
	doomsday: { perDay: number, duration: number },
}

export type Window = {
	id: string,
	startsAt: number, -- unix seconds (UTC)
	endsAt: number, -- exclusive
	doomsday: boolean,
	warnAt: number?, -- Doomsday only: when the warning goes out
}

type Span = { startsAt: number, endsAt: number }

-- Park-Miller minimal standard PRNG. Every product stays below 2^53, so it is exact in doubles on every machine.
local MODULUS = 2147483647
local MULTIPLIER = 48271

local function newRng(day: number): () -> number
	local state = (day * 7919 + 104729) % (MODULUS - 1) + 1
	local function nextValue(): number
		state = (state * MULTIPLIER) % MODULUS
		return state
	end
	for _ = 1, 4 do -- stir: neighbouring days start far apart
		nextValue()
	end
	return nextValue
end

-- Integer in [lo, hi].
local function randInt(rng: () -> number, lo: number, hi: number): number
	return lo + rng() % (hi - lo + 1)
end

function WeatherSchedule.dayOf(t: number): number
	return t // WeatherSchedule.DAY_SECONDS
end

function WeatherSchedule.slotSeconds(data: Data): number
	return data.schedule.slotHours * 3600
end

local function isEnabled(enabled: { [string]: boolean }?, id: string): boolean
	return enabled == nil or enabled[id] == true
end

-- Every window of UTC day `day`, sorted by start. Normal windows never overlap each other or a Doomsday.
function WeatherSchedule.forDay(data: Data, day: number, enabled: { [string]: boolean }?): { Window }
	local rng = newRng(day)
	local slots = data.schedule.slotsPerDay
	local slotLength = WeatherSchedule.slotSeconds(data)
	local dayStart = day * WeatherSchedule.DAY_SECONDS

	-- Bag of every normal weather (enabled or not, so a cut never moves the others), padded with "" (clear) up to
	-- the slot count, then a Fisher-Yates shuffle. Disabled weathers are blanked when the windows are built.
	local bag: { string } = {}
	local durations: { [string]: number } = {}
	for _, w in data.weathers do
		if w.id ~= WeatherSchedule.DOOMSDAY_ID then
			durations[w.id] = w.duration
			for _ = 1, w.perDay do
				table.insert(bag, w.id)
			end
		end
	end
	while #bag < slots do
		table.insert(bag, "")
	end
	for i = #bag, 2, -1 do
		local j = randInt(rng, 1, i)
		bag[i], bag[j] = bag[j], bag[i]
	end

	-- Doomsday: one per equal part of the day, in a slot drawn inside that part (drawn even when disabled, so
	-- enabling or disabling it never moves the other weathers).
	local doomsdays: { Window } = {}
	local parts = data.doomsday.perDay
	if parts > 0 then
		local slotsPerPart = math.max(1, slots // parts)
		for k = 0, parts - 1 do
			local slot = k * slotsPerPart + randInt(rng, 0, slotsPerPart - 1)
			local duration = data.doomsday.duration
			local startsAt = dayStart + slot * slotLength + math.max(0, slotLength - duration)
			if isEnabled(enabled, WeatherSchedule.DOOMSDAY_ID) then
				table.insert(doomsdays, {
					id = WeatherSchedule.DOOMSDAY_ID,
					startsAt = startsAt,
					endsAt = startsAt + duration,
					doomsday = true,
					warnAt = startsAt - data.schedule.doomsdayWarning,
				})
			end
		end
	end

	local windows: { Window } = {}
	for i = 1, slots do
		local id = bag[i]
		if id ~= "" and isEnabled(enabled, id) then
			-- Normal window, then cut around every Doomsday it touches (Doomsday preempts).
			local slotStart = dayStart + (i - 1) * slotLength
			local pieces: { Span } = { { startsAt = slotStart, endsAt = slotStart + durations[id] } }
			for _, d in doomsdays do
				local kept: { Span } = {}
				for _, p in pieces do
					if p.endsAt <= d.startsAt or p.startsAt >= d.endsAt then
						table.insert(kept, p)
					else
						if p.startsAt < d.startsAt then
							table.insert(kept, { startsAt = p.startsAt, endsAt = d.startsAt })
						end
						if p.endsAt > d.endsAt then
							table.insert(kept, { startsAt = d.endsAt, endsAt = p.endsAt })
						end
					end
				end
				pieces = kept
			end
			for _, p in pieces do
				table.insert(windows, { id = id, startsAt = p.startsAt, endsAt = p.endsAt, doomsday = false })
			end
		end
	end
	for _, d in doomsdays do
		table.insert(windows, d)
	end
	table.sort(windows, function(a, b)
		return a.startsAt < b.startsAt
	end)
	return windows
end

-- The window active at time t (startsAt <= t < endsAt), or nil when the sky is clear.
function WeatherSchedule.at(data: Data, t: number, enabled: { [string]: boolean }?): Window?
	local day = WeatherSchedule.dayOf(t)
	-- A window could start late on the previous day and run past midnight if the sheet ever allows it.
	for d = day, day - 1, -1 do
		for _, w in WeatherSchedule.forDay(data, d, enabled) do
			if w.startsAt <= t and t < w.endsAt then
				return w
			end
		end
	end
	return nil
end

-- The first window starting after t (today or tomorrow), or nil if the schedule is empty.
function WeatherSchedule.nextWindow(data: Data, t: number, enabled: { [string]: boolean }?): Window?
	local day = WeatherSchedule.dayOf(t)
	for d = day, day + 1 do
		for _, w in WeatherSchedule.forDay(data, d, enabled) do
			if w.startsAt > t then
				return w
			end
		end
	end
	return nil
end

-- The Doomsday whose warning period covers t (warnAt <= t < startsAt), or nil.
function WeatherSchedule.pendingDoomsday(data: Data, t: number, enabled: { [string]: boolean }?): Window?
	local day = WeatherSchedule.dayOf(t)
	for d = day, day + 1 do -- a Doomsday early tomorrow can warn tonight
		for _, w in WeatherSchedule.forDay(data, d, enabled) do
			if w.doomsday and w.warnAt and w.warnAt <= t and t < w.startsAt then
				return w
			end
		end
	end
	return nil
end

return WeatherSchedule
