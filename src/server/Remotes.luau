--!strict
-- Creates ReplicatedStorage.Remotes and hands out the instances.
-- Client -> server remotes only carry REQUESTS; the server validates everything.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local EVENTS = {
	-- client -> server
	"ToggleAutoRoll", -- (enabled: boolean)
	"SelectTier", -- (tierId: string)
	"BuyTier", -- (tierId: string)
	"Rebirth", -- ()
	"PlaceCard", -- (source: string, slot: string)   source = card uid or stack key
	"UnplaceCard", -- (slot: string)
	"SetSetting", -- (key: string, value: any)
	"RequestSync", -- ()   client is listening: send the whole save (covers a load that finished first)
	"RollOnce", -- ()   manual roll of the selected tier, gated by the player's roll interval
	"BuySkill", -- (skillId: string)   next level of a skill tree skill (SkillService)
	"SetBattleTeam", -- (mode: "auto" | "custom", uids: { string })   battle team picker (BattleService)
	-- server -> client
	"RollResults", -- ({ RollResult })
	"DataSync", -- ({ [topLevelKey]: value })
	"OfflineEarnings", -- (coins: number, elapsedSeconds: number)
	"WeatherChanged", -- (weatherId: string?, endsAt: number?)
	"Notify", -- (message: string)
	"BattleProgress", -- (BattleService.Progress)   villain-stage fight state; sent on every change, server clock
}

local FUNCTIONS = {
	"RerollGrade", -- (uidOrStackKey: string) -> (ok: boolean, gradeOrError: string, uid: string?)
	"SellCards", -- ({ [stackKeyOrUid]: count }) -> (ok: boolean, coinsOrError: number | string, sold: number?)
}

local Remotes = {}

local folder: Folder
local events: { [string]: RemoteEvent } = {}
local functions: { [string]: RemoteFunction } = {}

function Remotes.Start()
	folder = Instance.new("Folder")
	folder.Name = "Remotes"
	for _, name in EVENTS do
		local remote = Instance.new("RemoteEvent")
		remote.Name = name
		remote.Parent = folder
		events[name] = remote
	end
	for _, name in FUNCTIONS do
		local remote = Instance.new("RemoteFunction")
		remote.Name = name
		remote.Parent = folder
		functions[name] = remote
	end
	folder.Parent = ReplicatedStorage
end

function Remotes.event(name: string): RemoteEvent
	local remote = events[name]
	assert(remote, "unknown RemoteEvent " .. name .. " (or Remotes.Start not called)")
	return remote
end

function Remotes.func(name: string): RemoteFunction
	local remote = functions[name]
	assert(remote, "unknown RemoteFunction " .. name .. " (or Remotes.Start not called)")
	return remote
end

-- Studio-only test hook (tests/studio/Smoke.luau): the server function behind a client remote, registered by the
-- service that connects it, so the smoke test calls exactly what a client request reaches (rate limit and
-- validation included). Nothing is registered outside Studio.
export type Handler = (Player, ...any) -> ...any
Remotes._handlers = {} :: { [string]: Handler }

function Remotes.expose(name: string, handler: Handler)
	if RunService:IsStudio() then
		Remotes._handlers[name] = handler
	end
end

-- Token-bucket rate limit per player per remote. Returns false when the call must be dropped.
local buckets: { [Player]: { [string]: { tokens: number, last: number } } } = {}

function Remotes.allow(player: Player, name: string, perSecond: number, burst: number?): boolean
	local maxTokens = burst or perSecond
	local byName = buckets[player]
	if not byName then
		byName = {}
		buckets[player] = byName
	end
	local now = os.clock()
	local bucket = byName[name]
	if not bucket then
		bucket = { tokens = maxTokens, last = now }
		byName[name] = bucket
	end
	bucket.tokens = math.min(maxTokens, bucket.tokens + (now - bucket.last) * perSecond)
	bucket.last = now
	if bucket.tokens < 1 then
		return false
	end
	bucket.tokens -= 1
	return true
end

Players.PlayerRemoving:Connect(function(player)
	buckets[player] = nil
end)

return Remotes
