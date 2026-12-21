--!strict
-- Rebirth panel (PROG-03). Shows the next cost, a money-vs-cost bar, what the next rebirth gives (money xA -> xB,
-- luck +2%, the plot slot it unlocks) and a confirm step that says money resets to 0. At max rebirth the button is
-- disabled. The server (EconomyService.onRebirth) checks the money and does the rebirth; this only sends the request.
-- When the save's `rebirths` goes up, the panel closes and a short celebration plays (the server sends the toast).
--   Rebirth.open() / Rebirth.close()
--   Rebirth.start()   -- call once: watches State for the celebration

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Rebirths = require(Shared:WaitForChild("Config"):WaitForChild("Rebirths"))
local RebirthMath = require(Shared:WaitForChild("RebirthMath"))

local Theme = require(script.Parent.Theme)
local Components = require(script.Parent.Components)
local Popup = require(script.Parent.Popup)
local State = require(script.Parent.Parent.State)

local player = Players.LocalPlayer
local Remotes = ReplicatedStorage:WaitForChild("Remotes")

local Rebirth = {}

local CONFETTI_COUNT = 24
local CONFETTI_SECONDS = 1.6

local modal: Components.Modal? = nil
local actionButton: TextButton? = nil
local isOpen = false
local renderQueued = false

local function remote(name: string): RemoteEvent
	return Remotes:WaitForChild(name) :: RemoteEvent
end

-- The next rebirth for the current save (rebirths + money from the last DataSync).
function Rebirth.info(): RebirthMath.Next
	local rebirths = State.get("rebirths")
	return RebirthMath.next(Rebirths, if type(rebirths) == "number" then rebirths else 0, State.money())
end

local function progressBar(fraction: number, order: number, parent: Instance)
	local track = Instance.new("Frame")
	track.Name = "Progress"
	track.LayoutOrder = order
	track.Size = UDim2.new(1, 0, 0, 18)
	track.BackgroundColor3 = Theme.colors.tile
	track.BorderSizePixel = 0
	Components.corner(track, UDim.new(1, 0))
	track.Parent = parent
	local fill = Instance.new("Frame")
	fill.Name = "Fill"
	fill.Size = UDim2.fromScale(fraction, 1)
	fill.BackgroundColor3 = if fraction >= 1 then Theme.colors.good else Theme.colors.accent
	fill.BorderSizePixel = 0
	Components.corner(fill, UDim.new(1, 0))
	fill.Parent = track
end

local function confirm(info: RebirthMath.Next)
	local cost = info.cost
	if not cost then
		return
	end
	local body = string.format(
		"Your money resets to 0 (you pay %s coins). You keep your tiers and cards.\n%s",
		Components.money(cost),
		table.concat(RebirthMath.gainLines(info), "\n")
	)
	Popup.confirm("Rebirth " .. tostring(info.rebirths + 1) .. "?", body, "Rebirth", function()
		remote("Rebirth"):FireServer()
	end)
end

local function render()
	renderQueued = false
	local m = modal
	local button = actionButton
	if not m or not button or not isOpen then
		return
	end
	local info = Rebirth.info()
	Components.clear(m.content)

	Components.label("Count", string.format("Rebirths: %d / %d", info.rebirths, Rebirths.MAX), "heading", 1, m.content)
	Components.label(
		"Now",
		string.format(
			"Now: money %s, luck %s",
			RebirthMath.formatMultiplier(info.moneyFrom),
			RebirthMath.formatPercent(info.luckFrom)
		),
		"body",
		2,
		m.content
	)

	local cost = info.cost
	if info.isMax or not cost then
		local done =
			Components.label("Max", "Max rebirth reached. Nothing more to unlock here.", "heading", 3, m.content)
		done.TextColor3 = Theme.colors.accent
		button.Text = "Max"
		button.BackgroundColor3 = Theme.colors.locked
		button.AutoButtonColor = false
		button.Active = false
		return
	end

	Components.label(
		"Cost",
		string.format("Cost: %s coins (you have %s)", Components.money(cost), Components.money(State.money())),
		"body",
		3,
		m.content
	)
	progressBar(info.progress, 4, m.content)
	local gains = Components.label("GainsTitle", "You gain:", "heading", 5, m.content)
	gains.TextColor3 = Theme.colors.good
	for i, line in RebirthMath.gainLines(info) do
		Components.label("Gain" .. i, "  " .. line, "body", 5 + i, m.content)
	end
	local warning =
		Components.label("Warning", "Rebirthing resets your money to 0. Tiers and cards stay.", "small", 20, m.content)
	warning.TextColor3 = Theme.colors.notice

	button.Active = info.canAfford
	button.AutoButtonColor = info.canAfford
	button.BackgroundColor3 = if info.canAfford then Theme.colors.good else Theme.colors.off
	button.Text = if info.canAfford then "Rebirth" else "Need " .. Components.money(cost - State.money())
