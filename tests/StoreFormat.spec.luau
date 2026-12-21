--!strict
-- Run from the repo root:  luau tests/StoreFormat.spec.luau
-- Exits non-zero on any failure.

local StoreFormat = require("../src/shared/Util/StoreFormat")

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

local function eq(actual: any, expected: any)
	if actual ~= expected then
		error(string.format("expected %q, got %q", tostring(expected), tostring(actual)), 2)
	end
end

local function check(condition: boolean, label: string?)
	if not condition then
		error(label or "check failed", 2)
	end
end

-- Same shapes as Config/Monetization.luau.
local function passes(ids: { [string]: number }): { StoreFormat.PassLike }
	return {
		{ key = "LuckPass", id = ids.LuckPass or 0, luck = { kind = "mult", value = 1.5 } },
		{ key = "ExtraLuck", id = ids.ExtraLuck or 0, luck = { kind = "mult", value = 3 } },
		{ key = "VIP", id = ids.VIP or 0, luck = { kind = "mult", value = 1.2 }, moneyMult = 1.2 },
		{ key = "DoubleCash", id = ids.DoubleCash or 0, moneyMult = 2 },
		{ key = "RollSpeed", id = ids.RollSpeed or 0, rollSpeedMult = 1.5 },
		{ key = "DoubleRoll", id = ids.DoubleRoll or 0, rollsPerTick = 2 },
	}
end

local function products(ids: { [string]: number }): { StoreFormat.ProductLike }
	return {
		{ key = "Rolls10", id = ids.Rolls10 or 0, kind = "Rolls", rolls = 10 },
		{ key = "Rolls100", id = ids.Rolls100 or 0, kind = "Rolls", rolls = 100 },
		{ key = "Luck15m", id = ids.Luck15m or 0, kind = "Boost", boost = "luck", amount = 2, duration = 900 },
		{ key = "Money15m", id = ids.Money15m or 0, kind = "Boost", boost = "money", amount = 1.0, duration = 900 },
	}
end

print("StoreFormat")

-- visibility ---------------------------------------------------------------------------------------------------

