--!strict
-- Run from the repo root:  luau tests/BattleMath.spec.luau
-- Villain-stage battle math (shared/BattleMath.luau) against the exported RAID tab. Exits non-zero on failure.

local BattleMath = require("../src/shared/BattleMath")
local Raids = require("../src/shared/Config/Generated/Raids")
local SkillTree = require("../src/shared/Config/Generated/SkillTree")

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

local function check(condition: boolean, label: string?)
	if not condition then
		error(label or "check failed", 2)
	end
end

local function near(a: number, b: number, tolerance: number): boolean
	return math.abs(a - b) <= tolerance
end

local skills: { [string]: SkillTree.Skill } = {}
for _, skill in SkillTree.skills do
	skills[skill.id] = skill
end
local speedSkill = skills.RaidFightSpeed

local NO_MODS: BattleMath.Modifiers = {
	damageLevel = 0,
	damagePerLevel = skills.UnitDamage.perLevel,
	healthLevel = 0,
	healthPerLevel = skills.UnitHealth.perLevel,
	mutationAttack = 1,
	mutationHp = 1,
}

-- Fights every stage of a tower in order with one team. Returns the results and whether the whole tower fell.
local function runTower(tower: Raids.Tower, attack: number, hp: number, speed: number): ({ BattleMath.Result }, boolean)
	local results: { BattleMath.Result } = {}
	for _, stage in tower.stages do
		local result = BattleMath.resolve(attack, hp, stage.totalAttack, stage.totalHp, Raids.minFightTime, speed)
		table.insert(results, result)
		if not result.win then
			return results, false
		end
	end
	return results, true
end

print("BattleMath.spec")

