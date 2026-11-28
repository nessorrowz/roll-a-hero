--!strict
-- All card rolls happen here, on the server, with one Random. The client only asks (toggle auto-roll,
-- pick a tier, reroll a grade) and shows results / odds.
--
-- Odds disclosure (paid rolls are paid random items): the server publishes two Player attributes,
--   Luck           = luck for the player's selected tier (tier.luckPower x LuckMultiplier)
--   LuckMultiplier = 1 + sum(bonuses), so the client can compute luck for any tier (e.g. the best
--                    unlocked tier used by paid rolls) as tier.luckPower x LuckMultiplier,
-- and the client runs the same RollMath.probabilities to show odds.

local Players = game:GetService("Players")

local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Game = require(Shared.Config.Game)
local Grades = require(Shared.Config.Grades)
local Rarities = require(Shared.Config.Rarities)
local Rebirths = require(Shared.Config.Rebirths)
local Tiers = require(Shared.Config.Tiers)
local Weather = require(Shared.Config.Weather)
local RollMath = require(Shared.RollMath)

local Remotes = require(script.Parent.Parent.Remotes)
local CardCatalog = require(script.Parent.CardCatalog)
local DataService = require(script.Parent.DataService)
local DataTemplate = require(script.Parent.DataTemplate)
local GamePasses = require(script.Parent.GamePasses)
local InventoryService = require(script.Parent.InventoryService)
local WeatherService = require(script.Parent.WeatherService)

type Profile = DataService.Profile

-- `name` is publicName (displayName or id), never workingName.
export type RollResult = {
	id: string,
	name: string,
	tier: string,
	rarity: string,
	rank: number,
	mutation: string,
	kept: boolean,
}

local RollService = {}

local MAX_STRING = 100
local MAX_PAID_ROLLS = 1000 -- sanity cap per GrantPaidRolls call
local LUCK_EPSILON = 1e-9
-- Keys a batch of rolls can change.
local ROLL_KEYS = { "stacks", "stats" }
local GRADE_KEYS = { "cards", "stacks", "nextCardUid", "gradeRerolls" }

local rng = Random.new()

-- Per-player state (cleared on leave).
local accumulator: { [Player]: number } = {} -- seconds banked toward the next auto-roll
local publishedLuck: { [Player]: number } = {}

-- Grades.list narrowed to RollMath's input type (Luau tables are invariant, so build the list once).
local gradeWeights: { RollMath.GradeWeight } = {}
for _, grade in Grades.list do
	table.insert(gradeWeights, { weight = grade.weight, luckBoosted = grade.luckBoosted })
end

-- Additive luck bonuses: skill, rebirth, weather, relics, timed luck boost, passes.
local function luckBonuses(player: Player, profile: Profile): { number }
	local data = profile.data
	local bonuses: { number } = {
		(data.skills.LuckPower or 0) * Game.SKILL.LuckPower.perLevel,
		Rebirths.luckBonus(data.rebirths),
		0, -- TODO(relics): relic luck bonus once relics exist (data.relics)
		GamePasses.perk(player, "luckBonus"),
	}
	local weather = WeatherService.active()
	if weather then
		table.insert(bonuses, weather.luck)
	end
	local boost = data.boosts.luck
	if boost and boost.expires > os.time() then
		table.insert(bonuses, boost.amount)
	end
	return bonuses
end

local function luckMultiplier(player: Player, profile: Profile): number
	return RollMath.luck(1, luckBonuses(player, profile))
end

-- The player's selected tier if it is valid and unlocked, else Coal.
local function selectedTier(profile: Profile): Tiers.Tier
	local data = profile.data
	local tier = Tiers.byId[data.selectedTier]
	if tier and data.unlockedTiers[tier.id] then
		return tier
	end
	return Tiers.list[1]
end

local function bestUnlockedTier(profile: Profile): Tiers.Tier
	local best = Tiers.list[1]
	for _, tier in Tiers.list do
		if profile.data.unlockedTiers[tier.id] and tier.order > best.order then
			best = tier
		end
	end
	return best
end

-- Luck for a tier (default: the selected tier). 0 if the player is not loaded.
function RollService.ComputeLuck(player: Player, tierId: string?): number
	local profile = DataService.Get(player)
	if not profile then
		return 0
	end
	local tier = if tierId then Tiers.byId[tierId] else selectedTier(profile)
	if not tier then
		return 0
	end
	return RollMath.luck(tier.luckPower, luckBonuses(player, profile))
