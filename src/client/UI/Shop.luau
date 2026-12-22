--!strict
-- Roll shop (3d, PROG-01): the 8 tiers with price, luck power, interval, a locked / buyable / owned state and an
-- "Odds" button per tier (odds before spending: policy). Buying sends the existing BuyTier request; the server
-- checks the previous tier and the money, deducts, auto-selects the new tier and saves.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Tiers = require(Shared:WaitForChild("Config"):WaitForChild("Tiers"))
local OddsFormat = require(Shared:WaitForChild("Util"):WaitForChild("OddsFormat"))

local Theme = require(script.Parent.Theme)
local Components = require(script.Parent.Components)
local OddsPanel = require(script.Parent.OddsPanel)
local State = require(script.Parent.Parent.State)

local player = Players.LocalPlayer
local Remotes = ReplicatedStorage:WaitForChild("Remotes")

local Shop = {}

local BUTTONS_SHARE = 0.42 -- of the row width, capped at BUTTONS_MAX px (Odds 40 %, action 60 %)
local BUTTONS_MAX = 198

local modal: Components.Modal? = nil
local moneyLabel: TextLabel? = nil
local isOpen = false
local renderQueued = false

local function remote(name: string): RemoteEvent
	return Remotes:WaitForChild(name) :: RemoteEvent
end

-- The first tier that is not unlocked yet (the only one that can be bought).
local function nextTier(): Tiers.Tier?
	for _, tier in Tiers.list do
		if not State.isUnlocked(tier.id) then
			return tier
		end
	end
	return nil
end

local function row(tier: Tiers.Tier, parent: Instance)
	local owned = State.isUnlocked(tier.id)
	local buyable = nextTier() == tier
	local selected = State.selectedTier() == tier

	local frame = Instance.new("Frame")
	frame.Name = tier.id
	frame.LayoutOrder = tier.order
	frame.Size = UDim2.new(1, 0, 0, Theme.sizes.shopRowHeight) -- minimum height; grows with wrapped text
	frame.AutomaticSize = Enum.AutomaticSize.Y
	frame.BackgroundColor3 = if owned then Theme.colors.section else Theme.colors.locked
	frame.BorderSizePixel = 0
	Components.corner(frame, Theme.sizes.smallCorner)
	Components.padding(frame, Theme.sizes.gap)
	if selected then
		Components.stroke(frame, Theme.colors.selected)
	end
	frame.Parent = parent

	local info = Instance.new("Frame")
	info.Name = "Info"
	info.BackgroundTransparency = 1
	info.Size = UDim2.new(1 - BUTTONS_SHARE, -Theme.sizes.gap, 0, 0)
	info.AutomaticSize = Enum.AutomaticSize.Y
	info.Parent = frame
	Components.list(info, 2)
	Components.label("Name", tier.id .. (if selected then "  (rolling)" else ""), "heading", 1, info)
	Components.label(
		"Stats",
		string.format(
			"Luck %s · %s",
			OddsFormat.formatMultiplier(tier.luckPower),
			if tier.price > 0 then Components.money(tier.price) .. " coins" else "Free"
		),
		"body",
		2,
		info
	)
	Components.label(
		"Interval",
		string.format("Top rarity: %s · avg roll %.1f s", tier.rarities[6], tier.rollInterval),
		"small",
		3,
		info
	)

	local buttons = Instance.new("Frame")
	buttons.Name = "Buttons"
	buttons.BackgroundTransparency = 1
	buttons.AnchorPoint = Vector2.new(1, 0.5)
	buttons.Position = UDim2.fromScale(1, 0.5)
	buttons.Size = UDim2.new(BUTTONS_SHARE, 0, 0, Theme.sizes.touchTarget)
	local fit = Instance.new("UISizeConstraint")
	fit.MaxSize = Vector2.new(BUTTONS_MAX, Theme.sizes.touchTarget)
	fit.Parent = buttons
	buttons.Parent = frame
	local gap = Theme.sizes.gap // 2
	local layout = Instance.new("UIListLayout")
	layout.FillDirection = Enum.FillDirection.Horizontal
	layout.HorizontalAlignment = Enum.HorizontalAlignment.Right
	layout.Padding = UDim.new(0, gap)
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Parent = buttons
	local oddsSize = UDim2.new(0.4, -gap / 2, 1, 0)
	local actionSize = UDim2.new(0.6, -gap / 2, 1, 0)

	local odds = Components.button("Odds", "Odds", Theme.colors.tile, oddsSize, buttons)
	odds.LayoutOrder = 1
	Components.fitText(odds, Theme.textSize.button)
	odds.Activated:Connect(function()
		OddsPanel.open(tier.id)
	end)

	local action: TextButton
	if owned then
		action = Components.button(
			"Select",
			if selected then "Selected" else "Select",
			if selected then Theme.colors.off else Theme.colors.button,
			actionSize,
			buttons
		)
		action.Activated:Connect(function()
			if not selected then
				remote("SelectTier"):FireServer(tier.id)
			end
		end)
	elseif buyable then
		local affordable = State.money() >= tier.price
		action = Components.button(
			"Buy",
			"Buy",
			if affordable then Theme.colors.good else Theme.colors.off,
			actionSize,
			buttons
		)
		action.Activated:Connect(function()
			remote("BuyTier"):FireServer(tier.id)
		end)
	else
		action = Components.button("Locked", "Locked", Theme.colors.locked, actionSize, buttons)
		action.AutoButtonColor = false
	end
	action.LayoutOrder = 2
	Components.fitText(action, Theme.textSize.button)
end

local function updateMoney()
	local label = moneyLabel
	if label then
		label.Text = "You have " .. Components.money(State.money()) .. " coins. Each tier rolls only its own cards."
	end
end

local function render()
	renderQueued = false
	local m = modal
	if not m or not isOpen then
		return
	end
	Components.clear(m.content)
	moneyLabel = Components.label("Money", "", "body", 0, m.content)
	updateMoney()
	for _, tier in Tiers.list do
		row(tier, m.content)
	end
end

function Shop.refresh()
	if renderQueued or not isOpen then
		return
	end
	renderQueued = true
	task.defer(render)
end

function Shop.open()
	if not modal then
		modal = Components.modal("Shop", "Roll Shop", Theme.displayOrder.screen, false, false, function()
			Shop.close()
		end, player:WaitForChild("PlayerGui"))
		-- Money changes every second; only redraw when it crosses the next tier's price or ownership changes.
		local couldAfford = false
		State.Changed:Connect(function(keys)
			if keys.unlockedTiers or keys.selectedTier then
				Shop.refresh()
			elseif keys.money then
				updateMoney()
				local tier = nextTier()
				local can = tier ~= nil and State.money() >= tier.price
				if can ~= couldAfford then
					couldAfford = can
					Shop.refresh()
				end
			end
		end)
	end
	isOpen = true
	(modal :: Components.Modal).gui.Enabled = true
	Shop.refresh()
end

function Shop.close()
	isOpen = false
	if modal then
		modal.gui.Enabled = false
	end
end

return Shop