test("pickTeam takes the strongest cards by attack x HP, deterministic on ties", function()
	local cards: { BattleMath.CardStats } = {
		{ key = "a", attack = 10, hp = 100 }, -- 1000
		{ key = "b", attack = 100, hp = 5 }, -- 500
		{ key = "c", attack = 20, hp = 100 }, -- 2000
		{ key = "d", attack = 1, hp = 1 },
		{ key = "e", attack = 50, hp = 40 }, -- 2000, more attack than c
		{ key = "f", attack = 20, hp = 100 }, -- 2000, ties c
	}
	local team = BattleMath.pickTeam(cards, Raids.cardsPerFight)
	check(#team == 4, "4 cards")
	check(team[1].key == "e" and team[2].key == "c" and team[3].key == "f" and team[4].key == "a", "order")
	check(#cards == 6 and cards[1].key == "a", "input untouched")
	check(#BattleMath.pickTeam({ cards[1] }, 4) == 1, "fewer cards than slots")
end)

-- Team choice (ana, Dec 22): custom picks first, missing picks dropped, empty spots auto-filled by power.
local POOL: { BattleMath.CardStats } = {
	{ key = "1", attack = 10, hp = 100 }, -- 1000
	{ key = "2", attack = 20, hp = 100 }, -- 2000
	{ key = "3", attack = 1, hp = 1 }, -- 1
	{ key = "4", attack = 50, hp = 40 }, -- 2000, more attack than 2
	{ key = "h|Coal|#1", attack = 30, hp = 100 }, -- 3000 (a stack copy)
}

local function keys(team: { BattleMath.CardStats }): string
	local list = {}
	for i, card in team do
		list[i] = card.key
	end
	return table.concat(list, ",")
end

test("resolveTeam: no picks is the auto team", function()
	local team, kept = BattleMath.resolveTeam(POOL, {}, 4)
	check(kept == 0, "no picks kept")
	check(keys(team) == keys(BattleMath.pickTeam(POOL, 4)), "same as pickTeam")
	check(keys(team) == "h|Coal|#1,4,2,1", "strongest four")
end)

test("resolveTeam: picks first in order, the rest auto-filled by power", function()
	local team, kept = BattleMath.resolveTeam(POOL, { "3", "1" }, 4)
	check(kept == 2, "two picks")
	check(keys(team) == "3,1,h|Coal|#1,4", "picks then strongest remaining")
end)

test("resolveTeam: missing (sold) picks and repeats are dropped and refilled", function()
	local team, kept = BattleMath.resolveTeam(POOL, { "99", "3", "3", "gone" }, 4)
	check(kept == 1, "only card 3 kept")
	check(keys(team) == "3,h|Coal|#1,4,2", "three auto-filled")
end)

test("resolveTeam: a full custom team ignores stronger cards; extra picks are cut", function()
	local team, kept = BattleMath.resolveTeam(POOL, { "3", "1", "2", "4", "h|Coal|#1" }, 4)
	check(kept == 4 and keys(team) == "3,1,2,4", "first four picks")
	team, kept = BattleMath.resolveTeam({ POOL[1] }, { "1" }, 4)
	check(kept == 1 and #team == 1, "fewer cards than slots")
	team, kept = BattleMath.resolveTeam({}, { "1" }, 4)
	check(kept == 0 and #team == 0, "no cards at all")
end)

test("candidates: unique cards by uid, stack copies capped, statless cards skipped", function()
	local function statsOf(charId: string, _tier: string, _mutation: string): { attack: number, hp: number }?
		if charId == "v001" then
			return nil -- villain: no hero stats
		end
		return { attack = 2, hp = 3 }
	end
	local list = BattleMath.candidates({
		["7"] = { c = "h001", t = "Coal", m = "" },
		["8"] = { c = "v001", t = "Villain", m = "" },
	}, { ["h002|Coal|"] = 9, ["h003|Gold|Eclipse"] = 2, ["bad"] = 3 }, 4, statsOf)
	local found: { [string]: boolean } = {}
	for _, card in list do
		found[card.key] = true
		check(card.attack == 2 and card.hp == 3, "stats from statsOf")
	end
	check(#list == 1 + 4 + 2, "1 unique + 4 + 2 copies")
	check(found["7"] and not found["8"], "uid key, villain skipped")
	check(found["h002|Coal|#4"] and not found["h002|Coal|#5"], "copies capped")
	check(found["h003|Gold|Eclipse#2"], "mutated stack")
end)

test("validateTeam: types, length, dedupe and ownership", function()
	local owned = { ["1"] = true, ["2"] = true, ["5"] = true, ["6"] = true, ["9"] = true }
	local function owns(uid: string): boolean
		return owned[uid] == true
	end
	local mode, uids, err = BattleMath.validateTeam("custom", { "1", "2", "2", "5" }, 4, owns)
	check(mode == "custom" and uids ~= nil and table.concat(uids, ",") == "1,2,5" and err == nil, "deduped")
	mode, uids = BattleMath.validateTeam("auto", {}, 4, owns)
	check(mode == "auto" and uids ~= nil and #uids == 0, "auto, empty")
	local function rejected(m: unknown, u: unknown): boolean
		local okMode, okUids, reason = BattleMath.validateTeam(m, u, 4, owns)
		return okMode == nil and okUids == nil and type(reason) == "string"
	end
	check(rejected("best", {}), "unknown mode")
	check(rejected(nil, {}), "no mode")
	check(rejected("custom", "1"), "not a table")
	check(rejected("custom", { "1", "2", "5", "6", "9" }), "too many")
	check(rejected("custom", { "1", "3" }), "not owned")
	check(rejected("custom", { 1 }), "number uid")
	check(rejected("custom", { "1", nil :: any, "2" }), "gap")
	check(rejected("custom", { x = "1" }), "string key")
	check(rejected("custom", { [1.5] = "1" }), "fractional key")
	check(rejected("custom", { "h001|Coal|" }), "stack key")
	check(rejected("custom", { string.rep("1", 13) }), "too long")
end)

test("skills add per level up to the cap, mutation and extra buffs multiply", function()
	local members = { { key = "x", attack = 100, hp = 1000 } }
	local mods: BattleMath.Modifiers = table.clone(NO_MODS)
	mods.damageLevel = 4
	mods.healthLevel = 20
	mods.skillHpCap = Raids.buffCaps.skillHp
	mods.mutationAttack = 1.75
	mods.mutationHp = 0.85
	mods.extraAttack = 2
	local attack, hp = BattleMath.teamStats(members, mods)
	check(near(attack, 100 * 1.2 * 1.75 * 2, 1e-6), "attack " .. attack)
	check(near(hp, 1000 * 1.5 * 0.85, 1e-6), "hp capped at +50%: " .. hp)
end)

test("the tab's HP buff is the typical Unit Health level (5% per level)", function()
	for _, tower in Raids.towers do
		local _, hp = BattleMath.teamStats({ { key = "t", attack = 1, hp = 1 } }, {
			damageLevel = 0,
			damagePerLevel = skills.UnitDamage.perLevel,
			healthLevel = tower.typicalSkillLevel,
			healthPerLevel = skills.UnitHealth.perLevel,
			skillHpCap = Raids.buffCaps.skillHp,
			mutationAttack = 1,
			mutationHp = 1,
		})
		check(near(hp, tower.hpBuff, 1e-6), string.format("tower %d: %g vs %g", tower.id, hp, tower.hpBuff))
	end
end)

test("win rule: team attack x HP vs enemy attack x HP; margin matches the tab", function()
	for _, tower in Raids.towers do
		local attack, hp = tower.teamAttack * tower.attackBuff, tower.teamHp * tower.hpBuff
		for _, stage in tower.stages do
			local margin = (attack * hp) / (stage.totalAttack * stage.totalHp)
			check(
				near(margin, stage.margin, 0.02),
				string.format("tower %d %s margin %.3f", tower.id, stage.id, margin)
			)
			local result = BattleMath.resolve(attack, hp, stage.totalAttack, stage.totalHp, Raids.minFightTime, 1)
			check(result.win == (margin >= 1), "win iff margin >= 1")
		end
	end
end)

test("benchmark team clears its tower in a sane time", function()
	for _, tower in Raids.towers do
		local results, cleared = runTower(tower, tower.teamAttack * tower.attackBuff, tower.teamHp * tower.hpBuff, 1)
		check(cleared, "tower " .. tower.id .. " not cleared")
		local total = 0
		for i, result in results do
			local stage = tower.stages[i]
			check(result.duration >= Raids.minFightTime, "min fight time")
			-- The tab's clear time ignores the minimum and is rounded to whole seconds.
			local expected = math.max(Raids.minFightTime, stage.clearTime)
			check(
				near(result.duration, expected, 1),
				string.format("tower %d %s: %.2f s vs %d s", tower.id, stage.id, result.duration, stage.clearTime)
			)
			total += result.duration
		end
		check(total <= 4 * 60, string.format("tower %d takes %.0f s", tower.id, total))
	end
end)

test("a team at half attack and half HP does not clear any tower", function()
	for _, tower in Raids.towers do
		local results, cleared =
			runTower(tower, tower.teamAttack * tower.attackBuff / 2, tower.teamHp * tower.hpBuff / 2, 1)
		check(not cleared, "tower " .. tower.id .. " cleared at half stats")
		check(#results == 1, "already the first stage fails (margin 3.95 / 4 < 1)")
	end
end)

test("Raid Fight Speed shortens fights and the minimum (8 s -> 5.3 s at max level)", function()
	local max = BattleMath.fightSpeed(99, speedSkill.perLevel, speedSkill.maxLevel)
	check(near(max, 1.5, 1e-9), "max speed x1.5")
	local quick = BattleMath.resolve(1000, 1000, 1, 100, Raids.minFightTime, max)
	check(quick.win and near(quick.duration, 8 / 1.5, 1e-6), "floor " .. quick.duration)
	local long = BattleMath.resolve(10, 1e9, 1, 300, Raids.minFightTime, max)
	check(near(long.duration, 20, 1e-6), "30 s fight at x1.5 = 20 s")
	check(BattleMath.fightSpeed(0, speedSkill.perLevel, speedSkill.maxLevel) == 1, "level 0")
end)

test("progress runs linearly to the end state; a loss leaves enemy HP", function()
	local win = BattleMath.resolve(100, 1000, 10, 2000, 8, 1) -- kill 20 s, survive 100 s
	check(win.win and win.duration == 20 and near(win.teamLost, 0.2, 1e-9), "win shape")
	local e, t = BattleMath.progress(win, 10)
	check(near(e, 0.5, 1e-9) and near(t, 0.9, 1e-9), "halfway")
	e, t = BattleMath.progress(win, 99)
	check(e == 0 and near(t, 0.8, 1e-9), "clamped at the end")

	local loss = BattleMath.resolve(10, 100, 10, 1000, 8, 1) -- kill 100 s, survive 10 s
	check(not loss.win and loss.duration == 10 and near(loss.enemyLost, 0.1, 1e-9), "loss shape")
	e, t = BattleMath.progress(loss, 10)
	check(near(e, 0.9, 1e-9) and t == 0, "team wiped, enemies at 90%")
end)

test("a team with no attack loses on the minimum clock", function()
	local result = BattleMath.resolve(0, 100, 0, 100, 8, 1)
	check(not result.win and result.duration == 8 and result.enemyLost == 0, "no damage")
end)

test("splitHp: the army falls before the boss", function()
	local army, boss = BattleMath.splitHp(600, 400, 1)
	check(army == 1 and boss == 1, "full")
	army, boss = BattleMath.splitHp(600, 400, 0.7) -- 300 damage
	check(near(army, 0.5, 1e-9) and boss == 1, "army half")
	army, boss = BattleMath.splitHp(600, 400, 0.2) -- 800 damage
	check(army == 0 and near(boss, 0.5, 1e-9), "boss half")
	army, boss = BattleMath.splitHp(600, 0, 0.5)
	check(near(army, 0.5, 1e-9) and boss == 0, "no boss")
end)

print(string.format("\n%d passed, %d failed", passed, failed))
if failed > 0 then
	error(string.format("%d test(s) failed", failed))
end
