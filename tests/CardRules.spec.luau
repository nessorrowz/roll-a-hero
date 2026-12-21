--!strict
-- Run from the repo root:  luau tests/CardRules.spec.luau
-- Storage limit, auto-sell keep rules and SellCards validation (shared/CardRules.luau). Exits non-zero on failure.

local CardRules = require("../src/shared/CardRules")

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

local TOP, NONE, DOOMED = 5, "", "Doomed"
local defaults: CardRules.Settings = {
	autoSell = true,
	autoSellBelowRank = CardRules.DEFAULT_AUTO_SELL_BELOW_RANK,
	keepMutatedFromRank = CardRules.DEFAULT_KEEP_MUTATED_FROM_RANK,
}

local function sells(rank: number, mutation: string, settings: CardRules.Settings?): boolean
	return CardRules.autoSells(rank, mutation, settings or defaults, TOP, NONE, DOOMED)
end

print("CardRules.spec")

test("defaults keep the tier's top 3 rarities (ranks 3..5) and sell ranks 0..2", function()
	check(sells(0, NONE) and sells(1, NONE) and sells(2, NONE), "ranks 0..2 sell")
	check(not sells(3, NONE) and not sells(4, NONE) and not sells(5, NONE), "ranks 3..5 kept")
end)

test("top-rank and DOOMED cards are always kept, even with auto-sell set to sell everything", function()
	local all: CardRules.Settings = { autoSell = true, autoSellBelowRank = 6, keepMutatedFromRank = 6 }
	check(not sells(5, NONE, all), "top rank kept")
	check(not sells(0, DOOMED, all), "doomed kept")
	check(CardRules.alwaysKept(0, DOOMED, all, TOP, NONE, DOOMED), "doomed always kept")
end)

test("mutated cards are kept from the 3rd rarity (rank 2) up; lower mutated cards sell", function()
	check(not sells(2, "Aurora"), "mutated rank 2 kept")
	check(sells(1, "Aurora"), "mutated rank 1 sells")
	check(sells(0, "BloodMoon"), "mutated rank 0 sells")
	check(CardRules.alwaysKept(2, "Comix", defaults, TOP, NONE, DOOMED), "mutated rank 2 always kept")
	check(not CardRules.alwaysKept(2, NONE, defaults, TOP, NONE, DOOMED), "plain rank 2 not always kept")
end)

test("DOOMED is kept at every rank; every mutation id is kept from rank 2 under the defaults", function()
	for rank = 0, TOP do
		check(not sells(rank, DOOMED), "doomed rank " .. rank)
		check(CardRules.alwaysKept(rank, DOOMED, defaults, TOP, NONE, DOOMED), "doomed always kept " .. rank)
	end
	for _, id in { "Aurora", "Comix", "Eclipse", "BloodMoon" } do
		for rank = 0, TOP do
			eq(CardRules.alwaysKept(rank, id, defaults, TOP, NONE, DOOMED), rank >= 2, id .. " rank " .. rank)
		end
	end
end)

test("auto-sell off sells nothing on the spot", function()
	local off: CardRules.Settings = { autoSell = false, autoSellBelowRank = 3, keepMutatedFromRank = 2 }
	for rank = 0, 5 do
		check(not sells(rank, NONE, off), "rank " .. rank)
	end
end)

test("storage counts stack copies and unplaced unique cards, not placed cards", function()
	local stacks = { ["h001|Coal|"] = 3, ["h002|Coal|Aurora"] = 2 }
	local cards = { ["1"] = {}, ["2"] = {}, ["3"] = {} }
	local plot = { ["1"] = "2" }
	check(CardRules.storageUsed(stacks, cards, plot) == 3 + 2 + 2, "3 + 2 stacked, 2 unplaced unique")
	check(CardRules.storageUsed({}, {}, {}) == 0, "empty")
end)

test("storage max: 100 base, +25 per Character Storage level, 350 at level 10", function()
	check(CardRules.storageMax(100, 0, 25, 0) == 100, "base")
	check(CardRules.storageMax(100, 10, 25, 0) == 350, "max skill")
	check(CardRules.storageMax(100, 2, 25, 50) == 200, "skill + pass")
end)

test("lowestValue picks the cheapest card, ties by key", function()
	local best = CardRules.lowestValue({
		{ key = "b", value = 5 },
		{ key = "a", value = 5 },
		{ key = "c", value = 9 },
	})
	check(best ~= nil and best.key == "a", "tie -> smallest key")
	check(CardRules.lowestValue({}) == nil, "none")
end)

local stacks = { ["h001|Coal|"] = 4, ["v001|Coal|"] = 1 }
local cards = { ["7"] = { c = "h003" }, ["8"] = { c = "h004" }, ["9"] = { c = "v002" } }
local plot = { ["1"] = "8" }
local function sellable(key: string, unique: boolean): boolean
	if unique then
		return string.sub(cards[key].c, 1, 1) == "h"
	end
	return string.sub(key, 1, 1) == "h"
end
local function validate(request: unknown): ({ CardRules.SellLine }?, string?)
	return CardRules.validateSell(request, stacks, cards, plot, sellable)
end

test("SellCards: valid stack and unique sells are accepted", function()
	local lines = validate({ ["h001|Coal|"] = 4, ["7"] = 1 })
	check(lines ~= nil and #lines == 2, "two lines")
end)

test("SellCards: counts you don't own are rejected", function()
	local lines, why = validate({ ["h001|Coal|"] = 5 })
	check(lines == nil and why ~= nil, "5 of 4")
	check(validate({ ["h009|Coal|"] = 1 }) == nil, "missing stack")
	check(validate({ ["nope"] = 1 }) == nil, "unknown uid")
end)

test("SellCards: placed cards, villain cards and bad counts are rejected", function()
	check(validate({ ["8"] = 1 }) == nil, "placed")
	check(validate({ ["9"] = 1 }) == nil, "villain unique")
	check(validate({ ["v001|Coal|"] = 1 }) == nil, "villain stack")
	check(validate({ ["7"] = 2 }) == nil, "unique count 2")
	check(validate({ ["h001|Coal|"] = 0 }) == nil, "zero")
	check(validate({ ["h001|Coal|"] = 1.5 }) == nil, "fraction")
	check(validate({ ["h001|Coal|"] = -1 }) == nil, "negative")
	check(validate({ ["h001|Coal|"] = 0 / 0 }) == nil, "NaN")
	check(validate({ [1] = 1 }) == nil, "non-string key")
	check(validate("h001|Coal|") == nil, "not a table")
	check(validate({}) == nil, "empty")
end)

test("SellCards: one bad entry rejects the whole request", function()
	check(validate({ ["h001|Coal|"] = 1, ["8"] = 1 }) == nil, "mixed")
end)

test("SellCards: too many entries are rejected", function()
	local big: { [string]: number } = {}
	for i = 1, CardRules.MAX_SELL_ENTRIES + 1 do
		big["x" .. i] = 1
	end
	check(validate(big) == nil, "over the cap")
end)

print(string.format("\n%d passed, %d failed", passed, failed))
if failed > 0 then
	error(string.format("%d test(s) failed", failed))
end