end

local function queueRender()
	if renderQueued or not isOpen then
		return
	end
	renderQueued = true
	task.defer(render)
end

local function build()
	local m = Components.modal(
		"Rebirth",
		"Rebirth",
		Theme.displayOrder.screen,
		false,
		true,
		Rebirth.close,
		player:WaitForChild("PlayerGui")
	)
	local footer = m.footer :: Frame
	local button = Components.button("Confirm", "Rebirth", Theme.colors.good, UDim2.new(0, 200, 1, -16), footer)
	button.Activated:Connect(function()
		local info = Rebirth.info()
		if info.canAfford then
			confirm(info)
		end
	end)
	modal = m
	actionButton = button
	State.Changed:Connect(function(keys)
		if keys.money or keys.rebirths then
			queueRender()
		end
	end)
end

function Rebirth.open()
	if not modal then
		build()
	end
	isOpen = true
	(modal :: Components.Modal).gui.Enabled = true
	render()
end

function Rebirth.close()
	isOpen = false
	if modal then
		modal.gui.Enabled = false
	end
end

-- Celebration -------------------------------------------------------------------------------------------------------

-- A gold screen flash plus confetti squares falling from the top, all code-built and gone in under 2 s.
local function celebrate()
	local gui = Instance.new("ScreenGui")
	gui.Name = "RebirthCelebration"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.DisplayOrder = Theme.displayOrder.popup - 1

	local flash = Instance.new("Frame")
	flash.Name = "Flash"
	flash.Size = UDim2.fromScale(1, 1)
	flash.BackgroundColor3 = Theme.colors.accent
	flash.BackgroundTransparency = 0.35
	flash.BorderSizePixel = 0
	flash.Active = false
	flash.Parent = gui
	gui.Parent = player:WaitForChild("PlayerGui")

	TweenService:Create(flash, TweenInfo.new(0.6, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		BackgroundTransparency = 1,
	}):Play()

	local random = Random.new()
	local colors = { Theme.colors.accent, Theme.colors.good, Theme.colors.button, Theme.colors.weather }
	for _ = 1, CONFETTI_COUNT do
		local bit = Instance.new("Frame")
		local size = random:NextInteger(8, 16)
		bit.Size = UDim2.fromOffset(size, size)
		bit.AnchorPoint = Vector2.new(0.5, 0.5)
		local x = random:NextNumber(0.05, 0.95)
		bit.Position = UDim2.fromScale(x, -0.05)
		bit.Rotation = random:NextNumber(0, 360)
		bit.BackgroundColor3 = colors[random:NextInteger(1, #colors)]
		bit.BorderSizePixel = 0
		bit.Parent = gui
		local seconds = CONFETTI_SECONDS * random:NextNumber(0.7, 1)
		TweenService:Create(bit, TweenInfo.new(seconds, Enum.EasingStyle.Quad, Enum.EasingDirection.In), {
			Position = UDim2.fromScale(x + random:NextNumber(-0.15, 0.15), 1.05),
			Rotation = bit.Rotation + random:NextNumber(-360, 360),
			BackgroundTransparency = 0.4,
		}):Play()
	end

	task.delay(CONFETTI_SECONDS + 0.2, function()
		gui:Destroy()
	end)
end

function Rebirth.start()
	-- Celebrate only when the count goes UP after it was first known (not on the first sync after joining).
	local known: number? = nil
	State.watch({ "rebirths" }, function()
		local rebirths = State.get("rebirths")
		if type(rebirths) ~= "number" then
			return
		end
		if known ~= nil and rebirths > known then
			Rebirth.close()
			celebrate()
		end
		known = rebirths
	end)
end

return Rebirth
