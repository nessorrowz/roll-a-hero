--!strict
-- The one place luck is computed. Every luck source is a { source, kind, value } entry and the final luck is
-- RollMath.composeLuck(sources) = product of "mult" values x (1 + sum of "add" values).
-- Paid luck multiplies, earned luck adds (brief Sprint 1, section 9):
--   luck = tierPower x (1 + rebirth + skill + relic + weather + potion) x LuckPass x ExtraLuck x VIP x boost x chain
--
-- Published Player attributes (odds disclosure: paid rolls are paid random items):
--   Luck          number   final luck for the SELECTED tier = luck of the next roll, free or paid
--   LuckBreakdown string   HttpService:JSONEncode of sources(player): { { source, kind, value } }, tier entry first
-- Odds for another tier (shop panel): replace the "tier" entry's value with that tier's luckPower, then
-- RollMath.composeLuck -> RollMath.currentOdds.
--
-- Recomputed only when a source changes (refresh): profile loaded, tier selected/bought, rebirth, weather change,
-- pass ownership change, luck boost bought or expired. Not every frame.
--
-- Rolls use rollLuck = the last PUBLISHED `Luck`, never a fresh computation, so the rolled odds always equal the
-- shown odds. A timed boost therefore counts until the refresh that removes it runs (its expiry timer fires just
-- after `expires`), and a source that changes counts from the refresh that publishes it.

local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")

local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Game = require(Shared.Config.Game)
local Monetization = require(Shared.Config.Monetization)
local Rebirths = require(Shared.Config.Rebirths)
local Tiers = require(Shared.Config.Tiers)
local RollMath = require(Shared.RollMath)

local DataService = require(script.Parent.DataService)
local GamePasses = require(script.Parent.GamePasses)
local WeatherService = require(script.Parent.WeatherService)

type Profile = DataService.Profile
export type LuckSource = RollMath.LuckSource

local LuckService = {}

-- Source names (stable: the client may label or localise them). Passes use their Monetization key.
LuckService.SOURCE = table.freeze({
	TIER = "tier",
	REBIRTH = "rebirth",
	SKILL = "skill",
	WEATHER = "weather",
	BOOST = "luckBoost", -- Robux timed luck boost (dev product), multiplies
})

local LUCK_EPSILON = 1e-9

-- Per-player state (cleared on leave).
local publishedLuck: { [Player]: number } = {}
local publishedBreakdown: { [Player]: string } = {}
local expiryTimer: { [Player]: thread } = {}

-- The player's selected tier if it is valid and unlocked, else Coal. RollService rolls with this same tier,
-- so `Luck` always describes the next roll.
function LuckService.selectedTier(profile: Profile): Tiers.Tier
	local data = profile.data
	local tier = Tiers.byId[data.selectedTier]
	if tier and data.unlockedTiers[tier.id] then
		return tier
	end
	return Tiers.list[1]
end

local function activeLuckBoost(profile: Profile): { amount: number, expires: number }?
	local boost = profile.data.boosts.luck
	if boost and boost.expires > os.time() then
		return boost
	end
	return nil
end

-- Every source for `tier`, tier first. Neutral sources (rebirth 0, no weather, ...) are left out.
local function collect(player: Player, profile: Profile, tier: Tiers.Tier): { LuckSource }
	local data = profile.data
	local sources: { LuckSource } = {
		{ source = LuckService.SOURCE.TIER, kind = "mult", value = tier.luckPower },
	}
	local function add(source: string, kind: RollMath.LuckKind, value: number)
		local neutral = if kind == "mult" then 1 else 0
		if value == value and value ~= neutral then
			table.insert(sources, { source = source, kind = kind, value = value })
		end
	end

	-- earned: add
	add(LuckService.SOURCE.REBIRTH, "add", Rebirths.luckBonus(data.rebirths))
	add(LuckService.SOURCE.SKILL, "add", (data.skills.LuckPower or 0) * Game.SKILL.LuckPower.perLevel)
	-- TODO(relics): relic luck ("relic", add) once relics exist. TODO(potions): luck potion ("potion", add).
	local weather = WeatherService.active()
	if weather then
		add(LuckService.SOURCE.WEATHER, "add", weather.luck)
	end

	-- paid: mult (sizes from Config/Monetization)
	for _, pass in Monetization.gamePasses do
		local perk = pass.luck
		if perk and GamePasses.Owns(player, pass.key) then
			add(pass.key, perk.kind, perk.value)
		end
	end
	local boost = activeLuckBoost(profile)
	if boost then
		add(LuckService.SOURCE.BOOST, "mult", boost.amount)
	end
	-- TODO(chain): chain luck ("chain", mult) applies to a single roll, not to the published luck.
	return sources
