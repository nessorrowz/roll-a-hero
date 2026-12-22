--!strict
-- Money: online income loop, offline earnings, tier purchases, rebirths, plot placement and settings.
-- Money lives only in the save and reaches the client through DataSync (no Player attribute).

local Players = game:GetService("Players")

local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Game = require(Shared.Config.Game)
local Playtest = require(Shared.Config.Playtest)
local Rebirths = require(Shared.Config.Rebirths)
local Tiers = require(Shared.Config.Tiers)
local CardValue = require(Shared.CardValue)
local RollMath = require(Shared.RollMath)
local VillainValue = require(Shared.VillainValue)

local Remotes = require(script.Parent.Parent.Remotes)
local DataService = require(script.Parent.DataService)
local GamePasses = require(script.Parent.GamePasses)
local InventoryService = require(script.Parent.InventoryService)
local LuckService = require(script.Parent.LuckService)
local WeatherService = require(script.Parent.WeatherService)

type Profile = DataService.Profile

local EconomyService = {}

local INCOME_TICK = 1 -- seconds
local MONEY_SYNC_INTERVAL = 1 -- money is replicated at most this often (except right after spending)
local MAX_STRING = 100 -- longest string argument accepted from a client

-- Per-player state (cleared on leave). Fractions are carried so money and playSeconds stay whole numbers.
local moneyCarry: { [Player]: number } = {}
local secondsCarry: { [Player]: number } = {}
local moneyDirty: { [Player]: boolean } = {}
local lastMoneySync: { [Player]: number } = {}

-- Playtest income multiplier (Studio / test place only; 1 everywhere else).
local function playtestIncome(): number
	return if Playtest.active then Playtest.incomeMultiplier else 1
end

local function isFiniteNumber(value: number): boolean
	return value == value and value ~= math.huge and value ~= -math.huge
end

local function syncMoney(player: Player)
	moneyDirty[player] = nil
	lastMoneySync[player] = os.clock()
	DataService.Replicate(player, { "money" })
end

-- Replicates money now if the last sync was >= MONEY_SYNC_INTERVAL ago, else leaves it for the loop.
local function markMoneyDirty(player: Player)
	moneyDirty[player] = true
	if os.clock() - (lastMoneySync[player] or 0) >= MONEY_SYNC_INTERVAL then
		syncMoney(player)
	end
end

function EconomyService.AddMoney(player: Player, amount: number, reason: string)
	local profile = DataService.Get(player)
	if not profile then
		return
	end
	if not isFiniteNumber(amount) or amount < 0 then
		warn(string.format("[EconomyService] AddMoney(%s) rejected amount %s", reason, tostring(amount)))
		return
	end
	profile.data.money += math.floor(amount)
	markMoneyDirty(player)
end

-- Spends money if the player has enough. Does not replicate: callers replicate "money" with their other keys.
function EconomyService.SpendMoney(player: Player, amount: number): boolean
	local profile = DataService.Get(player)
	if not profile or not isFiniteNumber(amount) or amount < 0 then
		return false
	end
	if profile.data.money < amount then
		return false
	end
	profile.data.money -= amount
	return true
end

-- Income/s before any online-only bonus: sum over plot cards of money x level x grade x mutation (+ villain card
-- money), times the rebirth money boost. No weather, potions, boosts or passes (this is also the offline base).
function EconomyService.BaseIncome(profile: Profile): number
	local total = 0
	for _, card in InventoryService.PlotCards(profile) do
		total += CardValue.income(card.c, card.t, card.m, card.g, card.l)
	end
	-- Villain cards (CMB-02): moneyMultiplier x referenceMoney[highest tier] x star bonus (0 for hero cards).
	local data = profile.data
	total += VillainValue.plotIncome(InventoryService.PlotCards(profile), data.villains, data.unlockedTiers)
	return total * Rebirths.moneyMultiplier(profile.data.rebirths) * playtestIncome()
end

-- Online income/s: base x (1 + weather base money + Money Obtainment skill + money boost) x pass moneyMult.
function EconomyService.Income(player: Player): number
	local profile = DataService.Get(player)
	if not profile then
		return 0
	end
	local data = profile.data
	local bonus = 0
	local weather = WeatherService.active()
	if weather then
		bonus += weather.baseMoney
	end
	bonus += (data.skills.MoneyObtainment or 0) * Game.SKILL.MoneyObtainment.perLevel
	local boost = data.boosts.money
	if boost and boost.expires > os.time() then
		bonus += boost.amount
	end
	return EconomyService.BaseIncome(profile) * (1 + bonus) * GamePasses.perk(player, "moneyMult")
