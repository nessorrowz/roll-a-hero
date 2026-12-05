--!strict
-- Game passes and developer products (brief Sprint 1, section 9).
--
-- * Code looks passes and products up by KEY ("LuckPass", "Rolls10"), never by number.
-- * Ids live per environment in `ids.test` / `ids.live`, picked by game.GameId. The test place is a separate
--   experience (DataStores are per experience), so its ids differ from live ones.
-- * Id 0 = not created on the Creator Dashboard yet: the item is hidden/skipped and nothing errors.
-- * No Robux prices here: the shop reads them at runtime (MarketplaceService:GetProductInfo), because managed
--   pricing can show different prices to different players.
-- * Perk sizes live here, not in code. Luck perks are { kind, value } and feed LuckService.sources(), so the
--   odds panel and LuckBreakdown show them automatically. Paid luck multiplies ("mult"), earned luck adds.
-- Rule: grade rerolls are never sold for Robux. Rewarded-ad rewards are timed, non-random boosts.

export type PerkKind = "add" | "mult"
export type Perk = { kind: PerkKind, value: number }

export type GamePass = {
	key: string,
	id: number, -- resolved for the current environment; 0 = not created
	-- perks (only the ones a pass sets matter)
	luck: Perk?, -- one LuckService source named after the pass key
	moneyMult: number?, -- multiplies income
	rollSpeedMult: number?, -- divides the roll interval
	rollsPerTick: number?, -- cards per auto-roll interval
	extraSlots: number?,
	extraStorage: number?,
}

export type DevProduct = {
	key: string,
	id: number, -- resolved for the current environment; 0 = not created
	kind: "Rolls" | "Boost",
	rolls: number?, -- kind = Rolls: instant rolls of the SELECTED tier (paid random item; odds = Luck attribute)
	boost: string?, -- kind = Boost: boost key in save.boosts ("luck" = Robux luck boost, a "mult" luck source)
	amount: number?, -- boost size: the factor for "luck" (mult), the additive fraction for "money"
	duration: number?, -- seconds
}

-- TODO: real GameIds once the experiences exist. 0 = unknown; an unknown GameId uses the test ids.
local GAME_IDS = {
	test = 0,
	live = 0,
}

-- TODO: every id is a placeholder until the products are created on the Creator Dashboard (one set per experience).
-- Every pass/product key below must appear in both environments (checked at require time).
type EnvIds = { passes: { [string]: number }, products: { [string]: number } }
local ids: { [string]: EnvIds } = {
	test = {
		passes = { LuckPass = 0, ExtraLuck = 0, VIP = 0, DoubleCash = 0, RollSpeed = 0, DoubleRoll = 0 },
		products = { Rolls10 = 0, Rolls100 = 0, Luck15m = 0, Money15m = 0 },
	},
	live = {
		passes = { LuckPass = 0, ExtraLuck = 0, VIP = 0, DoubleCash = 0, RollSpeed = 0, DoubleRoll = 0 },
		products = { Rolls10 = 0, Rolls100 = 0, Luck15m = 0, Money15m = 0 },
	},
}

-- Pass list fixed by ana (Dec 5). Luck sizes decided: Luck x1.5, Extra Luck x3, VIP x1.2 luck and x1.2 money.
local gamePasses: { GamePass } = {
	{ key = "LuckPass", id = 0, luck = { kind = "mult", value = 1.5 } },
	{ key = "ExtraLuck", id = 0, luck = { kind = "mult", value = 3 } },
	{ key = "VIP", id = 0, luck = { kind = "mult", value = 1.2 }, moneyMult = 1.2 }, -- + trail, chat tag, user tag
	{ key = "DoubleCash", id = 0, moneyMult = 2 }, -- TODO(draft size, LUCK_SYSTEM_AND_PASSES.md)
	{ key = "RollSpeed", id = 0, rollSpeedMult = 1.5 }, -- TODO(draft size)
	{ key = "DoubleRoll", id = 0, rollsPerTick = 2 }, -- TODO(draft size)
}

local devProducts: { DevProduct } = {
	{ key = "Rolls10", id = 0, kind = "Rolls", rolls = 10 },
	{ key = "Rolls100", id = 0, kind = "Rolls", rolls = 100 },
	-- Robux timed luck boost: multiplies luck (decided). TODO(size): x2 is a placeholder.
	{ key = "Luck15m", id = 0, kind = "Boost", boost = "luck", amount = 2, duration = 15 * 60 },
	{ key = "Money15m", id = 0, kind = "Boost", boost = "money", amount = 1.0, duration = 15 * 60 },
}

local function environment(): "test" | "live"
	if GAME_IDS.live ~= 0 and game.GameId == GAME_IDS.live then
		return "live"
	end
	return "test"
end

local ENVIRONMENT = environment()

for envName, envIds in ids do
	for _, pass in gamePasses do
		assert(type(envIds.passes[pass.key]) == "number", `Monetization: pass {pass.key} has no {envName} id`)
	end
	for _, product in devProducts do
		assert(
			type(envIds.products[product.key]) == "number",
			`Monetization: product {product.key} has no {envName} id`
		)
	end
end

local passById: { [number]: GamePass } = {}
local passByKey: { [string]: GamePass } = {}
for _, pass in gamePasses do
	pass.id = ids[ENVIRONMENT].passes[pass.key]
	passByKey[pass.key] = pass
	if pass.id ~= 0 then
		passById[pass.id] = pass
	end
end

local productById: { [number]: DevProduct } = {}
local productByKey: { [string]: DevProduct } = {}
for _, product in devProducts do
	product.id = ids[ENVIRONMENT].products[product.key]
	productByKey[product.key] = product
	if product.id ~= 0 then
		productById[product.id] = product
	end
end

local Monetization = {
	ENVIRONMENT = ENVIRONMENT, -- "test" | "live"
	GAME_IDS = GAME_IDS,
	gamePasses = gamePasses, -- fixed order: perks combine in this order
	devProducts = devProducts,
	passById = passById, -- only created (id ~= 0) items
	passByKey = passByKey,
	productById = productById,
	productByKey = productByKey,
	RECEIPT_TTL = 30 * 24 * 3600,
}

-- Id of a pass/product in this environment; 0 if unknown or not created (callers hide the item).
function Monetization.passId(key: string): number
	local pass = passByKey[key]
	return if pass then pass.id else 0
end

function Monetization.productId(key: string): number
	local product = productByKey[key]
	return if product then product.id else 0
end

return Monetization
