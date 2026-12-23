--!strict
-- Pure odds and luck formatting for the odds panel, the shop and pass purchase prompts.
-- No requires, no Roblox APIs: tests/OddsFormat.spec.luau loads this file with the plain `luau` CLI.
--
-- Roblox paid-random-items policy (see docs/ARCHITECTURE.md, "Client UI"):
--   * a percentage is always shown; "1 in X" may sit next to it, never instead of it
--   * every outcome is listed, with the per-card chance inside each rarity
--   * if the displayed percentages do not add up to exactly 100, ROUNDING_NOTICE must be shown

local OddsFormat = {}

-- One row of RollMath.currentOdds: p in 0..1, rank 0..5 within the tier.
export type Odds = { rarity: string, rank: number, p: number }
-- One entry of the `LuckBreakdown` attribute. Final luck = product(mult) x (1 + sum(add)).
export type LuckSource = { source: string, kind: "add" | "mult", value: number }
-- The part of a tier config currentOdds needs.
export type TierLike = { rarities: { string }, baseWeights: { number } }
export type CurrentOdds = (tier: TierLike, luck: number) -> { Odds }
export type PassPrompt = {
	luckBefore: number,
	luckAfter: number,
	luckLine: string, -- "Your luck: x1.32 now -> x1.98 with it"
	rarityLines: { string }, -- top two rarities, highest first: "Mythic 0.62% -> 0.93%"
	lines: { string }, -- luckLine followed by rarityLines
}

-- Exact text required by the policy when displayed values do not sum to 100%.
OddsFormat.ROUNDING_NOTICE =
	"Probabilities are rounded; total of displayed individual probabilities may not equal 100%."

-- "1 in X" is only shown at or below this probability: above it the rounded X ("1 in 2" for 57.7%) misleads.
OddsFormat.ONE_IN_MAX_P = 0.1

local EPSILON = 1e-9

