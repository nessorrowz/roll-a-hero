--!strict
-- Villain card stars and money (CMB-02). Pure and require-free so the plain luau CLI can test it; VillainValue
-- passes in the Generated/Villains numbers.
--
--   * One card per villain. Every dropped copy counts; stars = the highest row of `stars` whose `copies` is reached
--     (sheet: 1, 2, 4, 7, 11 copies for 1..5 stars).
--   * Copies past max stars are not kept: each one becomes duplicateRerollsPerTower x tower grade rerolls.
--   * Money/s = moneyMultiplier x referenceMoney[owner's highest roll tier] x moneyBonus[stars], so the same card
--     earns more for a player with a higher tier.

local VillainMath = {}

export type Star = { stars: number, copies: number, moneyBonus: number }

-- The star row reached with `copies` copies, or nil for 0 copies.
local function rowFor(copies: number, stars: { Star }): Star?
	local best: Star? = nil
	for _, row in stars do
		if copies >= row.copies and (best == nil or row.stars > best.stars) then
			best = row
		end
	end
	return best
end

-- Stars of a villain card with `copies` copies (0 = not owned).
function VillainMath.starsFor(copies: number, stars: { Star }): number
	local row = rowFor(copies, stars)
	return if row then row.stars else 0
end

-- Money bonus at `copies` copies (0 = not owned).
function VillainMath.moneyBonus(copies: number, stars: { Star }): number
	local row = rowFor(copies, stars)
	return if row then row.moneyBonus else 0
end

-- Copies needed for `maxStars` (the most copies a player keeps).
function VillainMath.maxCopies(stars: { Star }, maxStars: number): number
	local most = 0
	for _, row in stars do
		if row.stars <= maxStars then
			most = math.max(most, row.copies)
		end
	end
	return most
end

-- One more copy dropped. Returns the copies to keep and the grade rerolls granted instead (copies at max stars).
function VillainMath.addCopy(
	copies: number,
	stars: { Star },
	maxStars: number,
	rerollsPerTower: number,
	tower: number
): (number, number)
	local cap = VillainMath.maxCopies(stars, maxStars)
	local current = math.clamp(math.floor(copies), 0, cap)
	if current >= cap then
		return cap, rerollsPerTower * tower
	end
	return current + 1, 0
end

-- Money/s of a villain card: multiplier x the owner's reference money x the star bonus.
function VillainMath.income(moneyMultiplier: number, referenceMoney: number, moneyBonus: number): number
	return moneyMultiplier * referenceMoney * moneyBonus
end

return VillainMath
