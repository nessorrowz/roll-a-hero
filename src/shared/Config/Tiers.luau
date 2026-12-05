--!strict
-- Roll tiers (sheet: ROLL SHOP, exported to Generated/RollShop.luau). A tier's roll only gives that tier's cards.
-- `rarities[rank + 1]` is the rarity at per-tier rank 0..5 (rank 5 = top rarity of the tier).
-- Thin wrapper: every number comes from the generated table. Change the sheet and re-run
-- tools/export_balancing.py; never edit numbers here.
--
-- TODO(base weights): the sheet lists odds at each stage's AVERAGE luck, not at Luck = 1. Until the ROLL SHOP odds
-- table gets an "Assumed luck" column (the export then back-solves Luck-1 weights), the odds are the base weights.
-- `rollInterval` is the sheet's stage-average interval (used for sellSeconds), not necessarily the roll loop's.

local RollShop = require(script.Parent.Generated.RollShop)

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

local Tiers = {
	list = list,
	byId = byId,
	TOP_RANK = 5,
}

-- rank (0..5) of a rarity inside a tier, or nil if that tier never rolls it
function Tiers.rankOf(tierId: string, rarity: string): number?
	local tier = byId[tierId]
	if not tier then
		return nil
	end
	local index = table.find(tier.rarities, rarity)
	return if index then index - 1 else nil
end

return Tiers
