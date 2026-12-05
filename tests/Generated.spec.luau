--!strict
-- Run from the repo root:  luau tests/Generated.spec.luau
-- Exits non-zero on any failure.
--
-- Checks the tables tools/export_balancing.py writes into src/shared/Config/Generated: the shapes the Config
-- wrappers and services read, and the sheet spot values. When the sheet is rebalanced on purpose, update the
-- spot values here together with the regenerated files.

local Characters = require("../src/shared/Config/Generated/Characters")
local RollShop = require("../src/shared/Config/Generated/RollShop")
local Rebirth = require("../src/shared/Config/Generated/Rebirth")
local Weather = require("../src/shared/Config/Generated/Weather")
local Grades = require("../src/shared/Config/Generated/Grades")
local Upgrades = require("../src/shared/Config/Generated/Upgrades")
local SkillTree = require("../src/shared/Config/Generated/SkillTree")
local Raids = require("../src/shared/Config/Generated/Raids")
local Relics = require("../src/shared/Config/Generated/Relics")
local Potions = require("../src/shared/Config/Generated/Potions")
local Villains = require("../src/shared/Config/Generated/Villains")

local passed, failed = 0, 0

local function test(name: string, fn: () -> ())
	local ok, err = pcall(fn)
	if ok then
		passed += 1
		print("  ok    " .. name)
	else
		failed += 1
		print("  FAIL  " .. name .. "\n        " .. tostring(err))
	end
end

local function near(actual: number, expected: number, eps: number, label: string?)
	if math.abs(actual - expected) > eps then
		error(string.format("%s: expected %.6f, got %.6f (eps %g)", label or "value", expected, actual, eps), 2)
	end
end

local function check(condition: boolean, label: string?)
	if not condition then
		error(label or "check failed", 2)
	end
end

local function eq(actual: any, expected: any, label: string?)
	if actual ~= expected then
		error(string.format("%s: expected %s, got %s", label or "value", tostring(expected), tostring(actual)), 2)
	end
end

local function isNumber(v: any): boolean
	return type(v) == "number" and v == v
end

local function sum(t: { number }): number
	local s = 0
	for _, v in t do
		s += v
	end
	return s
end

local TIERS = { "Coal", "Bronze", "Silver", "Gold", "Platinum", "Emerald", "Diamond", "Obsidian" }

local function tierById(id: string): RollShop.Tier
	for _, tier in RollShop.tiers do
		if tier.id == id then
			return tier
		end
	end
	error("no tier " .. id)
end

print("Generated config")

test("generated tables are frozen", function()
	check(table.isfrozen(RollShop), "RollShop")
	check(table.isfrozen(RollShop.tiers[1].baseWeights), "RollShop nested")
	check(table.isfrozen(Rebirth.costs), "Rebirth.costs")
	check(table.isfrozen(Villains.villains[1]), "Villains nested")
end)

