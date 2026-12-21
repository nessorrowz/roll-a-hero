--!strict
-- Inventory (2d, ROLL-03): cards grouped by rarity with a tier filter, multi-select selling, auto-sell settings,
-- and the card picker for an empty plot slot.
--
--   Inventory.open()            browse and sell
--   Inventory.pick(slot)        choose a card for plot slot `slot` (sends PlaceCard, then closes)
--   "Battle team" toolbar button opens UI/BattleTeam (the team picker, reachable outside a villain stage)
--
-- Storage = every card here (stack copies included); cards on the plot are not listed and do not count.
-- Sell values come from shared/CardValue (the same function the server pays with). Villain / LIMITED cards show
-- "Can't sell". Selling a graded, mutated or levelled card asks first. The server re-validates everything.
-- Villain cards (CMB-02) get their own section and frame; their money and stars come from shared/VillainValue.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Players = game:GetService("Players")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = Shared:WaitForChild("Config")
local Rarities = require(Config:WaitForChild("Rarities"))
local Tiers = require(Config:WaitForChild("Tiers"))
local CardValue = require(Shared:WaitForChild("CardValue"))
local Weather = require(Config:WaitForChild("Weather"))
local VillainValue = require(Shared:WaitForChild("VillainValue"))

local Theme = require(script.Parent.Theme)
local Components = require(script.Parent.Components)
local Popup = require(script.Parent.Popup)
local BattleTeam = require(script.Parent.BattleTeam)
local State = require(script.Parent.Parent.State)

local player = Players.LocalPlayer
local Remotes = ReplicatedStorage:WaitForChild("Remotes")

local Inventory = {}

type Entry = {
	key: string, -- stack key or card uid (what SellCards / PlaceCard take)
	unique: boolean,
	c: string,
	t: string,
	m: string,
	g: string,
	l: number,
	count: number,
	rarity: string,
	rarityOrder: number,
	tierOrder: number,
	value: number, -- sell coins for one
	income: number,
	sellable: boolean,
	villain: boolean,
}

local VILLAIN_GROUP = "Villain" -- rarity key of the villain section (listed first)

local modal: Components.Modal? = nil
local sellButton: TextButton? = nil
local clearButton: TextButton? = nil
local isOpen = false
local pickSlot: string? = nil
local tierFilter: string? = nil -- nil = all tiers
local selected: { [string]: boolean } = {}
local renderQueued = false

local function remoteEvent(name: string): RemoteEvent
	return Remotes:WaitForChild(name) :: RemoteEvent
end

local function remoteFunction(name: string): RemoteFunction
	return Remotes:WaitForChild(name) :: RemoteFunction
end

local function entries(): { Entry }
	local list: { Entry } = {}
	local function add(key: string, unique: boolean, c: string, t: string, m: string, g: string, l: number, n: number)
		local stats = CardValue.stats(c, t)
		local rarity = if stats then stats.rarity else "Common"
		local rarityRow = Rarities.byId[rarity]
		local tier = Tiers.byId[t]
		local villain = VillainValue.isVillain(c)
		table.insert(list, {
			key = key,
			unique = unique,
			c = c,
			t = t,
			m = m,
			g = g,
			l = l,
			count = n,
			rarity = if villain then VILLAIN_GROUP else rarity,
			rarityOrder = if villain then math.huge elseif rarityRow then rarityRow.order else 0,
			tierOrder = if tier then tier.order else 0,
			value = CardValue.sellPrice(c, t, m, g, l),
			income = if villain
				then VillainValue.cardIncome(c, State.table("villains"), State.table("unlockedTiers"))
				else CardValue.income(c, t, m, g, l),
			sellable = CardValue.sellable(c, t),
			villain = villain,
		})
	end
	for key, count in State.table("stacks") do
		local c, t, m = string.match(key, "^([^|]*)|([^|]*)|([^|]*)$")
		if c and t and m and type(count) == "number" and count > 0 then
			add(key, false, c, t, m, "", 1, count)
		end
	end
	local placed: { [string]: boolean } = {}
	for _, uid in State.table("plot") do
		placed[uid] = true
	end
	for uid, card in State.table("cards") do
		if not placed[uid] and type(card) == "table" then
			add(uid, true, card.c, card.t, card.m or "", card.g or "", card.l or 1, 1)
		end
	end
	table.sort(list, function(a, b)
		if a.rarityOrder ~= b.rarityOrder then
			return a.rarityOrder > b.rarityOrder
		end
		if a.tierOrder ~= b.tierOrder then
			return a.tierOrder > b.tierOrder
		end
		if a.income ~= b.income then
			return a.income > b.income
		end
		return a.key < b.key
	end)
	return list
