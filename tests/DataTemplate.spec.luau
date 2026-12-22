--!strict
-- Run from the repo root:  luau tests/DataTemplate.spec.luau
-- Exits non-zero on any failure. DataTemplate is require-free, so it runs under the plain luau CLI.

local DataTemplate = require("../src/server/Services/DataTemplate")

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

-- Captures prepare's warnings instead of printing them.
local warnings: { string } = {}
DataTemplate.onWarning = function(message: string)
	table.insert(warnings, message)
end

local function prepare(raw: any): (any, string?)
	table.clear(warnings)
	return DataTemplate.prepare(raw)
end

local CURRENT = DataTemplate.SCHEMA_VERSION

test("nil save is a new player at the current schema", function()
	local save = prepare(nil)
	check(save ~= nil and save.schemaVersion == CURRENT)
	check(save.unlockedTiers.Coal == true and save.selectedTier == "Coal")
	check(save.stats.firstJoin > 0, "firstJoin stamped")
	check(#warnings == 0)
end)

test("non-table save is refused as corrupt", function()
	local save, why = prepare("oops")
	check(save == nil and why ~= nil)
end)

test("schema 1 -> 3: autoDeleteBelowRank dropped, battle/villains added, data kept", function()
	local save = prepare({
		money = 1234,
		settings = { autoDeleteBelowRank = 2, music = false },
		stacks = { ["h001|Coal|"] = 5 },
	})
	check(save ~= nil and save.schemaVersion == CURRENT)
	check(save.settings.autoDeleteBelowRank == nil, "old setting removed")
	check(save.settings.music == false, "saved setting kept")
	check(save.settings.autoSell == true, "new setting defaulted")
	check(save.money == 1234 and save.stacks["h001|Coal|"] == 5)
	check(type(save.battle) == "table" and type(save.villains) == "table")
	check(save.battleTeam.mode == "auto" and #save.battleTeam.uids == 0)
	check(#warnings == 0, "a clean old save logs nothing")
end)

test("schema 2 -> 3: battle and villains added, existing values kept", function()
	local save = prepare({ schemaVersion = 2, rebirths = 4, villains = { v01 = 3 } })
	check(save ~= nil and save.schemaVersion == CURRENT)
	check(save.rebirths == 4)
	check(save.villains.v01 == 3, "existing villains kept")
	check(type(save.battle) == "table")
end)

test("schema 4 (newer than the server) is refused", function()
	local save, why = prepare({ schemaVersion = CURRENT + 1, money = 5 })
	check(save == nil, "not loaded")
	check(why ~= nil and string.find(why, "newer") ~= nil, tostring(why))
end)

test("corrupt boosts: malformed entries dropped, valid ones kept", function()
	local save = prepare({
		schemaVersion = CURRENT,
		boosts = {
			luck = { amount = 2, expires = 1000 },
			money = { amount = "2", expires = 1000 },
			speed = { amount = 2 },
			broken = 7,
			nan = { amount = 0 / 0, expires = 1 },
		},
	})
	check(save ~= nil)
	check(save.boosts.luck ~= nil and save.boosts.luck.amount == 2, "valid boost kept")
	check(save.boosts.money == nil and save.boosts.speed == nil, "bad fields dropped")
	check(save.boosts.broken == nil and save.boosts.nan == nil, "non-table / NaN dropped")
	check(#warnings == 4, "one warning per dropped boost, got " .. #warnings)
end)

test("boosts that is not a table is reset", function()
	local save = prepare({ schemaVersion = CURRENT, boosts = "luck" })
	check(save ~= nil and type(save.boosts) == "table" and next(save.boosts) == nil)
	check(#warnings == 1)
end)

test("corrupt stats and top-level types are reset to defaults with a warning", function()
	local save = prepare({
		schemaVersion = CURRENT,
		money = "lots",
		stats = "nope",
		autoRoll = 1,
		rebirths = 3,
	})
	check(save ~= nil)
	check(save.money == 0, "money reset")
	check(type(save.stats) == "table" and save.stats.totalRolls == 0, "stats reset")
	check(save.stats.bestPull.key == "", "nested defaults filled")
	check(save.autoRoll == false, "autoRoll reset")
	check(save.rebirths == 3, "valid value kept")
	check(#warnings == 3, "three warnings, got " .. #warnings)
end)

test("nested corrupt field inside stats is reset, siblings kept", function()
	local save = prepare({ schemaVersion = CURRENT, stats = { totalRolls = 50, bestPull = "x" } })
	check(save ~= nil)
	check(save.stats.totalRolls == 50)
	check(type(save.stats.bestPull) == "table" and save.stats.bestPull.order == 0)
	check(#warnings == 1)
end)

test("defaults are copies: two new saves share no tables", function()
	local a = prepare(nil)
	local b = prepare(nil)
	a.settings.music = false
	a.battleTeam.uids[1] = "1"
	check(b.settings.music == true and #b.battleTeam.uids == 0)
end)

print(string.format("\n%d passed, %d failed", passed, failed))
if failed > 0 then
	error(string.format("%d test(s) failed", failed))
end