test("RollShop: 8 tiers in order with the fields Tiers.luau reads", function()
	eq(#RollShop.tiers, #TIERS, "tier count")
	for i, tier in RollShop.tiers do
		eq(tier.id, TIERS[i], "tier " .. i)
		eq(tier.order, i, tier.id .. " order")
		check(isNumber(tier.luckPower) and tier.luckPower >= 1, tier.id .. " luckPower")
		check(isNumber(tier.price) and tier.price >= 0, tier.id .. " price")
		check(isNumber(tier.rollInterval) and tier.rollInterval > 0, tier.id .. " rollInterval")
		eq(#tier.rarities, 6, tier.id .. " rarities")
		eq(#tier.baseWeights, 6, tier.id .. " baseWeights")
		eq(#tier.odds, 6, tier.id .. " odds")
		near(sum(tier.odds), 100, 0.1, tier.id .. " odds sum") -- the sheet rounds odds for display
		for _, w in tier.baseWeights do
			check(isNumber(w) and w > 0, tier.id .. " weight > 0")
		end
		if i > 1 then
			check(tier.price > RollShop.tiers[i - 1].price, tier.id .. " price grows")
			check(tier.luckPower > RollShop.tiers[i - 1].luckPower, tier.id .. " luck grows")
		end
	end
	eq(RollShop.tiers[1].price, 0, "Coal is free")
	eq(#RollShop.pacing, 8, "pacing stages")
end)

test("RollShop spot values (original or +7% price set)", function()
	local bronze = tierById("Bronze").price
	check(bronze == 244000 or bronze == 261000, "Bronze price " .. bronze)
	local plus7 = bronze == 261000
	eq(tierById("Obsidian").price, if plus7 then 36800000000 else 34400000000, "Obsidian price")
	near(tierById("Obsidian").rollInterval, 1.1, 1e-9, "Obsidian interval")
	eq(Rebirth.costs[15], if plus7 then 122000000000 else 114000000000, "rebirth 15 cost")
end)

test("RollShop: Coal odds carry the confirmed Legendary fix", function()
	local coal = tierById("Coal")
	local expected = { 57.7, 25.9, 9.8, 3.8, 2.2, 0.58 }
	for i, v in expected do
		near(coal.odds[i], v, 1e-9, "Coal odds " .. i)
	end
end)

test("RollShop: sellSeconds reproduce the sell-price report within 0.1", function()
	eq(RollShop.sellIncomeShare, 0.05, "sellIncomeShare")
	local expected: { [string]: number } = {
		Coal = 1.4,
		Bronze = 2.9,
		Silver = 8.0,
		Gold = 13.1,
		Platinum = 22.7,
		Emerald = 30.4,
		Diamond = 38.3,
		Obsidian = 40.7,
	}
	for id, secs in expected do
		near(tierById(id).sellSeconds, secs, 0.1, id .. " sellSeconds")
	end
	local money: { [string]: number } = { Coal = 16, Bronze = 37, Silver = 101, Gold = 216, Obsidian = 9001 }
	for id, m in money do
		near(tierById(id).avgCardMoney, m, 0.5, id .. " avgCardMoney")
	end
end)

test("Characters: 67 heroes, ids h001.., every tier rarity rollable by that tier", function()
	eq(#Characters, 67, "character count")
	local seen = {}
	for _, c in Characters do
		check(string.match(c.id, "^h%d%d%d$") ~= nil, "id format " .. c.id)
		check(not seen[c.id], "duplicate id " .. c.id)
		seen[c.id] = true
		local prev = nil :: { money: number, attack: number, hp: number }?
		for _, tierId in TIERS do
			local s = c.tiers[tierId]
			check(s ~= nil, c.id .. " has " .. tierId)
			check(table.find(tierById(tierId).rarities, s.rarity) ~= nil, c.id .. " rarity rollable in " .. tierId)
			if prev then
				check(s.money > prev.money and s.attack > prev.attack and s.hp > prev.hp, c.id .. " grows " .. tierId)
			end
			prev = s
		end
	end
end)

test("Rebirth: 15 rebirths, slot 10 at rebirth 15, linear boosts", function()
	eq(Rebirth.max, 15, "max")
	eq(#Rebirth.costs, 15, "costs")
	eq(Rebirth.slotUnlocks[15], 10, "rebirth 15 slot")
	eq(Rebirth.slotUnlocks[1], 2, "rebirth 1 slot")
	eq(Rebirth.baseSlots, 1, "base slots")
	near(Rebirth.moneyPerRebirth, 0.1, 1e-12, "money per rebirth")
	near(Rebirth.luckPerRebirth, 0.02, 1e-12, "luck per rebirth")
	near(Rebirth.offline.moneyRate, 0.25, 1e-12, "offline rate")
	eq(Rebirth.offline.capSeconds, 12 * 3600, "offline cap")
	check(not Rebirth.offline.rolls and not Rebirth.offline.weatherAndPotions, "offline: no rolls/weather")
end)

test("Weather: the 5 weathers Config/Weather.luau maps to mutation ids", function()
	local ids = {}
	for _, w in Weather.weathers do
		table.insert(ids, w.id)
		check(isNumber(w.luck) and isNumber(w.baseMoney) and isNumber(w.mutationChance), w.id .. " numbers")
		check(
			isNumber(w.mutation.money) and isNumber(w.mutation.attack) and isNumber(w.mutation.hp),
			w.id .. " mutation"
		)
	end
	eq(table.concat(ids, ","), "Aurora,Comix,Eclipse,BloodMoon,Doomsday", "weather ids")
	eq(#Weather.mutationRankMult, 6, "rank multipliers")
	eq(Weather.schedule.slotHours, 2, "slot hours")
	eq(Weather.schedule.doomsdayWarning, 300, "doomsday warning")
	near(Weather.weathers[1].baseMoney, 0.2, 1e-12, "Aurora base money")
	near(Weather.weathers[5].luck, 0.8, 1e-12, "Doomsday luck")
	eq(Weather.weathers[5].duration, 3600, "Doomsday duration")
end)

test("Grades: sheet weights D 43 .. SSS 0.01 and Grade Luck 10 odds", function()
	local expected: { { id: string, weight: number, income: number } } = {
		{ id = "D", weight = 43, income = 1.2 },
		{ id = "C", weight = 30, income = 1.5 },
		{ id = "B", weight = 21, income = 2 },
		{ id = "A", weight = 5.4, income = 4 },
		{ id = "S", weight = 0.5, income = 10 },
		{ id = "SS", weight = 0.09, income = 30 },
		{ id = "SSS", weight = 0.01, income = 100 },
	}
	eq(#Grades.grades, #expected, "grade count")
	for i, row in expected do
		local g = Grades.grades[i]
		eq(g.id, row.id, "grade " .. i)
		near(g.weight, row.weight, 1e-12, g.id .. " weight")
		near(g.income, row.income, 1e-12, g.id .. " income")
	end
	eq(Grades.ungradedIncome, 1, "ungraded income")
	-- A-3: at Grade Luck 10 (B and above x1.5)
	local luck10 = { 0.3789, 0.2643, 0.2775, 0.07137, 0.00661, 0.00119, 0.000132 }
	for i, p in luck10 do
		near(Grades.grades[i].chanceLuck10, p, p * 0.002, Grades.grades[i].id .. " luck 10")
	end
end)

test("SkillTree: Game.SKILL keys exist; Luck Power level 20 costs 13.1B", function()
	local byId: { [string]: SkillTree.Skill } = {}
	for _, s in SkillTree.skills do
		byId[s.id] = s
		eq(#s.prices, s.maxLevel, s.id .. " prices")
	end
	for _, id in { "LuckPower", "RollSpeed", "MoneyObtainment", "CharacterStorage", "GradeObtainment", "GradeLuck" } do
		check(byId[id] ~= nil, "skill " .. id)
	end
	eq(byId.LuckPower.prices[20], 13100000000, "Luck Power level 20")
	near(byId.LuckPower.perLevel, 0.05, 1e-12, "Luck Power per level")
	near(byId.RollSpeed.perLevel, -0.1, 1e-12, "Roll Speed per level")
	eq(byId.CharacterStorage.perLevel, 25, "storage per level")
	eq(byId.GradeLuck.maxLevel, 10, "Grade Luck levels")
	eq(table.concat(byId.GradeLuck.targets or {}, "/"), "B/A/S/SS/SSS", "Grade Luck targets")
end)

test("Upgrades: formula constants and tier factors", function()
	eq(Upgrades.maxLevel, 100, "max level")
	eq(Upgrades.costBase, 90, "cost base")
	near(Upgrades.costGrowth, 1.06, 1e-12, "cost growth")
	near(Upgrades.tierFactor.Coal, 2.2, 1e-12, "Coal factor")
	near(Upgrades.tierFactor.Obsidian, 4.9, 1e-12, "Obsidian factor")
end)

test("Raids: 5 towers, Tower 5 boss ATK 315,293 HP 14,021,472, drops resolve", function()
	eq(#Raids.towers, 5, "towers")
	local relicIds: { [string]: boolean } = {}
	for _, r in Relics.relics do
		relicIds[r.id] = true
	end
	local cardIds: { [string]: boolean } = { [Villains.limited.id] = true }
	for _, v in Villains.villains do
		cardIds[v.id] = true
	end
	local function checkStages(stages: { Raids.Stage }, label: string)
		eq(#stages, 4, label .. " stages")
		for _, s in stages do
			check(#s.groups > 0, label .. " " .. s.id .. " groups")
			if s.id == "Boss" then
				check(s.bossDrops ~= nil and #(s.bossDrops :: { Raids.BossDrop }) > 0, label .. " boss drops")
				for _, d in s.bossDrops :: { Raids.BossDrop } do
					check(
						(d.kind == "relic" and relicIds[d.id])
							or ((d.kind == "villain" or d.kind == "limited") and cardIds[d.id]),
						label .. " drop " .. d.id
					)
				end
			else
				check(s.gradeRerolls ~= nil and s.potionTier ~= nil, label .. " " .. s.id .. " sub-fight drops")
			end
		end
	end
	for i, t in Raids.towers do
		eq(t.id, i, "tower id")
		checkStages(t.stages, "Tower " .. i)
	end
	checkStages(Raids.doomsday.stages, "Doomsday")
	local boss = Raids.towers[5].stages[4]
	eq(boss.id, "Boss", "Tower 5 stage 4")
	eq(boss.groups[1].enemy, "Boss", "boss unit first")
	eq(boss.groups[1].attack, 315293, "Tower 5 boss ATK")
	eq(boss.groups[1].hp, 14021472, "Tower 5 boss HP")
end)

test("Villains: opaque ids only, trade-only, LIMITED card", function()
	eq(#Villains.villains, 5, "villains")
	for i, v in Villains.villains do
		check(string.match(v.id, "^v%d%d%d$") ~= nil, "villain id format " .. v.id)
		eq(v.tower, i, v.id .. " tower")
	end
	check(string.match(Villains.limited.id, "^l%d%d%d$") ~= nil, "limited id format")
	eq(Villains.sellable, false, "not sellable")
	eq(Villains.maxStars, 5, "max stars")
	near(Villains.limited.moneyMultiplier, 5, 1e-12, "limited multiplier")
	eq(Villains.referenceMoney.Coal, 45, "reference money Coal")
end)

test("Potions and relics", function()
	eq(#Potions.potions, 3, "potion types")
	eq(#Potions.durations, 3, "duration rows")
	eq(Potions.durations[1][1], 120, "tier 1 tower 1 = 2 min")
	eq(Relics.slots, 4, "relic slots")
	check(#Relics.relics >= 7, "relics")
end)

print(string.format("\n%d passed, %d failed", passed, failed))
if failed > 0 then
	error(string.format("%d test(s) failed", failed))
end