end

local function special(e: Entry): boolean
	return e.m ~= "" or e.g ~= "" or e.l > 1
end

local function selection(): (number, number, boolean, { [string]: number })
	local count, coins, risky = 0, 0, false
	local request: { [string]: number } = {}
	for _, e in entries() do
		if selected[e.key] and e.sellable then
			request[e.key] = e.count
			count += e.count
			coins += e.value * e.count
			risky = risky or special(e)
		end
	end
	return count, coins, risky, request
end

local function updateFooter()
	local button = sellButton
	if not button then
		return
	end
	local count, coins = selection()
	button.Visible = pickSlot == nil
	if clearButton then
		clearButton.Visible = pickSlot == nil and count > 0
	end
	button.Text = if count > 0
		then string.format("Sell %d for %s", count, Components.money(coins))
		else "Tap cards to sell"
	button.BackgroundColor3 = if count > 0 then Theme.colors.good else Theme.colors.off
end

-- Settings row (auto-sell) -------------------------------------------------------------------------------------------

local function rarityAtRank(rank: number): string
	local tier = State.selectedTier()
	return tier.rarities[math.clamp(rank, 0, 5) + 1] or ("rank " .. rank)
end

local function settingsRow(parent: Instance, order: number)
	local settings = State.table("settings")
	local autoSell = settings.autoSell ~= false
	local belowRank = if type(settings.autoSellBelowRank) == "number" then settings.autoSellBelowRank else 3
	local mutatedRank = if type(settings.keepMutatedFromRank) == "number" then settings.keepMutatedFromRank else 2

	local group = Components.group("Settings", order, parent)
	local layout = Instance.new("UIGridLayout")
	layout.CellSize = UDim2.new(1 / 3, -Theme.sizes.gap, 0, Theme.sizes.touchTarget)
	layout.CellPadding = UDim2.fromOffset(Theme.sizes.gap, Theme.sizes.gap)
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Parent = group

	local toggle = Components.button(
		"AutoSell",
		if autoSell then "Auto-sell: On" else "Auto-sell: Off",
		if autoSell then Theme.colors.good else Theme.colors.off,
		UDim2.new(),
		group
	)
	toggle.LayoutOrder = 1
	toggle.TextScaled = true
	toggle.Activated:Connect(function()
		remoteEvent("SetSetting"):FireServer("autoSell", not autoSell)
	end)

	-- Cycle 1..5: keep the top (6 - rank) rarities. 0 would sell nothing, which the toggle already covers.
	local keep =
		Components.button("KeepFrom", "Keep " .. rarityAtRank(belowRank) .. "+", Theme.colors.tile, UDim2.new(), group)
	keep.LayoutOrder = 2
	keep.TextScaled = true
	keep.Activated:Connect(function()
		remoteEvent("SetSetting"):FireServer("autoSellBelowRank", belowRank % 5 + 1)
	end)

	local mutated = Components.button(
		"KeepMutated",
		"Mutated: keep " .. rarityAtRank(mutatedRank) .. "+",
		Theme.colors.tile,
		UDim2.new(),
		group
	)
	mutated.LayoutOrder = 3
	mutated.TextScaled = true
	mutated.Activated:Connect(function()
		remoteEvent("SetSetting"):FireServer("keepMutatedFromRank", (mutatedRank + 1) % 6)
	end)

	local note = Components.label(
		"Note",
		"Always kept: Doomed, top-rarity and mutated cards from the setting above. Full storage sells the cheapest card.",
		"small",
		order + 1,
		parent
	)
	note.TextWrapped = true
end

-- Tiles --------------------------------------------------------------------------------------------------------------

local function textOn(color: Color3): Color3
	local luminance = 0.299 * color.R + 0.587 * color.G + 0.114 * color.B
	return if luminance > 0.5 then Color3.new(0.08, 0.08, 0.1) else Theme.colors.text
end

