--!strict
-- CMB-01b villain-stage auto-battle. One zone per tower (Generated/Raids) on the map; standing in a zone fights
-- that tower's next uncleared stage with the player's battle team. The server runs everything:
--
--   * Zone membership comes from the character's position, checked every Battle.TICK seconds. The client sends
--     nothing about zones or fights. Its only battle remote is SetBattleTeam(mode, uids) (ana, Dec 22): "auto" =
--     the strongest cards, "custom" = the picked unique cards first, empty spots auto-filled (BattleMath.resolveTeam).
--     Ownership is checked when the team is set AND again at every fight start (sold cards drop out).
--   * Entering a zone starts a fight, staying continues it, leaving (or dying) cancels it. A lost fight retries
--     after Raids.retryTime with a freshly picked team.
--   * A won fight saves progress in data.battle[towerId] (stages cleared), pays Battle.CLEAR_PAY_SHARE (0) and,
--     on a boss stage, rolls the drop table (Battle.DROP_KINDS: villain cards only by default). The next stage then
--     starts at once; a fully cleared tower keeps fighting its boss (Battle.FARM_BOSS_AFTER_CLEAR).
--   * Every state change goes to the client in a "BattleProgress" event (Progress below). The client draws bars
--     from it with the same BattleMath.progress; the outcome is fixed when the fight starts.
--
-- Map: if Workspace has a `Towers` folder with Tower1..TowerN models (each with a `Zone` part), those are used, so
-- art can replace the grey boxes keeping these names. Otherwise grey boxes are built beside the plots.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Battle = require(Shared.Config.Battle)
local Raids = require(Shared.Config.Generated.Raids)
local SkillTree = require(Shared.Config.Generated.SkillTree)
local BattleMath = require(Shared.BattleMath)
local CardValue = require(Shared.CardValue)

local Remotes = require(script.Parent.Parent.Remotes)
local DataService = require(script.Parent.DataService)
local DataTemplate = require(script.Parent.DataTemplate)
local EconomyService = require(script.Parent.EconomyService)
local InventoryService = require(script.Parent.InventoryService)
local VillainService = require(script.Parent.VillainService)
local WeatherService = require(script.Parent.WeatherService)

type Profile = DataService.Profile

local BattleService = {}

-- Studio dev hook (tests/studio DevCommands /drops): multiplies every drop chance. Ignored outside Studio.
BattleService._dropBoost = 1

export type Phase = "idle" | "fight" | "retry" | "cleared" | "done"

-- What "BattleProgress" carries. Times are Workspace:GetServerTimeNow() seconds.
export type Progress = {
	phase: Phase, -- idle: not in a zone; fight; retry: lost, next try at endsAt; cleared: just won; done: nothing left
	tower: number, -- 0 when idle
	stage: number, -- stage index 1..stageCount
	stageId: string, -- "S1" | "S2" | "S3" | "Boss"
	stageCount: number,
	cleared: number, -- stages cleared in this tower (after this result)
	startedAt: number,
	endsAt: number,
	win: boolean, -- the fight's outcome (fixed at the start)
	enemyLost: number, -- BattleMath.Result fields, so the client can call BattleMath.progress
	teamLost: number,
	duration: number,
	armyHp: number, -- enemy HP split for the army / boss bars (BattleMath.splitHp)
	bossHp: number,
	teamAttack: number,
	teamHp: number,
	reward: number, -- coins paid (cleared only)
	drop: string, -- villain id dropped ("" = none; cleared only)
}

type Zone = { tower: Raids.Tower, part: BasePart }

type Fight = {
	tower: Raids.Tower,
	stage: number,
	phase: Phase, -- "fight" | "retry" | "done"
	result: BattleMath.Result,
	startedAt: number, -- os.clock()
	endsAt: number, -- os.clock(): fight end, or the retry time while phase == "retry"
	teamAttack: number,
	teamHp: number,
}

local zones: { Zone } = {}
local fights: { [Player]: Fight } = {}
local rng = Random.new()

local skillById: { [string]: SkillTree.Skill } = {}
for _, skill in SkillTree.skills do
	skillById[skill.id] = skill
end
local buffByName: { [string]: Raids.MutationBuff } = {}
for _, buff in Raids.mutationBuffs do
	buffByName[buff.name] = buff
end