end

-- Removes timed boosts that have run out. Returns true if any were removed.
local function expireBoosts(profile: Profile, now: number): boolean
	local changed = false
	for key, boost in profile.data.boosts do
		if boost.expires < now then
			profile.data.boosts[key] = nil
			changed = true
		end
	end
	return changed
end

local function tick(player: Player, dt: number)
	local profile = DataService.Get(player)
	if not profile then
		return
	end
	local data = profile.data
	local now = os.time()

	if expireBoosts(profile, now) then
		DataService.Replicate(player, { "boosts" })
	end

	-- Whole seconds of play time; the fraction waits in secondsCarry.
	local seconds = (secondsCarry[player] or 0) + dt
	local wholeSeconds = math.floor(seconds)
	secondsCarry[player] = seconds - wholeSeconds
	data.stats.playSeconds += wholeSeconds

	-- Income is scaled by the real elapsed time, so a slow tick does not lose money.
	local earned = (moneyCarry[player] or 0) + EconomyService.Income(player) * dt
	local wholeMoney = math.floor(earned)
	moneyCarry[player] = earned - wholeMoney
	if wholeMoney > 0 then
		data.money += wholeMoney
		moneyDirty[player] = true
	end

	if moneyDirty[player] and os.clock() - (lastMoneySync[player] or 0) >= MONEY_SYNC_INTERVAL then
		syncMoney(player)
	end
end

local function onLoaded(player: Player, profile: Profile)
	InventoryService.PublishStorage(profile)
	if profile.isNew then
		return
	end
	local lastOnline = profile.data.lastOnline
	if lastOnline <= 0 then
		return
	end
	local elapsed = os.time() - lastOnline
	local coins = RollMath.offlineEarnings(
		elapsed,
		EconomyService.BaseIncome(profile),
		Game.OFFLINE_RATE,
		Game.OFFLINE_CAP,
		Game.OFFLINE_MIN
	)
	if coins > 0 then
		profile.data.money += coins
		syncMoney(player)
		Remotes.event("OfflineEarnings"):FireClient(player, coins, elapsed)
	end
end

local function notify(player: Player, message: string?)
	if message then
		Remotes.event("Notify"):FireClient(player, message)
	end
end

local function onBuyTier(player: Player, tierId: unknown)
	if not Remotes.allow(player, "BuyTier", 2, 3) then
		return
	end
	if typeof(tierId) ~= "string" or #tierId > MAX_STRING then
		return
	end
	local profile = DataService.Get(player)
	local tier = Tiers.byId[tierId]
	if not profile or not tier then
		return
	end
	local data = profile.data
	if data.unlockedTiers[tier.id] then
		return
	end
	-- Tiers are bought strictly in order: every lower tier must already be unlocked.
	for _, other in Tiers.list do
		if other.order < tier.order and not data.unlockedTiers[other.id] then
			notify(player, "Unlock " .. other.id .. " first")
			return
		end
	end
	if not EconomyService.SpendMoney(player, tier.price) then
		notify(player, "Not enough money")
		return
	end
	data.unlockedTiers[tier.id] = true
	data.selectedTier = tier.id -- a new tier is auto-selected (PROG-01)
	lastMoneySync[player] = os.clock()
	moneyDirty[player] = nil
	DataService.Replicate(player, { "money", "unlockedTiers", "selectedTier" })
	LuckService.refresh(player) -- the roll tier changed
	InventoryService.PlotChanged:Fire(player) -- villain stand income depends on the highest unlocked tier
	DataService.SaveNow(player, "buyTier")
end

local function onRebirth(player: Player)
	if not Remotes.allow(player, "Rebirth", 1, 2) then
		return
	end
	local profile = DataService.Get(player)
	if not profile then
		return
	end
	local data = profile.data
	if data.rebirths >= Rebirths.MAX then
		return
	end
	local cost = Rebirths.costs[data.rebirths + 1]
	if not cost or data.money < cost then
		notify(player, "Not enough money to rebirth")
		return
	end
	data.money = 0
	data.rebirths += 1
	moneyCarry[player] = 0
	lastMoneySync[player] = os.clock()
	moneyDirty[player] = nil
	DataService.Replicate(player, { "money", "rebirths" })
	LuckService.refresh(player) -- rebirth luck is a luck source
	InventoryService.PlotChanged:Fire(player) -- a rebirth can unlock a slot
	notify(player, string.format("Rebirth %d! Money x%.1f", data.rebirths, Rebirths.moneyMultiplier(data.rebirths)))
	DataService.SaveNow(player, "rebirth")
