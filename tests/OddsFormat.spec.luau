--!strict
-- Run from the repo root:  luau tests/OddsFormat.spec.luau
-- Exits non-zero on any failure.

local OddsFormat = require("../src/shared/Util/OddsFormat")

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

print("OddsFormat")

-- formatPercent ------------------------------------------------------------------------------------------------

test("formatPercent: 2 significant figures under 1%", function()
	eq(OddsFormat.formatPercent(0.0062), "0.62%")
	eq(OddsFormat.formatPercent(0.00124), "0.12%")
	eq(OddsFormat.formatPercent(0.0001234), "0.012%")
	eq(OddsFormat.formatPercent(0.0000005), "0.000050%")
	eq(OddsFormat.formatPercent(0.005), "0.50%")
end)

test("formatPercent: one decimal at or above 1%", function()
	eq(OddsFormat.formatPercent(0.577), "57.7%")
	eq(OddsFormat.formatPercent(0.01), "1.0%")
	eq(OddsFormat.formatPercent(0.0384), "3.8%")
	eq(OddsFormat.formatPercent(0.1), "10.0%")
end)

test("formatPercent: 100% and 0%", function()
	eq(OddsFormat.formatPercent(1), "100%")
	eq(OddsFormat.formatPercent(0), "0%")
end)

test("formatPercent: rounding across a digit boundary keeps 2 significant figures", function()
	eq(OddsFormat.formatPercent(0.000996), "0.10%") -- not "0.100%"
	eq(OddsFormat.formatPercent(0.00996), "1.0%") -- rounds up into the >= 1% range
end)

test("displayedPercent parses the shown value", function()
	near(OddsFormat.displayedPercent(0.0062), 0.62, 1e-12)
	near(OddsFormat.displayedPercent(0.577), 57.7, 1e-12)
end)

-- oneIn -----------------------------------------------------------------------------------------------------------

test("oneIn rounds to the nearest whole number", function()
	eq(OddsFormat.oneIn(0.0062), 161) -- 161.29
	eq(OddsFormat.oneIn(0.00124), 806) -- 806.45
	eq(OddsFormat.oneIn(0.5), 2)
	eq(OddsFormat.oneIn(1), 1)
	eq(OddsFormat.oneIn(0), nil)
end)

test("formatOneIn: grouped, hidden above ONE_IN_MAX_P", function()
	eq(OddsFormat.formatOneIn(0.0062), "1 in 161")
	eq(OddsFormat.formatOneIn(1 / 1234567), "1 in 1,234,567")
	eq(OddsFormat.formatOneIn(0.1), "1 in 10")
	eq(OddsFormat.formatOneIn(0.577), nil)
end)

test("formatRow: percent always, 1 in X next to it", function()
	eq(OddsFormat.formatRow("Mythic", 0.0062), "Mythic 0.62% (1 in 161)")
	eq(OddsFormat.formatRow("Common", 0.577), "Common 57.7%")
end)

-- perCard ---------------------------------------------------------------------------------------------------------

test("perCard divides evenly", function()
	near(OddsFormat.perCard(0.0062, 5), 0.00124, 1e-15)
	near(OddsFormat.perCard(0.5, 1), 0.5, 1e-15)
	eq(OddsFormat.perCard(0.5, 0), 0)
end)

test("formatRarityLine", function()
	eq(OddsFormat.formatRarityLine("Mythic", 0.0062, 5), "Mythic 0.62%: each of these 5 cards 0.12%")
	eq(OddsFormat.formatRarityLine("Epic", 0.038, 1), "Epic 3.8%: this 1 card 3.8%")
	eq(OddsFormat.formatRarityLine("Rare", 0.098, 0), "Rare 9.8%")
end)

-- rounding notice -------------------------------------------------------------------------------------------------

test("needsRoundingNotice: exact 100.0 as displayed -> no notice", function()
	check(not OddsFormat.needsRoundingNotice({ 0.5, 0.25, 0.25 }), "50/25/25")
	check(not OddsFormat.needsRoundingNotice({ 0.6, 0.3, 0.1 }), "60/30/10")
	check(not OddsFormat.needsRoundingNotice({ 1 }), "100")
end)

