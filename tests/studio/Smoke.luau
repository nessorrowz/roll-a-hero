--!strict
-- One-command smoke test of the core game for Studio Play (dev project only: tests/studio never ships).
-- Run with the chat command `/smoke` or `_G.Dev.smoke()` in the server command bar (DevCommands.server.luau).
--
-- It backs up the calling player's save, runs every check on a fresh save (Dev.resetData) through the real server
-- functions (the services' public APIs and, through Remotes._handlers, the exact functions the client remotes call,
-- rate limits and validation included), then puts the backup back and saves it. If the player leaves mid-run, the
-- backup is put back before the leave save.
--
-- Output: one `PASS name` or `FAIL name: detail` line per check, then `SMOKE: N passed, M failed` as the last line.
-- Takes about a minute (remote rate limits are respected, and check 7 fights a real 10 s villain stage).

local Players = game:GetService("Players")
local ServerScriptService = game:GetService("ServerScriptService")
local Workspace = game:GetService("Workspace")

local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Battle = require(Shared.Config.Battle)
local Game = require(Shared.Config.Game)
local Raids = require(Shared.Config.Generated.Raids)
local Rebirths = require(Shared.Config.Rebirths)
local Skills = require(Shared.Config.Skills)
local Tiers = require(Shared.Config.Tiers)
local Villains = require(Shared.Config.Generated.Villains)
local Weather = require(Shared.Config.Weather)
local BattleMath = require(Shared.BattleMath)
local CardRules = require(Shared.CardRules)
local CardValue = require(Shared.CardValue)
local MoneyFormat = require(Shared.Util.MoneyFormat)

local Server = ServerScriptService:WaitForChild("Server")
local Services = Server:WaitForChild("Services")
local Remotes = require(Server:WaitForChild("Remotes"))
local BattleService = require(Services:WaitForChild("BattleService"))
local CardCatalog = require(Services:WaitForChild("CardCatalog"))
local DataService = require(Services:WaitForChild("DataService"))
local DataTemplate = require(Services:WaitForChild("DataTemplate"))
local EconomyService = require(Services:WaitForChild("EconomyService"))
local GamePasses = require(Services:WaitForChild("GamePasses"))
local InventoryService = require(Services:WaitForChild("InventoryService"))
local LuckService = require(Services:WaitForChild("LuckService"))
local PlotService = require(Services:WaitForChild("PlotService"))
local RollService = require(Services:WaitForChild("RollService"))
local VillainService = require(Services:WaitForChild("VillainService"))
local WeatherService = require(Services:WaitForChild("WeatherService"))

type Profile = DataService.Profile
type Save = DataTemplate.Save

-- The DevCommands functions the smoke test goes through (the same dev paths the chat commands use).
export type DevApi = {
	tier: (tierId: string, who: Player?) -> (),
	resetData: (who: Player?) -> (),
}

local Smoke = {}

-- Expected values straight from the test plan (not read back from config, so a config change is caught).
local EXPECT = {
	schema = 3,
	baseSlots = 3,
	plotSlots = 12,
	baseStorage = 100,
	storagePerLevel = 25,
	maxRebirths = 15,
	rebirthMoney = 1.1,
	rebirthLuck = 0.02,
	normalWeathers = 12,
	doomsdays = 2,
	rolls = 200,
}

local REMOTE_GAP = 1.1 -- seconds between two calls of the same remote handler (every limit is >= 1/s)
local BATTLE_TIMEOUT = 45 -- seconds to wait for the live tower 1 S1 clear
local EPS = 1e-6

local running = false

local function deepCopy<T>(value: T): T
	if type(value) ~= "table" then
		return value
	end
	local copy = {}
	for k, v in value :: any do
		copy[k] = deepCopy(v)
	end
	return copy :: any
end

local function near(a: number, b: number): boolean
	return math.abs(a - b) <= EPS * math.max(1, math.abs(a), math.abs(b))
end

-- Fails the current check with `detail` unless `ok`.
local function expect(ok: boolean, detail: string)
	if not ok then
		error(detail, 0)
	end
end