end

local PLOT_KEYS = { "plot", "cards", "stacks", "nextCardUid" }

local function onPlaceCard(player: Player, source: unknown, slot: unknown)
	if not Remotes.allow(player, "PlaceCard", 5, 10) then
		return
	end
	if typeof(source) ~= "string" or typeof(slot) ~= "string" or #source > MAX_STRING or #slot > 3 then
		return
	end
	local profile = DataService.Get(player)
	if not profile then
		return
	end
	local ok, err = InventoryService.Place(profile, source, slot)
	if ok then
		DataService.Replicate(player, PLOT_KEYS)
		InventoryService.PublishStorage(profile)
	else
		notify(player, err)
	end
end

local function onUnplaceCard(player: Player, slot: unknown)
	if not Remotes.allow(player, "UnplaceCard", 5, 10) then
		return
	end
	if typeof(slot) ~= "string" or #slot > 3 then
		return
	end
	local profile = DataService.Get(player)
	if not profile then
		return
	end
	local ok, err = InventoryService.Unplace(profile, slot)
	if ok then
		DataService.Replicate(player, { "plot" })
		InventoryService.PublishStorage(profile)
	else
		notify(player, err)
	end
end

local function onSetSetting(player: Player, key: unknown, value: unknown)
	if not Remotes.allow(player, "SetSetting", 4, 8) then
		return
	end
	local profile = DataService.Get(player)
	if not profile then
		return
	end
	local settings = profile.data.settings
	if key == "autoSellBelowRank" or key == "keepMutatedFromRank" then
		-- Whole number 0..Tiers.TOP_RANK.
		if typeof(value) ~= "number" or value ~= math.floor(value) or value < 0 or value > Tiers.TOP_RANK then
			return
		end
		if key == "autoSellBelowRank" then
			settings.autoSellBelowRank = value
		else
			settings.keepMutatedFromRank = value
		end
	elseif key == "autoSell" then
		if typeof(value) ~= "boolean" then
			return
		end
		settings.autoSell = value
	elseif key == "music" then
		if typeof(value) ~= "boolean" then
			return
		end
		settings.music = value
	else
		return
	end
	DataService.Replicate(player, { "settings" })
end

-- SellCards({ [stackKeyOrUid]: count }) -> (ok, coinsOrReason, soldCount?)
-- All or nothing. Placed, villain and LIMITED cards are rejected (InventoryService.Sell / CardRules.validateSell).
local function onSellCards(player: Player, request: unknown): (boolean, number | string, number?)
	if not Remotes.allow(player, "SellCards", 3, 5) then
		return false, "Too fast"
	end
	local profile = DataService.Get(player)
	if not profile then
		return false, "Data not loaded"
	end
	local coins, soldOrReason = InventoryService.Sell(profile, request)
	if not coins then
		return false, soldOrReason
	end
	profile.data.money += coins
	syncMoney(player)
	DataService.Replicate(player, { "stacks", "cards" })
	InventoryService.PublishStorage(profile)
	return true, coins, soldOrReason :: number
end

function EconomyService.Start()
	DataService.Loaded:Connect(onLoaded)
	Remotes.func("SellCards").OnServerInvoke = onSellCards

	Remotes.event("BuyTier").OnServerEvent:Connect(onBuyTier)
	Remotes.event("Rebirth").OnServerEvent:Connect(onRebirth)
	Remotes.event("PlaceCard").OnServerEvent:Connect(onPlaceCard)
	Remotes.event("UnplaceCard").OnServerEvent:Connect(onUnplaceCard)
	Remotes.event("SetSetting").OnServerEvent:Connect(onSetSetting)
	Remotes.expose("SellCards", onSellCards)
	Remotes.expose("BuyTier", onBuyTier)
	Remotes.expose("Rebirth", onRebirth)

	Players.PlayerRemoving:Connect(function(player)
		moneyCarry[player] = nil
		secondsCarry[player] = nil
		moneyDirty[player] = nil
		lastMoneySync[player] = nil
	end)

	task.spawn(function()
		local last = os.clock()
		while true do
			task.wait(INCOME_TICK)
			local now = os.clock()
			local dt = now - last
			last = now
			for _, player in Players:GetPlayers() do
				-- One player's error must not stop everyone's income.
				local ok, err = pcall(tick, player, dt)
				if not ok then
					warn("[EconomyService] tick failed for " .. player.Name .. ": " .. tostring(err))
				end
			end
		end
	end)
end

return EconomyService
