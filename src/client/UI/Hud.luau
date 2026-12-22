--!strict
-- Roll HUD (2b, ROLL-04). Top bar: money, luck (tap: odds panel with the luck breakdown), selected tier, storage.
-- Bottom bar: auto-roll toggle, manual roll, Cards (inventory), Shop, Upgrades, Rebirth (money-vs-cost bar).
-- Both bars share their width by weight so they fit a 360 px portrait phone; the top bar drops the tier label when
-- narrow (the Luck button's odds panel and the Roll Shop still name the tier).
-- Everything shown comes from State (DataSync) and Player attributes; buttons only send requests.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Game = require(Shared:WaitForChild("Config"):WaitForChild("Game"))
local Rebirths = require(Shared:WaitForChild("Config"):WaitForChild("Rebirths"))
local RebirthMath = require(Shared:WaitForChild("RebirthMath"))
local RollMath = require(Shared:WaitForChild("RollMath"))
local OddsFormat = require(Shared:WaitForChild("Util"):WaitForChild("OddsFormat"))

local Theme = require(script.Parent.Theme)
local Components = require(script.Parent.Components)
local OddsPanel = require(script.Parent.OddsPanel)
local State = require(script.Parent.Parent.State)

local player = Players.LocalPlayer
local Remotes = ReplicatedStorage:WaitForChild("Remotes")

local Hud = {}

local BOTTOM_GAP = 4 -- gap between bottom-bar buttons and at its ends (6 buttons >= 48 px at 360 px wide)

export type Actions = {
	openCards: () -> (),
	openShop: () -> (),
	openUpgrades: () -> (),
	openRebirth: () -> (),
	openStore: () -> (),
}

local function remote(name: string): RemoteEvent
	return Remotes:WaitForChild(name) :: RemoteEvent
end

local function bar(name: string, height: number, top: boolean, parent: Instance): Frame
	local frame = Instance.new("Frame")
	frame.Name = name
	frame.AnchorPoint = Vector2.new(0.5, if top then 0 else 1)
	frame.Position = UDim2.new(0.5, 0, if top then 0 else 1, if top then Theme.sizes.gap else -Theme.sizes.gap)
	frame.Size = UDim2.new(1, -2 * Theme.sizes.gap, 0, height)
	frame.BackgroundColor3 = Theme.colors.hudBar
	frame.BackgroundTransparency = 0.15
	frame.BorderSizePixel = 0
	Components.corner(frame)
	local layout = Instance.new("UIListLayout")
	layout.FillDirection = Enum.FillDirection.Horizontal
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.VerticalAlignment = Enum.VerticalAlignment.Center
	layout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	layout.Padding = UDim.new(0, Theme.sizes.gap)
	layout.Parent = frame
	Components.padding(frame, Theme.sizes.gap)
	frame.Parent = parent
	return frame
end

local function fixedLabel(name: string, text: string, order: number, parent: Instance): TextLabel
	local label = Components.label(name, text, "heading", order, parent)
	label.AutomaticSize = Enum.AutomaticSize.None
	label.TextWrapped = false
	label.TextXAlignment = Enum.TextXAlignment.Center
	Components.fitText(label, Theme.textSize.title, 10)
	return label
end

-- Shares a bar's width between its visible items by weight: item i gets weight_i / total of the width minus its
-- part of the gaps. Hidden items take no space (UIListLayout skips them).
local function shareWidth(items: { { object: GuiObject, weight: number } }, gap: number)
	local visible = {}
	local total = 0
	for _, item in items do
		if item.object.Visible then
			table.insert(visible, item)
			total += item.weight
		end
	end
	for _, item in visible do
		item.object.Size = UDim2.new(item.weight / total, -gap * (#visible - 1) / #visible, 1, 0)
	end
end

local function luckValue(): number
	local luck = player:GetAttribute("Luck")
	return if type(luck) == "number" and luck > 0 then luck else 1
end

-- Interval shown on the roll button: same player-stat formula as the server (pass speed-ups are not mirrored on
-- the client, so the server may allow the next roll a little earlier; it never allows one sooner than this).
local function rollInterval(): number
	local skills = State.table("skills")
	local level = if type(skills.RollSpeed) == "number" then skills.RollSpeed else 0
	return RollMath.rollInterval(Game.ROLL_INTERVAL_BASE, level * Game.ROLL_INTERVAL_STEP, 1, Game.ROLL_INTERVAL_MIN)
end

function Hud.build(actions: Actions)
	local gui = Instance.new("ScreenGui")
	gui.Name = "Hud"
	gui.ResetOnSpawn = false
	gui.DisplayOrder = Theme.displayOrder.hud
	-- Same insets as every other ScreenGui (setting IgnoreGuiInset here would flip this one to CoreUISafeInsets).
	gui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets

	-- top bar --------------------------------------------------------------------------------------------------------
	local top = bar("Top", Theme.sizes.hudTopHeight, true, gui)
	local fit = Instance.new("UISizeConstraint")
	fit.MaxSize = Vector2.new(760, math.huge)
	fit.Parent = top

	local money = fixedLabel("Money", "0", 1, top)
	money.TextColor3 = Theme.colors.money

	local luck = Components.button("Luck", "Luck x1", Theme.colors.tile, UDim2.new(), top)
	luck.LayoutOrder = 2
	Components.fitText(luck, Theme.textSize.button)
	-- Opens the odds panel for the selected tier (there is no separate Odds button: this is the one).
	luck.Activated:Connect(function()
		local tierId = State.selectedTier().id
		if OddsPanel.openTier() == tierId then
			OddsPanel.close()
		else
			OddsPanel.open(tierId)
		end
	end)

	local tier = fixedLabel("Tier", "Coal", 3, top)

	local storage = Instance.new("Frame")
	storage.Name = "Storage"
	storage.LayoutOrder = 4
	storage.BackgroundTransparency = 1
	storage.Parent = top
	local storageText = Components.label("Text", "Cards 0/100", "small", 1, storage)
	storageText.AutomaticSize = Enum.AutomaticSize.None
	storageText.Size = UDim2.new(1, 0, 1, -Theme.sizes.storageBarHeight - 4)
	storageText.TextXAlignment = Enum.TextXAlignment.Center
	storageText.TextColor3 = Theme.colors.text
	storageText.Font = Theme.fonts.heading
	storageText.TextWrapped = false
	Components.fitText(storageText, Theme.textSize.body)
	local track = Instance.new("Frame")
	track.Name = "Track"
	track.AnchorPoint = Vector2.new(0, 1)
	track.Position = UDim2.fromScale(0, 1)
	track.Size = UDim2.new(1, 0, 0, Theme.sizes.storageBarHeight)
	track.BackgroundColor3 = Theme.colors.tile
	track.BorderSizePixel = 0
	Components.corner(track, UDim.new(1, 0))
	track.Parent = storage
	local fill = Instance.new("Frame")
	fill.Name = "Fill"
	fill.Size = UDim2.fromScale(0, 1)
	fill.BackgroundColor3 = Theme.colors.storageBar
	fill.BorderSizePixel = 0
	Components.corner(fill, UDim.new(1, 0))
	fill.Parent = track

	-- Robux store (MON-01/02), top right so the bottom bar keeps room for gameplay buttons.
	local store = Components.button("Store", "Store", Theme.colors.accent, UDim2.new(), top)
	store.LayoutOrder = 5
	store.TextColor3 = Theme.colors.backdrop
	Components.fitText(store, Theme.textSize.button)
	store.Activated:Connect(actions.openStore)

	-- Money and Store always stay on screen: at 360 px wide the four items get ~85 / 74 / 91 / 54 px.
	local topItems = {
		{ object = money :: GuiObject, weight = 150 },
		{ object = luck :: GuiObject, weight = 130 },
		{ object = tier :: GuiObject, weight = 110 },
		{ object = storage :: GuiObject, weight = 160 },
		{ object = store :: GuiObject, weight = 96 },
	}
	local function layoutTop()
		local scale = Components.currentScale()
		tier.Visible = gui.AbsoluteSize.X / scale >= Theme.sizes.topBarTierMinWidth
		shareWidth(topItems, Theme.sizes.gap)
	end
	gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(layoutTop)

	-- bottom bar -----------------------------------------------------------------------------------------------------
	local bottom = bar("Bottom", Theme.sizes.hudBottomHeight, false, gui)
	local fitBottom = Instance.new("UISizeConstraint")
	fitBottom.MaxSize = Vector2.new(900, math.huge)
	fitBottom.Parent = bottom
	local w = Theme.sizes.hudButtonWidth
	local bottomLayout = bottom:FindFirstChildOfClass("UIListLayout") :: UIListLayout
	bottomLayout.Padding = UDim.new(0, BOTTOM_GAP)
	local bottomPad = bottom:FindFirstChildOfClass("UIPadding") :: UIPadding
	bottomPad.PaddingLeft = UDim.new(0, BOTTOM_GAP)
	bottomPad.PaddingRight = UDim.new(0, BOTTOM_GAP)

	local auto = Components.button("AutoRoll", "Auto: Off", Theme.colors.off, UDim2.new(0, w + 16, 1, 0), bottom)
	auto.LayoutOrder = 1
	auto.Activated:Connect(function()
		remote("ToggleAutoRoll"):FireServer(State.get("autoRoll") ~= true)
	end)

	local roll = Components.button("Roll", "Roll", Theme.colors.button, UDim2.new(0, w + 16, 1, 0), bottom)
	roll.LayoutOrder = 2
	local readyAt = 0
	roll.Activated:Connect(function()
		local now = os.clock()
		if now < readyAt then
			return
		end
		readyAt = now + rollInterval()
		remote("RollOnce"):FireServer()
		roll.BackgroundColor3 = Theme.colors.off
		task.delay(rollInterval(), function()
			roll.BackgroundColor3 = Theme.colors.button
		end)
	end)

	local cards = Components.button("Cards", "Cards", Theme.colors.tile, UDim2.new(0, w, 1, 0), bottom)
	cards.LayoutOrder = 3
	cards.Activated:Connect(actions.openCards)

	local shop = Components.button("Shop", "Shop", Theme.colors.accent, UDim2.new(0, w, 1, 0), bottom)
	shop.LayoutOrder = 4
	shop.TextColor3 = Theme.colors.backdrop
	shop.Activated:Connect(actions.openShop)

	local upgrades = Components.button("Upgrades", "Upgrades", Theme.colors.tile, UDim2.new(0, w, 1, 0), bottom)
	upgrades.LayoutOrder = 5
	upgrades.Activated:Connect(actions.openUpgrades)
	-- Rebirth button; the thin bar along its bottom is money vs the next rebirth cost (PROG-03).
	local rebirth = Components.button("Rebirth", "Rebirth", Theme.colors.tile, UDim2.new(0, w + 16, 1, 0), bottom)
	rebirth.LayoutOrder = 6
	rebirth.Activated:Connect(actions.openRebirth)
	local rebirthTrack = Instance.new("Frame")
	rebirthTrack.Name = "Progress"
	rebirthTrack.AnchorPoint = Vector2.new(0.5, 1)
	rebirthTrack.Position = UDim2.new(0.5, 0, 1, -4)
	rebirthTrack.Size = UDim2.new(1, -12, 0, Theme.sizes.storageBarHeight - 4)
	rebirthTrack.BackgroundColor3 = Theme.colors.backdrop
	rebirthTrack.BackgroundTransparency = 0.5
	rebirthTrack.BorderSizePixel = 0
	Components.corner(rebirthTrack, UDim.new(1, 0))
	rebirthTrack.Parent = rebirth
	local rebirthFill = Instance.new("Frame")
	rebirthFill.Name = "Fill"
	rebirthFill.Size = UDim2.fromScale(0, 1)
	rebirthFill.BackgroundColor3 = Theme.colors.accent
	rebirthFill.BorderSizePixel = 0
	Components.corner(rebirthFill, UDim.new(1, 0))
	rebirthFill.Parent = rebirthTrack

	-- Six buttons do not fit a portrait phone at fixed widths: share the bar by weight instead (wide buttons count
	-- 1.2), and let labels shrink when a button gets narrow. At 360 px wide every button is >= 48 px (4 px gaps and
	-- 4 px side padding); the touch-size floor is lowered to 44 px here so rounding never pushes the row off screen.
	local gap = BOTTOM_GAP
	local bottomItems: { { object: GuiObject, weight: number } } = {}
	for _, child in bottom:GetChildren() do
		if child:IsA("TextButton") then
			table.insert(bottomItems, { object = child :: GuiObject, weight = child.Size.X.Offset / w })
			Components.fitText(child, Theme.textSize.button)
			local min = child:FindFirstChildOfClass("UISizeConstraint")
			if min then
				min.MinSize = Vector2.new(44, 44)
			end
		end
	end
	shareWidth(bottomItems, gap)

	-- live values ----------------------------------------------------------------------------------------------------
	State.watch({ "money" }, function()
		money.Text = Components.money(State.money())
	end)
	State.watch({ "money", "rebirths" }, function()
		local count = State.get("rebirths")
		local info = RebirthMath.next(Rebirths, if type(count) == "number" then count else 0, State.money())
		rebirthFill.Size = UDim2.fromScale(info.progress, 1)
		rebirthFill.BackgroundColor3 = if info.isMax
			then Theme.colors.off
			elseif info.canAfford then Theme.colors.good
			else Theme.colors.accent
		rebirth.Text = if info.isMax
			then "Max"
			elseif info.canAfford then "Rebirth!"
			else string.format("Rebirth %d%%", math.floor(info.progress * 100))
		rebirth.BackgroundColor3 = if info.canAfford then Theme.colors.good else Theme.colors.tile
	end)
	State.watch({ "selectedTier" }, function()
		tier.Text = State.selectedTier().id
	end)
	State.watch({ "autoRoll" }, function()
		local on = State.get("autoRoll") == true
		auto.Text = if on then "Auto: On" else "Auto: Off"
		auto.BackgroundColor3 = if on then Theme.colors.good else Theme.colors.off
	end)

	local function updateLuck()
		luck.Text = "Luck " .. OddsFormat.formatMultiplier(luckValue())
	end
	player:GetAttributeChangedSignal("Luck"):Connect(updateLuck)
	updateLuck()

	local function updateStorage()
		local used = player:GetAttribute("StorageUsed")
		local max = player:GetAttribute("StorageMax")
		local u = if type(used) == "number" then used else 0
		local m = if type(max) == "number" and max > 0 then max else Game.BASE_STORAGE
		storageText.Text = string.format("Cards %d/%d", u, m)
		fill.Size = UDim2.fromScale(math.clamp(u / m, 0, 1), 1)
		fill.BackgroundColor3 = if u >= m then Theme.colors.storageFull else Theme.colors.storageBar
	end
	player:GetAttributeChangedSignal("StorageUsed"):Connect(updateStorage)
	player:GetAttributeChangedSignal("StorageMax"):Connect(updateStorage)
	updateStorage()

	-- UIScale grows the bars on big screens: divide their width by it so they still fit.
	local function fitBar(frame: Frame)
		Components.bindScale(frame, function(scale: number)
			frame.Size = UDim2.new(1 / scale, -2 * Theme.sizes.gap / scale, 0, frame.Size.Y.Offset)
			layoutTop()
		end)
	end
	fitBar(top)
	fitBar(bottom)
	layoutTop()
	gui.Parent = player:WaitForChild("PlayerGui")
end

return Hud