-- Fixed-point string with `decimals` digits (no "%.*f" in Luau's string.format).
local function fixed(value: number, decimals: number): string
	return string.format("%." .. tostring(decimals) .. "f", value)
end

-- Percentage value as displayed, without the "%" sign:
--   p >= 1%: one decimal ("57.7"), exactly 100% as "100"
--   p < 1%: two significant figures ("0.62", "0.12", "0.012")
local function percentText(p: number): string
	local pct = p * 100
	if pct <= 0 then
		return "0"
	end
	if math.abs(pct - 100) < EPSILON then
		return "100"
	end
	if pct < 1 then
		local exponent = math.floor(math.log10(pct))
		local decimals = 1 - exponent
		local text = fixed(pct, decimals)
		local rounded = tonumber(text) :: number
		if rounded >= 1 then
			return fixed(pct, 1) -- 0.996 rounds up into the >= 1% range: "1.0"
		end
		if rounded >= 10 ^ (exponent + 1) then
			return fixed(pct, decimals - 1) -- 0.0996 -> "0.10", not "0.100"
		end
		return text
	end
	return fixed(pct, 1)
end

-- "0.62%", "57.7%", "100%".
function OddsFormat.formatPercent(p: number): string
	return percentText(p) .. "%"
end

-- The number the player sees for p, in percent (formatPercent parsed back).
function OddsFormat.displayedPercent(p: number): number
	return tonumber(percentText(p)) :: number
end

-- X in "1 in X", rounded to the nearest whole number. nil for p <= 0.
function OddsFormat.oneIn(p: number): number?
	if p <= 0 then
		return nil
	end
	return math.max(1, math.floor(1 / p + 0.5))
end

-- 1234567 -> "1,234,567".
function OddsFormat.groupThousands(n: number): string
	local text = tostring(math.floor(n))
	local sign = ""
	if string.sub(text, 1, 1) == "-" then
		sign = "-"
		text = string.sub(text, 2)
	end
	local out = text
	while true do
		local replaced, count = string.gsub(out, "^(%d+)(%d%d%d)", "%1,%2")
		out = replaced
		if count == 0 then
			break
		end
	end
	return sign .. out
end

-- "1 in 161", or nil when p is above ONE_IN_MAX_P (or zero).
function OddsFormat.formatOneIn(p: number): string?
	local x = OddsFormat.oneIn(p)
	if x == nil or p > OddsFormat.ONE_IN_MAX_P then
		return nil
	end
	return "1 in " .. OddsFormat.groupThousands(x)
end

-- "Mythic 0.62% (1 in 161)" / "Common 57.7%".
function OddsFormat.formatRow(rarity: string, p: number): string
	local row = rarity .. " " .. OddsFormat.formatPercent(p)
	local oneIn = OddsFormat.formatOneIn(p)
	return if oneIn then row .. " (" .. oneIn .. ")" else row
end

-- Chance of one specific card when a rarity of chance p has n equally likely cards.
function OddsFormat.perCard(p: number, n: number): number
	return if n > 0 then p / n else 0
end

-- "each of these 5 cards 0.12%" / "this 1 card 0.62%"; "" when n <= 0.
function OddsFormat.formatEachCard(p: number, n: number): string
	if n <= 0 then
		return ""
	end
	local each = OddsFormat.formatPercent(OddsFormat.perCard(p, n))
	if n == 1 then
		return "this 1 card " .. each
	end
	return string.format("each of these %d cards %s", n, each)
end

-- "Mythic 0.62%: each of these 5 cards 0.12%" (n = 1: "Mythic 0.62%: this 1 card 0.62%").
function OddsFormat.formatRarityLine(rarity: string, p: number, n: number): string
	local head = rarity .. " " .. OddsFormat.formatPercent(p)
	return if n > 0 then head .. ": " .. OddsFormat.formatEachCard(p, n) else head
end

-- Sum of the displayed percentages (rarity level).
function OddsFormat.displayedTotal(ps: { number }): number
	local total = 0
	for _, p in ps do
		total += OddsFormat.displayedPercent(p)
	end
	return total
end

-- True if the panel must show ROUNDING_NOTICE: the displayed rarity percentages do not add up to exactly 100,
-- or (when cardCounts is given, same order as ps) the displayed per-card percentages x card counts do not.
function OddsFormat.needsRoundingNotice(ps: { number }, cardCounts: { number }?): boolean
	if math.abs(OddsFormat.displayedTotal(ps) - 100) > 1e-6 then
		return true
	end
	if cardCounts then
		local total = 0
		for i, p in ps do
			local n = cardCounts[i] or 0
			if n > 0 then
				total += n * OddsFormat.displayedPercent(OddsFormat.perCard(p, n))
			else
				total += OddsFormat.displayedPercent(p)
			end
		end
		if math.abs(total - 100) > 1e-6 then
			return true
		end
	end
	return false
end

-- Luck -----------------------------------------------------------------------------------------------------------

-- product(mult) x (1 + sum(add)).
function OddsFormat.luckTotal(sources: { LuckSource }): number
	local mult, add = 1, 0
	for _, source in sources do
		if source.kind == "mult" then
			mult *= source.value
		else
			add += source.value
		end
	end
	return mult * (1 + add)
end

-- Up to `decimals` decimals, trailing zeros dropped: 1.20 -> "1.2", 3 -> "3", 2.345 -> "2.35".
local function trimmed(value: number, decimals: number): string
	local text = fixed(value, decimals)
	if string.find(text, "%.") then
		text = string.gsub(text, "0+$", "")
		text = string.gsub(text, "%.$", "")
	end
	return text
end

-- "x1.2", "x1.5", "x2.34".
function OddsFormat.formatMultiplier(value: number): string
	return "x" .. trimmed(value, 2)
end

-- Additive bonus as a percentage: 0.3 -> "+30%", 0.125 -> "+12.5%", -0.1 -> "-10%".
function OddsFormat.formatBonus(value: number): string
	local text = trimmed(value * 100, 1)
	return (if value < 0 then "" else "+") .. text .. "%"
end

-- Source id -> label: "rebirth" -> "Rebirth", "LuckPass" -> "Luck Pass", "extra_luck" -> "Extra Luck".
function OddsFormat.sourceLabel(source: string): string
	local spaced = string.gsub(source, "[_%-]+", " ")
	spaced = string.gsub(spaced, "(%l)(%u)", "%1 %2")
	spaced = string.gsub(spaced, "%f[%w]%l", string.upper) -- capitalise the first letter of each word
	return spaced
end

-- "Tier x1.2", "Rebirth +30%".
function OddsFormat.formatSource(source: LuckSource): string
	local value = if source.kind == "mult"
		then OddsFormat.formatMultiplier(source.value)
		else OddsFormat.formatBonus(source.value)
	return OddsFormat.sourceLabel(source.source) .. " " .. value
end

-- One line per source, then "Total x2.34".
function OddsFormat.formatBreakdown(sources: { LuckSource }): { string }
	local lines: { string } = {}
	for _, source in sources do
		table.insert(lines, OddsFormat.formatSource(source))
	end
	table.insert(lines, "Total " .. OddsFormat.formatMultiplier(OddsFormat.luckTotal(sources)))
	return lines
end

-- Luck for a tier that is not the selected one (shop): luck = tierLuckPower x (selectedLuck / selectedLuckPower).
-- Assumes every other source is tier-independent (true for all Sprint 1 sources: rebirth, weather, passes).
function OddsFormat.scaleLuck(tierLuckPower: number, selectedLuckPower: number, selectedLuck: number): number
	if selectedLuckPower <= 0 then
		return tierLuckPower
	end
	return tierLuckPower * selectedLuck / selectedLuckPower
end

-- Breakdown for a tier that is not the selected one: a copy of `sources` whose tier entry (kind "mult", source id
-- containing "tier", any case) carries `tierLuckPower`. The second result is false when no tier entry was found
-- (the copy is then unchanged).
function OddsFormat.retargetTier(sources: { LuckSource }, tierLuckPower: number): ({ LuckSource }, boolean)
	local out: { LuckSource } = {}
	local found = false
	for _, source in sources do
		if not found and source.kind == "mult" and string.find(string.lower(source.source), "tier", 1, true) then
			found = true
			table.insert(out, { source = source.source, kind = source.kind, value = tierLuckPower })
		else
			table.insert(out, source)
		end
	end
	return out, found
end

-- Validates a decoded `LuckBreakdown` value. Returns nil if it is not an array of well-formed sources.
function OddsFormat.parseSources(decoded: any): { LuckSource }?
	if type(decoded) ~= "table" then
		return nil
	end
	local sources: { LuckSource } = {}
	for i, entry in decoded do
		if type(i) ~= "number" or type(entry) ~= "table" then
			return nil
		end
		local source, kind, value = entry.source, entry.kind, entry.value
		if type(source) ~= "string" or (kind ~= "add" and kind ~= "mult") or type(value) ~= "number" then
			return nil
		end
		if value ~= value then
			return nil -- NaN
		end
		table.insert(sources, { source = source, kind = kind, value = value })
	end
	return sources
end

-- Pass purchase prompt -------------------------------------------------------------------------------------------

-- Top `count` rows by rank, highest first.
local function topRanks(odds: { Odds }, count: number): { Odds }
	local sorted = table.clone(odds)
	table.sort(sorted, function(a: Odds, b: Odds): boolean
		return a.rank > b.rank
	end)
	local out = {}
	for i = 1, math.min(count, #sorted) do
		out[i] = sorted[i]
	end
	return out
end

-- Overall chance per roll of each rarity of the rolled tier (`landing[1]`, own tier first as in Tiers.landing): the
-- sum of landing chance x rarity chance over every tier the roll can land on. Rows keep the rolled tier's rank order.
-- Rarities only a lower tier has are left out, so the rows need not sum to 1.
function OddsFormat.overallOdds(
	landing: { { tier: TierLike, p: number } },
	luck: number,
	currentOdds: CurrentOdds
): { Odds }
	local total: { [string]: number } = {}
	for _, entry in landing do
		for _, row in currentOdds(entry.tier, luck) do
			total[row.rarity] = (total[row.rarity] or 0) + entry.p * row.p
		end
	end
	local out: { Odds } = {}
	for i, row in currentOdds(landing[1].tier, luck) do
		out[i] = { rarity = row.rarity, rank = row.rank, p = total[row.rarity] }
	end
	return out
end

-- "Your luck: xA now -> xB with it" plus the top two rarities' odds before and after the pass.
-- `currentOdds` is RollMath.currentOdds (a parameter so this stays testable without Roblox).
function OddsFormat.passPrompt(
	sources: { LuckSource },
	pass: { kind: "add" | "mult", value: number },
	tier: TierLike,
	currentOdds: CurrentOdds
): PassPrompt
	local luckBefore = OddsFormat.luckTotal(sources)
	local withPass = table.clone(sources)
	table.insert(withPass, { source = "pass", kind = pass.kind, value = pass.value })
	local luckAfter = OddsFormat.luckTotal(withPass)

	local before = currentOdds(tier, luckBefore)
	local afterByRarity: { [string]: number } = {}
	for _, row in currentOdds(tier, luckAfter) do
		afterByRarity[row.rarity] = row.p
	end

	local luckLine = string.format(
		"Your luck: %s now -> %s with it",
		OddsFormat.formatMultiplier(luckBefore),
		OddsFormat.formatMultiplier(luckAfter)
	)
	local rarityLines = {}
	for _, row in topRanks(before, 2) do
		local after = afterByRarity[row.rarity] or 0
		table.insert(
			rarityLines,
			string.format("%s %s -> %s", row.rarity, OddsFormat.formatPercent(row.p), OddsFormat.formatPercent(after))
		)
	end
	local lines = { luckLine }
	for _, line in rarityLines do
		table.insert(lines, line)
	end
	return {
		luckBefore = luckBefore,
		luckAfter = luckAfter,
		luckLine = luckLine,
		rarityLines = rarityLines,
		lines = lines,
	}
end

return OddsFormat
