--!strict
-- Run from the repo root:  luau tests/RollMath.spec.luau
-- Exits non-zero on any failure.

local RollMath = require("../src/shared/RollMath")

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

local function near(actual: number, expected: number, eps: number, label: string?)
	if math.abs(actual - expected) > eps then
		error(string.format("%s: expected %.6f, got %.6f (eps %g)", label or "value", expected, actual, eps), 2)
	end
end

local function check(condition: boolean, label: string?)
	if not condition then
		error(label or "check failed", 2)
	end
end

local function sum(t: { number }): number
	local s = 0
	for _, v in t do
		s += v
	end
	return s
end

-- Coal base weights from Config/Tiers.luau (kept inline so the spec has no Roblox deps)
local COAL = { 57.7, 25.9, 9.8, 3.8, 2.2, 0.58 }
local OBSIDIAN = { 39.1, 29.6, 18.9, 12.2, 0.14, 0.03 }
-- Grade weights and the Grade Luck targets come from the generated sheet data (pure, no Roblox deps), built the
-- same way as the Config/Grades.luau wrapper (which uses script.Parent, so plain luau cannot load it).
local GeneratedGrades = require("../src/shared/Config/Generated/Grades")
local SkillTree = require("../src/shared/Config/Generated/SkillTree")
local gradeLuckTargets: { string } = {}
for _, skill in SkillTree.skills do
	if skill.id == "GradeLuck" then
		gradeLuckTargets = skill.targets
	end
end
local GRADES = {}
for _, row in GeneratedGrades.grades do
	table.insert(
		GRADES,
		{ id = row.id, weight = row.weight, luckBoosted = table.find(gradeLuckTargets, row.id) ~= nil }
	)
end

print("RollMath")

test("luck: no bonuses = luck power", function()
	near(RollMath.luck(1.3, {}), 1.3, 1e-12)
end)

test("luck: bonuses add, chain multiplies", function()
	near(RollMath.luck(1.5, { 0.25, 0.1, 0.05 }), 1.5 * 1.4, 1e-12)
	near(RollMath.luck(1.0, { 0.5 }, 8), 12, 1e-12)
end)

test("probabilities: luck 1 keeps base weights", function()
	local total = sum(COAL)
	local probs = RollMath.probabilities(COAL, 1, 0.4)
	for i, w in COAL do
		near(probs[i], w / total, 1e-12, "rank " .. (i - 1))
	end
end)

test("probabilities: sum to 1", function()
	for _, luck in { 0.5, 1, 1.37, 3, 32, 500 } do
		near(sum(RollMath.probabilities(COAL, luck, 0.4)), 1, 1e-9, "luck " .. luck)
		near(sum(RollMath.probabilities(OBSIDIAN, luck, 0.4)), 1, 1e-9, "luck " .. luck)
	end
end)

test("probabilities: higher luck raises the top rarity and lowers the bottom", function()
	local prevTop, prevBottom = -1, 2
	for _, luck in { 1, 1.5, 2, 4, 16, 32 } do
		local probs = RollMath.probabilities(COAL, luck, 0.4)
		check(probs[6] > prevTop, "top rarity did not rise at luck " .. luck)
		check(probs[1] < prevBottom, "bottom rarity did not fall at luck " .. luck)
		prevTop, prevBottom = probs[6], probs[1]
	end
end)

test("pick: boundaries and fallback", function()
	local probs = { 0.5, 0.3, 0.2 }
	check(RollMath.pick(probs, 0) == 1)
	check(RollMath.pick(probs, 0.4999) == 1)
	check(RollMath.pick(probs, 0.5) == 2)
	check(RollMath.pick(probs, 0.7999) == 2)
	check(RollMath.pick(probs, 0.8) == 3)
	check(RollMath.pick(probs, 0.99999999) == 3)
	check(RollMath.pick({ 0.3, 0.3 }, 0.9) == 2, "fallback to last index")
end)

