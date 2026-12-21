--!strict
-- Run from the repo root:  luau tests/Odds.spec.luau
-- currentOdds (the one odds function), luck composition and the player roll interval.
-- Exits non-zero on any failure.

local RollMath = require("../src/shared/RollMath")
local Game = require("../src/shared/Config/Game")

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

local function sumP(odds: { RollMath.OddsEntry }): number
	local s = 0
	for _, entry in odds do
		s += entry.p
	end
	return s
end

-- Real tier rows copied from Config/Tiers.luau (the spec has no Roblox deps).
local LOW = { "Common", "Uncommon", "Rare", "Epic", "Legendary", "Mythic" }
local DIA = { "Epic", "Legendary", "Mythic", "Celestial", "Cosmic", "Exotic" }
local COAL = { rarities = LOW, baseWeights = { 57.7, 25.9, 9.8, 3.8, 2.2, 0.58 } }
local OBSIDIAN = { rarities = DIA, baseWeights = { 39.1, 29.6, 18.9, 12.2, 0.14, 0.03 } }

-- Deterministic 32-bit LCG (Numerical Recipes constants); plain luau has no Random.
-- 1664525 x (2^32 - 1) < 2^53, so every step is exact in a double.
local function lcg(seed: number): () -> number
	local state = seed % 4294967296
	return function(): number
		state = (1664525 * state + 1013904223) % 4294967296
		return state / 4294967296
	end
end

print("Odds")

test("LUCK_EXPONENT: RollMath default equals Config/Game", function()
	check(RollMath.LUCK_EXPONENT == Game.LUCK_EXPONENT, "RollMath.LUCK_EXPONENT ~= Game.LUCK_EXPONENT")
end)

test("currentOdds: sums to 1", function()
	for _, luck in { 0.5, 1, 1.6, 3, 32, 500 } do
		near(sumP(RollMath.currentOdds(COAL, luck)), 1, 1e-9, "Coal luck " .. luck)
		near(sumP(RollMath.currentOdds(OBSIDIAN, luck)), 1, 1e-9, "Obsidian luck " .. luck)
	end
end)

test("currentOdds: luck 1 equals normalised base weights", function()
	local total = 0
	for _, w in COAL.baseWeights do
		total += w
	end
	for i, entry in RollMath.currentOdds(COAL, 1) do
		near(entry.p, COAL.baseWeights[i] / total, 1e-12, "rank " .. (i - 1))
	end
end)

