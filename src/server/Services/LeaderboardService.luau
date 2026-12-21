--!strict
-- Player-list stats (TECH-07): a `leaderstats` folder per player with Rebirths (IntValue) and Money (StringValue,
-- abbreviated with Util/MoneyFormat). Read-only mirror of the save: it never changes game state.
--
-- Rebirths is created first because the player list sorts by the first stat, and a numeric stat sorts correctly
-- (an abbreviated money string would sort as text: "9K" above "100M").
--
-- Money changes in many places (income tick, sales, purchases, rebirth), so instead of hooking each one this polls
-- the loaded profiles once a second and writes a value only when it changed. 8 players per server: negligible.
-- No global OrderedDataStore boards yet (optional in TECH-07).

local Players = game:GetService("Players")

local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local MoneyFormat = require(Shared:WaitForChild("Util"):WaitForChild("MoneyFormat"))

local DataService = require(script.Parent.DataService)

local LeaderboardService = {}

local SYNC_INTERVAL = 1 -- seconds

type Stats = { folder: Folder, money: StringValue, rebirths: IntValue }

local stats: { [Player]: Stats } = {}

local function create(player: Player): Stats
	local folder = Instance.new("Folder")
	folder.Name = "leaderstats"
	local rebirths = Instance.new("IntValue")
	rebirths.Name = "Rebirths"
	rebirths.Value = 0
	rebirths.Parent = folder
	local money = Instance.new("StringValue")
	money.Name = "Money"
	money.Value = "0"
	money.Parent = folder
	folder.Parent = player
	local entry = { folder = folder, money = money, rebirths = rebirths }
	stats[player] = entry
	return entry
end

local function sync(player: Player)
	local profile = DataService.Get(player)
	if not profile then
		return
	end
	local entry = stats[player] or create(player)
	local data = profile.data
	local moneyText = MoneyFormat.abbreviate(data.money)
	if entry.money.Value ~= moneyText then
		entry.money.Value = moneyText
	end
	if entry.rebirths.Value ~= data.rebirths then
		entry.rebirths.Value = data.rebirths
	end
end

function LeaderboardService.Start()
	DataService.Loaded:Connect(function(player: Player)
		sync(player)
	end)
	Players.PlayerRemoving:Connect(function(player)
		stats[player] = nil
	end)

	task.spawn(function()
		while true do
			task.wait(SYNC_INTERVAL)
			for _, player in Players:GetPlayers() do
				local ok, err = pcall(sync, player)
				if not ok then
					warn("[LeaderboardService] sync failed for " .. player.Name .. ": " .. tostring(err))
				end
			end
		end
	end)
end

return LeaderboardService
