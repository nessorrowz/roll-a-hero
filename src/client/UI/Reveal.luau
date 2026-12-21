--!strict
-- Card reveal (2c, ROLL-02). Each RollResults batch: the best card is shown big (placeholder frame in its rarity
-- colour until ART-02 portraits), the rest go to a small ticker. Tap anywhere on the big card to skip it.
-- During auto-roll only "big" pulls (rank >= 4 or mutated) take over the screen; ordinary batches only tick.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Rarities = require(Shared:WaitForChild("Config"):WaitForChild("Rarities"))
local CardValue = require(Shared:WaitForChild("CardValue"))
local Weather = require(Shared:WaitForChild("Config"):WaitForChild("Weather"))

local Theme = require(script.Parent.Theme)
local Components = require(script.Parent.Components)

local player = Players.LocalPlayer

local Reveal = {}

export type RollResult = {
	id: string,
	name: string,
	tier: string,
	rarity: string,
	rank: number,
	mutation: string,
	kept: boolean,
	sold: boolean?,
	coins: number?,
}

local BIG_RANK = 4

local gui: ScreenGui? = nil
local bigCard: TextButton? = nil
local ticker: Frame? = nil
local hideToken = 0
local tickerOrder = 0

local function rarityColor(rarity: string): Color3
	local row = Rarities.byId[rarity]
	return if row then row.color else Theme.colors.tile
end

local function order(r: RollResult): number
	local row = Rarities.byId[r.rarity]
	return (if row then row.order else 0) * 10 + (if r.mutation ~= "" then 1 else 0)
end

local function textOn(color: Color3): Color3
	-- Dark text on light rarity colours (Legendary yellow, Celestial), light text otherwise.
	local luminance = 0.299 * color.R + 0.587 * color.G + 0.114 * color.B
	return if luminance > 0.5 then Color3.new(0.08, 0.08, 0.1) else Theme.colors.text
end

local function build()
	local screen = Instance.new("ScreenGui")
	screen.Name = "Reveal"
	screen.ResetOnSpawn = false
	screen.DisplayOrder = Theme.displayOrder.reveal
	screen.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets

	local card = Instance.new("TextButton")
	card.Name = "BigCard"
	card.Text = ""
	card.AutoButtonColor = false
	card.AnchorPoint = Vector2.new(0.5, 0.5)
	card.Position = UDim2.fromScale(0.5, 0.45)
	card.Size = Theme.sizes.revealCard
	card.Visible = false
	card.BorderSizePixel = 0
	Components.corner(card)
	Components.stroke(card, Theme.colors.text)
	Components.padding(card)
	local ratio = Instance.new("UIAspectRatioConstraint")
	ratio.AspectRatio = Theme.sizes.revealCard.X.Offset / Theme.sizes.revealCard.Y.Offset
	ratio.Parent = card
	local layout = Components.list(card)
	layout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	layout.VerticalAlignment = Enum.VerticalAlignment.Center
	for i, name in { "Rarity", "Name", "Mutation", "Tier", "Footer" } do
		local label = Components.label(name, "", if i == 2 then "title" else "body", i, card)
		label.TextXAlignment = Enum.TextXAlignment.Center
	end
	card.Activated:Connect(function()
		card.Visible = false
	end)
	card.Parent = screen

	local list = Instance.new("Frame")
	list.Name = "Ticker"
	list.BackgroundTransparency = 1
	list.AnchorPoint = Vector2.new(1, 1)
	list.Position = UDim2.new(1, -Theme.sizes.gap, 1, -(Theme.sizes.hudBottomHeight + 2 * Theme.sizes.gap))
	list.Size = UDim2.fromOffset(Theme.sizes.tickerTile.X.Offset, 0)
	list.AutomaticSize = Enum.AutomaticSize.Y
	local tickLayout = Components.list(list, 4)
	tickLayout.VerticalAlignment = Enum.VerticalAlignment.Bottom
	list.Parent = screen

	Components.bindScale(card)
	screen.Parent = player:WaitForChild("PlayerGui")
	gui = screen
	bigCard = card
	ticker = list
end

local function setLabel(card: Instance, name: string, text: string, color: Color3)
	local label = card:FindFirstChild(name) :: TextLabel?
	if label then
		label.Text = text
		label.TextColor3 = color
		label.Visible = text ~= ""
	end
end

local function showBig(r: RollResult)
	local card = bigCard :: TextButton
	local color = rarityColor(r.rarity)
	local text = textOn(color)
	card.BackgroundColor3 = color
	setLabel(card, "Rarity", r.rarity, text)
	setLabel(card, "Name", CardValue.displayName(r.id), text)
	setLabel(card, "Mutation", if r.mutation ~= "" then Weather.mutationLabel(r.mutation) .. " mutation!" else "", text)
	setLabel(card, "Tier", r.tier .. " tier", text)
	setLabel(
		card,
		"Footer",
		if r.sold then "Auto-sold +" .. Components.money(r.coins or 0) else "Added to your cards",
		text
	)
	card.Visible = true
	local scale = card:FindFirstChildOfClass("UIScale")
	if scale then
		local target = scale.Scale
		scale.Scale = target * 0.6
		TweenService:Create(scale, TweenInfo.new(0.25, Enum.EasingStyle.Back), { Scale = target }):Play()
	end
	hideToken += 1
	local token = hideToken
	task.delay(Theme.sizes.revealSeconds, function()
		if hideToken == token then
			card.Visible = false
		end
	end)
end

local function tick(r: RollResult)
	local list = ticker :: Frame
	tickerOrder += 1
	local tile = Instance.new("TextLabel")
	tile.Name = "Tick"
	tile.LayoutOrder = tickerOrder
	tile.Size = Theme.sizes.tickerTile
	local color = rarityColor(r.rarity)
	tile.BackgroundColor3 = color
	tile.TextColor3 = textOn(color)
	tile.Font = Theme.fonts.body
	tile.TextScaled = true
	tile.TextWrapped = true
	local cap = Instance.new("UITextSizeConstraint")
	cap.MaxTextSize = Theme.textSize.body
	cap.Parent = tile
	Components.padding(tile, 4)
	tile.Text = string.format(
		"%s\n%s%s",
		CardValue.displayName(r.id),
		r.rarity,
		if r.sold then " · sold" elseif r.mutation ~= "" then " · " .. Weather.mutationLabel(r.mutation) else ""
	)
	Components.corner(tile, Theme.sizes.smallCorner)
	tile.Parent = list
	-- Keep only the newest few.
	local tiles = {}
	for _, child in list:GetChildren() do
		if child:IsA("TextLabel") then
			table.insert(tiles, child)
		end
	end
	table.sort(tiles, function(a, b)
		return a.LayoutOrder < b.LayoutOrder
	end)
	for i = 1, #tiles - Theme.sizes.tickerMax do
		tiles[i]:Destroy()
	end
	task.delay(4, function()
		tile:Destroy()
	end)
end

-- `manual` = the player tapped Roll: always show the best card big.
function Reveal.show(results: { RollResult }, manual: boolean)
	if #results == 0 then
		return
	end
	if not gui then
		build()
	end
	local best = results[1]
	for _, r in results do
		if order(r) > order(best) then
			best = r
		end
	end
	local big = manual or best.rank >= BIG_RANK or best.mutation ~= ""
	-- A paid pack of 100 would flood the ticker: tick only the newest few.
	local first = math.max(1, #results - Theme.sizes.tickerMax + 1)
	for i = first, #results do
		local r = results[i]
		if not (big and r == best) then
			tick(r)
		end
	end
	if big then
		showBig(best)
	end
end

return Reveal
