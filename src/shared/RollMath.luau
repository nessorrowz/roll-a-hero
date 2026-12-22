--!strict
-- Pure roll and economy math. No requires, no randomness, no Roblox APIs:
-- the server and the client (odds display) use the same functions, and
-- tests/*.spec.luau load this file with the plain `luau` CLI.

local RollMath = {}

-- Default exponent of currentOdds. Must equal Config/Game.LUCK_EXPONENT (tests/Odds.spec.luau checks it);
-- repeated here so RollMath stays require-free and callers may omit the exponent.
RollMath.LUCK_EXPONENT = 0.4

export type LuckKind = "add" | "mult"
-- One luck source, as published in the `LuckBreakdown` Player attribute.
-- "add": earned fraction (0.25 = +25%): rebirth, skill, relic, weather, potion.
-- "mult": factor: tier roll power, paid passes, Robux luck boost, chain luck.
export type LuckSource = { source: string, kind: LuckKind, value: number }

-- THE luck formula: product of every "mult" value x (1 + sum of every "add" value).
-- Paid luck multiplies, earned luck adds:
--   luck = tierPower x (1 + rebirth + skill + relic + weather + potion) x LuckPass x ExtraLuck x VIP x boost x chain
function RollMath.composeLuck(sources: { LuckSource }): number
	local mult, add = 1, 0
	for _, entry in sources do
		if entry.kind == "mult" then
			mult *= entry.value
		else
			add += entry.value
		end
	end
	return mult * (1 + add)
end

-- Shorthand for composeLuck with one "mult" (luckPower), "add" bonuses and an optional chain "mult".
function RollMath.luck(luckPower: number, bonuses: { number }, chain: number?): number
	local sources: { LuckSource } = {
		{ source = "tier", kind = "mult", value = luckPower },
		{ source = "chain", kind = "mult", value = chain or 1 },
	}
	for i, bonus in bonuses do
		table.insert(sources, { source = "bonus" .. i, kind = "add", value = bonus })
	end
	return RollMath.composeLuck(sources)
end

-- w_i x luck^(exponent x rank_i), renormalised. rank_i = i - 1 (0-based).
-- Low-level helper behind currentOdds; rolls and odds displays should call currentOdds.
function RollMath.probabilities(baseWeights: { number }, luck: number, exponent: number): { number }
	local weights = table.create(#baseWeights, 0)
	local total = 0
	for i, weight in baseWeights do
		local w = weight * luck ^ (exponent * (i - 1))
		weights[i] = w
		total += w
	end
	assert(total > 0, "RollMath.probabilities: weights sum to zero")
	for i, w in weights do
		weights[i] = w / total
	end
	return weights
end

export type OddsEntry = { rarity: string, rank: number, p: number }

-- THE odds function: the roll (RollService) and every odds display call this, nothing else.
-- w_i = baseWeight_i x luck^(exponent x rank_i), renormalised; rank 0..5 within the tier.
-- Entries come in rank order (index = rank + 1), p in 0..1, summing to 1.
-- `exponent` defaults to RollMath.LUCK_EXPONENT (= Game.LUCK_EXPONENT).
function RollMath.currentOdds(
	tier: { rarities: { string }, baseWeights: { number } },
	luck: number,
	exponent: number?
): { OddsEntry }
	assert(#tier.rarities == #tier.baseWeights, "RollMath.currentOdds: rarities and baseWeights differ in length")
	local probs = RollMath.probabilities(tier.baseWeights, luck, exponent or RollMath.LUCK_EXPONENT)
	local odds: { OddsEntry } = table.create(#probs)
	for i, p in probs do
		odds[i] = { rarity = tier.rarities[i], rank = i - 1, p = p }
	end
	return odds
end

-- Tier landing (a Roll lands on its own tier or a lower one): entry of `entries` (own tier first, p summing to 1)
-- picked by u in [0, 1); `chance(entry)` = its landing chance. Rounding leftovers fall to the last (lowest) entry.
-- Config/Tiers.pickLanding calls this.
function RollMath.pickLanding<T>(entries: { T }, u: number, chance: (T) -> number): T
	assert(#entries > 0, "RollMath.pickLanding: no entries")
	local acc = 0
	for _, entry in entries do
		acc += chance(entry)
		if u < acc then
			return entry
		end
	end
	return entries[#entries]
end

-- Entry of currentOdds output picked by u in [0, 1). Same walk and fallback as pick().
function RollMath.pickOdds(odds: { OddsEntry }, u: number): OddsEntry
	local acc = 0
	for _, entry in odds do
		acc += entry.p
		if u < acc then
			return entry
		end
	end
	return odds[#odds]
end

-- Index picked by u in [0, 1). Falls back to the last index if rounding leaves u above the sum.
function RollMath.pick(probs: { number }, u: number): number
	local acc = 0
	for i, p in probs do
		acc += p
		if u < acc then
			return i
		end
	end
	return #probs
end

-- Mutation chance for a card of per-tier rank (0-based). rankMult[rank + 1].
-- `top` (optional) replaces the result at the top rank (the last multiplier): Doomsday's sheet gives its own
-- top-rarity chance (EXCLUSIVE DOOMSDAY chanceTop) instead of base x the last multiplier.
function RollMath.mutationChance(base: number, rank: number, rankMult: { number }, top: number?): number
	if top ~= nil and rank >= #rankMult - 1 then
		return top
	end
	return base * (rankMult[rank + 1] or rankMult[#rankMult])
end

export type GradeWeight = { weight: number, luckBoosted: boolean }

-- Weights of luck-boosted grades (B and above) x (1 + perLevel x level), renormalised.
function RollMath.gradeProbabilities(grades: { GradeWeight }, gradeLuckLevel: number, perLevel: number): { number }
	local weights = table.create(#grades, 0)
	local total = 0
	local boost = 1 + perLevel * gradeLuckLevel
	for i, grade in grades do
		local w = if grade.luckBoosted then grade.weight * boost else grade.weight
		weights[i] = w
		total += w
	end
	for i, w in weights do
		weights[i] = w / total
	end
	return weights
end

-- floor(min(elapsed, cap) x baseIncome x rate); gaps shorter than `min` pay nothing.
function RollMath.offlineEarnings(elapsed: number, baseIncome: number, rate: number, cap: number, min: number): number
	if elapsed < min then
		return 0
	end
	return math.floor(math.min(elapsed, cap) * baseIncome * rate)
end

-- Card level income multiplier: 1 + 9 x (level - 1) / 99 (x10 at level 100).
function RollMath.levelMultiplier(level: number): number
	return 1 + 9 * (level - 1) / 99
end

-- Upgrade cost from level L to L + 1: base money x 90 x 1.06^(L - 1) x tier factor (sheet: CARD UPGRADES).
function RollMath.upgradeCost(baseMoney: number, level: number, tierFactor: number): number
	return math.floor(baseMoney * 90 * 1.06 ^ (level - 1) * tierFactor)
end

-- Income per second of one placed card (before player-wide multipliers).
function RollMath.cardIncome(money: number, level: number, gradeMult: number, mutationMult: number): number
	return money * RollMath.levelMultiplier(level) * gradeMult * mutationMult
end

-- Auto-roll interval (a player stat, not a tier stat): max(floor, base - reduction) / speedMult.
-- RollService passes Game.ROLL_INTERVAL_BASE (3.0), Roll Speed level x Game.ROLL_INTERVAL_STEP (0.1),
-- the pass speed-up and Game.ROLL_INTERVAL_MIN (1.0): the floor applies to the skill, passes divide after it.
function RollMath.rollInterval(base: number, reduction: number, speedMult: number, floor: number): number
	return math.max(floor, base - reduction) / speedMult
end

-- The roll clock: ONE budget of banked seconds per player that both auto-roll and the manual Roll button spend,
-- so auto, manual or both together never exceed one roll per interval (each roll x the rollsPerTick perk).
-- bankRollTime adds dt and caps the bank at `capIntervals` intervals (a lag spike cannot burst many rolls).
function RollMath.bankRollTime(bank: number, dt: number, interval: number, capIntervals: number): number
	if bank ~= bank then
		bank = 0
	end
	return math.min(bank + math.max(0, dt), interval * capIntervals)
end

-- Auto-roll: takes every full interval from the bank. Returns how many rolls are due and the bank left.
function RollMath.takeAutoRolls(bank: number, interval: number): (number, number)
	if not (interval > 0) then
		return 0, bank
	end
	local count = 0
	while bank >= interval do
		bank -= interval
		count += 1
	end
	return count, bank
end

-- Manual roll: allowed once the bank holds (1 - slack) of an interval; it costs a full interval, so the bank can
-- dip to -slack x interval. That debt is paid back before the next roll, so the slack (network jitter on a tap
-- timed to the client's countdown) never adds throughput. Returns whether the roll happens and the bank left.
function RollMath.takeManualRoll(bank: number, interval: number, slack: number): (boolean, number)
	if not (interval > 0) or bank < interval * (1 - slack) then
		return false, bank
	end
	return true, bank - interval
end

return RollMath
