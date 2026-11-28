--!strict
-- Weathers and their mutations (sheets: WEATHER & MUTATION, EXCLUSIVE DOOMSDAY).
-- One mutation per card, permanent, only rollable during its own weather.
-- Weather and potions never apply to offline income.

export type Mutation = {
	id: string,
	money: number,
	attack: number,
	hp: number,
}

export type Weather = {
	id: string,
	rarity: string,
	perDay: number,
	duration: number, -- seconds
	luck: number, -- additive luck bonus (0.25 = +25%)
	baseMoney: number, -- additive base-money bonus while active (online only)
	mutation: Mutation,
	mutationChance: number, -- at per-tier rank 0, before MUTATION_RANK_MULT
}

local list: { Weather } = {
	{
		id = "Aurora",
		rarity = "Common",
		perDay = 4,
		duration = 30 * 60,
		luck = 0.25,
		baseMoney = 0.20,
		mutation = { id = "Aurora", money = 1.5, attack = 1, hp = 1 },
		mutationChance = 0.05,
	},
	{
		id = "Comix",
		rarity = "Common",
		perDay = 4,
		duration = 30 * 60,
		luck = 0.20,
		baseMoney = 0,
		mutation = { id = "Comix", money = 1.3, attack = 1.15, hp = 1.15 },
		mutationChance = 0.05,
	},
	{
		id = "Eclipse",
		rarity = "Uncommon",
		perDay = 2,
		duration = 30 * 60,
		luck = 0.50,
		baseMoney = 0,
		mutation = { id = "Eclipse", money = 1, attack = 1.4, hp = 1.4 },
		mutationChance = 0.03,
	},
	{
		id = "BloodMoon",
		rarity = "Uncommon",
		perDay = 2,
		duration = 30 * 60,
		luck = 0.50,
		baseMoney = 0,
		mutation = { id = "BloodMoon", money = 1, attack = 1.75, hp = 0.85 },
		mutationChance = 0.03,
	},
	{
		id = "Doomsday",
		rarity = "Rare",
		perDay = 2,
		duration = 60 * 60,
		luck = 0.80,
		baseMoney = 0,
		mutation = { id = "Doomed", money = 1.8, attack = 1.8, hp = 1.8 },
		mutationChance = 0.01,
	},
}

local byId: { [string]: Weather } = {}
local mutations: { [string]: Mutation } = {}
for _, weather in list do
	byId[weather.id] = weather
	mutations[weather.mutation.id] = weather.mutation
end

return {
	list = list,
	byId = byId,
	mutations = mutations, -- by mutation id ("Doomed", "Aurora", ...)
	-- mutation chance multiplier by per-tier rank 0..5
	MUTATION_RANK_MULT = { 1.0, 0.8, 0.6, 0.4, 0.2, 0.1 } :: { number },
	DOOMED = "Doomed",
	NONE = "", -- mutation id used in stack keys when a card has no mutation
	-- schedule (WeatherService, later)
	SLOT_HOURS = 2,
	DOOMSDAY_WARNING = 5 * 60,
}
