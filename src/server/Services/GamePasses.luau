--!strict
-- Game pass ownership cache.
-- Ownership is checked with UserOwnsGamePassAsync on join and updated on PromptGamePassPurchaseFinished.
-- It is NEVER saved: Roblox is the source of truth, and a saved flag could not follow refunds or revokes.
-- Each owned pass is mirrored as a `Pass_<key>` = true Player attribute (display only: the store's "Owned" state and
-- the VIP chat tag read it; perks always come from GamePasses.Owns / perk on the server).

local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")

local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Monetization = require(Shared.Config.Monetization)
local Signal = require(Shared.Util.Signal)

local MAX_TRIES = 4

-- Numeric perk fields that combine by multiplying (start at 1); everything else adds (starts at 0).
-- Luck perks ({ kind, value } tables in Monetization) are not read here: LuckService turns each owned pass's
-- `luck` perk into its own LuckBreakdown entry.
local MULTIPLICATIVE: { [string]: boolean } = {
	moneyMult = true,
	rollSpeedMult = true,
	rollsPerTick = true,
}

local GamePasses = {}

GamePasses.Changed = Signal.new() :: Signal.Signal<Player, string>

-- player -> pass key -> true. The entry exists from PlayerAdded to PlayerRemoving only,
-- so late async results for a player who already left are dropped instead of leaking.
local owned: { [Player]: { [string]: boolean } } = {}

local function grantPass(player: Player, key: string)
	local passes = owned[player]
	if not passes or passes[key] then
		return
	end
	passes[key] = true
	player:SetAttribute("Pass_" .. key, true)
	GamePasses.Changed:Fire(player, key)
end

-- UserOwnsGamePassAsync is a web call and can fail; retry with backoff (1, 2, 4 s).
local function checkPass(player: Player, pass: Monetization.GamePass)
	for attempt = 1, MAX_TRIES do
		if not owned[player] then
			return -- left while we were waiting
		end
		local ok, result = pcall(MarketplaceService.UserOwnsGamePassAsync, MarketplaceService, player.UserId, pass.id)
		if ok then
			if result == true then
				grantPass(player, pass.key)
			end
			return
		end
		if attempt < MAX_TRIES then
			task.wait(2 ^ (attempt - 1))
		else
			warn(
				string.format(
					"[GamePasses] ownership check failed for %s / %s: %s",
					player.Name,
					pass.key,
					tostring(result)
				)
			)
		end
	end
end

local function onPlayerAdded(player: Player)
	if owned[player] then
		return
	end
	owned[player] = {}
	for _, pass in Monetization.gamePasses do
		if pass.id ~= 0 then -- id 0 = not created on the dashboard yet
			task.spawn(checkPass, player, pass)
		end
	end
end

local started = false

-- Idempotent: Main may start it explicitly, and PurchaseService.Start also calls it as a safety net.
function GamePasses.Start()
	if started then
		return
	end
	started = true
	Players.PlayerAdded:Connect(onPlayerAdded)
	for _, player in Players:GetPlayers() do
		onPlayerAdded(player)
	end
	Players.PlayerRemoving:Connect(function(player)
		owned[player] = nil
	end)

	MarketplaceService.PromptGamePassPurchaseFinished:Connect(
		function(player: Player, passId: number, purchased: boolean)
			if not purchased then
				return
			end
			local pass = Monetization.passById[passId]
			if pass then
				grantPass(player, pass.key)
			end
		end
	)
end

function GamePasses.Owns(player: Player, key: string): boolean
	local passes = owned[player]
	return passes ~= nil and passes[key] == true
end

-- Combined numeric perk value of all owned passes ("moneyMult", "rollSpeedMult", "rollsPerTick", "extraSlots",
-- "extraStorage"). Unknown or non-numeric fields add from 0. Luck: use LuckService.
function GamePasses.perk(player: Player, field: string): number
	local multiplicative = MULTIPLICATIVE[field] == true
	local value = if multiplicative then 1 else 0
	local passes = owned[player]
	if not passes then
		return value
	end
	for _, pass in Monetization.gamePasses do
		if passes[pass.key] then
			local perkValue = (pass :: any)[field]
			if type(perkValue) == "number" then
				if multiplicative then
					value *= perkValue
				else
					value += perkValue
				end
			end
		end
	end
	return value
end

return GamePasses
