--!strict
-- Run from the repo root:  luau tests/RebirthMath.spec.luau
-- Exits non-zero on any failure.

local RebirthMath = require("../src/shared/RebirthMath")
local MoneyFormat = require("../src/shared/Util/MoneyFormat")
local Generated = require("../src/shared/Config/Generated/Rebirth")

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

local function eq(actual: any, expected: any)
	if actual ~= expected then
		error(string.format("expected %q, got %q", tostring(expected), tostring(actual)), 2)
	end
end

-- Same shape as Config/Rebirths (which needs Roblox `script`), built from the generated sheet data.
local config: RebirthMath.Config = {
	MAX = Generated.max,
	MONEY_PER_REBIRTH = Generated.moneyPerRebirth,
	LUCK_PER_REBIRTH = Generated.luckPerRebirth,
	costs = Generated.costs,
	slotUnlocks = Generated.slotUnlocks,
}

print("RebirthMath")

test("progress: clamps and handles missing cost", function()
	eq(RebirthMath.progress(0, 100), 0)
	near(RebirthMath.progress(25, 100), 0.25, 1e-9)
	eq(RebirthMath.progress(500, 100), 1)
	eq(RebirthMath.progress(-5, 100), 0)
	eq(RebirthMath.progress(0 / 0, 100), 0)
	eq(RebirthMath.progress(10, nil), 1)
	eq(RebirthMath.progress(10, 0), 1)
end)

test("next: first rebirth uses costs[1], x1 -> x1.1, unlocks slot 4", function()
	local info = RebirthMath.next(config, 0, 0)
	eq(info.isMax, false)
	eq(info.cost, Generated.costs[1])
	eq(info.canAfford, false)
	near(info.moneyFrom, 1, 1e-9)
	near(info.moneyTo, 1.1, 1e-9)
	near(info.luckTo - info.luckFrom, 0.02, 1e-9)
	eq(info.unlockSlot, 4)
end)

test("next: affordable exactly at the cost", function()
	local cost = Generated.costs[1]
	local info = RebirthMath.next(config, 0, cost)
	eq(info.canAfford, true)
	eq(info.progress, 1)
	eq(RebirthMath.next(config, 0, cost - 1).canAfford, false)
end)

test("next: no slot unlock where the sheet has none (rebirth 6)", function()
	local info = RebirthMath.next(config, 5, 0)
	eq(info.cost, Generated.costs[6])
	eq(info.unlockSlot, nil)
	eq(#RebirthMath.gainLines(info), 2)
end)

test("next: max rebirth is disabled", function()
	local info = RebirthMath.next(config, Generated.max, 1e18)
	eq(info.isMax, true)
	eq(info.cost, nil)
	eq(info.canAfford, false)
	eq(info.progress, 1)
	eq(#RebirthMath.gainLines(info), 0)
	near(info.moneyFrom, 2.5, 1e-9)
end)

test("next: money multipliers match the sheet's moneyMultiplier column", function()
	for n = 0, Generated.max - 1 do
		near(RebirthMath.next(config, n, 0).moneyTo, Generated.moneyMultiplier[n + 1], 1e-9, "rebirth " .. (n + 1))
		near(RebirthMath.next(config, n, 0).luckTo, Generated.luckBonus[n + 1], 1e-9, "luck " .. (n + 1))
	end
end)

test("formatting", function()
	eq(RebirthMath.formatMultiplier(1), "x1")
	eq(RebirthMath.formatMultiplier(1.1), "x1.1")
	eq(RebirthMath.formatMultiplier(2), "x2")
	eq(RebirthMath.formatMultiplier(1.25), "x1.25")
	eq(RebirthMath.formatPercent(0.02), "+2%")
	eq(RebirthMath.formatPercent(0.3), "+30%")
	local lines = RebirthMath.gainLines(RebirthMath.next(config, 0, 0))
	eq(lines[1], "Money x1 -> x1.1")
	eq(lines[2], "Luck +2% (total +0% -> +2%)")
	eq(lines[3], "Unlocks plot slot 4")
end)

print("MoneyFormat")

test("abbreviate", function()
	eq(MoneyFormat.abbreviate(0), "0")
	eq(MoneyFormat.abbreviate(950), "950")
	eq(MoneyFormat.abbreviate(999.7), "999")
	eq(MoneyFormat.abbreviate(83700), "83.7K")
	eq(MoneyFormat.abbreviate(1550000), "1.55M")
	eq(MoneyFormat.abbreviate(232000000000), "232B")
	eq(MoneyFormat.abbreviate(0 / 0), "0")
end)

print(string.format("\n%d passed, %d failed", passed, failed))
if failed > 0 then
	error("RebirthMath spec failed")
end
