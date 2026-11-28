--!strict
-- Game passes and developer products.
-- TODO: every id and perk size here is a PLACEHOLDER until the team creates them on the Creator Dashboard.
-- An id of 0 means "not created yet" and is skipped by PurchaseService.
-- Rule: grade rerolls are never sold for Robux. Rewarded-ad rewards are timed, non-random boosts.

export type GamePass = {
	id: number,
	key: string,
	-- perks (only the ones a pass sets matter)
	moneyMult: number?, -- multiplies income
	luckBonus: number?, -- additive luck bonus
	rollSpeedMult: number?, -- divides the roll interval
	rollsPerTick: number?, -- MultiRoll: cards per auto-roll
	extraSlots: number?,
	extraStorage: number?,
}

export type DevProduct = {
	id: number,
	key: string,
	kind: "Rolls" | "Boost",
	rolls: number?, -- kind = Rolls: instant rolls of the SELECTED tier (paid random item; odds = Luck attribute)
	boost: string?, -- kind = Boost: boost key in save.boosts
	amount: number?, -- boost size (additive)
	duration: number?, -- seconds
}

local gamePasses: { GamePass } = {
	{ id = 0, key = "VIP", moneyMult = 2 },
	{ id = 0, key = "LuckPass", luckBonus = 0.5 },
	{ id = 0, key = "FastRolls", rollSpeedMult = 1.5 },
	{ id = 0, key = "MultiRoll", rollsPerTick = 3 },
	{ id = 0, key = "ExtraSlots", extraSlots = 2 },
}

local devProducts: { DevProduct } = {
	{ id = 0, key = "Rolls10", kind = "Rolls", rolls = 10 },
	{ id = 0, key = "Rolls100", kind = "Rolls", rolls = 100 },
	{ id = 0, key = "Luck15m", kind = "Boost", boost = "luck", amount = 1.0, duration = 15 * 60 },
	{ id = 0, key = "Money15m", kind = "Boost", boost = "money", amount = 1.0, duration = 15 * 60 },
}

local passById: { [number]: GamePass } = {}
local passByKey: { [string]: GamePass } = {}
for _, pass in gamePasses do
	passByKey[pass.key] = pass
	if pass.id ~= 0 then
		passById[pass.id] = pass
	end
end

local productById: { [number]: DevProduct } = {}
local productByKey: { [string]: DevProduct } = {}
for _, product in devProducts do
	productByKey[product.key] = product
	if product.id ~= 0 then
		productById[product.id] = product
	end
end

return {
	gamePasses = gamePasses,
	devProducts = devProducts,
	passById = passById,
	passByKey = passByKey,
	productById = productById,
	productByKey = productByKey,
	RECEIPT_TTL = 30 * 24 * 3600,
}
