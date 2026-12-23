--!strict
-- Studio-only developer helpers. Synced only by dev.project.json (ServerScriptService.DevTests), and it
-- does nothing outside Studio even if someone syncs it by mistake.
--
-- Three ways to use it during Play:
--   1. Chat:  /money 1e6   /weather Aurora   /weather clear   /weather schedule   /tier Gold   /slots 5   /resetdata
--             /villain v001   /drops 100   /stage 1 3   (villain card, drop chance x100, tower 1 at 3 stages cleared)
--             /smoke   (automated smoke test of the core game; save backed up and restored, see Smoke.luau)
--   2. Command bar (Server view):  _G.Dev.setWeather("Doomsday")   _G.Dev.giveMoney(1e9)   _G.Dev.forceSaveFail(true)
--   3. Properties panel: select ServerScriptService.DevTests.DevCommands and tick the `ForceSaveFail` attribute.
-- See tests/studio/README.md for the acceptance checks that use these.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ServerScriptService = game:GetService("ServerScriptService")

if not RunService:IsStudio() then
	return
end

local Services = ServerScriptService:WaitForChild("Server"):WaitForChild("Services")
-- Same Luau VM as Main.server.luau, so these are the very same module tables the game runs on.
local BattleService = require(Services:WaitForChild("BattleService"))
local DataService = require(Services:WaitForChild("DataService"))
local DataTemplate = require(Services:WaitForChild("DataTemplate"))
local EconomyService = require(Services:WaitForChild("EconomyService"))
local InventoryService = require(Services:WaitForChild("InventoryService"))
local LuckService = require(Services:WaitForChild("LuckService"))
local PurchaseService = require(Services:WaitForChild("PurchaseService"))
local WeatherService = require(Services:WaitForChild("WeatherService"))
local VillainService = require(Services:WaitForChild("VillainService"))
local Smoke = require(script.Parent:WaitForChild("Smoke"))
local TestOverrides = require(script.Parent:WaitForChild("TestOverrides"))
local Game = require(game:GetService("ReplicatedStorage"):WaitForChild("Shared").Config.Game)
local Tiers = require(game:GetService("ReplicatedStorage"):WaitForChild("Shared").Config.Tiers)

-- Accepts a Player, a player name, or nothing (= the first player, handy in solo Play).
local function resolvePlayer(who: (Player | string)?): Player
	if typeof(who) == "Instance" and who:IsA("Player") then
		return who
	end
	if type(who) == "string" then
		local found = Players:FindFirstChild(who)
		assert(found and found:IsA("Player"), "no player named " .. who)
		return found
	end
	local first = Players:GetPlayers()[1]
	assert(first, "no players in the server")
	return first
end

local function setForceSaveFail(on: boolean)
	PurchaseService._forceSaveFail = on
	script:SetAttribute("ForceSaveFail", on)
	print("[Dev] PurchaseService._forceSaveFail =", on)
end

local Dev = {}

-- weatherId nil = clear. duration in seconds (optional; WeatherService picks the default).
function Dev.setWeather(weatherId: string?, duration: number?)
	WeatherService.setActive(weatherId, duration)
	print("[Dev] weather ->", weatherId)
end

-- Prints today's weather schedule (UTC), the same on every server.
function Dev.weatherSchedule()
	local function hhmm(t: number): string
		return os.date("!%H:%M", t) :: string
	end
	print("[Dev] weather schedule today (UTC):")
	for _, w in WeatherService.today() do
		print(
			string.format(
				"  %s-%s  %s%s",
				hhmm(w.startsAt),
				hhmm(w.endsAt),
				w.id,
				if w.warnAt then " (warning " .. hhmm(w.warnAt) .. ")" else ""
			)
		)
	end
end

function Dev.giveMoney(amount: number, who: (Player | string)?)
	local player = resolvePlayer(who)
	EconomyService.AddMoney(player, amount, "dev")
	print(string.format("[Dev] gave %s %d coins", player.Name, amount))
end

function Dev.forceSaveFail(on: boolean)
	setForceSaveFail(on)
end

function Dev.saveNow(who: (Player | string)?): boolean
	local player = resolvePlayer(who)
	local ok = DataService.SaveNow(player, "dev")
	print("[Dev] SaveNow", player.Name, "->", ok)
	return ok
end

-- Prints the receipts of a player and which are still pending (useful during the failed-save check).
function Dev.receipts(who: (Player | string)?)
	local player = resolvePlayer(who)
	local profile = DataService.Get(player)
	assert(profile, "profile not loaded")
	for purchaseId, grantedAt in profile.data.receipts do
		print(
			string.format(
				"[Dev] receipt %s granted %d pending=%s",
				purchaseId,
				grantedAt,
				tostring(DataService.IsReceiptPending(player, purchaseId))
			)
		)
	end
end

-- Registers a test developer product id (from the TEST experience) as an alias of a Monetization product key.
-- Studio only; the id never goes into Monetization.luau. See README check 7.
function Dev.setTestProduct(productId: number, key: string?)
	local productKey = key or TestOverrides.testProductKey
	PurchaseService._testProducts[productId] = productKey
	print(string.format("[Dev] test product %d -> %s", productId, productKey))
end

-- Prints a player's luck and every luck source (what the LuckBreakdown attribute carries).
function Dev.luck(who: (Player | string)?)
	local player = resolvePlayer(who)
	print(string.format("[Dev] %s luck %.4f", player.Name, LuckService.luck(player)))
	for _, entry in LuckService.sources(player) do
		print(string.format("[Dev]   %-10s %-4s %g", entry.source, entry.kind, entry.value))
	end
end

