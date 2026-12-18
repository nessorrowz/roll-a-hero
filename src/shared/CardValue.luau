--!strict
-- The ONE place a card's own income and sell price are computed. The server (income loop, selling, plot stands)
-- and the client (inventory sell values, stand labels) both call it, so what a card shows is what it pays.
--
--   income = tier money x level mult x grade mult x mutation money   (no player-wide boosts)
--   sell   = Economy.sellPrice(income, tier) = max(1, floor(income x sellSeconds[tier]))
--
-- A card's price is the same whoever owns it. Villain / LIMITED / unknown cards have no stats here: income 0 and
-- not sellable.

local Config = script.Parent:WaitForChild("Config")
local Characters = require(Config:WaitForChild("Generated"):WaitForChild("Characters"))
local Economy = require(Config:WaitForChild("Economy"))
local Game = require(Config:WaitForChild("Game"))
local Grades = require(Config:WaitForChild("Grades"))
local Weather = require(Config:WaitForChild("Weather"))
local RollMath = require(script.Parent:WaitForChild("RollMath"))

local byId: { [string]: Characters.Character } = {}
for _, character in Characters do
	byId[character.id] = character
end

local CardValue = {}

-- Stats of a hero card in a tier, or nil (unknown id, villain, LIMITED, or a tier it does not roll in).
function CardValue.stats(charId: string, tierId: string): Characters.TierStats?
	local character = byId[charId]
	return if character then character.tiers[tierId] else nil
end

-- Money/s of one card. 0 if the card has no hero stats.
function CardValue.income(charId: string, tierId: string, mutation: string, grade: string, level: number): number
	local stats = CardValue.stats(charId, tierId)
	if not stats then
		return 0
	end
	local gradeRow = Grades.byId[grade]
	local mutationRow = Weather.mutations[mutation]
	return RollMath.cardIncome(
		stats.money,
		math.clamp(level, 1, Game.MAX_CARD_LEVEL),
		if gradeRow then gradeRow.income else Grades.UNGRADED_INCOME,
		if mutationRow then mutationRow.money else 1
	)
end

-- Only hero cards with stats can be sold (villain and LIMITED cards are trade-only).
function CardValue.sellable(charId: string, tierId: string): boolean
	return CardValue.stats(charId, tierId) ~= nil
end

-- Coins for selling one card. 0 = not sellable.
function CardValue.sellPrice(charId: string, tierId: string, mutation: string, grade: string, level: number): number
	if not CardValue.sellable(charId, tierId) then
		return 0
	end
	return Economy.sellPrice(CardValue.income(charId, tierId, mutation, grade, level), tierId)
end

-- Player-facing name: displayName, or "Hero h014" until art/design fills it. Never a sheet name.
function CardValue.displayName(charId: string): string
	local character = byId[charId]
	if character and character.displayName then
		return character.displayName
	end
	return "Hero " .. charId
end

return CardValue