end

-- Luck sources of a player for a tier (default: the selected tier). Empty if the player is not loaded.
function LuckService.sources(player: Player, tierId: string?): { LuckSource }
	local profile = DataService.Get(player)
	if not profile then
		return {}
	end
	local tier = if tierId then Tiers.byId[tierId] else LuckService.selectedTier(profile)
	if not tier then
		return {}
	end
	return collect(player, profile, tier)
end

-- Final luck for a tier (default: the selected tier). 0 if the player is not loaded or the tier is unknown.
function LuckService.luck(player: Player, tierId: string?): number
	local sources = LuckService.sources(player, tierId)
	if #sources == 0 then
		return 0
	end
	return RollMath.composeLuck(sources)
end

-- Luck of the next roll of the SELECTED tier: exactly the published `Luck` attribute (refreshing first if nothing
-- was published yet). 0 if the player is not loaded. Every roll path uses this, free or paid.
function LuckService.rollLuck(player: Player): number
	if publishedLuck[player] == nil then
		LuckService.refresh(player)
	end
	return publishedLuck[player] or 0
end

-- Re-run refresh when the luck boost runs out, so `Luck` drops on time without polling.
local function scheduleExpiry(player: Player, profile: Profile)
	local timer = expiryTimer[player]
	if timer then
		task.cancel(timer)
		expiryTimer[player] = nil
	end
	local boost = activeLuckBoost(profile)
	if boost then
		expiryTimer[player] = task.delay(boost.expires - os.time() + 0.5, function()
			expiryTimer[player] = nil
			if player.Parent then
				LuckService.refresh(player)
			end
		end)
	end
end

-- Recomputes the selected tier's luck and republishes `Luck` / `LuckBreakdown` if they changed.
-- Call after anything that changes a source.
function LuckService.refresh(player: Player)
	local profile = DataService.Get(player)
	if not profile then
		return
	end
	local sources = collect(player, profile, LuckService.selectedTier(profile))
	local luck = RollMath.composeLuck(sources)
	local breakdown = HttpService:JSONEncode(sources)

	local previous = publishedLuck[player]
	if previous == nil or math.abs(previous - luck) > LUCK_EPSILON then
		publishedLuck[player] = luck
		player:SetAttribute("Luck", luck)
	end
	if publishedBreakdown[player] ~= breakdown then
		publishedBreakdown[player] = breakdown
		player:SetAttribute("LuckBreakdown", breakdown)
	end
	scheduleExpiry(player, profile)
end

local started = false

function LuckService.Start()
	if started then
		return
	end
	started = true

	DataService.Loaded:Connect(function(player)
		LuckService.refresh(player)
	end)
	WeatherService.Changed:Connect(function()
		for _, player in Players:GetPlayers() do
			LuckService.refresh(player)
		end
	end)
	GamePasses.Changed:Connect(function(player)
		LuckService.refresh(player)
	end)
	Players.PlayerRemoving:Connect(function(player)
		local timer = expiryTimer[player]
		if timer then
			task.cancel(timer)
		end
		expiryTimer[player] = nil
		publishedLuck[player] = nil
		publishedBreakdown[player] = nil
	end)
	for _, player in Players:GetPlayers() do
		LuckService.refresh(player)
	end
end

return LuckService