-- Sum of the additive luck sources (rebirth, skill, weather, ...).
local function addSum(player: Player): number
	local sum = 0
	for _, entry in LuckService.sources(player) do
		if entry.kind == "add" then
			sum += entry.value
		end
	end
	return sum
end

local function luckAttr(player: Player): number
	local value = player:GetAttribute("Luck")
	return if type(value) == "number" then value else -1
end

-- Stack key of the first character that rolls at a tier's per-tier rank (0..5) with no mutation.
local function cardKey(tierId: string, rank: number): (string, string)
	local tier = Tiers.byId[tierId]
	local charId = CardCatalog.pool(tierId, tier.rarities[rank + 1])[1]
	assert(charId, "no " .. tierId .. " character at rank " .. rank)
	return DataTemplate.stackKey(charId, tierId, Weather.NONE), charId
end

-- Open and total stands on the player's plot ("open" = State is not "locked"), or nil if there is no plot.
local function standCounts(player: Player): (number?, number)
	local index = PlotService.PlotOf(player)
	local plots = Workspace:FindFirstChild("Plots")
	local plot = if index and plots then plots:FindFirstChild("Plot" .. index) else nil
	if not plot then
		return nil, 0
	end
	local open, total = 0, 0
	for _, child in plot:GetChildren() do
		if string.match(child.Name, "^Stand%d+$") then
			total += 1
			if child:GetAttribute("State") ~= "locked" then
				open += 1
			end
		end
	end
	return open, total
end

local function standState(player: Player, slot: number): unknown
	local index = PlotService.PlotOf(player)
	local plots = Workspace:FindFirstChild("Plots")
	local plot = if index and plots then plots:FindFirstChild("Plot" .. index) else nil
	local stand = if plot then plot:FindFirstChild("Stand" .. slot) else nil
	return if stand then stand:GetAttribute("State") else nil
end