local ZONE_SIZE = Vector3.new(26, 0.4, 26)
local ZONE_X = 190 -- east of the plots (PlotService puts them within x = +-124)
local ZONE_SPACING = 52
local COLORS = {
	zone = Color3.fromRGB(170, 60, 70),
	sign = Color3.fromRGB(45, 48, 60),
	text = Color3.fromRGB(240, 242, 248),
}

-- Map ----------------------------------------------------------------------------------------------------------------

local function part(name: string, size: Vector3, cframe: CFrame, color: Color3, parent: Instance): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Anchored = true
	p.Size = size
	p.CFrame = cframe
	p.Color = color
	p.Material = Enum.Material.SmoothPlastic
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Parent = parent
	return p
end

local function billboard(target: BasePart, title: string, body: string)
	local gui = Instance.new("BillboardGui")
	gui.Name = "Label"
	gui.Size = UDim2.fromOffset(220, 70)
	gui.StudsOffset = Vector3.new(0, 8, 0)
	gui.AlwaysOnTop = false
	gui.MaxDistance = 150
	local function line(name: string, text: string, y: number, height: number)
		local label = Instance.new("TextLabel")
		label.Name = name
		label.BackgroundTransparency = 1
		label.Size = UDim2.fromScale(1, height)
		label.Position = UDim2.fromScale(0, y)
		label.TextScaled = true
		label.Font = Enum.Font.BuilderSansBold
		label.TextColor3 = COLORS.text
		label.TextStrokeTransparency = 0.4
		label.Text = text
		label.Parent = gui
	end
	line("Title", title, 0, 0.6)
	line("Body", body, 0.6, 0.4)
	gui.Parent = target
end

local function buildTower(tower: Raids.Tower, cframe: CFrame, parent: Instance): Model
	local model = Instance.new("Model")
	model.Name = "Tower" .. tower.id
	local zone = part("Zone", ZONE_SIZE, cframe, COLORS.zone, model)
	zone.Material = Enum.Material.Neon
	zone.Transparency = 0.4
	zone.CanCollide = false
	zone.CanQuery = false
	local post = part("Sign", Vector3.new(1, 6, 1), cframe * CFrame.new(0, 3, -ZONE_SIZE.Z / 2), COLORS.sign, model)
	billboard(post, "Villain stage " .. tower.id, "Stand here to fight")
	model.PrimaryPart = zone
	model.Parent = parent
	return model
end

local function loadZones()
	local folder = Workspace:FindFirstChild("Towers")
	if not folder then
		local built = Instance.new("Folder")
		built.Name = "Towers"
		local count = #Raids.towers
		for i, tower in Raids.towers do
			local z = (i - (count + 1) / 2) * ZONE_SPACING
			buildTower(tower, CFrame.new(ZONE_X, ZONE_SIZE.Y / 2, z), built)
		end
		built.Parent = Workspace
		folder = built
	end
	assert(folder, "BattleService: no Towers folder")
	for _, tower in Raids.towers do
		local model = folder:FindFirstChild("Tower" .. tower.id)
		local zone = if model then model:FindFirstChild("Zone") else nil
		assert(zone and zone:IsA("BasePart"), "BattleService: Workspace.Towers needs Tower" .. tower.id .. ".Zone")
		zone:SetAttribute("Tower", tower.id)
		table.insert(zones, { tower = tower, part = zone })
	end
end

-- The zone the player's character stands in, or nil (no character, dead, or outside every zone).
local function zoneOf(player: Player): Zone?
	local character = player.Character
	if not character then
		return nil
	end
	local root = character:FindFirstChild("HumanoidRootPart")
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if not root or not root:IsA("BasePart") or not humanoid or humanoid.Health <= 0 then
		return nil
	end
	for _, zone in zones do
		local p = zone.part.CFrame:PointToObjectSpace(root.Position)
		local half = zone.part.Size / 2
		if math.abs(p.X) <= half.X and math.abs(p.Z) <= half.Z and p.Y >= -half.Y - 1 and p.Y <= Battle.ZONE_HEIGHT then
			return zone
		end
	end
	return nil
end

-- Team ---------------------------------------------------------------------------------------------------------------

-- Attack and HP multipliers of a mutation id (1, 1 when it has no battle buff).
local function mutationBuff(mutation: string): (number, number)
	local name = Battle.MUTATION_BUFF_NAMES[mutation]
	local buff = if name then buffByName[name] else nil
	if not buff then
		return 1, 1
	end
	return buff.attack, buff.hp