-- Unlocks every tier up to `tierId` and selects it.
function Dev.tier(tierId: string, who: (Player | string)?)
	local player = resolvePlayer(who)
	local profile = DataService.Get(player)
	local target = Tiers.byId[tierId]
	assert(profile, "profile not loaded")
	assert(target, "unknown tier " .. tierId)
	for _, tier in Tiers.list do
		if tier.order <= target.order then
			profile.data.unlockedTiers[tier.id] = true
		end
	end
	profile.data.selectedTier = target.id
	DataService.Replicate(player, { "unlockedTiers", "selectedTier" })
	LuckService.refresh(player)
	print(string.format("[Dev] %s tier -> %s", player.Name, target.id))
end

-- Plot slot override (Playtest; Studio only). nil = back to the normal count.
function Dev.slots(n: number?, who: (Player | string)?)
	local player = resolvePlayer(who)
	InventoryService._devSlots[player] = if n then math.clamp(math.floor(n), 0, Game.PLOT_SLOTS) else nil
	InventoryService.PlotChanged:Fire(player)
	print(string.format("[Dev] %s slots -> %s", player.Name, tostring(n)))
end

-- Replaces the player's save with a fresh one (saved on the next autosave / leave).
function Dev.resetData(who: (Player | string)?)
	local player = resolvePlayer(who)
	local profile = DataService.Get(player)
	assert(profile, "profile not loaded")
	local receipts = profile.data.receipts -- keep granted receipts so a redelivery cannot grant twice
	profile.data = DataTemplate.new()
	profile.data.receipts = receipts
	DataService.Replicate(player)
	LuckService.refresh(player)
	InventoryService.PublishStorage(profile)
	InventoryService.PlotChanged:Fire(player)
	print("[Dev] reset data of " .. player.Name)
end

-- Gives one copy of a villain card (as if a boss dropped it).
function Dev.villain(id: string, who: (Player | string)?)
	local player = resolvePlayer(who)
	local profile = DataService.Get(player)
	assert(profile, "profile not loaded")
	local result = VillainService.Grant(profile, id)
	assert(result, "unknown villain " .. id)
	print(string.format("[Dev] %s villain %s -> %d copies, %d stars", player.Name, id, result.copies, result.stars))
end

-- Multiplies every battle drop chance (1 = normal).
function Dev.drops(boost: number?)
	BattleService._dropBoost = math.max(1, boost or 1)
	print("[Dev] battle drop chance x" .. BattleService._dropBoost)
end

-- Sets how many stages of a tower are cleared (0..4).
function Dev.stage(tower: number, cleared: number, who: (Player | string)?)
	local player = resolvePlayer(who)
	local profile = DataService.Get(player)
	assert(profile, "profile not loaded")
	profile.data.battle[tostring(math.floor(tower))] = math.clamp(math.floor(cleared), 0, 4)
	DataService.Replicate(player, { "battle" })
	print(string.format("[Dev] %s tower %d -> %d stages cleared", player.Name, tower, cleared))
end

-- One-command smoke test of the core game (tests/studio/Smoke.luau): backs up the player's save, runs every check,
-- restores the save. Prints PASS / FAIL lines and `SMOKE: N passed, M failed` last.
function Dev.smoke(who: (Player | string)?): (number, number)
	return Smoke.run(resolvePlayer(who), Dev)
end

-- Chat commands ---------------------------------------------------------------------------------------------------

local function onChatted(player: Player, message: string)
	local command, arg = string.match(message, "^/(%a+)%s*(.-)%s*$")
	if not command then
		return
	end
	command = string.lower(command)
	local ok, err = pcall(function()
		if command == "money" then
			local amount = tonumber(arg)
			assert(amount and amount >= 0, "usage: /money <amount>")
			Dev.giveMoney(amount, player)
		elseif command == "weather" then
			if string.lower(arg) == "schedule" then
				Dev.weatherSchedule()
			else
				Dev.setWeather(if arg == "" or string.lower(arg) == "clear" then nil else arg)
			end
		elseif command == "tier" then
			Dev.tier(arg, player)
		elseif command == "slots" then
			Dev.slots(tonumber(arg), player)
		elseif command == "resetdata" then
			Dev.resetData(player)
		elseif command == "villain" then
			Dev.villain(arg, player)
		elseif command == "drops" then
			Dev.drops(tonumber(arg))
		elseif command == "stage" then
			local tower, cleared = string.match(arg, "^(%d+)%s+(%d+)$")
			assert(tower and cleared, "usage: /stage <tower> <cleared 0..4>")
			Dev.stage(tonumber(tower) :: number, tonumber(cleared) :: number, player)
		elseif command == "smoke" then
			Dev.smoke(player)
		end
	end)
	if not ok then
		warn("[Dev] /" .. command .. " failed: " .. tostring(err))
	end
end

local function watchChat(player: Player)
	player.Chatted:Connect(function(message)
		onChatted(player, message)
	end)
end
Players.PlayerAdded:Connect(watchChat)
for _, player in Players:GetPlayers() do
	watchChat(player)
end

if TestOverrides.testProductId ~= 0 then
	Dev.setTestProduct(TestOverrides.testProductId, TestOverrides.testProductKey)
end

script:SetAttribute("ForceSaveFail", false)
script:GetAttributeChangedSignal("ForceSaveFail"):Connect(function()
	local on = script:GetAttribute("ForceSaveFail") == true
	if PurchaseService._forceSaveFail ~= on then
		setForceSaveFail(on)
	end
end)

-- selene: allow(global_usage)
_G.Dev = Dev
print(
	"[Dev] Studio dev commands ready: _G.Dev.setWeather / weatherSchedule / giveMoney / forceSaveFail / saveNow"
		.. " / receipts / setTestProduct / luck / tier / slots / resetData / villain / drops / stage / smoke;"
		.. " chat: /money /weather /tier /slots /resetdata /villain /drops /stage /smoke"
)
