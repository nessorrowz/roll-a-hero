--!strict
-- Run from the repo root:  luau tests/WeatherSchedule.spec.luau
-- Daily weather schedule (shared/WeatherSchedule.luau) on the generated Weather table. Exits non-zero on failure.

local WeatherSchedule = require("../src/shared/WeatherSchedule")
local Weather = require("../src/shared/Config/Generated/Weather")

local passed, failed = 0, 0

local function test(name: string, fn: () -> ())
	local ok, err = pcall(fn)
	if ok then
		passed += 1
		print("  ok    " .. name)
	else
		failed += 1
		print("  FAIL  " .. name .. "\n        " .. tostring(err))
	end
end

local function check(condition: boolean, label: string?)
	if not condition then
		error(label or "check failed", 2)
	end
end

local function eq(actual: any, expected: any, label: string?)
	if actual ~= expected then
		error(string.format("%s: expected %s, got %s", label or "value", tostring(expected), tostring(actual)), 2)
	end
end

-- Windows are rebuilt on every call, so compare by value.
local function same(a: WeatherSchedule.Window?, b: WeatherSchedule.Window?): boolean
	if a == nil or b == nil then
		return a == b
	end
	return a.id == b.id and a.startsAt == b.startsAt and a.endsAt == b.endsAt
end

local DAY = WeatherSchedule.DAY_SECONDS
local SLOT = Weather.schedule.slotHours * 3600
local FIRST_DAY = 20444 -- 2025-12-22 UTC
local DAYS = 60

local function perDay(id: string): number
	for _, w in Weather.weathers do
		if w.id == id then
			return w.perDay
		end
	end
	error("no weather " .. id)
end

local function durationOf(id: string): number
	for _, w in Weather.weathers do
		if w.id == id then
			return w.duration
		end
	end
	error("no weather " .. id)
end

print("WeatherSchedule.spec")

test("sheet assumptions: 12 slots of 2 h fill a day", function()
	eq(Weather.schedule.slotsPerDay * SLOT, DAY, "slots x slot length")
end)

test("every weather hits its perDay count every day, each window its own duration", function()
	for day = FIRST_DAY, FIRST_DAY + DAYS - 1 do
		local counts: { [string]: number } = {}
		for _, w in WeatherSchedule.forDay(Weather, day) do
			counts[w.id] = (counts[w.id] or 0) + 1
			local expected = if w.doomsday then Weather.doomsday.duration else durationOf(w.id)
			eq(w.endsAt - w.startsAt, expected, w.id .. " duration on day " .. day)
			check(w.startsAt >= day * DAY and w.endsAt <= (day + 1) * DAY, "inside the UTC day")
		end
		for _, w in Weather.weathers do
			local want = if w.id == WeatherSchedule.DOOMSDAY_ID then Weather.doomsday.perDay else perDay(w.id)
			eq(counts[w.id] or 0, want, w.id .. " count on day " .. day)
		end
	end
end)

test("normal weathers start at a slot start (UTC aligned), one per slot", function()
	for day = FIRST_DAY, FIRST_DAY + DAYS - 1 do
		local used: { [number]: boolean } = {}
		for _, w in WeatherSchedule.forDay(Weather, day) do
			if not w.doomsday then
				eq(w.startsAt % SLOT, 0, "slot aligned")
				local slot = (w.startsAt - day * DAY) // SLOT
				check(not used[slot], "one normal weather per slot")
				used[slot] = true
			end
		end
	end
end)

test("no two windows overlap, Doomsday included", function()
	for day = FIRST_DAY, FIRST_DAY + DAYS - 1 do
		local windows = WeatherSchedule.forDay(Weather, day)
		for i = 2, #windows do
			check(windows[i - 1].endsAt <= windows[i].startsAt, "overlap on day " .. day .. " at " .. i)
		end
	end
end)

