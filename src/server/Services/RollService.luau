--!strict
-- All card rolls happen here, on the server, with one Random. The client only asks (toggle auto-roll,
-- pick a tier, reroll a grade) and shows results / odds.
--
-- Odds disclosure (paid rolls are paid random items): LuckService publishes the `Luck` and `LuckBreakdown`
-- Player attributes, and every roll here goes through RollMath.currentOdds, the same function the client's
-- odds panel calls with `Luck`. EVERY roll, free or paid, uses the selected tier (LuckService.selectedTier),
-- so the odds shown from `Luck` are always the odds of the next roll. Do not add a roll path that uses a
-- different tier or luck without disclosing its odds.

local Players = game:GetService("Players")

local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Game = require(Shared.Config.Game)
local Grades = require(Shared.Config.Grades)
local Rarities = require(Shared.Config.Rarities)
local Tiers = require(Shared.Config.Tiers)
local Weather = require(Shared.Config.Weather)
local RollMath = require(Shared.RollMath)
local VillainValue = require(Shared.VillainValue)

local Remotes = require(script.Parent.Parent.Remotes)
local CardCatalog = require(script.Parent.CardCatalog)
local DataService = require(script.Parent.DataService)
local DataTemplate = require(script.Parent.DataTemplate)
local EconomyService = require(script.Parent.EconomyService)
local GamePasses = require(script.Parent.GamePasses)
local InventoryService = require(script.Parent.InventoryService)
local LuckService = require(script.Parent.LuckService)
local WeatherService = require(script.Parent.WeatherService)

type Profile = DataService.Profile

-- `name` is publicName (displayName or id). `kept` = the pull went into storage; `sold` = it was sold on the spot
-- (auto-sell, or the cheapest card when storage was full). `coins` = money any sale during this pull paid.
export type RollResult = {
	id: string,
	name: string,
	tier: string,
	rarity: string,
	rank: number,
	mutation: string,
	kept: boolean,
	sold: boolean,
	coins: number,
}

local RollService = {}

local MAX_STRING = 100
local MAX_PAID_ROLLS = 1000 -- sanity cap per GrantPaidRolls call
-- Keys a batch of rolls can change.
local ROLL_KEYS = { "stacks", "stats" }
local GRADE_KEYS = { "cards", "stacks", "nextCardUid", "gradeRerolls" }

local rng = Random.new()

-- 5% slack on a manual roll so a client tapping exactly on its own countdown is not dropped by network jitter.
local MANUAL_SLACK = 0.05

-- Per-player state (cleared on leave).
-- The ONE roll clock: seconds banked toward the next roll. Auto-roll and the manual Roll button both spend it
-- (RollMath.takeAutoRolls / takeManualRoll), so together they never exceed one roll per interval.
-- A player with no entry yet (just joined) starts with one interval banked: the first roll is ready at once.
local rollBank: { [Player]: number } = {}

-- Grades.list narrowed to RollMath's input type (Luau tables are invariant, so build the list once).
local gradeWeights: { RollMath.GradeWeight } = {}
for _, grade in Grades.list do
	table.insert(gradeWeights, { weight = grade.weight, luckBoosted = grade.luckBoosted })
end

-- Luck for a tier (default: the selected tier). 0 if the player is not loaded. Kept for callers of the old API;
-- the formula lives in LuckService.
function RollService.ComputeLuck(player: Player, tierId: string?): number
	return LuckService.luck(player, tierId)
end

-- Auto-roll interval: a player stat (Roll Speed skill level, pass speed-up), never the tier's rollInterval.
function RollService.Interval(player: Player, profile: Profile): number
	return RollMath.rollInterval(
		Game.ROLL_INTERVAL_BASE,
		(profile.data.skills.RollSpeed or 0) * Game.ROLL_INTERVAL_STEP,
		GamePasses.perk(player, "rollSpeedMult"),
		Game.ROLL_INTERVAL_MIN
	)
end