end

-- A card's battle attack and HP, or nil for a card without hero stats (villain, LIMITED, removed from the catalog).
local function statsOf(charId: string, tier: string, mutation: string): { attack: number, hp: number }?
	local stats = CardValue.stats(charId, tier)
	if not stats then
		return nil
	end
	local attack, hp = stats.attack, stats.hp
	if Battle.MUTATION_BUFF_SOURCE == "card" then
		local ma, mh = mutationBuff(mutation)
		attack *= ma
		hp *= mh
	end
	return { attack = attack, hp = hp }
end

-- Every card that may fight (Battle.TEAM_SOURCE), as BattleMath cards: unique cards keyed by uid, stack copies by
-- "stackKey#n" (up to a full team of copies per stack). Villain cards have no hero stats: skipped.
local function candidates(profile: Profile): { BattleMath.CardStats }
	local data = profile.data
	if Battle.TEAM_SOURCE == "placed" then
		local placed: { [DataTemplate.Card]: boolean } = {}
		for _, card in InventoryService.PlotCards(profile) do
			placed[card] = true
		end
		local cards: { [string]: DataTemplate.Card } = {}
		for uid, card in data.cards do
			if placed[card] then
				cards[uid] = card
			end
		end
		return BattleMath.candidates(cards, {}, Raids.cardsPerFight, statsOf)
	end
	return BattleMath.candidates(data.cards, data.stacks, Raids.cardsPerFight, statsOf)
end

-- Can this uid be picked for a custom team: a unique hero card the player owns (not a villain / LIMITED card).
local function pickable(profile: Profile, uid: string): boolean
	local card = profile.data.cards[uid]
	return card ~= nil and CardValue.stats(card.c, card.t) ~= nil
end

-- The saved team choice (repaired first if a corrupt save holds something else).
local function teamChoice(profile: Profile): (string, { string })
	local data = profile.data
	local choice = data.battleTeam
	if type(choice) ~= "table" or type(choice.uids) ~= "table" then
		choice = { mode = "auto", uids = {} }
		data.battleTeam = choice
	end
	return if choice.mode == "custom" then "custom" else "auto", choice.uids
end

-- Drops picks the player no longer owns (sold, or gone after a data fix) from the save. Returns true if any went.
local function prunePicks(profile: Profile): boolean
	local _, uids = teamChoice(profile)
	local kept: { string } = {}
	for _, uid in uids do
		if type(uid) == "string" and pickable(profile, uid) and not table.find(kept, uid) then
			table.insert(kept, uid)
		end
	end
	if #kept == #uids then
		return false
	end
	profile.data.battleTeam.uids = kept
	return true
end

-- The team for the next fight: auto = the strongest candidates; custom = the owned picks first, then auto-fill.
local function teamFor(player: Player, profile: Profile): { BattleMath.CardStats }
	if prunePicks(profile) then
		DataService.Replicate(player, { "battleTeam" })
	end
	local mode, uids = teamChoice(profile)
	local team = BattleMath.resolveTeam(candidates(profile), if mode == "custom" then uids else {}, Raids.cardsPerFight)
	return team
end

local function skillLevel(profile: Profile, id: string): number
	local skill = skillById[id]
	local level = profile.data.skills[id] or 0
	return if skill then math.clamp(level, 0, skill.maxLevel) else 0
end

local function modifiers(profile: Profile): BattleMath.Modifiers
	local attack, hp = 1, 1
	if Battle.MUTATION_BUFF_SOURCE == "weather" then
		local weather = WeatherService.active()
		if weather then
			attack, hp = mutationBuff(weather.mutation.id)
		end
	end
	return {
		damageLevel = skillLevel(profile, "UnitDamage"),
		damagePerLevel = skillById.UnitDamage.perLevel,
		healthLevel = skillLevel(profile, "UnitHealth"),
		healthPerLevel = skillById.UnitHealth.perLevel,
		skillAttackCap = Raids.buffCaps.skillAttack,
		skillHpCap = Raids.buffCaps.skillHp,
		mutationAttack = attack,
		mutationHp = hp,
	}
end

local function fightSpeed(profile: Profile): number
	local skill = skillById.RaidFightSpeed
	return BattleMath.fightSpeed(skillLevel(profile, "RaidFightSpeed"), skill.perLevel, skill.maxLevel)
end

-- Progress -----------------------------------------------------------------------------------------------------------

