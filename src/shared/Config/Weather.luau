--!strict
-- Weathers and their mutations (sheets: WEATHER & MUTATION, EXCLUSIVE DOOMSDAY -> Generated/Weather.luau).
-- One mutation per card, permanent, only rollable during its own weather.
-- Weather and potions never apply to offline income.
-- Thin wrapper: numbers come from the generated table. This file only adds what the sheet does not hold: the
-- mutation ids stored on saved cards (never change one: saved cards would lose their mutation).

local Generated = require(script.Parent.Generated.Weather)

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

-- weather id (sheet name without spaces) -> mutation id saved on cards (card.m)
local MUTATION_IDS: { [string]: string } = {
	Aurora = "Aurora",
	Comix = "Comix",
	Eclipse = "Eclipse",
	BloodMoon = "BloodMoon",
	Doomsday = "Doomed",
}

local list: { Weather } = {}
local byId: { [string]: Weather } = {}
local mutations: { [string]: Mutation } = {}
for _, row in Generated.weathers do
	local mutationId = MUTATION_IDS[row.id]
	assert(mutationId, "Weather: no mutation id for sheet weather " .. row.id .. " (add it to MUTATION_IDS)")
	local weather: Weather = {
		id = row.id,
		rarity = row.rarity,
		perDay = row.perDay,
		duration = row.duration,
		luck = row.luck,
		baseMoney = row.baseMoney,
		mutation = {
			id = mutationId,
			money = row.mutation.money,
			attack = row.mutation.attack,
			hp = row.mutation.hp,
		},
		mutationChance = row.mutationChance,
	}
	table.insert(list, weather)
	byId[weather.id] = weather
	mutations[mutationId] = weather.mutation
end

return {
	list = list,
	byId = byId,
	mutations = mutations, -- by mutation id ("Doomed", "Aurora", ...)
	-- mutation chance multiplier by per-tier rank 0..5
	MUTATION_RANK_MULT = Generated.mutationRankMult :: { number },
	DOOMED = MUTATION_IDS.Doomsday,
	NONE = "", -- mutation id used in stack keys when a card has no mutation
	-- schedule (WeatherService, later)
	SLOT_HOURS = Generated.schedule.slotHours,
	DOOMSDAY_WARNING = Generated.schedule.doomsdayWarning,
}
