--!strict
-- Pure roll and economy math. No requires, no randomness, no Roblox APIs:
-- the server and the client (odds display) use the same functions, and
-- tests/RollMath.spec.luau loads this file with the plain `luau` CLI.

local RollMath = {}

-- Luck = luckPower x (1 + sum(bonuses)) x chain.
-- Bonuses are additive fractions (0.25 = +25%): skill, rebirth, weather, relic, potion/ad/product boosts, passes.
-- Chain luck (2x..32x) multiplies a single roll.
function RollMath.luck(luckPower: number, bonuses: { number }, chain: number?): number
	local sum = 0
	for _, bonus in bonuses do
		sum += bonus
	end
	return luckPower * (1 + sum) * (chain or 1)
end

-- w_i x luck^(exponent x rank_i), renormalised. rank_i = i - 1 (0-based).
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
function RollMath.mutationChance(base: number, rank: number, rankMult: { number }): number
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

-- Auto-roll interval after Roll Speed skill (seconds off) and speed passes (divisor), floored.
function RollMath.rollInterval(base: number, reduction: number, speedMult: number, floor: number): number
	return math.max(floor, (base - reduction) / speedMult)
end

return RollMath
