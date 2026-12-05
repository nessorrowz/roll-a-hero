--!strict
-- Studio check (brief section 5): 100,000 Coal rolls at luck 1 must land within ~0.3 percentage points
-- of the Coal base weights. Uses the same RollMath.currentOdds + pickOdds path as RollService, without player data.
-- Synced only by the dev project; prints results to the Output window.

local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Game = require(Shared.Config.Game)
local Tiers = require(Shared.Config.Tiers)
local RollMath = require(Shared.RollMath)

local ROLLS = 100_000
local TOLERANCE = 0.3 -- percentage points

local tier = Tiers.byId.Coal
local odds = RollMath.currentOdds(tier, 1, Game.LUCK_EXPONENT)
local rng = Random.new()

local counts = table.create(#odds, 0)
for _ = 1, ROLLS do
	local entry = RollMath.pickOdds(odds, rng:NextNumber())
	counts[entry.rank + 1] += 1
end

-- Base weights are percentages that may not sum to exactly 100, so compare against the normalised odds.
local allOk = true
print(string.format("[RollDistribution] %d %s rolls at luck 1", ROLLS, tier.id))
for i, rarity in tier.rarities do
	local expected = odds[i].p * 100
	local observed = counts[i] / ROLLS * 100
	local ok = math.abs(observed - expected) <= TOLERANCE
	allOk = allOk and ok
	print(
		string.format(
			"  %-10s base %6.2f%%  observed %6.2f%%  diff %+5.2f pp  %s",
			rarity,
			expected,
			observed,
			observed - expected,
			if ok then "OK" else "FAIL"
		)
	)
end
print("[RollDistribution] " .. (if allOk then "PASS" else "FAIL") .. string.format(" (tolerance %.1f pp)", TOLERANCE))
