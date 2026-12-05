--!strict
-- Studio-only developer helpers. Synced only by dev.project.json (ServerScriptService.DevTests), and it
-- does nothing outside Studio even if someone syncs it by mistake.
--
-- Two ways to use it during Play (Server view):
--   1. Command bar:  _G.Dev.setWeather("Doomsday")   _G.Dev.giveMoney(1e9)   _G.Dev.forceSaveFail(true)
--   2. Properties panel: select ServerScriptService.DevTests.DevCommands and tick the `ForceSaveFail` attribute.
-- See tests/studio/README.md for the acceptance checks that use these.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ServerScriptService = game:GetService("ServerScriptService")

if not RunService:IsStudio() then
	return
end

local Services = ServerScriptService:WaitForChild("Server"):WaitForChild("Services")
-- Same Luau VM as Main.server.luau, so these are the very same module tables the game runs on.
local DataService = require(Services:WaitForChild("DataService"))
local EconomyService = require(Services:WaitForChild("EconomyService"))
local LuckService = require(Services:WaitForChild("LuckService"))
local PurchaseService = require(Services:WaitForChild("PurchaseService"))
local WeatherService = require(Services:WaitForChild("WeatherService"))
local TestOverrides = require(script.Parent:WaitForChild("TestOverrides"))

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
	"[Dev] Studio dev commands ready: _G.Dev.setWeather / giveMoney / forceSaveFail / saveNow / receipts"
		.. " / setTestProduct / luck"
)