function Smoke.run(player: Player, dev: DevApi): (number, number)
	if running then
		warn("[Smoke] already running")
		return 0, 0
	end
	local startProfile = DataService.Get(player)
	if not startProfile then
		warn("[Smoke] " .. player.Name .. "'s data is not loaded yet")
		return 0, 0
	end
	running = true
	local profile: Profile = startProfile

	-- Backup --------------------------------------------------------------------------------------------------------
	local backup: Save = deepCopy(profile.data)
	local backupDevSlots = InventoryService._devSlots[player]
	local startWeather = WeatherService.active()
	local startWeatherEnds = WeatherService.endsAt()
	local restored = false

	local function restore()
		if restored then
			return
		end
		restored = true
		local data: Save = deepCopy(backup)
		data.receipts = profile.data.receipts -- keep receipts granted during the run (never grant twice)
		profile.data = data
		InventoryService._devSlots[player] = backupDevSlots
	end
	-- If the player leaves mid-run, put the backup back before the leave save.
	local releasing = DataService.Releasing:Connect(function(leaving: Player)
		if leaving == player then
			restore()
		end
	end)

	print(string.format("[Smoke] running on %s (save backed up; restored and saved at the end)", player.Name))
	InventoryService._devSlots[player] = nil -- the /slots override would hide the real slot count

	local passed, failed = 0, 0
	local lastCall: { [string]: number } = {}

	-- Calls the server function behind a client remote, as `player`, spacing calls so the rate limit never drops one.
	local function remote(name: string, ...: any): ...any
		local handler = Remotes._handlers[name]
		assert(handler, "no handler exposed for remote " .. name)
		local last = lastCall[name]
		if last then
			local wait = REMOTE_GAP - (os.clock() - last)
			if wait > 0 then
				task.wait(wait)
			end
		end
		lastCall[name] = os.clock()
		return handler(player, ...)
	end

	-- A fresh save (Dev.resetData: new save, receipts kept) with no money changes pending.
	local function fresh(): Save
		dev.resetData(player)
		local current = DataService.Get(player)
		assert(current == profile, "profile changed (did the player leave?)")
		return profile.data
	end

	local function setMoney(amount: number)
		profile.data.money = amount
		DataService.Replicate(player, { "money" })
	end

	local function check(name: string, fn: () -> ())
		local ok, err = pcall(fn)
		if ok then
			passed += 1
			print("PASS " .. name)
		else
			failed += 1
			warn("FAIL " .. name .. ": " .. tostring(err))
		end
	end

	local extraSlots = GamePasses.perk(player, "extraSlots")
	local extraStorage = GamePasses.perk(player, "extraStorage")

	-- 1. Fresh data ---------------------------------------------------------------------------------------------------
	check("fresh data shape (schema 3, 3 of 12 slots, money 0, storage 100)", function()
		local data = fresh()
		expect(data.schemaVersion == EXPECT.schema, "schemaVersion " .. data.schemaVersion)
		expect(DataTemplate.SCHEMA_VERSION == EXPECT.schema, "SCHEMA_VERSION " .. DataTemplate.SCHEMA_VERSION)
		expect(data.money == 0, "money " .. data.money)
		expect(data.rebirths == 0, "rebirths " .. data.rebirths)
		expect(Game.PLOT_SLOTS == EXPECT.plotSlots, "PLOT_SLOTS " .. Game.PLOT_SLOTS)
		local slots = InventoryService.SlotCount(profile, player)
		expect(slots == EXPECT.baseSlots + extraSlots, "SlotCount " .. slots)
		task.wait(0.3) -- PlotService redraws on PlotChanged
		local open, total = standCounts(player)
		expect(open ~= nil, "player has no plot")
		expect(total == EXPECT.plotSlots and open == slots, string.format("stands: %s open of %d", open, total))
		local max = InventoryService.StorageMax(profile)
		expect(max == EXPECT.baseStorage + extraStorage, "StorageMax " .. max)
		expect(
			player:GetAttribute("StorageMax") == max,
			"StorageMax attribute " .. tostring(player:GetAttribute("StorageMax"))
		)
		expect(
			player:GetAttribute("StorageUsed") == 0,
			"StorageUsed attribute " .. tostring(player:GetAttribute("StorageUsed"))
		)
	end)

	-- 2. Gold rolls ---------------------------------------------------------------------------------------------------
	check("200 Gold rolls land on Gold or lower, Gold most common, always-kept never sold", function()
		local data = fresh()
		dev.tier("Gold", player)
		local gold = Tiers.byId.Gold
		expect(data.unlockedTiers.Gold == true and data.selectedTier == "Gold", "Dev.tier did not unlock Gold")
		local counts: { [string]: number } = {}
		for i = 1, EXPECT.rolls do
			local result = RollService.RollOnce(player) -- selected tier = Gold (Dev.tier above)
			expect(result ~= nil, "RollOnce returned nil at roll " .. i)
			local r: RollService.RollResult = result :: any
			local tier = Tiers.byId[r.tier]
			expect(tier ~= nil and tier.order <= gold.order, "roll " .. i .. " landed on " .. r.tier)
			counts[r.tier] = (counts[r.tier] or 0) + 1
			local kept =
				CardRules.alwaysKept(r.rank, r.mutation, data.settings, Tiers.TOP_RANK, Weather.NONE, Weather.DOOMED)
			expect(
				not (kept and r.sold),
				string.format("always-kept %s %s (%s) was sold", r.tier, r.rarity, r.mutation)
			)
		end
		local goldCount = counts.Gold or 0
		for tierId, n in counts do
			expect(tierId == "Gold" or n < goldCount, string.format("%s %d >= Gold %d", tierId, n, goldCount))
		end
		DataService.Replicate(player, { "stacks", "stats" })
		InventoryService.PublishStorage(profile)
	end)

	-- 3. BuyTier ------------------------------------------------------------------------------------------------------
	check("BuyTier refused without money, deducts the exact price", function()
		local data = fresh()
		local tier = Tiers.list[2]
		expect(tier.price > 0, tier.id .. " has no price")
		setMoney(tier.price - 1)
		remote("BuyTier", tier.id)
		expect(not data.unlockedTiers[tier.id], "bought " .. tier.id .. " with price - 1")
		expect(data.money == tier.price - 1, "money changed on a refused buy: " .. data.money)
		setMoney(tier.price + 7)
		remote("BuyTier", tier.id)
		expect(data.unlockedTiers[tier.id] == true, tier.id .. " not unlocked")
		expect(data.selectedTier == tier.id, "not auto-selected: " .. data.selectedTier)
		expect(
			data.money == 7,
			string.format("money %d after buying at %d with %d", data.money, tier.price, tier.price + 7)
		)
	end)

	-- 4. Skills -------------------------------------------------------------------------------------------------------
	check("BuySkill LuckPower 1 raises Luck by its per-level add", function()
		local data = fresh()
		local skill = Skills.byId.LuckPower
		expect(skill ~= nil, "LuckPower not offered")
		local price = skill.prices[1]
		setMoney(price)
		local weather = WeatherService.active()
		local before, adds = LuckService.luck(player), addSum(player)
		remote("BuySkill", "LuckPower")
		expect(WeatherService.active() == weather, "weather changed during the check: run /smoke again")
		expect(data.skills.LuckPower == 1, "LuckPower level " .. tostring(data.skills.LuckPower))
		expect(data.money == 0, "money " .. data.money .. " after paying " .. price)
		local want = before * (1 + adds + skill.perLevel) / (1 + adds)
		local got = luckAttr(player)
		expect(near(got, want), string.format("Luck %.6f, want %.6f (was %.6f)", got, want, before))
	end)

	check("BuySkill Character Storage +25 max; a maxed skill is refused", function()
		local data = fresh()
		local skill = Skills.byId.CharacterStorage
		expect(skill ~= nil, "CharacterStorage not offered")
		local before = InventoryService.StorageMax(profile)
		setMoney(skill.prices[1])
		remote("BuySkill", "CharacterStorage")
		expect(data.skills.CharacterStorage == 1, "level " .. tostring(data.skills.CharacterStorage))
		local attr = player:GetAttribute("StorageMax")
		expect(
			attr == before + EXPECT.storagePerLevel,
			string.format("StorageMax %s, want %d", tostring(attr), before + 25)
		)

		data.skills.CharacterStorage = skill.maxLevel
		local money = 1e15
		setMoney(money)
		remote("BuySkill", "CharacterStorage")
		expect(data.skills.CharacterStorage == skill.maxLevel, "maxed skill went to " .. data.skills.CharacterStorage)
		expect(data.money == money, "money changed on a maxed buy: " .. data.money)
	end)

	-- 5. Rebirth ------------------------------------------------------------------------------------------------------
	check(
		"Rebirth: refused below cost; at cost money 0, rebirth 1, slot 4, money x1.1, luck +2%; refused at 15",
		function()
			local data = fresh()
			local cost = Rebirths.costs[1]
			setMoney(cost - 1)
			remote("Rebirth")
			expect(data.rebirths == 0, "rebirthed below cost")
			expect(data.money == cost - 1, "money changed on a refused rebirth: " .. data.money)

			-- One card on slot 1 to measure base income, taken off again so income cannot move the money checks.
			local key = cardKey("Coal", 0)
			data.stacks[key] = 1
			local placed, err = InventoryService.Place(profile, key, "1")
			expect(placed, "Place failed: " .. tostring(err))
			local uid = data.plot["1"]
			local incomeBefore = EconomyService.BaseIncome(profile)
			expect(incomeBefore > 0, "base income 0 with a card placed")
			InventoryService.Unplace(profile, "1")
			setMoney(cost)

			local weather = WeatherService.active()
			local luckBefore, adds = LuckService.luck(player), addSum(player)
			remote("Rebirth")
			expect(data.money == 0, "money " .. data.money .. " after rebirth")
			expect(data.rebirths == 1, "rebirths " .. data.rebirths)
			local slots = InventoryService.SlotCount(profile, player)
			expect(slots == EXPECT.baseSlots + 1 + extraSlots, "SlotCount " .. slots .. " after rebirth 1")
			if WeatherService.active() == weather then
				local want = luckBefore * (1 + adds + EXPECT.rebirthLuck) / (1 + adds)
				local got = luckAttr(player)
				expect(near(got, want), string.format("Luck %.6f, want %.6f (was %.6f)", got, want, luckBefore))
			else
				error("weather changed during the check: run /smoke again", 0)
			end
			task.wait(0.3)
			expect(standState(player, 4) ~= "locked", "Stand4 still locked")
			placed, err = InventoryService.Place(profile, uid, "4")
			expect(placed, "Place on slot 4 failed: " .. tostring(err))
			local incomeAfter = EconomyService.BaseIncome(profile)
			InventoryService.Unplace(profile, "4")
			expect(
				near(incomeAfter / incomeBefore, EXPECT.rebirthMoney),
				string.format("base income x%.4f after rebirth 1", incomeAfter / incomeBefore)
			)

			expect(Rebirths.MAX == EXPECT.maxRebirths, "Rebirths.MAX " .. Rebirths.MAX)
			data.rebirths = Rebirths.MAX
			setMoney(1e15)
			remote("Rebirth")
			expect(data.rebirths == Rebirths.MAX, "rebirth past the max: " .. data.rebirths)
			expect(data.money == 1e15, "money changed at the max: " .. data.money)
		end
	)

	-- 6. Weather ------------------------------------------------------------------------------------------------------
	check("manual Aurora changes Luck, clear restores it; schedule has 12 normal + 2 Doomsday windows", function()
		fresh()
		WeatherService.setActive(nil)
		task.wait(0.2) -- LuckService refreshes on WeatherService.Changed
		local left = WeatherService.active()
		expect(left == nil, "setActive(nil) left " .. tostring(left and left.id))
		local clear, adds = luckAttr(player), addSum(player)
		WeatherService.setActive("Aurora")
		task.wait(0.2)
		local active = WeatherService.active()
		expect(active ~= nil and active.id == "Aurora", "active weather " .. tostring(active and active.id))
		local aurora = Weather.byId.Aurora
		local want = clear * (1 + adds + aurora.luck) / (1 + adds)
		local got = luckAttr(player)
		expect(aurora.luck > 0 and near(got, want), string.format("Aurora Luck %.6f, want %.6f", got, want))
		WeatherService.setActive(nil)
		task.wait(0.2)
		expect(WeatherService.active() == nil, "clear did not clear")
		expect(
			near(luckAttr(player), clear),
			string.format("Luck %.6f after clear, want %.6f", luckAttr(player), clear)
		)

		local normal, doomsday = 0, 0
		for _, window in WeatherService.today() do
			if window.doomsday then
				doomsday += 1
			else
				normal += 1
			end
		end
		expect(
			normal == EXPECT.normalWeathers and doomsday == EXPECT.doomsdays,
			string.format("today: %d normal + %d Doomsday", normal, doomsday)
		)
	end)

	-- 7. Battle -------------------------------------------------------------------------------------------------------
	local tower = Raids.towers[1]
	local s1 = tower.stages[1]

	check("battle: BattleMath benchmark team clears tower 1 S1", function()
		local result = BattleMath.resolve(
			tower.teamAttack * tower.attackBuff,
			tower.teamHp * tower.hpBuff,
			s1.totalAttack,
			s1.totalHp,
			Raids.minFightTime,
			1
		)
		expect(result.win, string.format("lost: kill %.1f s vs survive %.1f s", result.killTime, result.surviveTime))
	end)

	check("battle: a live fight in tower 1 clears S1 and pays 0 coins", function()
		local data = fresh()
		expect(Battle.CLEAR_PAY_SHARE == 0, "CLEAR_PAY_SHARE " .. Battle.CLEAR_PAY_SHARE)
		-- The tower's benchmark card x cardsPerFight, at the tower's typical skill level.
		local bench = tower.benchmark
		local charId = CardCatalog.pool(bench.tier, bench.rarity)[1]
		expect(charId ~= nil, "no " .. bench.tier .. " " .. bench.rarity .. " character")
		data.stacks[DataTemplate.stackKey(charId, bench.tier, Weather.NONE)] = Raids.cardsPerFight
		data.skills.UnitDamage = tower.typicalSkillLevel
		data.skills.UnitHealth = tower.typicalSkillLevel

		local character = player.Character
		local root = if character then character:FindFirstChild("HumanoidRootPart") else nil
		expect(character ~= nil and root ~= nil and root:IsA("BasePart"), "no character to stand in the zone")
		local towers = Workspace:FindFirstChild("Towers")
		local model = if towers then towers:FindFirstChild("Tower" .. tower.id) else nil
		local zone = if model then model:FindFirstChild("Zone") else nil
		expect(zone ~= nil and zone:IsA("BasePart"), "no Workspace.Towers.Tower1.Zone")
		local body: Model = character :: any
		local rootPart: BasePart = root :: any
		local pad: BasePart = zone :: any
		local home = body:GetPivot()
		local wasAnchored = rootPart.Anchored

		local money = data.money
		local ok, err = pcall(function()
			-- Anchored so the character cannot fall through the non-colliding zone pad.
			rootPart.Anchored = true
			body:PivotTo(pad.CFrame * CFrame.new(0, 3, 0))
			local deadline = os.clock() + BATTLE_TIMEOUT
			while BattleService.Cleared(player, tower.id) < 1 and os.clock() < deadline do
				task.wait(0.25)
			end
		end)
		if body.Parent then
			body:PivotTo(home)
			rootPart.Anchored = wasAnchored
		end
		expect(ok, "fight run failed: " .. tostring(err))
		expect(BattleService.Cleared(player, tower.id) >= 1, "S1 not cleared within " .. BATTLE_TIMEOUT .. " s")
		expect(data.money == money, string.format("money %d -> %d over the clear", money, data.money))
	end)

	-- The villain card used by the next checks (fresh save + two copies).
	local villainId = Villains.villains[1].id
	local villainUid: string? = nil

	check("battle: villain grant adds a card, a second copy raises stars", function()
		local data = fresh()
		local first = VillainService.Grant(profile, villainId)
		expect(first ~= nil, "Grant(" .. villainId .. ") returned nil")
		local a: VillainService.GrantResult = first :: any
		expect(a.new and a.copies == 1, string.format("first grant: new=%s copies=%d", tostring(a.new), a.copies))
		local second: VillainService.GrantResult = VillainService.Grant(profile, villainId) :: any
		expect(second.stars > a.stars, string.format("stars %d -> %d", a.stars, second.stars))
		expect(data.villains[villainId] == 2, "copies " .. tostring(data.villains[villainId]))
		for uid, card in data.cards do
			if card.c == villainId then
				villainUid = uid
			end
		end
		expect(villainUid ~= nil, "no villain card in cards")
	end)

	check("battle: villain card is not sellable", function()
		local uid = villainUid
		expect(uid ~= nil, "needs the villain grant check")
		local data = profile.data
		local money = data.money
		local ok, reason = remote("SellCards", { [uid :: string] = 1 })
		expect(ok == false, "SellCards accepted a villain card")
		expect(data.cards[uid :: string] ~= nil, "villain card removed")
		expect(data.money == money, "money changed: " .. data.money)
		print("  (refused: " .. tostring(reason) .. ")")
	end)

	check("battle: grade reroll on a villain card is refused", function()
		local uid = villainUid
		expect(uid ~= nil, "needs the villain grant check")
		local data = profile.data
		data.gradeRerolls = 1
		local ok = remote("RerollGrade", uid)
		expect(ok == false, "RerollGrade accepted a villain card")
		expect(data.gradeRerolls == 1, "spent a reroll: " .. data.gradeRerolls)
		expect(data.cards[uid :: string].g == "", "villain card got grade " .. data.cards[uid :: string].g)
	end)

	check("battle: SetBattleTeam accepts an owned card, rejects a non-owned uid and a villain", function()
		local uid = villainUid
		expect(uid ~= nil, "needs the villain grant check")
		local data = profile.data
		local key = cardKey("Coal", 0)
		data.stacks[key] = 1
		local hero = InventoryService.Promote(profile, key)
		expect(hero ~= nil, "Promote failed")
		remote("SetBattleTeam", "custom", { hero })
		local team = data.battleTeam
		expect(team.mode == "custom" and #team.uids == 1 and team.uids[1] == hero, "owned card not accepted")
		local notOwned = tostring(data.nextCardUid + 1000)
		remote("SetBattleTeam", "custom", { notOwned })
		team = data.battleTeam
		expect(#team.uids == 1 and team.uids[1] == hero, "non-owned uid " .. notOwned .. " changed the team")
		remote("SetBattleTeam", "custom", { uid })
		team = data.battleTeam
		expect(#team.uids == 1 and team.uids[1] == hero, "villain uid changed the team")
	end)

	-- 8. Selling ------------------------------------------------------------------------------------------------------
	check("SellCards pays the expected coins and removes the cards", function()
		local data = fresh()
		local keyA, charA = cardKey("Coal", 0)
		local keyB, charB = cardKey("Coal", 1)
		data.stacks[keyA] = 5
		data.stacks[keyB] = 2
		local want = CardValue.sellPrice(charA, "Coal", Weather.NONE, "", 1) * 3
			+ CardValue.sellPrice(charB, "Coal", Weather.NONE, "", 1) * 2
		expect(want > 0, "expected price 0")
		local ok, coins, sold = remote("SellCards", { [keyA] = 3, [keyB] = 2 })
		expect(ok == true, "refused: " .. tostring(coins))
		expect(coins == want, string.format("paid %s, want %d", tostring(coins), want))
		expect(sold == 5, "sold " .. tostring(sold))
		expect(data.money == want, string.format("money %d, want %d", data.money, want))
		expect(data.stacks[keyA] == 2, "stack A left " .. tostring(data.stacks[keyA]))
		expect(data.stacks[keyB] == nil, "stack B left " .. tostring(data.stacks[keyB]))
	end)

	-- 9. leaderstats --------------------------------------------------------------------------------------------------
	check("leaderstats exist and match the save", function()
		local data = fresh()
		data.rebirths = 3
		setMoney(1234567)
		task.wait(1.5) -- LeaderboardService polls once a second
		local stats = player:FindFirstChild("leaderstats")
		expect(stats ~= nil, "no leaderstats folder")
		local moneyValue = (stats :: Instance):FindFirstChild("Money")
		local rebirthValue = (stats :: Instance):FindFirstChild("Rebirths")
		expect(moneyValue ~= nil and moneyValue:IsA("StringValue"), "no Money StringValue")
		expect(rebirthValue ~= nil and rebirthValue:IsA("IntValue"), "no Rebirths IntValue")
		local text = MoneyFormat.abbreviate(data.money)
		expect(
			(moneyValue :: StringValue).Value == text,
			string.format("Money %q, want %q", (moneyValue :: StringValue).Value, text)
		)
		expect((rebirthValue :: IntValue).Value == data.rebirths, "Rebirths " .. (rebirthValue :: IntValue).Value)
	end)

	-- Restore ---------------------------------------------------------------------------------------------------------
	releasing:Disconnect()
	if player.Parent == Players and DataService.Get(player) == profile then
		restore()
		DataService.Replicate(player)
		LuckService.refresh(player)
		InventoryService.PublishStorage(profile)
		InventoryService.PlotChanged:Fire(player)
		local saved = DataService.SaveNow(player, "smokeRestore")
		print("[Smoke] save restored" .. if saved then " and saved" else " (SaveNow failed: it saves on leave)")
	else
		restore()
		warn("[Smoke] player left during the run: the backup was put back before the leave save")
	end
	-- Weather: put back what was active at the start (with its time left); otherwise the sky stays clear until the
	-- current scheduled window would have ended.
	if startWeather and startWeatherEnds and startWeatherEnds > os.time() then
		WeatherService.setActive(startWeather.id, startWeatherEnds - os.time())
	end
	running = false

	print(string.format("SMOKE: %d passed, %d failed", passed, failed))
	return passed, failed
end

return Smoke