-- One pull from `rollTier`'s Roll at `luck`, granted to the profile. The pull first lands on a tier (the roll tier
-- or a lower one, Tiers.landing), then rolls a rarity with the LANDED tier's odds at the same luck; the odds panel
-- shows exactly these two steps. `allowSave` = false suppresses the rare-pull SaveNow (paid rolls:
-- PurchaseService saves right after granting).
local function rollOne(
	player: Player,
	profile: Profile,
	rollTier: Tiers.Tier,
	luck: number,
	allowSave: boolean
): RollResult
	local data = profile.data
	local tier = Tiers.pickLanding(rollTier.id, rng:NextNumber()).tier
	local outcome = RollMath.pickOdds(RollMath.currentOdds(tier, luck, Game.LUCK_EXPONENT), rng:NextNumber())
	local rank = outcome.rank
	local rarity = outcome.rarity
	local pool = CardCatalog.pool(tier.id, rarity) -- never empty: CardCatalog asserts at require time
	local charId = pool[rng:NextInteger(1, #pool)]

	-- Mutations only roll during their own weather, rarer for higher ranks.
	local mutation = Weather.NONE
	local weather = WeatherService.active()
	if weather then
		-- Doomsday: chanceLowest at rank 0, chanceTop at the top rank (Config/Weather fills both from the sheet).
		local chance =
			RollMath.mutationChance(weather.mutationChance, rank, Weather.MUTATION_RANK_MULT, weather.mutationChanceTop)
		if rng:NextNumber() < chance then
			mutation = weather.mutation.id
		end
	end

	local pull, coins = InventoryService.AddPull(profile, charId, tier.id, mutation)
	local kept = pull == "stacked"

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
		sold = not kept,
		coins = coins,
	}
end

-- Sends a batch of results to the client, pays out the batch's sales and publishes the changed keys.
local function deliver(player: Player, profile: Profile, results: { RollResult })
	if #results == 0 then
		return
	end
	local coins = 0
	for _, result in results do
		coins += result.coins
	end
	if coins > 0 then
		EconomyService.AddMoney(player, coins, "sell")
	end
	Remotes.event("RollResults"):FireClient(player, results)
	DataService.Replicate(player, ROLL_KEYS)
	InventoryService.PublishStorage(profile)
end

-- One roll of the player's SELECTED tier at the published luck (the odds the panel shows). nil if the player is
-- not loaded. No other tier can be rolled here: odds are only disclosed for the selected tier.
-- Does not spend the roll clock, replicate or notify the client; callers own that.
function RollService.RollOnce(player: Player): RollResult?
	local profile = DataService.Get(player)
	if not profile then
		return nil
	end
	return rollOne(player, profile, LuckService.selectedTier(profile), LuckService.rollLuck(player), true)
end

-- Instant rolls of the player's SELECTED tier for a developer product: the same tier and luck the odds
-- panel shows (the `Luck` attribute), so paid-roll odds are disclosed at the source. No SaveNow here: PurchaseService
-- saves right after (its receipt handling depends on that save's result).
function RollService.GrantPaidRolls(player: Player, n: number): { RollResult }
	local results: { RollResult } = {}
	local profile = DataService.Get(player)
	if not profile or n ~= n then
		return results
	end
	local count = math.clamp(math.floor(n), 0, MAX_PAID_ROLLS)
	local tier = LuckService.selectedTier(profile)
	local luck = LuckService.rollLuck(player)
	for _ = 1, count do
		table.insert(results, rollOne(player, profile, tier, luck, false))
	end
	deliver(player, profile, results)
	return results
end

local function rollsPerInterval(player: Player): number
	return math.max(1, math.floor(GamePasses.perk(player, "rollsPerTick")))
end

-- `rolls` intervals' worth of pulls (each x the Double Roll perk) of the selected tier at the published luck.
local function rollBatch(player: Player, profile: Profile, rolls: number)
	local perInterval = rollsPerInterval(player)
	local tier = LuckService.selectedTier(profile)
	local luck = LuckService.rollLuck(player)
	local results: { RollResult } = {}
	for _ = 1, rolls * perInterval do
		table.insert(results, rollOne(player, profile, tier, luck, true))
	end
	deliver(player, profile, results)
end

-- Roll-clock step for one player: bank dt (also with auto-roll off, so the manual button has its budget), and
-- with auto-roll on spend every full interval. With auto-roll off the bank holds at most one interval (one
-- manual roll ready); with it on, Game.ROLL_ACCUMULATOR_CAP intervals so a lag spike cannot burst many rolls.
local function rollTick(player: Player, dt: number)
	local profile = DataService.Get(player)
	if not profile then
		return
	end
	local auto = profile.data.autoRoll
	local interval = RollService.Interval(player, profile)
	local cap = if auto then Game.ROLL_ACCUMULATOR_CAP else 1
	local bank = RollMath.bankRollTime(rollBank[player] or interval, dt, interval, cap)
	if not auto then
		rollBank[player] = bank
		return
	end
	local due
	due, bank = RollMath.takeAutoRolls(bank, interval)
	rollBank[player] = bank
	if due > 0 then
		rollBatch(player, profile, due) -- one batch per tick per player
	end
end

-- Manual roll button: one roll (x the Double Roll perk) of the selected tier, paid from the same roll clock as
-- auto-roll. With auto-roll on, a tap takes the next auto roll's time instead of adding a roll, so tapping can
-- never out-roll the timer. Works with auto-roll on or off.
local function onRollOnce(player: Player)
	if not Remotes.allow(player, "RollOnce", 2, 3) then
		return
	end
	local profile = DataService.Get(player)
	if not profile then
		return
	end
	local interval = RollService.Interval(player, profile)
	local ok, bank = RollMath.takeManualRoll(rollBank[player] or interval, interval, MANUAL_SLACK)
	if not ok then
		return
	end
	rollBank[player] = bank
	rollBatch(player, profile, 1)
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
	-- The roll clock keeps running: toggling never adds or removes banked time beyond the caps in rollTick.
	profile.data.autoRoll = enabled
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
	-- The interval is a player stat, so banked time carries over to the new tier.
	DataService.Replicate(player, { "selectedTier" })
	LuckService.refresh(player)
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

	-- Villain cards have no grade (CMB-02): refuse before spending a reroll.
	local card = data.cards[source]
	if card and card.t == VillainValue.TIER then
		return false, "Villain cards can't be graded"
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
	InventoryService.PublishStorage(profile)
	for _, placedUid in data.plot do
		if placedUid == uid then
			InventoryService.PlotChanged:Fire(player) -- a placed card's income changed
		end
	end
	return true, gradeId, uid
end

function RollService.Start()
	Remotes.event("ToggleAutoRoll").OnServerEvent:Connect(onToggleAutoRoll)
	Remotes.event("SelectTier").OnServerEvent:Connect(onSelectTier)
	Remotes.event("RollOnce").OnServerEvent:Connect(onRollOnce)
	Remotes.func("RerollGrade").OnServerInvoke = onRerollGrade
	Remotes.expose("RerollGrade", onRerollGrade)
	-- Luck and its republishing (load, weather, passes, boosts) live in LuckService, started by Main.

	Players.PlayerRemoving:Connect(function(player)
		rollBank[player] = nil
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
				local ok, err = pcall(rollTick, player, dt)
				if not ok then
					warn("[RollService] auto-roll failed for " .. player.Name .. ": " .. tostring(err))
				end
			end
		end
	end)
end

return RollService
