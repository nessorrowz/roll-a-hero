--!strict
-- Roll tiers (sheet: ROLL SHOP). A tier's roll only gives that tier's cards.
-- `rarities[rank + 1]` is the rarity at per-tier rank 0..5 (rank 5 = top rarity of the tier).
--
-- TODO(base weights): the sheet only lists odds at each stage's AVERAGE luck, not at Luck = 1.
-- These are used as base weights until Binar/Andra add a Luck = 1 column.
-- TODO(sheet typo?): Coal Legendary 4.9% is higher than Coal Epic 3.7% and Bronze Legendary 3.4%;
-- the luck formula cannot produce that. Kept as-is until confirmed.

export type Tier = {
	id: string,
	order: number,
	luckPower: number,
	price: number, -- coins; 0 = free / unlocked by default
	rollInterval: number, -- seconds between auto-rolls before perks
	rarities: { string }, -- 6 entries, rank 0..5
	baseWeights: { number }, -- 6 entries, percent, same order as rarities
}

local LOW = { "Common", "Uncommon", "Rare", "Epic", "Legendary", "Mythic" }
local SILVER = { "Uncommon", "Rare", "Epic", "Legendary", "Mythic", "Celestial" }
local PLAT = { "Rare", "Epic", "Legendary", "Mythic", "Celestial", "Cosmic" }
local DIA = { "Epic", "Legendary", "Mythic", "Celestial", "Cosmic", "Exotic" }

local list: { Tier } = {
	{
		id = "Coal",
		order = 1,
		luckPower = 1.0,
		price = 0,
		rollInterval = 2.9,
		rarities = LOW,
		baseWeights = { 56.1, 25.2, 9.6, 3.7, 4.9, 0.56 },
	},
	{
		id = "Bronze",
		order = 2,
		luckPower = 1.1,
		price = 244_000,
		rollInterval = 2.6,
		rarities = LOW,
		baseWeights = { 54.0, 26.6, 11.0, 4.6, 3.4, 0.43 },
	},
	{
		id = "Silver",
		order = 3,
		luckPower = 1.2,
		price = 1_720_000,
		rollInterval = 2.4,
		rarities = SILVER,
		baseWeights = { 52.0, 27.8, 12.5, 5.7, 1.8, 0.25 },
	},
	{
		id = "Gold",
		order = 4,
		luckPower = 1.3,
		price = 24_100_000,
		rollInterval = 2.1,
		rarities = SILVER,
		baseWeights = { 49.6, 28.6, 13.9, 6.8, 0.93, 0.14 },
	},
	{
		id = "Platinum",
		order = 5,
		luckPower = 1.4,
		price = 139_000_000,
		rollInterval = 1.8,
		rarities = PLAT,
		baseWeights = { 47.1, 29.1, 15.2, 8.0, 0.58, 0.09 },
	},
	{
		id = "Emerald",
		order = 6,
		luckPower = 1.5,
		price = 1_120_000_000,
		rollInterval = 1.6,
		rarities = PLAT,
		baseWeights = { 44.6, 29.4, 16.4, 9.2, 0.36, 0.06 },
	},
	{
		id = "Diamond",
		order = 7,
		luckPower = 1.6,
		price = 5_290_000_000,
		rollInterval = 1.3,
		rarities = DIA,
		baseWeights = { 42.2, 29.6, 17.5, 10.4, 0.22, 0.04 },
	},
	{
		id = "Obsidian",
		order = 8,
		luckPower = 1.8,
		price = 34_400_000_000,
		rollInterval = 1.1,
		rarities = DIA,
		baseWeights = { 39.1, 29.6, 18.9, 12.2, 0.14, 0.03 },
	},
}

local byId: { [string]: Tier } = {}
for _, tier in list do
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
