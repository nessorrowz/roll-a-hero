--!strict
-- Villain-stage auto-battle math (CMB-01a). Pure and require-free so the plain luau CLI can test it; callers pass
-- every number in (card stats, skill levels and per-level effects from Generated/SkillTree, the mutation buff and
-- the fight constants from Generated/Raids).
--
-- Model (matches the RAID ENEMYS STATS tab: clearTime = enemy HP / team attack, margin = team power / enemy power):
--   attack is damage per second, so the team needs  killTime    = enemyHp / teamAttack   seconds to clear a stage
--   and the enemies need                            surviveTime = teamHp / enemyAttack   seconds to wipe the team.
--   The team wins when killTime <= surviveTime  (same as teamAttack x teamHp >= enemyAttack x enemyHp).
--   The fight lasts max(minFightTime, the shorter of the two) / fightSpeed, where fightSpeed = 1 + RaidFightSpeed
--   level x perLevel. Raid Fight Speed shortens the minimum too (sheet: "8 s minimum to 5.3 s" at +50%).
--   Damage over the fight is linear, so the HP bars at time t are a straight line to their end value.
--   The army falls first, then the boss (PRD: "your cards fight through the villain's army first").

local BattleMath = {}

export type CardStats = { key: string, attack: number, hp: number }

export type Modifiers = {
	damageLevel: number, -- UnitDamage skill level
	damagePerLevel: number, -- Generated/SkillTree UnitDamage.perLevel
	healthLevel: number, -- UnitHealth skill level
	healthPerLevel: number, -- Generated/SkillTree UnitHealth.perLevel
	skillAttackCap: number?, -- Raids.buffCaps.skillAttack (max added attack from skills)
	skillHpCap: number?, -- Raids.buffCaps.skillHp
	mutationAttack: number, -- mutation buff multiplier (1 = none)
	mutationHp: number,
	extraAttack: number?, -- other multipliers (relics, potions: post-launch). Default 1
	extraHp: number?,
}

export type Result = {
	win: boolean,
	duration: number, -- seconds on the clock (after min fight time and fight speed)
	killTime: number, -- raw seconds the team needs to clear the stage (math.huge if it deals no damage)
	surviveTime: number, -- raw seconds the team lasts (math.huge if the enemies deal no damage)
	enemyLost: number, -- share of enemy HP gone at the end (1 on a win)
	teamLost: number, -- share of team HP gone at the end (1 on a loss)
}

-- One card's battle strength: attack x HP (the sheet's "power"; an attack-only or HP-only card is useless).
function BattleMath.power(card: CardStats): number
	return card.attack * card.hp
end

-- The `size` strongest cards by power, ties broken by attack then key (deterministic). Does not change `cards`.
function BattleMath.pickTeam(cards: { CardStats }, size: number): { CardStats }
	local sorted = table.clone(cards)
	table.sort(sorted, function(a, b)
		local pa, pb = BattleMath.power(a), BattleMath.power(b)
		if pa ~= pb then
			return pa > pb
		end
		if a.attack ~= b.attack then
			return a.attack > b.attack
		end
		return a.key < b.key
	end)
	local team: { CardStats } = {}
	for i = 1, math.min(size, #sorted) do
		team[i] = sorted[i]
	end
	return team
end

-- Additive skill bonus (level x perLevel), capped when a cap is given.
local function skillBonus(level: number, perLevel: number, cap: number?): number
	local bonus = math.max(0, level) * perLevel
	return if cap then math.min(bonus, cap) else bonus
end

-- Team attack and HP: the members' sums x (1 + skill bonus) x mutation buff x extra multipliers.
function BattleMath.teamStats(members: { CardStats }, mods: Modifiers): (number, number)
	local attack, hp = 0, 0
	for _, card in members do
		attack += card.attack
		hp += card.hp
	end
	attack *= (1 + skillBonus(mods.damageLevel, mods.damagePerLevel, mods.skillAttackCap)) * mods.mutationAttack * (mods.extraAttack or 1)
	hp *= (1 + skillBonus(mods.healthLevel, mods.healthPerLevel, mods.skillHpCap)) * mods.mutationHp * (mods.extraHp or 1)
	return attack, hp
end

-- Raid Fight Speed multiplier: 1 + level x perLevel (level clamped to 0..maxLevel).
function BattleMath.fightSpeed(level: number, perLevel: number, maxLevel: number): number
	return 1 + math.clamp(level, 0, maxLevel) * perLevel
end

-- Resolves one stage. `speed` is BattleMath.fightSpeed(...) (1 = no skill).
function BattleMath.resolve(
	teamAttack: number,
	teamHp: number,
	enemyAttack: number,
	enemyHp: number,
	minFightTime: number,
	speed: number
): Result
	local killTime = if teamAttack > 0 then enemyHp / teamAttack else math.huge
	local surviveTime = if enemyAttack > 0 then teamHp / enemyAttack else math.huge
	local win = teamAttack > 0 and killTime <= surviveTime
	local raw = math.min(killTime, surviveTime)
	if raw == math.huge then
		raw = minFightTime -- neither side can hurt the other: a loss on the minimum clock
	end
	local duration = math.max(minFightTime, raw) / math.max(speed, 1e-6)
	return {
		win = win,
		duration = duration,
		killTime = killTime,
		surviveTime = surviveTime,
		enemyLost = if win then 1 elseif killTime == math.huge then 0 else raw / killTime,
		teamLost = if not win then 1 elseif surviveTime == math.huge then 0 else raw / surviveTime,
	}
end

-- HP left (0..1) of the enemies and of the team `elapsed` seconds into a fight.
function BattleMath.progress(result: Result, elapsed: number): (number, number)
	local t = if result.duration > 0 then math.clamp(elapsed / result.duration, 0, 1) else 1
	return 1 - t * result.enemyLost, 1 - t * result.teamLost
end

-- Splits the enemy HP bar into army and boss bars (each 0..1 of its own HP). The army takes damage first.
-- `enemyLeft` is the share of total enemy HP left (from progress). bossHp = 0 means a stage without a boss.
function BattleMath.splitHp(armyHp: number, bossHp: number, enemyLeft: number): (number, number)
	local total = armyHp + bossHp
	if total <= 0 then
		return 0, 0
	end
	local damage = (1 - math.clamp(enemyLeft, 0, 1)) * total
	local armyLeft = if armyHp > 0 then math.clamp((armyHp - damage) / armyHp, 0, 1) else 0
	local bossLeft = if bossHp > 0 then math.clamp((bossHp - math.max(0, damage - armyHp)) / bossHp, 0, 1) else 0
	return armyLeft, bossLeft
end

return BattleMath
