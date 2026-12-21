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

-- Team choice (ana, Dec 22) ------------------------------------------------------------------------------------------
-- data.battleTeam = { mode = "auto" | "custom", uids = { string } }. "auto" fights with pickTeam's strongest cards.
-- "custom" fights with the picked cards first; picks the player no longer owns are dropped and every empty spot is
-- filled with the strongest remaining card (resolveTeam).
-- Rule: only UNIQUE hero cards (data.cards, by uid) can be picked. A stack copy has no stable id (copies are sold
-- and auto-sold one at a time), so stack cards only ever join through the auto-fill. A card becomes unique once it
-- is placed on the plot, levelled or graded, and stays unique after it leaves the plot. Villain / LIMITED cards have
-- no hero attack or HP (BattleMath cannot rate them), so they can't be picked either.

export type TeamMode = "auto" | "custom"

BattleMath.MAX_UID_LENGTH = 12 -- card uids are tostring(nextCardUid): digits only

-- The cards a save could fight with: every unique card (key = uid) and up to `copiesPerStack` copies of each stack
-- (key = "stackKey#n"). `statsOf(charId, tier, mutation)` gives a card's attack and HP, or nil for a card without
-- hero stats (villain, LIMITED, removed from the catalog), which is skipped. Order is not meaningful.
function BattleMath.candidates(
	cards: { [string]: { c: string, t: string, m: string } },
	stacks: { [string]: number },
	copiesPerStack: number,
	statsOf: (charId: string, tier: string, mutation: string) -> { attack: number, hp: number }?
): { CardStats }
	local list: { CardStats } = {}
	for uid, card in cards do
		local stats = statsOf(card.c, card.t, card.m or "")
		if stats then
			table.insert(list, { key = uid, attack = stats.attack, hp = stats.hp })
		end
	end
	for key, count in stacks do
		local charId, tier, mutation = string.match(key, "^([^|]*)|([^|]*)|([^|]*)$")
		if charId and tier and mutation and type(count) == "number" then
			local stats = statsOf(charId, tier, mutation)
			if stats then
				for copy = 1, math.min(math.floor(count), copiesPerStack) do
					table.insert(list, { key = key .. "#" .. copy, attack = stats.attack, hp = stats.hp })
				end
			end
		end
	end
	return list
end

-- The team that fights: the `picked` keys first, in their order (keys not in `cards` and repeats are skipped, at
-- most `size`), then the strongest remaining cards (pickTeam order) fill the empty spots. Returns the team and how
-- many of its first members are picks (the rest are auto-filled). picked = {} is the "auto" team.
function BattleMath.resolveTeam(cards: { CardStats }, picked: { string }, size: number): ({ CardStats }, number)
	local byKey: { [string]: CardStats } = {}
	for _, card in cards do
		byKey[card.key] = card
	end
	local team: { CardStats } = {}
	local used: { [string]: boolean } = {}
	for _, key in picked do
		if #team >= size then
			break
		end
		local card = byKey[key]
		if card and not used[key] then
			used[key] = true
			table.insert(team, card)
		end
	end
	local kept = #team
	if kept < size then
		local rest: { CardStats } = {}
		for _, card in cards do
			if not used[card.key] then
				table.insert(rest, card)
			end
		end
		for _, card in BattleMath.pickTeam(rest, size - kept) do
			table.insert(team, card)
		end
	end
	return team, kept
end

-- Validates a SetBattleTeam(mode, uids) request from a client. `uids` must be an array of at most `size` card uid
-- strings; repeats are dropped; `owns(uid)` must say the player owns each one as a pickable (unique hero) card.
-- Returns the mode and the clean uid list, or nil, nil and a player-facing reason. All or nothing.
function BattleMath.validateTeam(
	mode: unknown,
	uids: unknown,
	size: number,
	owns: (uid: string) -> boolean
): (TeamMode?, { string }?, string?)
	if mode ~= "auto" and mode ~= "custom" then
		return nil, nil, "Bad team mode"
	end
	if type(uids) ~= "table" then
		return nil, nil, "Bad team"
	end
	local raw = uids :: { [unknown]: unknown }
	local count = 0
	for key in raw do
		count += 1
		if count > size then
			return nil, nil, string.format("A team has at most %d cards", size)
		end
		if type(key) ~= "number" or key % 1 ~= 0 or key < 1 then
			return nil, nil, "Bad team"
		end
	end
	local clean: { string } = {}
	local seen: { [string]: boolean } = {}
	for i = 1, count do
		local uid = raw[i]
		if type(uid) ~= "string" or #uid > BattleMath.MAX_UID_LENGTH or not string.match(uid, "^%d+$") then
			return nil, nil, "Bad team" -- also a gap in the array (raw[i] == nil)
		end
		if not seen[uid] then
			if not owns(uid) then
				return nil, nil, "You can only pick cards you own (not villain cards)"
			end
			seen[uid] = true
			table.insert(clean, uid)
		end
	end
	return mode :: TeamMode, clean, nil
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