test("visibleItems: every id 0 -> empty store", function()
	eq(#StoreFormat.visibleItems(passes({}), products({})), 0)
end)

test("visibleItems: only created ids, passes first, config order", function()
	local items = StoreFormat.visibleItems(
		passes({ ExtraLuck = 222, DoubleRoll = 333 }),
		products({ Rolls100 = 444, Money15m = 555 })
	)
	eq(#items, 4)
	eq(items[1].key, "ExtraLuck")
	eq(items[1].kind, "pass")
	eq(items[1].id, 222)
	eq(items[2].key, "DoubleRoll")
	eq(items[3].key, "Rolls100")
	eq(items[3].kind, "product")
	eq(items[4].key, "Money15m")
end)

test("isCreated: rejects 0, negatives, fractions, NaN, inf and non-numbers", function()
	check(StoreFormat.isCreated(123456789))
	check(not StoreFormat.isCreated(0))
	check(not StoreFormat.isCreated(-5))
	check(not StoreFormat.isCreated(1.5))
	check(not StoreFormat.isCreated(0 / 0))
	check(not StoreFormat.isCreated(math.huge))
	check(not StoreFormat.isCreated("123"))
	check(not StoreFormat.isCreated(nil))
end)

test("visibleItems: luck passes carry their perk, Rolls products are flagged", function()
	local items =
		StoreFormat.visibleItems(passes({ LuckPass = 1, DoubleCash = 2 }), products({ Rolls10 = 3, Luck15m = 4 }))
	local luck = items[1].luck
	check(luck ~= nil and luck.kind == "mult" and luck.value == 1.5, "LuckPass luck perk")
	check(items[2].luck == nil, "DoubleCash has no luck perk")
	check(items[3].rolls, "Rolls10 is a paid random item")
	check(not items[4].rolls, "Luck15m is not a random item")
	check(not items[1].rolls, "passes are never random items")
end)

-- names and perk text ------------------------------------------------------------------------------------------

test("displayName: known keys and fallback splitting", function()
	eq(StoreFormat.displayName("LuckPass"), "Luck Pass")
	eq(StoreFormat.displayName("Rolls100"), "100 Rolls")
	eq(StoreFormat.displayName("SuperMegaPass"), "Super Mega Pass")
	eq(StoreFormat.displayName("Gems50"), "Gems 50")
end)

test("formatFactor", function()
	eq(StoreFormat.formatFactor(1.5), "x1.5")
	eq(StoreFormat.formatFactor(2), "x2")
	eq(StoreFormat.formatFactor(1.25), "x1.25")
	eq(StoreFormat.formatFactor(10), "x10")
	eq(StoreFormat.formatFactor(100), "x100")
end)

test("formatDuration", function()
	eq(StoreFormat.formatDuration(900), "15 min")
	eq(StoreFormat.formatDuration(3600), "1 h")
	eq(StoreFormat.formatDuration(5400), "1 h 30 min")
	eq(StoreFormat.formatDuration(45), "45 s")
end)

test("passLines", function()
	local all = passes({})
	eq(table.concat(StoreFormat.passLines(all[1]), "|"), "Luck x1.5")
	eq(table.concat(StoreFormat.passLines(all[3]), "|"), "Luck x1.2|Money x1.2|VIP chat tag, name tag and trail")
	eq(table.concat(StoreFormat.passLines(all[4]), "|"), "Money x2")
	eq(table.concat(StoreFormat.passLines(all[5]), "|"), "Rolls x1.5 faster")
	eq(table.concat(StoreFormat.passLines(all[6]), "|"), "2 cards per auto-roll")
	eq(
		table.concat(StoreFormat.passLines({ key = "X", id = 1, luck = { kind = "add", value = 0.1 } }), "|"),
		"Luck +10%"
	)
end)

test("productLines", function()
	local all = products({})
	eq(StoreFormat.productLines(all[1])[1], "10 instant rolls of your selected tier")
	eq(StoreFormat.productLines(all[3])[1], "Luck x2 for 15 min")
	eq(StoreFormat.productLines(all[4])[1], "+100% money for 15 min")
end)

-- prices -------------------------------------------------------------------------------------------------------

test("parseInfo: reads PriceInRobux and IsForSale, rejects junk", function()
	local s = StoreFormat.parseInfo({ PriceInRobux = 99, IsForSale = true })
	check(s.ok and s.price == 99 and s.forSale == true)
	local missing = StoreFormat.parseInfo({ Name = "x" })
	check(missing.ok and missing.price == nil and missing.forSale == nil)
	check(not StoreFormat.parseInfo(nil).ok)
	check(not StoreFormat.parseInfo("oops").ok)
	eq(StoreFormat.parseInfo({ PriceInRobux = -1 }).price, nil)
end)

test("priceText and canBuy", function()
	eq(StoreFormat.priceText(nil), "Loading price...")
	check(not StoreFormat.canBuy(nil))
	local failedState: StoreFormat.PriceState = { ok = false, price = nil, forSale = nil }
	eq(StoreFormat.priceText(failedState), "Price unavailable")
	check(not StoreFormat.canBuy(failedState))
	local offSale: StoreFormat.PriceState = { ok = true, price = 99, forSale = false }
	eq(StoreFormat.priceText(offSale), "Not for sale")
	check(not StoreFormat.canBuy(offSale))
	local noPrice: StoreFormat.PriceState = { ok = true, price = nil, forSale = nil }
	eq(StoreFormat.priceText(noPrice), "Not for sale")
	check(not StoreFormat.canBuy(noPrice))
	local good: StoreFormat.PriceState = { ok = true, price = 399, forSale = nil }
	eq(StoreFormat.priceText(good), "R$ 399")
	check(StoreFormat.canBuy(good))
end)

test("buyText: owned passes, products never owned", function()
	local items = StoreFormat.visibleItems(passes({ VIP = 1 }), products({ Rolls10 = 2 }))
	local price: StoreFormat.PriceState = { ok = true, price = 10, forSale = true }
	eq(StoreFormat.buyText(items[1], true, price), "Owned")
	eq(StoreFormat.buyText(items[1], false, price), "Buy")
	eq(StoreFormat.buyText(items[2], true, price), "Buy")
	eq(StoreFormat.buyText(items[2], false, nil), "...")
end)

test("priceKey separates passes and products with the same id", function()
	check(StoreFormat.priceKey("pass", 5) ~= StoreFormat.priceKey("product", 5))
end)

test("rollsOddsLine names the tier and the odds", function()
	local line = StoreFormat.rollsOddsLine("Gold")
	check(string.find(line, "Gold", 1, true) ~= nil)
	check(string.find(line, "Odds", 1, true) ~= nil)
end)

print(string.format("\n%d passed, %d failed", passed, failed))
if failed > 0 then
	error("StoreFormat spec failed")
end
