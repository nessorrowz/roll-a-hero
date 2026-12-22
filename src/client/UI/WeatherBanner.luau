--!strict
-- Weather UI (WTH-01): a HUD chip under the top bar with the weather name and a countdown to `endsAt`, and a
-- banner across the screen for a few seconds when a new weather starts. Main.client builds it and forwards every
-- WeatherChanged (weatherId?, endsAt?) to `set`. Own ScreenGui, so the HUD layout is untouched.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Weather = require(Shared:WaitForChild("Config"):WaitForChild("Weather"))
local OddsFormat = require(Shared:WaitForChild("Util"):WaitForChild("OddsFormat"))

local Theme = require(script.Parent.Theme)
local Components = require(script.Parent.Components)

local player = Players.LocalPlayer

local WeatherBanner = {}

local BANNER_SECONDS = 4
local CHIP_SIZE = Theme.sizes.weatherChip

local chip: TextLabel? = nil
local banner: TextLabel? = nil
local weatherId: string? = nil
local endsAt: number? = nil
local bannerToken = 0
local fadeTween: Tween? = nil

-- Server clock (the server sends os.time() values; the client's own clock may be off).
local function now(): number
	return Workspace:GetServerTimeNow()
end

local function countdown(seconds: number): string
	seconds = math.max(0, math.floor(seconds))
	local h = seconds // 3600
	local m = (seconds % 3600) // 60
	local s = seconds % 60
	return if h > 0 then string.format("%d:%02d:%02d", h, m, s) else string.format("%d:%02d", m, s)
end

local function refreshChip()
	local label = chip
	if not label then
		return
	end
	local weather = if weatherId then Weather.byId[weatherId] else nil
	if not weather then
		label.Visible = false
		return
	end
	label.Visible = true
	label.Text = if endsAt then string.format("%s  %s", weather.name, countdown(endsAt - now())) else weather.name
end

local function showBanner(weather: Weather.Weather)
	local label = banner
	if not label then
		return
	end
	bannerToken += 1
	local token = bannerToken
	-- A fade still running from the previous banner would hide this one: stop it first.
	if fadeTween then
		fadeTween:Cancel()
		fadeTween = nil
	end
	label.Text = string.format(
		"%s has begun!\n%s luck · %s mutations can roll",
		weather.name,
		OddsFormat.formatBonus(weather.luck),
		Weather.mutationLabel(weather.mutation.id)
	)
	label.TextTransparency = 0
	label.BackgroundTransparency = 0.2
	label.Visible = true
	task.delay(BANNER_SECONDS, function()
		if token ~= bannerToken then
			return
		end
		local tween =
			TweenService:Create(label, TweenInfo.new(0.6), { TextTransparency = 1, BackgroundTransparency = 1 })
		tween.Completed:Connect(function(state)
			if token == bannerToken and state == Enum.PlaybackState.Completed then
				label.Visible = false
			end
		end)
		fadeTween = tween
		tween:Play()
	end)
end

function WeatherBanner.build()
	local gui = Instance.new("ScreenGui")
	gui.Name = "WeatherBanner"
	gui.ResetOnSpawn = false
	gui.DisplayOrder = Theme.displayOrder.hud
	gui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets

	local chipLabel = Components.label("Chip", "", "heading", 1, gui)
	chipLabel.AutomaticSize = Enum.AutomaticSize.None
	chipLabel.Size = CHIP_SIZE
	chipLabel.TextXAlignment = Enum.TextXAlignment.Center
	chipLabel.TextColor3 = Theme.colors.weather
	chipLabel.TextScaled = true
	chipLabel.TextWrapped = false
	chipLabel.BackgroundColor3 = Theme.colors.hudBar
	chipLabel.BackgroundTransparency = 0.15
	chipLabel.Visible = false
	Components.corner(chipLabel, Theme.sizes.smallCorner)
	Components.padding(chipLabel, 6)
	-- Grows with the HUD on big screens and stays just under the (scaled) top bar.
	Components.bindScale(chipLabel, function(scale: number)
		chipLabel.Position = UDim2.fromOffset(Theme.sizes.gap, Components.hudTopClearance(scale, false))
	end)

	local bannerLabel = Components.label("Banner", "", "title", 2, gui)
	bannerLabel.AnchorPoint = Vector2.new(0.5, 0.5)
	bannerLabel.Position = UDim2.fromScale(0.5, 0.3)
	bannerLabel.Size = UDim2.fromScale(0.9, 0)
	bannerLabel.TextXAlignment = Enum.TextXAlignment.Center
	bannerLabel.TextColor3 = Theme.colors.weather
	bannerLabel.BackgroundColor3 = Theme.colors.panel
	bannerLabel.BackgroundTransparency = 0.2
	bannerLabel.Visible = false
	local fit = Instance.new("UISizeConstraint")
	fit.MaxSize = Vector2.new(560, math.huge)
	fit.Parent = bannerLabel
	Components.corner(bannerLabel)
	Components.padding(bannerLabel, Theme.sizes.padding)

	gui.Parent = player:WaitForChild("PlayerGui")
	chip = chipLabel
	banner = bannerLabel

	task.spawn(function()
		while true do
			refreshChip()
			task.wait(0.5)
		end
	end)
end

-- Main.client forwards every WeatherChanged here. The banner only shows when the weather id changes to a new one.
function WeatherBanner.set(id: string?, newEndsAt: number?)
	local weather = if id then Weather.byId[id] else nil
	local changed = (if weather then weather.id else nil) ~= weatherId
	weatherId = if weather then weather.id else nil
	endsAt = if weather and type(newEndsAt) == "number" then newEndsAt else nil
	refreshChip()
	if changed and weather then
		showBanner(weather)
	end
end

return WeatherBanner