test("pick: deterministic sweep matches probabilities", function()
	local probs = RollMath.probabilities(COAL, 1, 0.4)
	local counts = table.create(6, 0)
	local n = 100000
	for k = 0, n - 1 do
		local i = RollMath.pick(probs, (k + 0.5) / n)
		counts[i] += 1
	end
	for i, p in probs do
		near(counts[i] / n, p, 1 / n + 1e-9, "rank " .. (i - 1))
	end
end)

test("mutationChance: rank multipliers", function()
	local mult = { 1.0, 0.8, 0.6, 0.4, 0.2, 0.1 }
	near(RollMath.mutationChance(0.05, 0, mult), 0.05, 1e-12)
	near(RollMath.mutationChance(0.05, 2, mult), 0.03, 1e-12)
	near(RollMath.mutationChance(0.01, 5, mult), 0.001, 1e-12)
end)

test("mutationChance: Doomsday uses the sheet's chanceLowest at rank 0 and chanceTop at the top rank", function()
	local W = require("../src/shared/Config/Generated/Weather")
	local d = W.doomsday
	local mult = W.mutationRankMult
	near(RollMath.mutationChance(d.chanceLowest, 0, mult, d.chanceTop), d.chanceLowest, 1e-12, "rank 0")
	near(RollMath.mutationChance(d.chanceLowest, #mult - 1, mult, d.chanceTop), d.chanceTop, 1e-12, "top rank")
	near(RollMath.mutationChance(d.chanceLowest, 2, mult, d.chanceTop), d.chanceLowest * mult[3], 1e-12, "rank 2")
	near(RollMath.mutationChance(0.05, 5, { 1, 0.8, 0.6, 0.4, 0.2, 0.1 }, nil), 0.005, 1e-12, "no override")
end)

test(
	"cardIncome: mutation money multiplies income (sheet: Aurora x1.5, Comix x1.3, DOOMED x1.8, Eclipse x1)",
	function()
		local W = require("../src/shared/Config/Generated/Weather")
		local money: { [string]: number } = {}
		for _, w in W.weathers do
			money[w.id] = w.mutation.money
		end
		near(money.Aurora, 1.5, 1e-12, "Aurora")
		near(money.Comix, 1.3, 1e-12, "Comix")
		near(money.Eclipse, 1, 1e-12, "Eclipse")
		near(W.doomsday.mutation.money, 1.8, 1e-12, "DOOMED")
		local plain = RollMath.cardIncome(100, 1, 1, 1)
		near(RollMath.cardIncome(100, 1, 1, money.Aurora), plain * 1.5, 1e-9, "Aurora income")
		near(RollMath.cardIncome(100, 1, 1, W.doomsday.mutation.money), plain * 1.8, 1e-9, "DOOMED income")
	end
)

test("gradeProbabilities: level 0 keeps sheet weights (D 43, C 30, B 21, A 5.4, S 0.5, SS 0.09, SSS 0.01)", function()
	local probs = RollMath.gradeProbabilities(GRADES, 0, 0.05)
	local expected = { 0.43, 0.30, 0.21, 0.054, 0.005, 0.0009, 0.0001 }
	for i, p in expected do
		near(probs[i], p, 1e-12, GRADES[i].id)
	end
	near(sum(probs), 1, 1e-12)
end)

test("gradeProbabilities: Grade Luck 10 matches the sheet lvl 10 column", function()
	local probs = RollMath.gradeProbabilities(GRADES, 10, 0.05)
	-- percent, with half a unit of the sheet's last shown digit as tolerance
	near(probs[1] * 100, 37.89, 0.005, "D")
	near(probs[2] * 100, 26.43, 0.005, "C")
	near(probs[3] * 100, 27.75, 0.005, "B")
	near(probs[4] * 100, 7.14, 0.005, "A")
	near(probs[5] * 100, 0.661, 0.0005, "S")
	near(probs[6] * 100, 0.119, 0.0005, "SS")
	near(probs[7] * 100, 0.0132, 0.00005, "SSS")
	near(sum(probs), 1, 1e-12)
end)

test("offlineEarnings: ignores gaps under 60 s", function()
	check(RollMath.offlineEarnings(59, 100, 0.25, 12 * 3600, 60) == 0)
	check(RollMath.offlineEarnings(60, 100, 0.25, 12 * 3600, 60) == 1500)
end)

test("offlineEarnings: caps at 12 h", function()
	local cap = 12 * 3600
	local atCap = RollMath.offlineEarnings(cap, 151, 0.25, cap, 60)
	check(atCap == math.floor(cap * 151 * 0.25))
	check(RollMath.offlineEarnings(cap * 3, 151, 0.25, cap, 60) == atCap)
end)

test("offlineEarnings: floors", function()
	check(RollMath.offlineEarnings(61, 1.1, 0.25, 43200, 60) == 16)
end)

test("levelMultiplier: x1 at 1, x10 at 100", function()
	near(RollMath.levelMultiplier(1), 1, 1e-12)
	near(RollMath.levelMultiplier(100), 10, 1e-12)
end)

test("upgradeCost: Coal Common (10/s) level 1 -> 2 costs 1,980 (sheet example)", function()
	check(RollMath.upgradeCost(10, 1, 2.2) == 1980)
end)

test("rollInterval: reduction, pass divisor and floor", function()
	near(RollMath.rollInterval(2.9, 0, 1, 0.3), 2.9, 1e-12)
	near(RollMath.rollInterval(2.9, 0.5, 1.5, 0.3), 1.6, 1e-12)
	near(RollMath.rollInterval(1.1, 2.0, 1, 0.3), 0.3, 1e-12)
end)

test("roll clock: auto banks and rolls once per interval, capped", function()
	local bank = RollMath.bankRollTime(0, 2.5, 1, 2)
	near(bank, 2, 1e-12, "capped at 2 intervals")
	local count, left = RollMath.takeAutoRolls(bank, 1)
	check(count == 2, "two rolls due")
	near(left, 0, 1e-12)
	local none, same = RollMath.takeAutoRolls(0.99, 1)
	check(none == 0 and same == 0.99, "nothing due below one interval")
	check(RollMath.bankRollTime(0 / 0, 0.5, 1, 2) == 0.5, "NaN bank resets")
end)

test("roll clock: manual uses 5% slack but pays it back", function()
	local ok, bank = RollMath.takeManualRoll(0.94, 1, 0.05)
	check(not ok and bank == 0.94, "too early")
	ok, bank = RollMath.takeManualRoll(0.95, 1, 0.05)
	check(ok, "within slack")
	near(bank, -0.05, 1e-12, "debt")
	-- the next roll needs a full interval of new time
	ok = RollMath.takeManualRoll(bank + 0.99, 1, 0.05)
	check(not ok, "debt is paid back first")
end)

test("roll clock: auto + manual spamming together never beat 1 roll per interval", function()
	for _, interval in { 1, 1.7, 3 } do
		local bank, rolls, t = 0, 0, 0
		local total, dt = 600, 0.25
		while t < total do
			bank = RollMath.bankRollTime(bank, dt, interval, 2)
			local n
			n, bank = RollMath.takeAutoRolls(bank, interval)
			rolls += n
			-- a client tapping several times between ticks
			for _ = 1, 3 do
				local ok
				ok, bank = RollMath.takeManualRoll(bank, interval, 0.05)
				if ok then
					rolls += 1
				end
			end
			t += dt
		end
		local expected = math.floor(total / interval)
		check(rolls <= expected + 1, string.format("%d rolls in %ds at %.1fs", rolls, total, interval))
		check(rolls >= expected - 1, "no throughput lost either")
	end
end)

test("roll clock: manual only (auto off, bank cap 1 interval) is also 1 per interval", function()
	local bank, rolls = 0, 0
	for _ = 1, 6000 do -- 300 s in 0.05 s steps
		bank = RollMath.bankRollTime(bank, 0.05, 2, 1)
		local ok
		ok, bank = RollMath.takeManualRoll(bank, 2, 0.05)
		if ok then
			rolls += 1
		end
	end
	check(rolls <= 151, tostring(rolls))
	check(rolls >= 149, tostring(rolls))
end)

print(string.format("\n%d passed, %d failed", passed, failed))
if failed > 0 then
	error(string.format("%d test(s) failed", failed))
end
