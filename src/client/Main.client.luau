--!strict
-- Minimal debug client (no UI art yet). Everything it shows comes from the server; it only sends requests.
--
-- Keybinds (Studio or DEV_USER_IDS only):  R = toggle auto-roll   T = cycle selected tier (unlocked only)
--                                          B = buy the next tier
-- Everyone gets a temporary "Odds" button (bottom left) that opens UI/OddsPanel for the selected tier, until the
-- roll HUD (2b) replaces it. It stays visible outside Studio: showing odds before spending is a policy requirement.
--
-- It also proves the odds disclosure for paid rolls works: whenever the server-published `Luck` attribute or the
-- selected tier changes, it recomputes the odds with the same RollMath the server rolls with and prints them.

local ContextActionService = game:GetService("ContextActionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = Shared:WaitForChild("Config")
local RollMath = require(Shared:WaitForChild("RollMath"))
local Tiers = require(Config:WaitForChild("Tiers"))
local Game = require(Config:WaitForChild("Game"))

local UI = script.Parent:WaitForChild("UI")
local Theme = require(UI:WaitForChild("Theme"))
local Components = require(UI:WaitForChild("Components"))
local OddsPanel = require(UI:WaitForChild("OddsPanel"))

local Remotes = ReplicatedStorage:WaitForChild("Remotes")
local player = Players.LocalPlayer

-- UserIds that get the debug keybinds outside Studio. Client-side convenience only: every request they send is
-- still validated by the server like anyone else's.
local DEV_USER_IDS: { [number]: true } = {}
local IS_DEV = RunService:IsStudio() or DEV_USER_IDS[player.UserId] == true

local function remote(name: string): RemoteEvent
	return Remotes:WaitForChild(name) :: RemoteEvent
end

-- Shape of one RollResults entry (RollService.RollResult). `name` is the public name (displayName or id).
type RollResult = {
	id: string,
	name: string,
	tier: string,
	rarity: string,
	rank: number,
	mutation: string,
	kept: boolean,
}

local MAX_ROLL_LINES = 8 -- a 100-roll purchase prints a summary instead of 100 lines

-- Local mirror of the save, filled by DataSync (top-level keys only; the server never sends `receipts`).
local mirror: { [string]: any } = {}

local function abbreviate(n: number): string
	local units = { "", "K", "M", "B", "T", "Qa" }
	local i = 1
	while math.abs(n) >= 1000 and i < #units do
		n /= 1000
		i += 1
	end
	return if i == 1 then tostring(math.floor(n)) else string.format("%.2f%s", n, units[i])
end

local function formatDuration(seconds: number): string
	local h = seconds // 3600
	local m = (seconds % 3600) // 60
	return if h > 0 then string.format("%dh %02dm", h, m) else string.format("%dm", m)
end

local function selectedTier(): Tiers.Tier
	local id = mirror.selectedTier
	return (if type(id) == "string" then Tiers.byId[id] else nil) or Tiers.list[1]
end

local function isUnlocked(tierId: string): boolean
	local unlocked = mirror.unlockedTiers
	return type(unlocked) == "table" and unlocked[tierId] == true
end

local function currentLuck(): number
	local luck = player:GetAttribute("Luck")
	return if type(luck) == "number" and luck > 0 then luck else 1
end

-- Odds disclosure: same formula and exponent as the server (Luck already includes tier luck power and bonuses).
local function printOdds()
	local tier = selectedTier()
	local luck = currentLuck()
	local probs = RollMath.probabilities(tier.baseWeights, luck, Game.LUCK_EXPONENT)
	local parts = table.create(#probs)
	for i, p in probs do
		parts[i] = string.format("%s %.2f%%", tier.rarities[i], p * 100)
	end
	print(string.format("[Odds] %s @ luck %.3f: %s", tier.id, luck, table.concat(parts, " | ")))
end

-- server -> client ---------------------------------------------------------------------------------------------

remote("DataSync").OnClientEvent:Connect(function(payload: { [string]: any })
	if type(payload) ~= "table" then
		return
	end
	local keys = {}
	local tierChanged = false
	for key, value in payload do
		if key == "selectedTier" and mirror.selectedTier ~= value then
			tierChanged = true
		end
		mirror[key] = value
		table.insert(keys, key)
	end
	table.sort(keys)
	local money = if type(mirror.money) == "number" then abbreviate(mirror.money) else "?"
	print(string.format("[Data] synced %s (money %s)", table.concat(keys, ", "), money))
	if tierChanged then
		OddsPanel.setSelectedTier(selectedTier().id)
		printOdds()
	end
end)

remote("RollResults").OnClientEvent:Connect(function(results: { RollResult })
	if type(results) ~= "table" then
		return
	end
	for i, r in results do
		if i > MAX_ROLL_LINES then
			print(string.format("[Roll] ... and %d more", #results - MAX_ROLL_LINES))
			break
		end
		print(
			string.format(
				"[Roll] %s: %s (%s, rank %d)%s%s",
				r.tier,
				r.name,
				r.rarity,
				r.rank,
				if r.mutation ~= "" then " [" .. r.mutation .. "]" else "",
				if r.kept then "" else " (auto-deleted)"
			)
		)
	end
end)

remote("OfflineEarnings").OnClientEvent:Connect(function(coins: number, elapsed: number)
	print(string.format("While you were away: +%s coins (%s)", abbreviate(coins), formatDuration(elapsed)))
end)

remote("WeatherChanged").OnClientEvent:Connect(function(weatherId: string?, endsAt: number?)
	OddsPanel.setWeather(if type(weatherId) == "string" then weatherId else nil, endsAt)
	if weatherId then
		local left = if endsAt then formatDuration(math.max(0, endsAt - os.time())) else "?"
		print(string.format("[Weather] %s is active (%s left)", weatherId, left))
	else
		print("[Weather] clear")
	end
end)

remote("Notify").OnClientEvent:Connect(function(message: string)
	print("[Notify] " .. tostring(message))
end)

player:GetAttributeChangedSignal("Luck"):Connect(printOdds)

-- debug keybinds (client -> server requests; the server validates everything) ------------------------------------

local function onToggleAutoRoll(_: string, state: Enum.UserInputState): Enum.ContextActionResult
	if state ~= Enum.UserInputState.Begin then
		return Enum.ContextActionResult.Pass
	end
	local wanted = mirror.autoRoll ~= true
	remote("ToggleAutoRoll"):FireServer(wanted)
	print("[Debug] auto-roll ->", wanted)
	return Enum.ContextActionResult.Sink
end

local function onCycleTier(_: string, state: Enum.UserInputState): Enum.ContextActionResult
	if state ~= Enum.UserInputState.Begin then
		return Enum.ContextActionResult.Pass
	end
	local unlocked: { Tiers.Tier } = {}
	for _, tier in Tiers.list do
		if isUnlocked(tier.id) then
			table.insert(unlocked, tier)
		end
	end
	if #unlocked == 0 then
		print("[Debug] no unlocked tiers yet (waiting for DataSync)")
		return Enum.ContextActionResult.Sink
	end
	local current = table.find(unlocked, selectedTier()) or 0
	local nextTier = unlocked[current % #unlocked + 1]
	remote("SelectTier"):FireServer(nextTier.id)
	print("[Debug] select tier ->", nextTier.id)
	return Enum.ContextActionResult.Sink
end

local function onBuyNextTier(_: string, state: Enum.UserInputState): Enum.ContextActionResult
	if state ~= Enum.UserInputState.Begin then
		return Enum.ContextActionResult.Pass
	end
	for _, tier in Tiers.list do
		if not isUnlocked(tier.id) then
			remote("BuyTier"):FireServer(tier.id)
			print(string.format("[Debug] buy tier -> %s (%s coins)", tier.id, abbreviate(tier.price)))
			return Enum.ContextActionResult.Sink
		end
	end
	print("[Debug] every tier is already unlocked")
	return Enum.ContextActionResult.Sink
end

if IS_DEV then
	ContextActionService:BindAction("DebugToggleAutoRoll", onToggleAutoRoll, false, Enum.KeyCode.R)
	ContextActionService:BindAction("DebugCycleTier", onCycleTier, false, Enum.KeyCode.T)
	ContextActionService:BindAction("DebugBuyNextTier", onBuyNextTier, false, Enum.KeyCode.B)
end

-- temporary "Odds" button (replaced by the roll HUD's odds button in 2b) ------------------------------------------

do
	local gui = Instance.new("ScreenGui")
	gui.Name = "TempOddsButton"
	gui.ResetOnSpawn = false
	gui.DisplayOrder = Theme.displayOrder.hud
	gui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
	local button = Components.button("Odds", "Odds", Theme.colors.button, Theme.sizes.oddsButton, gui)
	button.AnchorPoint = Vector2.new(0, 1)
	button.Position = UDim2.new(0, Theme.sizes.padding, 1, -Theme.sizes.padding)
	Components.bindScale(button)
	button.Activated:Connect(function()
		local tierId = selectedTier().id
		if OddsPanel.openTier() == tierId then
			OddsPanel.close()
		else
			OddsPanel.open(tierId)
		end
	end)
	gui.Parent = player:WaitForChild("PlayerGui")
end

printOdds() -- initial odds (Coal at luck 1 until the server publishes Luck and the first DataSync arrives)
print(
	if IS_DEV
		then "[Client] debug client ready: R = auto-roll, T = cycle tier, B = buy next tier, Odds button"
		else "[Client] client ready: Odds button"
)
