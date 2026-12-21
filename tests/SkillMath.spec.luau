--!strict
-- Run from the repo root:  luau tests/SkillMath.spec.luau
-- Exits non-zero on any failure.

local SkillMath = require("../src/shared/SkillMath")
local SkillTree = require("../src/shared/Config/Generated/SkillTree")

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

local function eq(actual: any, expected: any)
	if actual ~= expected then
		error(string.format("expected %q, got %q", tostring(expected), tostring(actual)), 2)
	end
end

local byId: { [string]: SkillTree.Skill } = {}
for _, skill in SkillTree.skills do
	byId[skill.id] = skill
end

local CTX: SkillMath.Context = { rollIntervalBase = 3.0, rollIntervalMin = 1.0, baseStorage = 100 }

local LUCK = byId.LuckPower

print("SkillMath")

-- levels and prices -----------------------------------------------------------------------------------------------

test("level: clamps and floors, bad values read as 0", function()
	eq(SkillMath.level(LUCK, nil), 0)
	eq(SkillMath.level(LUCK, "3"), 0)
	eq(SkillMath.level(LUCK, 0 / 0), 0)
	eq(SkillMath.level(LUCK, math.huge), 0)
	eq(SkillMath.level(LUCK, -2), 0)
	eq(SkillMath.level(LUCK, 3.7), 3)
	eq(SkillMath.level(LUCK, 99), 20)
end)

test("nextPrice: prices[level + 1], nil when maxed", function()
	eq(SkillMath.nextPrice(LUCK, 0), 3800)
	eq(SkillMath.nextPrice(LUCK, 19), 24900000000) -- the export's spot check: level 20 at 24.9B
	eq(SkillMath.nextPrice(LUCK, 20), nil)
end)

test("canBuy: ok, money, maxed", function()
	local check1, price1 = SkillMath.canBuy(LUCK, 0, 3800)
	eq(check1, "ok")
	eq(price1, 3800)
	local check2, price2 = SkillMath.canBuy(LUCK, 0, 3799)
	eq(check2, "money")
	eq(price2, 3800)
	local check3, price3 = SkillMath.canBuy(LUCK, 20, 1e30)
	eq(check3, "maxed")
	eq(price3, nil)
	eq((SkillMath.canBuy(LUCK, 0, 0 / 0)), "money")
end)

test("spent sums the bought levels and matches totalCost at max", function()
	eq(SkillMath.spent(LUCK, 0), 0)
	eq(SkillMath.spent(LUCK, 2), 3800 + 9410)
	for _, skill in SkillTree.skills do
		near(SkillMath.spent(skill, skill.maxLevel), skill.totalCost, 1, skill.id)
		eq(#skill.prices, skill.maxLevel)
	end
end)

-- effects -----------------------------------------------------------------------------------------------------------

test("effect = level x perLevel", function()
	near(SkillMath.effect(LUCK, 4), 0.2, 1e-12)
	near(SkillMath.effect(byId.CharacterStorage, 10), 250, 1e-12)
	near(SkillMath.effect(byId.RollSpeed, 5), -0.5, 1e-12)
end)

test("walkSpeedMultiplier: +1% per level", function()
	local walk = byId.Walkspeed
	near(SkillMath.walkSpeedMultiplier(walk, 0), 1, 1e-12)
	near(SkillMath.walkSpeedMultiplier(walk, 3), 1.03, 1e-12)
	near(SkillMath.walkSpeedMultiplier(walk, 10), 1.1, 1e-12)
end)

test("formatEffect per kind", function()
	eq(SkillMath.formatEffect(LUCK, 0, CTX), "+0%")
	eq(SkillMath.formatEffect(LUCK, 3, CTX), "+15%")
	eq(SkillMath.formatEffect(LUCK, 20, CTX), "+100%")
	eq(SkillMath.formatEffect(byId.Walkspeed, 7, CTX), "+7%")
	eq(SkillMath.formatEffect(byId.RollSpeed, 0, CTX), "3.0 s")
	eq(SkillMath.formatEffect(byId.RollSpeed, 3, CTX), "2.7 s")
	eq(SkillMath.formatEffect(byId.RollSpeed, 20, CTX), "1.0 s")
	eq(SkillMath.formatEffect(byId.CharacterStorage, 0, CTX), "100 slots")
	eq(SkillMath.formatEffect(byId.CharacterStorage, 10, CTX), "350 slots")
	eq(SkillMath.formatEffect(byId.GradeObtainment, 2, CTX), "+2 per drop")
	eq(SkillMath.formatEffect(byId.RaidFightSpeed, 5, CTX), "+50%")
end)

test("formatEffect: interval never goes below the floor", function()
	local ctx: SkillMath.Context = { rollIntervalBase = 3.0, rollIntervalMin = 2.5, baseStorage = 100 }
	eq(SkillMath.formatEffect(byId.RollSpeed, 10, ctx), "2.5 s")
end)

test("effectLine: now -> next, (max) at the top", function()
	eq(SkillMath.effectLine(LUCK, 0, CTX), "+0% -> +5%")
	eq(SkillMath.effectLine(LUCK, 19, CTX), "+95% -> +100%")
	eq(SkillMath.effectLine(LUCK, 20, CTX), "+100% (max)")
	eq(SkillMath.effectLine(byId.CharacterStorage, 1, CTX), "125 slots -> 150 slots")
end)

-- offer and luck --------------------------------------------------------------------------------------------------

test("isOffered hides only the grade skills behind the flag", function()
	check(not SkillMath.isOffered(byId.GradeObtainment, false), "GradeObtainment hidden")
	check(not SkillMath.isOffered(byId.GradeLuck, false), "GradeLuck hidden")
	check(SkillMath.isOffered(byId.GradeLuck, true), "GradeLuck shown with the flag")
	for _, id in { "LuckPower", "RollSpeed", "CharacterStorage", "MoneyObtainment", "Walkspeed" } do
		check(SkillMath.isOffered(byId[id], false), id)
	end
	for _, id in { "UnitHealth", "UnitDamage", "RaidFightSpeed" } do
		check(SkillMath.isOffered(byId[id], false), id)
	end
end)

test("LUCK_SKILLS: Luck Power only", function()
	check(SkillMath.LUCK_SKILLS.LuckPower == true, "LuckPower")
	check(SkillMath.LUCK_SKILLS.GradeLuck == nil, "GradeLuck is not roll luck")
end)

test("every exported skill id is known to the sheet table", function()
	for _, id in
		{
			"LuckPower",
			"RollSpeed",
			"CharacterStorage",
			"MoneyObtainment",
			"Walkspeed",
			"UnitHealth",
			"UnitDamage",
			"GradeObtainment",
			"GradeLuck",
			"RaidFightSpeed",
		}
	do
		check(byId[id] ~= nil, id)
	end
end)

print(string.format("\n%d passed, %d failed", passed, failed))
if failed > 0 then
	error(string.format("%d test(s) failed", failed))
end
