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

-- Content built once in build(); render only updates texts, the bar and visibility (money changes every second).
type View = {
	count: TextLabel,
	now: TextLabel,
	max: TextLabel,
	cost: TextLabel,
	track: Frame,
	fill: Frame,
	gainsTitle: TextLabel,
	gains: { TextLabel }, -- grows on demand
	warning: TextLabel,
}
local view: View? = nil

local function progressBar(order: number, parent: Instance): (Frame, Frame)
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
	fill.Size = UDim2.fromScale(0, 1)
	fill.BackgroundColor3 = Theme.colors.accent
	fill.BorderSizePixel = 0
	Components.corner(fill, UDim.new(1, 0))
	fill.Parent = track
	return track, fill
end

local function buildView(content: Instance): View
	local count = Components.label("Count", "", "heading", 1, content)
	local now = Components.label("Now", "", "body", 2, content)
	local max = Components.label("Max", "Max rebirth reached. Nothing more to unlock here.", "heading", 3, content)
	max.TextColor3 = Theme.colors.accent
	local cost = Components.label("Cost", "", "body", 3, content)
	local track, fill = progressBar(4, content)
	local gainsTitle = Components.label("GainsTitle", "You gain:", "heading", 5, content)
	gainsTitle.TextColor3 = Theme.colors.good
	local warning =
		Components.label("Warning", "Rebirthing resets your money to 0. Tiers and cards stay.", "small", 100, content)
	warning.TextColor3 = Theme.colors.notice
	return {
		count = count,
		now = now,
		max = max,
		cost = cost,
		track = track,
		fill = fill,
		gainsTitle = gainsTitle,
		gains = {},
		warning = warning,
	}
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
	local v = view
	if not m or not button or not v or not isOpen then
		return
	end
	local info = Rebirth.info()

	v.count.Text = string.format("Rebirths: %d / %d", info.rebirths, Rebirths.MAX)
	v.now.Text = string.format(
		"Now: money %s, luck %s",
		RebirthMath.formatMultiplier(info.moneyFrom),
		RebirthMath.formatPercent(info.luckFrom)
	)

	local cost = info.cost
	local maxed = info.isMax or not cost
	v.max.Visible = maxed
	for _, label in { v.cost, v.gainsTitle, v.warning } do
		label.Visible = not maxed
	end
	v.track.Visible = not maxed
	local lines: { string } = if maxed then {} else RebirthMath.gainLines(info)
	for i, line in lines do
		local label = v.gains[i]
		if not label then
			label = Components.label("Gain" .. i, "", "body", 5 + i, m.content)
			v.gains[i] = label
		end
		label.Text = "  " .. line
		label.Visible = true
	end
	for i = #lines + 1, #v.gains do
		v.gains[i].Visible = false
	end

	if maxed or not cost then
		button.Text = "Max"
		button.BackgroundColor3 = Theme.colors.locked
		button.AutoButtonColor = false
		button.Active = false
		return
	end

	v.cost.Text = string.format("Cost: %s coins (you have %s)", Components.money(cost), Components.money(State.money()))
	v.fill.Size = UDim2.fromScale(math.clamp(info.progress, 0, 1), 1)
	v.fill.BackgroundColor3 = if info.progress >= 1 then Theme.colors.good else Theme.colors.accent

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
	view = buildView(m.content)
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