local function tile(e: Entry, order: number, parent: Instance)
	local rarityRow = Rarities.byId[e.rarity]
	local color = if e.villain then Theme.colors.villainTile elseif rarityRow then rarityRow.color else Theme.colors.tile
	local button = Instance.new("TextButton")
	button.Name = "Card_" .. e.key
	button.LayoutOrder = order
	button.AutoButtonColor = true
	button.BackgroundColor3 = color
	button.TextColor3 = textOn(color)
	button.Font = Theme.fonts.body
	button.TextScaled = true -- fills the tile; capped so short names don't get huge
	button.TextWrapped = true
	local cap = Instance.new("UITextSizeConstraint")
	cap.MaxTextSize = Theme.textSize.body + 2
	cap.MinTextSize = Theme.textSize.small - 3
	cap.Parent = button
	Components.padding(button, 6)
	local tags = { e.t }
	if e.villain then
		local stars = VillainValue.stars(State.table("villains")[e.c] or 0)
		tags = { string.format("%d/%d stars", stars, VillainValue.MAX_STARS) }
	end
	if e.m ~= "" then
		table.insert(tags, Weather.mutationLabel(e.m))
	end
	if e.g ~= "" then
		table.insert(tags, "Grade " .. e.g)
	end
	if e.l > 1 then
		table.insert(tags, "Lv " .. e.l)
	end
	button.Text = string.format(
		"%s%s\n%s\n+%s/s\n%s",
		if e.villain then VillainValue.displayName(e.c) else CardValue.displayName(e.c),
		if e.count > 1 then " x" .. e.count else "",
		table.concat(tags, " · "),
		Components.money(e.income),
		if e.sellable then "Sells " .. Components.money(e.value) else "Can't sell"
	)
	Components.corner(button, Theme.sizes.smallCorner)
	if e.villain then
		Components.stroke(button, Theme.colors.villainFrame) -- villain cards' own frame
		local stroke = button:FindFirstChildOfClass("UIStroke")
		if stroke then
			stroke.Thickness = 3
		end
	elseif selected[e.key] then
		Components.stroke(button, Theme.colors.selected)
		local stroke = button:FindFirstChildOfClass("UIStroke")
		if stroke then
			stroke.Thickness = 4
		end
	end
	button.Activated:Connect(function()
		local slot = pickSlot
		if slot then
			remoteEvent("PlaceCard"):FireServer(e.key, slot)
			Inventory.close()
			return
		end
		if not e.sellable then
			Popup.toast("This card can't be sold")
			return
		end
		selected[e.key] = if selected[e.key] then nil else true
		Inventory.refresh()
	end)
	button.Parent = parent
end

local function toolbar()
	local m = modal :: Components.Modal
	local bar = m.toolbar :: GuiObject
	Components.clear(bar)
	local present: { [string]: boolean } = {}
	for _, e in entries() do
		present[e.t] = true
	end
	local function filterButton(label: string, id: string?, order: number)
		local active = tierFilter == id
		local button = Components.button(
			"Filter_" .. label,
			label,
			if active then Theme.colors.button else Theme.colors.tile,
			UDim2.fromOffset(96, Theme.sizes.touchTarget),
			bar
		)
		button.LayoutOrder = order
		button.Activated:Connect(function()
			tierFilter = id
			Inventory.refresh()
		end)
	end
	if not pickSlot then
		local team = Components.button(
			"BattleTeam",
			"Battle team",
			Theme.colors.button,
			UDim2.fromOffset(150, Theme.sizes.touchTarget),
			bar
		)
		team.LayoutOrder = -1
		team.Activated:Connect(function()
			Inventory.close()
			BattleTeam.open()
		end)
	end
	filterButton("All", nil, 0)
	for _, tier in Tiers.list do
		if present[tier.id] then
			filterButton(tier.id, tier.id, tier.order)
		end
	end
end