test("needsRoundingNotice: rounded values that miss 100 -> notice", function()
	check(OddsFormat.needsRoundingNotice({ 1 / 3, 1 / 3, 1 / 3 }), "3 x 33.3 = 99.9")
	-- Coal weights at luck 1 (57.7 + 25.9 + 9.8 + 3.8 + 2.2 + 0.58 = 99.98 before renormalising)
	local coal = { 57.7, 25.9, 9.8, 3.8, 2.2, 0.58 }
	local total = 0
	for _, w in coal do
		total += w
	end
	local ps = {}
	for i, w in coal do
		ps[i] = w / total
	end
	check(OddsFormat.needsRoundingNotice(ps), "Coal")
end)

test("needsRoundingNotice: per-card rounding also counts", function()
	-- 50% + 50% shows 100.0, but 50% over 3 cards shows 16.7% each (50.1)
	check(not OddsFormat.needsRoundingNotice({ 0.5, 0.5 }, { 1, 1 }), "1 card each")
	check(OddsFormat.needsRoundingNotice({ 0.5, 0.5 }, { 3, 1 }), "3 cards")
	check(not OddsFormat.needsRoundingNotice({ 0.5, 0.5 }, { 2, 5 }), "2 and 5 cards divide exactly")
end)

test("ROUNDING_NOTICE text is exact", function()
	eq(
		OddsFormat.ROUNDING_NOTICE,
		"Probabilities are rounded; total of displayed individual probabilities may not equal 100%."
	)
end)

-- luck ------------------------------------------------------------------------------------------------------------

local SOURCES: { OddsFormat.LuckSource } = {
	{ source = "tier", kind = "mult", value = 1.2 },
	{ source = "rebirth", kind = "add", value = 0.3 },
	{ source = "weather", kind = "add", value = 0.5 },
	{ source = "LuckPass", kind = "mult", value = 1.5 },
}

test("luckTotal = product(mult) x (1 + sum(add))", function()
	near(OddsFormat.luckTotal(SOURCES), 1.2 * 1.5 * 1.8, 1e-12)
	near(OddsFormat.luckTotal({}), 1, 1e-12)
end)