test("currentOdds: entries carry rarity names and ranks 0..5 in order", function()
	local odds = RollMath.currentOdds(OBSIDIAN, 2)
	check(#odds == 6, "expected 6 entries")
	for i, entry in odds do
		check(entry.rank == i - 1, "rank of entry " .. i)
		check(entry.rarity == DIA[i], "rarity of entry " .. i)
		check(entry.p >= 0 and entry.p <= 1, "p in 0..1 for entry " .. i)
	end
end)

test("currentOdds: more luck raises the top rarity and lowers rank 0", function()
	local prevTop, prevBottom = -1, 2
	for _, luck in { 1, 1.2, 1.6, 2, 4.5, 16 } do
		local odds = RollMath.currentOdds(COAL, luck)
		check(odds[6].p > prevTop, "top rarity did not rise at luck " .. luck)
		check(odds[1].p < prevBottom, "rank 0 did not fall at luck " .. luck)
		prevTop, prevBottom = odds[6].p, odds[1].p
	end
end)

test("currentOdds: default exponent = explicit Game.LUCK_EXPONENT = probabilities()", function()
	local implicit = RollMath.currentOdds(COAL, 2.7)
	local explicit = RollMath.currentOdds(COAL, 2.7, Game.LUCK_EXPONENT)
	local raw = RollMath.probabilities(COAL.baseWeights, 2.7, Game.LUCK_EXPONENT)
	for i in implicit do
		near(implicit[i].p, explicit[i].p, 0, "rank " .. (i - 1))
		near(implicit[i].p, raw[i], 0, "rank " .. (i - 1))
	end
end)

test("pick: 200,000 seeded draws at luck 1.6 on Coal match currentOdds within 0.3 pp", function()
	local odds = RollMath.currentOdds(COAL, 1.6)
	local probs = table.create(#odds, 0)
	for i, entry in odds do
		probs[i] = entry.p
	end
	local counts = table.create(#odds, 0)
	local pickedCounts = table.create(#odds, 0)
	local n = 200000
	local nextU = lcg(20261205)
	for _ = 1, n do
		local u = nextU()
		local i = RollMath.pick(probs, u)
		counts[i] += 1
		local entry = RollMath.pickOdds(odds, u)
		pickedCounts[entry.rank + 1] += 1
	end
	for i, entry in odds do
		near(counts[i] / n * 100, entry.p * 100, 0.3, entry.rarity .. " (pick)")
		check(pickedCounts[i] == counts[i], entry.rarity .. ": pickOdds disagrees with pick")
	end
end)

test("pickOdds: boundaries and fallback", function()
	local odds = {
		{ rarity = "A", rank = 0, p = 0.5 },
		{ rarity = "B", rank = 1, p = 0.3 },
		{ rarity = "C", rank = 2, p = 0.2 },
	}
	check(RollMath.pickOdds(odds, 0).rarity == "A")
	check(RollMath.pickOdds(odds, 0.5).rarity == "B")
	check(RollMath.pickOdds(odds, 0.8).rarity == "C")
	check(RollMath.pickOdds({ odds[1], { rarity = "Z", rank = 1, p = 0.3 } }, 0.9).rarity == "Z", "fallback")
end)

test("composeLuck: product of mult x (1 + sum of add)", function()
	near(RollMath.composeLuck({}), 1, 1e-12, "empty")
	near(RollMath.composeLuck({ { source = "tier", kind = "mult", value = 1.3 } }), 1.3, 1e-12, "tier only")
	-- Gold (1.3) + rebirth 5 (+10%) + Aurora (+25%) with Luck (x1.5), Extra Luck (x3) and VIP (x1.2)
	local sources: { RollMath.LuckSource } = {
		{ source = "tier", kind = "mult", value = 1.3 },
		{ source = "rebirth", kind = "add", value = 0.10 },
		{ source = "weather", kind = "add", value = 0.25 },
		{ source = "LuckPass", kind = "mult", value = 1.5 },
		{ source = "ExtraLuck", kind = "mult", value = 3 },
		{ source = "VIP", kind = "mult", value = 1.2 },
	}
	near(RollMath.composeLuck(sources), 1.3 * 1.5 * 3 * 1.2 * (1 + 0.10 + 0.25), 1e-12, "full stack")
end)

test("composeLuck: order does not matter; luck() is the same formula", function()
	local a: { RollMath.LuckSource } = {
		{ source = "weather", kind = "add", value = 0.8 },
		{ source = "LuckPass", kind = "mult", value = 1.5 },
		{ source = "tier", kind = "mult", value = 1.8 },
	}
	local b: { RollMath.LuckSource } = { a[3], a[1], a[2] }
	near(RollMath.composeLuck(a), RollMath.composeLuck(b), 1e-12)
	near(RollMath.luck(1.8, { 0.8 }, 1.5), RollMath.composeLuck(a), 1e-12)
end)

local function interval(level: number, passMult: number): number
	return RollMath.rollInterval(
		Game.ROLL_INTERVAL_BASE,
		level * Game.ROLL_INTERVAL_STEP,
		passMult,
		Game.ROLL_INTERVAL_MIN
	)
end

test("rollInterval: 3.0 s base, -0.1 s per Roll Speed level, 1.0 s floor", function()
	near(interval(0, 1), 3.0, 1e-12, "level 0")
	near(interval(5, 1), 2.5, 1e-12, "level 5")
	near(interval(20, 1), 1.0, 1e-12, "level 20")
	near(interval(25, 1), 1.0, 1e-12, "level 25 floors")
end)

test("rollInterval: a pass speed-up divides after the floor", function()
	near(interval(0, 1.5), 2.0, 1e-12, "level 0, x1.5")
	near(interval(5, 2), 1.25, 1e-12, "level 5, x2")
	near(interval(25, 2), 0.5, 1e-12, "level 25, x2")
end)

test("Game: roll interval constants", function()
	check(Game.ROLL_INTERVAL_BASE == 3.0, "base")
	check(Game.ROLL_INTERVAL_STEP == 0.1, "step")
	check(Game.ROLL_INTERVAL_MIN == 1.0, "min")
	check(Game.SKILL.RollSpeed.perLevel == Game.ROLL_INTERVAL_STEP, "skill step")
end)

-- Tier landing (PACING v7): a Roll lands on its own tier or a lower one, then rolls rarity in the landed tier.
local RollShop = require("../src/shared/Config/Generated/RollShop")
local TIER_ORDER = { "Coal", "Bronze", "Silver", "Gold", "Platinum", "Emerald", "Diamond", "Obsidian" }

local function landingEntries(rollId: string): { { id: string, p: number } }
	local entries = {}
	for landId, p in RollShop.tierLanding[rollId] do
		table.insert(entries, { id = landId, p = p })
	end
	table.sort(entries, function(a, b)
		return (table.find(TIER_ORDER, a.id) :: number) > (table.find(TIER_ORDER, b.id) :: number)
	end)
	return entries
end

local function chanceOf(e: { id: string, p: number }): number
	return e.p
end

test("pickLanding: own tier first, walks down, leftovers fall to the lowest tier", function()
	local entries = landingEntries("Silver") -- Silver 0.5102, Bronze 0.3061, Coal 0.1837
	check(RollMath.pickLanding(entries, 0, chanceOf).id == "Silver", "u = 0")
	check(RollMath.pickLanding(entries, 0.5, chanceOf).id == "Silver", "u = 0.5")
	check(RollMath.pickLanding(entries, 0.52, chanceOf).id == "Bronze", "u = 0.52")
	check(RollMath.pickLanding(entries, 0.9, chanceOf).id == "Coal", "u = 0.9")
	check(RollMath.pickLanding(entries, 1.5, chanceOf).id == "Coal", "u past the sum")
	check(RollMath.pickLanding(landingEntries("Coal"), 0.99, chanceOf).id == "Coal", "Coal Roll")
end)

test("tier x rarity: overall odds of every Roll sum to 1, 200k seeded draws match within 0.3 points", function()
	local tierRow: { [string]: any } = {}
	for _, t in RollShop.tiers do
		tierRow[t.id] = t
	end
	local luck = 1.8 * 1.3 -- an Obsidian player with some boosts
	local entries = landingEntries("Obsidian")
	local overall: { [string]: number } = {}
	local total = 0
	for _, e in entries do
		for _, row in RollMath.currentOdds(tierRow[e.id], luck) do
			local key = e.id .. "/" .. row.rarity
			overall[key] = e.p * row.p
			total += e.p * row.p
		end
	end
	near(total, 1, 1e-9, "overall sum")
	local nextU = lcg(20261222)
	local counts: { [string]: number } = {}
	local N = 200000
	for _ = 1, N do
		local e = RollMath.pickLanding(entries, nextU(), chanceOf)
		local row = RollMath.pickOdds(RollMath.currentOdds(tierRow[e.id], luck), nextU())
		local key = e.id .. "/" .. row.rarity
		counts[key] = (counts[key] or 0) + 1
	end
	for key, p in overall do
		near((counts[key] or 0) / N * 100, p * 100, 0.3, key)
	end
end)

print(string.format("\n%d passed, %d failed", passed, failed))
if failed > 0 then
	error(string.format("%d test(s) failed", failed))
end