test("one Doomsday per half day, warning doomsdayWarning (5 min) before it, no weather during the warning", function()
	eq(Weather.schedule.doomsdayWarning, 300, "warning length")
	for day = FIRST_DAY, FIRST_DAY + DAYS - 1 do
		local halves: { [number]: number } = {}
		local windows = WeatherSchedule.forDay(Weather, day)
		for _, w in windows do
			if w.doomsday then
				local half = (w.startsAt - day * DAY) // (DAY // Weather.doomsday.perDay)
				halves[half] = (halves[half] or 0) + 1
				eq(w.warnAt, w.startsAt - Weather.schedule.doomsdayWarning, "warnAt")
				local warnAt = w.warnAt :: number
				eq(w.endsAt % SLOT, 0, "Doomsday ends with its slot")
				check(same(WeatherSchedule.pendingDoomsday(Weather, warnAt), w), "pending at warnAt")
				check(same(WeatherSchedule.pendingDoomsday(Weather, w.startsAt - 1), w), "pending 1 s before")
				check(WeatherSchedule.pendingDoomsday(Weather, warnAt - 1) == nil, "not pending before warnAt")
				check(WeatherSchedule.pendingDoomsday(Weather, w.startsAt) == nil, "not pending once started")
				eq(WeatherSchedule.at(Weather, warnAt), nil, "clear sky during the warning")
			end
		end
		eq(halves[0], 1, "first half")
		eq(halves[1], 1, "second half")
	end
end)

test("at() finds the active window and nil between windows", function()
	local windows = WeatherSchedule.forDay(Weather, FIRST_DAY)
	for _, w in windows do
		check(same(WeatherSchedule.at(Weather, w.startsAt), w), w.id .. " at start")
		check(same(WeatherSchedule.at(Weather, w.endsAt - 1), w), w.id .. " at last second")
		local after = WeatherSchedule.at(Weather, w.endsAt)
		check(after == nil or after.startsAt == w.endsAt, "nothing lingers after endsAt")
	end
	local nextW = WeatherSchedule.nextWindow(Weather, FIRST_DAY * DAY - 1)
	check(nextW ~= nil and nextW.startsAt >= FIRST_DAY * DAY, "nextWindow crosses midnight")
end)

test("deterministic: same day, same schedule; different days differ", function()
	local a = WeatherSchedule.forDay(Weather, FIRST_DAY)
	local b = WeatherSchedule.forDay(Weather, FIRST_DAY)
	eq(#a, #b, "same length")
	for i, w in a do
		eq(w.id, b[i].id, "id " .. i)
		eq(w.startsAt, b[i].startsAt, "start " .. i)
	end
	local differs = 0
	for day = FIRST_DAY + 1, FIRST_DAY + 10 do
		local c = WeatherSchedule.forDay(Weather, day)
		for i, w in c do
			if a[i] == nil or a[i].id ~= w.id or (a[i].startsAt - FIRST_DAY * DAY) ~= (w.startsAt - day * DAY) then
				differs += 1
				break
			end
		end
	end
	check(differs >= 9, "days are shuffled differently (" .. differs .. "/10)")
end)

test("disabled weathers are never scheduled and do not move the others", function()
	local enabled = { Aurora = true, Eclipse = true, Doomsday = true }
	for day = FIRST_DAY, FIRST_DAY + DAYS - 1 do
		local all = WeatherSchedule.forDay(Weather, day)
		local cut = WeatherSchedule.forDay(Weather, day, enabled)
		local kept = {}
		for _, w in all do
			if enabled[w.id] then
				table.insert(kept, w)
			end
		end
		eq(#cut, #kept, "same enabled windows")
		for i, w in cut do
			check(enabled[w.id] == true, "only enabled ids")
			eq(w.startsAt, kept[i].startsAt, "unchanged start")
		end
	end
	local noDoom = WeatherSchedule.forDay(Weather, FIRST_DAY, { Aurora = true })
	for _, w in noDoom do
		check(not w.doomsday, "Doomsday disabled")
	end
end)

test("Doomsday preempts a normal weather that would overlap it", function()
	-- Synthetic data: 2-h normal weathers fill every slot, Doomsday 1 h at the end of a slot.
	local data: WeatherSchedule.Data = {
		weathers = { { id = "Long", perDay = 12, duration = SLOT } },
		schedule = { slotsPerDay = 12, slotHours = 2, doomsdayWarning = 300 },
		doomsday = { perDay = 2, duration = 3600 },
	}
	local windows = WeatherSchedule.forDay(data, FIRST_DAY)
	for i = 2, #windows do
		check(windows[i - 1].endsAt <= windows[i].startsAt, "no overlap")
	end
	local doomsdays, cut = 0, 0
	for _, w in windows do
		if w.doomsday then
			doomsdays += 1
		elseif w.endsAt - w.startsAt < SLOT then
			cut += 1
			eq(w.endsAt - w.startsAt, SLOT - 3600, "cut at the Doomsday start")
		end
	end
	eq(doomsdays, 2, "both Doomsdays")
	eq(cut, 2, "two normal weathers cut short")
end)

print(string.format("\n%d passed, %d failed", passed, failed))
if failed > 0 then
	error(string.format("%d test(s) failed", failed))
end