end

-- Sets the Luck / LuckMultiplier attributes if luck changed.
local function publishLuck(player: Player)
	local profile = DataService.Get(player)
	if not profile then
		return
	end
	local multiplier = luckMultiplier(player, profile)
	local luck = selectedTier(profile).luckPower * multiplier
	local previous = publishedLuck[player]
	if previous == nil or math.abs(previous - luck) > LUCK_EPSILON then
		publishedLuck[player] = luck
		player:SetAttribute("Luck", luck)
		player:SetAttribute("LuckMultiplier", multiplier)
	end
end

-- One roll of `tier` at `luck`, granted to the profile. `allowSave` = false suppresses the rare-pull
-- SaveNow (paid rolls: PurchaseService saves right after granting).
local function rollOne(player: Player, profile: Profile, tier: Tiers.Tier, luck: number, allowSave: boolean): RollResult
	local data = profile.data
	local probs = RollMath.probabilities(tier.baseWeights, luck, Game.LUCK_EXPONENT)
	local index = RollMath.pick(probs, rng:NextNumber())
	local rank = index - 1
	local rarity = tier.rarities[index]
	local pool = CardCatalog.pool(tier.id, rarity) -- never empty: CardCatalog asserts at require time
	local charId = pool[rng:NextInteger(1, #pool)]

	-- Mutations only roll during their own weather, rarer for higher ranks.
	local mutation = Weather.NONE
	local weather = WeatherService.active()
	if weather then
		local chance = RollMath.mutationChance(weather.mutationChance, rank, Weather.MUTATION_RANK_MULT)
		if rng:NextNumber() < chance then
			mutation = weather.mutation.id
		end
	end

	local kept = InventoryService.AddPull(profile, charId, tier.id, mutation) == "stacked"

	data.stats.totalRolls += 1
	local order = Rarities.byId[rarity].order
	if order > data.stats.bestPull.order then
		data.stats.bestPull = { key = DataTemplate.stackKey(charId, tier.id, mutation), order = order }
	end

	if kept and allowSave and (rank == Tiers.TOP_RANK or mutation == Weather.DOOMED) then
		task.spawn(DataService.SaveNow, player, "rarePull")
	end

	return {
		id = charId,
		name = CardCatalog.publicName(charId),
		tier = tier.id,
		rarity = rarity,
		rank = rank,
		mutation = mutation,
		kept = kept,
	}
end

-- One roll of an unlocked tier. nil if the player is not loaded or the tier is locked/unknown.
-- Does not replicate or notify the client; callers batch that.
function RollService.RollOnce(player: Player, tierId: string): RollResult?
	local profile = DataService.Get(player)
	local tier = Tiers.byId[tierId]
	if not profile or not tier or not profile.data.unlockedTiers[tier.id] then
		return nil
	end
	return rollOne(player, profile, tier, RollService.ComputeLuck(player, tier.id), true)
end

-- Instant rolls of the best unlocked tier for a developer product. No SaveNow here: PurchaseService
-- saves right after (its receipt handling depends on that save's result).
function RollService.GrantPaidRolls(player: Player, n: number): { RollResult }
	local results: { RollResult } = {}
	local profile = DataService.Get(player)
	if not profile or n ~= n then
		return results
	end
	local count = math.clamp(math.floor(n), 0, MAX_PAID_ROLLS)
	local tier = bestUnlockedTier(profile)
	local luck = RollService.ComputeLuck(player, tier.id)
	for _ = 1, count do
		table.insert(results, rollOne(player, profile, tier, luck, false))
	end
	if #results > 0 then
		Remotes.event("RollResults"):FireClient(player, results)
		DataService.Replicate(player, ROLL_KEYS)
	end
	return results
end

-- Auto-roll step for one player: bank dt, roll once per full interval.
local function autoRollTick(player: Player, dt: number)
	local profile = DataService.Get(player)
	if not profile then
		return
	end
	publishLuck(player)

	local data = profile.data
	if not data.autoRoll then
		accumulator[player] = 0
		return
	end

	local tier = selectedTier(profile)
	local interval = RollMath.rollInterval(
		tier.rollInterval,
		(data.skills.RollSpeed or 0) * Game.SKILL.RollSpeed.perLevel,
		GamePasses.perk(player, "rollSpeedMult"),
		Game.MIN_ROLL_INTERVAL
	)
	-- Cap the bank so a lag spike cannot burst out many rolls at once.
	local banked = math.min((accumulator[player] or 0) + dt, interval * Game.ROLL_ACCUMULATOR_CAP)
	if banked < interval then
		accumulator[player] = banked
		return
	end

	local perInterval = math.max(1, math.floor(GamePasses.perk(player, "rollsPerTick")))
	local luck = RollService.ComputeLuck(player, tier.id)
	local results: { RollResult } = {}
	while banked >= interval do
		banked -= interval
		for _ = 1, perInterval do
			table.insert(results, rollOne(player, profile, tier, luck, true))
		end
	end
	accumulator[player] = banked

	-- One batch per tick per player.
	Remotes.event("RollResults"):FireClient(player, results)
	DataService.Replicate(player, ROLL_KEYS)
end

local function onToggleAutoRoll(player: Player, enabled: unknown)
	if not Remotes.allow(player, "ToggleAutoRoll", 4, 6) then
		return
	end
	if typeof(enabled) ~= "boolean" then
		return
	end
	local profile = DataService.Get(player)
	if not profile then
		return
	end
	profile.data.autoRoll = enabled
	accumulator[player] = 0
	DataService.Replicate(player, { "autoRoll" })
end

local function onSelectTier(player: Player, tierId: unknown)
	if not Remotes.allow(player, "SelectTier", 4, 6) then
		return
	end
	if typeof(tierId) ~= "string" or #tierId > MAX_STRING then
		return
	end
	local profile = DataService.Get(player)
	if not profile or not Tiers.byId[tierId] or not profile.data.unlockedTiers[tierId] then
		return
	end
	profile.data.selectedTier = tierId
	-- Do not carry time banked at another tier's interval.
	accumulator[player] = 0
	DataService.Replicate(player, { "selectedTier" })
	publishLuck(player)
end

-- (uidOrStackKey) -> (ok, gradeIdOrError, uid?)
local function onRerollGrade(player: Player, source: unknown): (boolean, string, string?)
	if not Remotes.allow(player, "RerollGrade", 3, 5) then
		return false, "Too fast"
	end
	if typeof(source) ~= "string" or #source > MAX_STRING then
		return false, "Bad request"
	end
	local profile = DataService.Get(player)
	if not profile then
		return false, "Data not loaded"
	end
	local data = profile.data
	if data.gradeRerolls <= 0 then
		return false, "No grade rerolls"
	end

	-- Resolve to a unique card before spending, so a full storage costs nothing.
	local uid: string
	if data.cards[source] then
		uid = source
	elseif (data.stacks[source] or 0) > 0 then
		local promoted = InventoryService.Promote(profile, source)
		if not promoted then
			return false, "Card storage full"
		end
		uid = promoted
	else
		return false, "Card not owned"
	end

	data.gradeRerolls -= 1
	local level = math.clamp(data.gradeLuckLevel, 0, Grades.MAX_LUCK_LEVEL)
	local probs = RollMath.gradeProbabilities(gradeWeights, level, Grades.LUCK_PER_LEVEL)
	local gradeId = Grades.list[RollMath.pick(probs, rng:NextNumber())].id
	data.cards[uid].g = gradeId

	DataService.Replicate(player, GRADE_KEYS)
	return true, gradeId, uid
end

function RollService.Start()
	Remotes.event("ToggleAutoRoll").OnServerEvent:Connect(onToggleAutoRoll)
	Remotes.event("SelectTier").OnServerEvent:Connect(onSelectTier)
	Remotes.func("RerollGrade").OnServerInvoke = onRerollGrade

	-- Luck depends on weather and passes too; republish when they change.
	DataService.Loaded:Connect(function(player)
		publishLuck(player)
	end)
	WeatherService.Changed:Connect(function()
		for _, player in Players:GetPlayers() do
			publishLuck(player)
		end
	end)
	GamePasses.Changed:Connect(function(player)
		publishLuck(player)
	end)

	Players.PlayerRemoving:Connect(function(player)
		accumulator[player] = nil
		publishedLuck[player] = nil
	end)

	task.spawn(function()
		local last = os.clock()
		while true do
			task.wait(Game.ROLL_TICK)
			local now = os.clock()
			local dt = now - last
			last = now
			for _, player in Players:GetPlayers() do
				-- One player's error must not stop everyone's rolls.
				local ok, err = pcall(autoRollTick, player, dt)
				if not ok then
					warn("[RollService] auto-roll failed for " .. player.Name .. ": " .. tostring(err))
				end
			end
		end
	end)
end

return RollService
