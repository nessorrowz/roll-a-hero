--!strict
-- Read-only lookup tables over the generated character list, built once at require time.
--   pools[tierId][rarity] = sorted list of character ids that roll at that rarity in that tier
--   ranks[tierId][rarity] = per-tier rank 0..5 (from Tiers.rarities)
--   byId[charId]          = the character record
-- RULE: anything player-facing uses publicName (displayName or id), NEVER workingName.

local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Characters = require(Shared.Config.Generated.Characters)
local Tiers = require(Shared.Config.Tiers)

export type Character = Characters.Character
export type TierStats = Characters.TierStats

local CardCatalog = {}

CardCatalog.byId = {} :: { [string]: Character }
CardCatalog.pools = {} :: { [string]: { [string]: { string } } }
CardCatalog.ranks = {} :: { [string]: { [string]: number } }

-- Empty pool + rank table for every tier rarity, so the assert below catches gaps.
for _, tier in Tiers.list do
	local pools: { [string]: { string } } = {}
	local ranks: { [string]: number } = {}
	for index, rarity in tier.rarities do
		pools[rarity] = {}
		ranks[rarity] = index - 1
	end
	CardCatalog.pools[tier.id] = pools
	CardCatalog.ranks[tier.id] = ranks
end

for _, character in Characters do
	assert(CardCatalog.byId[character.id] == nil, "CardCatalog: duplicate character id " .. character.id)
	CardCatalog.byId[character.id] = character
	for tierId, stats in character.tiers do
		local pools = CardCatalog.pools[tierId]
		assert(pools, string.format("CardCatalog: %s has stats for unknown tier %s", character.id, tierId))
		local pool = pools[stats.rarity]
		assert(
			pool,
			string.format(
				"CardCatalog: %s is %s in %s, which that tier never rolls",
				character.id,
				stats.rarity,
				tierId
			)
		)
		table.insert(pool, character.id)
	end
end

-- Every rarity a tier can roll must have at least one character, or a roll could land on an empty pool.
for _, tier in Tiers.list do
	for _, rarity in tier.rarities do
		local pool = CardCatalog.pools[tier.id][rarity]
		assert(#pool > 0, string.format("CardCatalog: tier %s has no %s characters", tier.id, rarity))
		-- Sorted so pools do not depend on the order of the generated file.
		table.sort(pool)
		table.freeze(pool)
	end
end

-- Character ids that roll at `rarity` in `tierId` (empty table if none / unknown).
local EMPTY: { string } = table.freeze({})
function CardCatalog.pool(tierId: string, rarity: string): { string }
	local pools = CardCatalog.pools[tierId]
	return if pools then pools[rarity] or EMPTY else EMPTY
end

-- Per-tier rank 0..5 of a rarity, or nil if that tier never rolls it.
function CardCatalog.rank(tierId: string, rarity: string): number?
	local ranks = CardCatalog.ranks[tierId]
	return if ranks then ranks[rarity] else nil
end

-- Stats of a character in a tier, or nil if either is unknown.
function CardCatalog.stats(charId: string, tierId: string): TierStats?
	local character = CardCatalog.byId[charId]
	return if character then character.tiers[tierId] else nil
end

-- Name shown to players. Falls back to the id until art/design fills displayName; never workingName.
function CardCatalog.publicName(charId: string): string
	local character = CardCatalog.byId[charId]
	return if character then character.displayName or character.id else charId
end

return CardCatalog
