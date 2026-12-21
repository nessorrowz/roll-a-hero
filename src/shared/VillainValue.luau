--!strict
-- Villain cards (CMB-02): the one place their stars, money and name are worked out, for the server (income loop,
-- plot stands, drops) and the client (inventory) alike. Numbers from Generated/Villains, math in VillainMath.
--
-- A villain card is one unique card in the save's `cards` (c = villain id, t = VillainValue.TIER); its copies live
-- in `villains[id]`. Villain cards have no hero stats, so CardValue gives them income 0 and never sells them.

local Config = script.Parent:WaitForChild("Config")
local Villains = require(Config:WaitForChild("Generated"):WaitForChild("Villains"))
local Tiers = require(Config:WaitForChild("Tiers"))
local VillainMath = require(script.Parent:WaitForChild("VillainMath"))

local VillainValue = {}

-- Shape of a saved card (DataTemplate.Card; repeated here because shared code cannot require server modules).
export type SavedCard = { c: string, t: string, m: string, g: string, l: number, at: number }

-- Tier field of a villain card in the save (not a roll tier).
VillainValue.TIER = "Villain"

VillainValue.byId = {} :: { [string]: Villains.Villain }
for _, villain in Villains.villains do
	VillainValue.byId[villain.id] = villain
end

VillainValue.MAX_STARS = Villains.maxStars

function VillainValue.isVillain(id: string): boolean
	return VillainValue.byId[id] ~= nil
end

-- The player's highest unlocked roll tier id (Coal if none).
function VillainValue.highestTier(unlockedTiers: { [string]: boolean }): string
	local best = Tiers.list[1]
	for _, tier in Tiers.list do
		if unlockedTiers[tier.id] == true and tier.order > best.order then
			best = tier
		end
	end
	return best.id
end

function VillainValue.stars(copies: number): number
	return VillainMath.starsFor(copies, Villains.stars)
end

-- Money/s of villain `id` with `copies` copies for an owner whose highest tier is `highestTierId`.
function VillainValue.income(id: string, copies: number, highestTierId: string): number
	local villain = VillainValue.byId[id]
	local reference = Villains.referenceMoney[highestTierId]
	if not villain or not reference then
		return 0
	end
	return VillainMath.income(villain.moneyMultiplier, reference, VillainMath.moneyBonus(copies, Villains.stars))
end

-- Money/s of one card (0 unless it is a villain card) for the owner's save fields.
function VillainValue.cardIncome(
	id: string,
	villains: { [string]: number },
	unlockedTiers: { [string]: boolean }
): number
	if not VillainValue.isVillain(id) then
		return 0
	end
	return VillainValue.income(id, villains[id] or 0, VillainValue.highestTier(unlockedTiers))
end

-- Villain money/s of the cards on a plot (hero cards add 0 here; CardValue counts them).
function VillainValue.plotIncome(
	cards: { SavedCard },
	villains: { [string]: number },
	unlockedTiers: { [string]: boolean }
): number
	local total = 0
	for _, card in cards do
		total += VillainValue.cardIncome(card.c, villains, unlockedTiers)
	end
	return total
end

-- One more copy of villain `id`. Returns the copies to keep and the grade rerolls granted instead.
function VillainValue.addCopy(id: string, copies: number): (number, number)
	local villain = VillainValue.byId[id]
	assert(villain, "VillainValue.addCopy: unknown villain " .. id)
	return VillainMath.addCopy(
		copies,
		Villains.stars,
		Villains.maxStars,
		Villains.duplicateRerollsPerTower,
		villain.tower
	)
end

-- Player-facing name. The sheet's villain names are never exported; parody names come with art.
function VillainValue.displayName(id: string): string
	return "Villain " .. id
end

return VillainValue
