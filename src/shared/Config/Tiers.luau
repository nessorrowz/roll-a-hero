--!strict
-- Roll tiers (sheet: ROLL SHOP, exported to Generated/RollShop.luau). A tier's Roll gives cards of that tier or
-- any tier below it (PRD: "a higher roll can land on its own tier or lower"). Each pull first lands on a tier
-- (Tiers.landing, sheet: PACING tab), then rolls a rarity with THAT tier's odds at the player's luck.
-- `rarities[rank + 1]` is the rarity at per-tier rank 0..5 (rank 5 = top rarity of the tier).
-- Thin wrapper: every number comes from the generated table. Change the sheet and re-run
-- tools/export_balancing.py; never edit numbers here.
--
-- Base weights are Luck-1 weights back-solved by the export from the sheet's odds and its "Assumed luck" column
-- (the luck each stage's odds were calculated at), so at that luck the game reproduces the sheet's odds exactly.
-- `rollInterval` is the sheet's stage-average interval (used for sellSeconds), not necessarily the roll loop's.

local RollShop = require(script.Parent.Generated.RollShop)
local RollMath = require(script.Parent.Parent.RollMath)

export type Tier = {
	id: string,
	order: number,
	luckPower: number,
	price: number, -- coins; 0 = free / unlocked by default
	rollInterval: number, -- sheet stage-average seconds (sell formula only); the roll loop uses RollService.Interval
	rarities: { string }, -- 6 entries, rank 0..5
	baseWeights: { number }, -- 6 entries, percent, same order as rarities
}

local list: { Tier } = {}
local byId: { [string]: Tier } = {}
for _, row in RollShop.tiers do
	assert(#row.rarities == 6 and #row.baseWeights == 6, "Tiers: every tier needs 6 rarities and 6 weights")
	local tier: Tier = {
		id = row.id,
		order = row.order,
		luckPower = row.luckPower,
		price = row.price,
		rollInterval = row.rollInterval,
		rarities = row.rarities,
		baseWeights = row.baseWeights,
	}
	table.insert(list, tier)
	byId[tier.id] = tier
end

export type Landing = { tier: Tier, p: number }

-- landingByRoll[rollTierId] = the tiers a pull can land on, own tier first then down, p summing to 1.
local landingByRoll: { [string]: { Landing } } = {}
for _, rollTier in list do
	local row = RollShop.tierLanding[rollTier.id]
	assert(row, `Tiers: no tier landing row for {rollTier.id}`)
	local entries: { Landing } = {}
	local total = 0
	for landId, p in row do
		local land = byId[landId]
		assert(land and land.order <= rollTier.order, `Tiers: {rollTier.id} Roll cannot land on {landId}`)
		table.insert(entries, { tier = land, p = p })
		total += p
	end
	assert(math.abs(total - 1) < 1e-6, `Tiers: {rollTier.id} landing chances sum to {total}`)
	table.sort(entries, function(a, b)
		return a.tier.order > b.tier.order
	end)
	landingByRoll[rollTier.id] = entries
end

local Tiers = {
	list = list,
	byId = byId,
	TOP_RANK = 5,
}

-- Where a pull from `rollTierId`'s Roll can land: { {tier, p} }, own tier first, then each lower tier.
function Tiers.landing(rollTierId: string): { Landing }
	local entries = landingByRoll[rollTierId]
	assert(entries, `Tiers.landing: unknown tier {rollTierId}`)
	return entries
end

-- Landing entry picked by u in [0, 1): own tier first, rounding leftovers fall to the lowest tier (RollMath).
function Tiers.pickLanding(rollTierId: string, u: number): Landing
	return RollMath.pickLanding(Tiers.landing(rollTierId), u, function(entry: Landing): number
		return entry.p
	end)
end

return Tiers
