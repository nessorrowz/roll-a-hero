--!strict
-- Run from the repo root:  luau tests/VillainMath.spec.luau
-- Villain card stars, duplicate rerolls and owner-dependent money (shared/VillainMath.luau) with the exported
-- VILLAIN CARDS tab. Exits non-zero on failure.

local VillainMath = require("../src/shared/VillainMath")
local Villains = require("../src/shared/Config/Generated/Villains")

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

local stars = Villains.stars
local v001 = Villains.villains[1]
local v005 = Villains.villains[5]

-- Drops `n` copies of a villain from nothing. Returns the copies kept and the rerolls earned.
local function drop(villain: Villains.Villain, n: number): (number, number)
	local copies, rerolls = 0, 0
	for _ = 1, n do
		local extra
		copies, extra =
			VillainMath.addCopy(copies, stars, Villains.maxStars, Villains.duplicateRerollsPerTower, villain.tower)
		rerolls += extra
	end
	return copies, rerolls
end

print("VillainMath.spec")

test("stars follow the copy thresholds (1, 2, 4, 7, 11)", function()
	local expected = { 0, 1, 2, 2, 3, 3, 3, 4, 4, 4, 4, 5, 5 } -- index = copies + 1
	for copies = 0, 12 do
		local got = VillainMath.starsFor(copies, stars)
		local want = expected[copies + 1]
		check(got == want, string.format("%d copies -> %d stars (want %d)", copies, got, want))
	end
	check(VillainMath.maxCopies(stars, Villains.maxStars) == 11, "11 copies for max stars")
end)

test("copies stop at max stars; each extra copy is duplicateRerollsPerTower x tower grade rerolls", function()
	local copies, rerolls = drop(v001, 11)
	check(copies == 11 and rerolls == 0, "11 copies, no rerolls yet")
	copies, rerolls = drop(v001, 13)
	check(copies == 11, "copies capped")
	check(rerolls == 2 * Villains.duplicateRerollsPerTower * v001.tower, "tower 1: " .. rerolls)
	local _, rerolls5 = drop(v005, 12)
	check(rerolls5 == Villains.duplicateRerollsPerTower * 5, "tower 5: " .. rerolls5)
end)

test("money bonus by stars (0 when not owned)", function()
	check(VillainMath.moneyBonus(0, stars) == 0, "not owned")
	check(VillainMath.moneyBonus(1, stars) == 1, "1 star")
	check(VillainMath.moneyBonus(5, stars) == 1.2, "3 stars")
	check(VillainMath.moneyBonus(99, stars) == 1.5, "5 stars")
end)

test("villain money depends on the owner's highest tier", function()
	local bonus = VillainMath.moneyBonus(1, stars)
	local coal = VillainMath.income(v001.moneyMultiplier, Villains.referenceMoney.Coal, bonus)
	local gold = VillainMath.income(v001.moneyMultiplier, Villains.referenceMoney.Gold, bonus)
	check(math.abs(coal - 1.2 * 45) < 1e-9, "Coal owner " .. coal)
	check(math.abs(gold - 1.2 * 599) < 1e-9, "Gold owner " .. gold)
	check(gold > coal, "a higher tier earns more")
	local maxed =
		VillainMath.income(v005.moneyMultiplier, Villains.referenceMoney.Obsidian, VillainMath.moneyBonus(11, stars))
	check(math.abs(maxed - 2 * 27200 * 1.5) < 1e-6, "5-star v005 at Obsidian " .. maxed)
end)

test("villain cards are trade-only in the sheet", function()
	check(Villains.sellable == false, "sellable flag")
end)

print(string.format("\n%d passed, %d failed", passed, failed))
if failed > 0 then
	error(string.format("%d test(s) failed", failed))
end