local function render()
	renderQueued = false
	local m = modal
	if not m or not isOpen then
		return
	end
	m.title.Text = if pickSlot then "Choose a card for slot " .. pickSlot else "Cards"
	toolbar()
	local content = m.content
	Components.clear(content)

	local order = 0
	local function nextOrder(): number
		order += 1
		return order
	end
	if not pickSlot then
		local used = player:GetAttribute("StorageUsed")
		local max = player:GetAttribute("StorageMax")
		Components.label(
			"Storage",
			string.format("Storage %s / %s (cards on your plot don't count)", tostring(used or 0), tostring(max or "?")),
			"body",
			nextOrder(),
			content
		)
		settingsRow(content, order + 1)
		order += 2
	end

	local list = entries()
	local byRarity: { [string]: { Entry } } = {}
	local rarityOrder: { string } = {}
	for _, e in list do
		if tierFilter == nil or e.t == tierFilter then
			if not byRarity[e.rarity] then
				byRarity[e.rarity] = {}
				table.insert(rarityOrder, e.rarity)
			end
			table.insert(byRarity[e.rarity], e)
		end
	end
	if #rarityOrder == 0 then
		Components.label("Empty", "No cards yet. Roll to get some!", "body", nextOrder(), content)
	end
	for _, rarity in rarityOrder do
		local group = byRarity[rarity]
		local total = 0
		for _, e in group do
			total += e.count
		end
		local heading = if rarity == VILLAIN_GROUP then "Villain cards" else rarity
		Components.label(
			"Heading_" .. rarity,
			string.format("%s (%d)", heading, total),
			"heading",
			nextOrder(),
			content
		)
		local grid = Components.group("Grid_" .. rarity, nextOrder(), content)
		local layout = Instance.new("UIGridLayout")
		layout.CellSize = UDim2.new(1 / 3, -Theme.sizes.gap, 0, Theme.sizes.cardTileSize.Y)
		layout.CellPadding = UDim2.fromOffset(Theme.sizes.gap, Theme.sizes.gap)
		layout.SortOrder = Enum.SortOrder.LayoutOrder
		layout.Parent = grid
		for i, e in group do
			tile(e, i, grid)
		end
	end
	updateFooter()
end

function Inventory.refresh()
	if renderQueued or not isOpen then
		return
	end
	renderQueued = true
	task.defer(render)
end

local function sell()
	local count, coins, risky, request = selection()
	if count == 0 then
		return
	end
	local function send()
		local ok, result = remoteFunction("SellCards"):InvokeServer(request)
		if ok then
			Popup.toast(string.format("Sold %d cards for %s", count, Components.money(tonumber(result) or coins)))
			table.clear(selected)
		else
			Popup.toast(tostring(result))
		end
		Inventory.refresh()
	end
	if risky then
		Popup.confirm(
			"Sell special cards?",
			"Your selection has graded, mutated or levelled cards. Sell "
				.. count
				.. " cards for "
				.. Components.money(coins)
				.. "?",
			"Sell",
			send
		)
	else
		send()
	end
end

local function build()
	local m = Components.modal("Inventory", "Cards", Theme.displayOrder.screen, true, true, function()
		Inventory.close()
	end, player:WaitForChild("PlayerGui"))
	local footer = m.footer :: Frame
	local clear =
		Components.button("Clear", "Clear", Theme.colors.off, UDim2.fromOffset(110, Theme.sizes.touchTarget), footer)
	clear.LayoutOrder = 1
	clear.Activated:Connect(function()
		table.clear(selected)
		Inventory.refresh()
	end)
	clearButton = clear
	local button = Components.button(
		"Sell",
		"Tap cards to sell",
		Theme.colors.off,
		UDim2.fromOffset(240, Theme.sizes.touchTarget),
		footer
	)
	button.LayoutOrder = 2
	button.Activated:Connect(sell)
	sellButton = button
	modal = m

	State.Changed:Connect(function(keys)
		if
			keys.stacks
			or keys.cards
			or keys.plot
			or keys.settings
			or keys.selectedTier
			or keys.villains
			or keys.unlockedTiers
		then
			Inventory.refresh()
		end
	end)
	player:GetAttributeChangedSignal("StorageUsed"):Connect(Inventory.refresh)
end

local function show(slot: string?)
	if not modal then
		build()
	end
	pickSlot = slot
	table.clear(selected)
	isOpen = true
	(modal :: Components.Modal).gui.Enabled = true
	Inventory.refresh()
end

function Inventory.open()
	show(nil)
end

function Inventory.pick(slot: number)
	show(tostring(slot))
end

function Inventory.close()
	isOpen = false
	pickSlot = nil
	if modal then
		modal.gui.Enabled = false
	end
end

function Inventory.isOpen(): boolean
	return isOpen
end

return Inventory