test("formatBreakdown lines", function()
	local lines = OddsFormat.formatBreakdown(SOURCES)
	eq(#lines, 5)
	eq(lines[1], "Tier x1.2")
	eq(lines[2], "Rebirth +30%")
	eq(lines[3], "Weather +50%")
	eq(lines[4], "Luck Pass x1.5")
	eq(lines[5], "Total x3.24")
end)

test("formatMultiplier / formatBonus", function()
	eq(OddsFormat.formatMultiplier(2.345), "x2.35")
	eq(OddsFormat.formatMultiplier(3), "x3")
	eq(OddsFormat.formatBonus(0.125), "+12.5%")
	eq(OddsFormat.formatBonus(-0.1), "-10%")
end)

test("sourceLabel", function()
	eq(OddsFormat.sourceLabel("extra_luck"), "Extra Luck")
	eq(OddsFormat.sourceLabel("VIP"), "VIP")
	eq(OddsFormat.sourceLabel("gamePassLuck"), "Game Pass Luck")
end)

test("scaleLuck keeps every non-tier source", function()
	-- selected Silver (1.2) at luck 1.8 -> Gold (1.3) at 1.95
	near(OddsFormat.scaleLuck(1.3, 1.2, 1.8), 1.95, 1e-12)
	near(OddsFormat.scaleLuck(1.3, 0, 1.8), 1.3, 1e-12)
end)

test("formatEachCard", function()
	eq(OddsFormat.formatEachCard(0.0062, 5), "each of these 5 cards 0.12%")
	eq(OddsFormat.formatEachCard(0.0062, 1), "this 1 card 0.62%")
	eq(OddsFormat.formatEachCard(0.0062, 0), "")
end)

test("retargetTier swaps the tier multiplier only", function()
	local out, found = OddsFormat.retargetTier(SOURCES, 1.3)
	check(found, "found")
	eq(out[1].value, 1.3)
	eq(out[4].value, 1.5)
	eq(SOURCES[1].value, 1.2) -- caller's table untouched
	near(OddsFormat.luckTotal(out), OddsFormat.scaleLuck(1.3, 1.2, OddsFormat.luckTotal(SOURCES)), 1e-12)
	local _, none = OddsFormat.retargetTier({ { source = "rebirth", kind = "add", value = 0.3 } }, 1.3)
	check(not none, "no tier entry")
end)

test("parseSources validates the decoded attribute", function()
	local ok = OddsFormat.parseSources({ { source = "tier", kind = "mult", value = 1.2 } })
	check(ok ~= nil and #ok == 1, "valid")
	eq(OddsFormat.parseSources(nil), nil)
	eq(OddsFormat.parseSources("x"), nil)
	eq(OddsFormat.parseSources({ { source = "tier", kind = "pow", value = 2 } }), nil)
	eq(OddsFormat.parseSources({ { source = "tier", kind = "add" } }), nil)
	eq(OddsFormat.parseSources({ { source = "tier", kind = "add", value = 0 / 0 } }), nil)
	local empty = OddsFormat.parseSources({})
	check(empty ~= nil and #empty == 0, "empty array")
end)

-- pass prompt -----------------------------------------------------------------------------------------------------

-- Stub: top rarity gets luck / 100, the one below luck / 50, Common takes the rest (in rank order).
local function stubOdds(tier: OddsFormat.TierLike, luck: number): { OddsFormat.Odds }
	local n = #tier.rarities
	local out = {}
	local rest = 1
	for i = n, 2, -1 do
		local p = if i == n then luck / 100 elseif i == n - 1 then luck / 50 else 0
		out[i] = { rarity = tier.rarities[i], rank = i - 1, p = p }
		rest -= p
	end
	out[1] = { rarity = tier.rarities[1], rank = 0, p = rest }
	return out
end

local TIER: OddsFormat.TierLike = { rarities = { "Common", "Rare", "Epic", "Mythic" }, baseWeights = { 1, 1, 1, 1 } }

test("passPrompt: mult pass", function()
	local sources: { OddsFormat.LuckSource } = {
		{ source = "tier", kind = "mult", value = 1.1 },
		{ source = "rebirth", kind = "add", value = 0.2 },
	}
	local prompt = OddsFormat.passPrompt(sources, { kind = "mult", value = 1.5 }, TIER, stubOdds)
	near(prompt.luckBefore, 1.32, 1e-12)
	near(prompt.luckAfter, 1.98, 1e-12)
	eq(prompt.luckLine, "Your luck: x1.32 now -> x1.98 with it")
	eq(#prompt.rarityLines, 2)
	eq(prompt.rarityLines[1], "Mythic 1.3% -> 2.0%")
	eq(prompt.rarityLines[2], "Epic 2.6% -> 4.0%")
	eq(#prompt.lines, 3)
	eq(prompt.lines[1], prompt.luckLine)
end)

test("passPrompt: add pass adds to the additive sum", function()
	local sources: { OddsFormat.LuckSource } = {
		{ source = "tier", kind = "mult", value = 1 },
		{ source = "rebirth", kind = "add", value = 0.5 },
	}
	local prompt = OddsFormat.passPrompt(sources, { kind = "add", value = 1 }, TIER, stubOdds)
	near(prompt.luckBefore, 1.5, 1e-12)
	near(prompt.luckAfter, 2.5, 1e-12)
	eq(prompt.rarityLines[1], "Mythic 1.5% -> 2.5%")
end)

test("overallOdds: adds a rarity's chance over every landed tier", function()
	-- Mythic is the top rarity of TIER (luck / 100) and second in LOWER (luck / 50); Rare is not in TIER's top two.
	local lower: OddsFormat.TierLike = { rarities = { "Junk", "Mythic", "Epic" }, baseWeights = { 1, 1, 1 } }
	local rows = OddsFormat.overallOdds({ { tier = TIER, p = 0.6 }, { tier = lower, p = 0.4 } }, 2, stubOdds)
	eq(#rows, 4) -- the rolled tier's rarities only, no Junk
	eq(rows[4].rarity, "Mythic")
	eq(rows[4].rank, 3)
	near(rows[4].p, 0.6 * 0.02 + 0.4 * 0.04, 1e-12, "Mythic")
	near(rows[3].p, 0.6 * 0.04 + 0.4 * 0.02, 1e-12, "Epic")
end)

test("overallOdds: one landing tier = currentOdds", function()
	local rows = OddsFormat.overallOdds({ { tier = TIER, p = 1 } }, 2, stubOdds)
	for i, row in stubOdds(TIER, 2) do
		near(rows[i].p, row.p, 1e-12, row.rarity)
	end
end)

test("passPrompt: does not mutate the caller's sources", function()
	local sources: { OddsFormat.LuckSource } = { { source = "tier", kind = "mult", value = 1 } }
	OddsFormat.passPrompt(sources, { kind = "mult", value = 3 }, TIER, stubOdds)
	eq(#sources, 1)
end)

print(string.format("\n%d passed, %d failed", passed, failed))
if failed > 0 then
	error(string.format("%d test(s) failed", failed))
end