local function towerKey(tower: Raids.Tower): string
	return tostring(tower.id)
end

local function clearedOf(profile: Profile, tower: Raids.Tower): number
	local cleared = profile.data.battle[towerKey(tower)]
	return if type(cleared) == "number" then math.clamp(math.floor(cleared), 0, #tower.stages) else 0
end

-- Army and boss HP of a stage (groups named "Boss" are the boss).
local function stageHp(stage: Raids.Stage): (number, number)
	local army, boss = 0, 0
	for _, group in stage.groups do
		if group.enemy == "Boss" then
			boss += group.hp * group.count
		else
			army += group.hp * group.count
		end
	end
	return army, boss
end

local function send(player: Player, profile: Profile, fight: Fight?, phase: Phase, reward: number, drop: string)
	local serverNow = Workspace:GetServerTimeNow()
	local clockNow = os.clock()
	local progress: Progress
	if fight then
		local stage = fight.tower.stages[fight.stage]
		local army, boss = stageHp(stage)
		progress = {
			phase = phase,
			tower = fight.tower.id,
			stage = fight.stage,
			stageId = stage.id,
			stageCount = #fight.tower.stages,
			cleared = clearedOf(profile, fight.tower),
			startedAt = serverNow - (clockNow - fight.startedAt),
			endsAt = serverNow + (fight.endsAt - clockNow),
			win = fight.result.win,
			enemyLost = fight.result.enemyLost,
			teamLost = fight.result.teamLost,
			duration = fight.result.duration,
			armyHp = army,
			bossHp = boss,
			teamAttack = fight.teamAttack,
			teamHp = fight.teamHp,
			reward = reward,
			drop = drop,
		}
	else
		progress = {
			phase = "idle",
			tower = 0,
			stage = 0,
			stageId = "",
			stageCount = 0,
			cleared = 0,
			startedAt = serverNow,
			endsAt = serverNow,
			win = false,
			enemyLost = 0,
			teamLost = 0,
			duration = 0,
			armyHp = 0,
			bossHp = 0,
			teamAttack = 0,
			teamHp = 0,
			reward = 0,
			drop = "",
		}
	end
	Remotes.event("BattleProgress"):FireClient(player, progress)
end

-- Fights -------------------------------------------------------------------------------------------------------------

-- The stage to fight next in a tower, or nil when it is fully cleared and boss farming is off.
local function nextStage(profile: Profile, tower: Raids.Tower): number?
	local cleared = clearedOf(profile, tower)
	if cleared < #tower.stages then
		return cleared + 1
	end
	return if Battle.FARM_BOSS_AFTER_CLEAR then #tower.stages else nil
end

local function startFight(player: Player, profile: Profile, tower: Raids.Tower)
	local index = nextStage(profile, tower)
	local now = os.clock()
	if not index then
		local done: Fight = {
			tower = tower,
			stage = #tower.stages,
			phase = "done",
			result = BattleMath.resolve(0, 0, 0, 0, 0, 1),
			startedAt = now,
			endsAt = now,
			teamAttack = 0,
			teamHp = 0,
		}
		fights[player] = done
		send(player, profile, done, "done", 0, "")
		return
	end
	local stage = tower.stages[index]
	local team = teamFor(player, profile)
	local attack, hp = BattleMath.teamStats(team, modifiers(profile))
	local result =
		BattleMath.resolve(attack, hp, stage.totalAttack, stage.totalHp, Raids.minFightTime, fightSpeed(profile))
	local fight: Fight = {
		tower = tower,
		stage = index,
		phase = "fight",
		result = result,
		startedAt = now,
		endsAt = now + result.duration,
		teamAttack = attack,
		teamHp = hp,
	}
	fights[player] = fight
	send(player, profile, fight, "fight", 0, "")
end

-- Grants one drop. Returns true if the player got something.
local function grantDrop(profile: Profile, drop: Raids.BossDrop): boolean
	if drop.kind ~= "villain" then
		return false -- relic / limited: not in January (Battle.DROP_KINDS keeps them from being rolled)
	end
	return VillainService.Grant(profile, drop.id) ~= nil
end

-- Rolls a stage's drop table. Returns the villain id granted ("" = none).
local function rollDrops(profile: Profile, stage: Raids.Stage): string
	local drops = stage.bossDrops
	if not drops then
		return ""
	end
	local boost = if RunService:IsStudio() then BattleService._dropBoost else 1
	local granted = ""
	for _, drop in drops do
		if Battle.DROP_KINDS[drop.kind] and rng:NextNumber() < drop.chance * boost then
			if grantDrop(profile, drop) and drop.kind == "villain" then
				granted = drop.id
			end
		end
	end
	return granted
end

local function finishFight(player: Player, profile: Profile, fight: Fight)
	if not fight.result.win then
		fight.phase = "retry"
		fight.endsAt = os.clock() + Raids.retryTime
		send(player, profile, fight, "retry", 0, "")
		return
	end
	local tower = fight.tower
	local stage = tower.stages[fight.stage]
	if fight.stage > clearedOf(profile, tower) then
		profile.data.battle[towerKey(tower)] = fight.stage
		DataService.Replicate(player, { "battle" })
	end
	-- CLEAR_PAY_SHARE = 0 (ana, Dec 22): no stage money for now, drops are the reward.
	local reward = if Battle.CLEAR_PAY_SHARE > 0
		then math.floor(EconomyService.Income(player) * stage.clearTime * Battle.CLEAR_PAY_SHARE)
		else 0
	if reward > 0 then
		EconomyService.AddMoney(player, reward, "battle")
	end
	local drop = rollDrops(profile, stage)
	send(player, profile, fight, "cleared", reward, drop)
	startFight(player, profile, tower)
end

local function cancel(player: Player)
	if fights[player] then
		fights[player] = nil
		local profile = DataService.Get(player)
		if profile then
			send(player, profile, nil, "idle", 0, "")
		end
	end
end

local function tick(player: Player)
	local profile = DataService.Get(player)
	if not profile then
		fights[player] = nil
		return
	end
	local zone = zoneOf(player)
	local fight = fights[player]
	if fight and (not zone or zone.tower ~= fight.tower) then
		cancel(player)
		fight = nil
	end
	if not zone then
		return
	end
	if not fight then
		startFight(player, profile, zone.tower)
		return
	end
	if fight.phase ~= "done" and os.clock() >= fight.endsAt then
		if fight.phase == "fight" then
			finishFight(player, profile, fight)
		else
			startFight(player, profile, fight.tower) -- retry with a freshly picked team
		end
	end
end

-- Remotes ------------------------------------------------------------------------------------------------------------

-- SetBattleTeam(mode: "auto" | "custom", uids: { string }) from the battle team picker. All or nothing: a bad or
-- not-owned uid rejects the whole request (Notify says why). The uids are kept in auto mode too, so switching back
-- to custom restores them. Applies from the next fight.
local function onSetBattleTeam(player: Player, mode: unknown, uids: unknown)
	if not Remotes.allow(player, "SetBattleTeam", 2, 4) then
		return
	end
	local profile = DataService.Get(player)
	if not profile then
		return
	end
	local cleanMode, cleanUids, reason = BattleMath.validateTeam(mode, uids, Raids.cardsPerFight, function(uid)
		return pickable(profile, uid)
	end)
	if not cleanMode or not cleanUids then
		Remotes.event("Notify"):FireClient(player, reason or "Bad team")
		DataService.Replicate(player, { "battleTeam" }) -- puts the client's picker back in step
		return
	end
	profile.data.battleTeam = { mode = cleanMode, uids = cleanUids }
	DataService.Replicate(player, { "battleTeam" })
end

-- Stages cleared per tower id (for dev tools and other services).
function BattleService.Cleared(player: Player, towerId: number): number
	local profile = DataService.Get(player)
	local tower = Raids.towers[towerId]
	return if profile and tower then clearedOf(profile, tower) else 0
end

function BattleService.Start()
	loadZones()
	Remotes.event("SetBattleTeam").OnServerEvent:Connect(onSetBattleTeam)
	Remotes.expose("SetBattleTeam", onSetBattleTeam)
	Players.PlayerRemoving:Connect(function(player)
		fights[player] = nil
	end)
	task.spawn(function()
		while true do
			task.wait(Battle.TICK)
			for _, player in Players:GetPlayers() do
				-- One player's error must not stop everyone's fights.
				local ok, err = pcall(tick, player)
				if not ok then
					fights[player] = nil
					warn("[BattleService] tick failed for " .. player.Name .. ": " .. tostring(err))
				end
			end
		end
	end)
	print("[Battle] " .. #zones .. " villain stages ready")
end

return BattleService
