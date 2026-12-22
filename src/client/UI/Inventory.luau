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
--
-- Tiles are keyed by card key and reused: a DataSync (every roll touches `stacks`) only updates texts, colours and
-- order. While cards are selected, and for FREEZE_SECONDS after any tile tap, tiles keep their place (new cards go
-- to the end of their section, cards that left stay as a dead "Gone" tile), so a tap always acts on the card shown
-- under the finger. Each tile's handler looks its card up by key at tap time.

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

type Section = { heading: TextLabel, grid: Frame }

type SettingsView = { toggle: TextButton, keep: TextButton, mutated: TextButton }

local VILLAIN_GROUP = "Villain" -- rarity key of the villain section (listed first)
local FREEZE_SECONDS = 1.2

local modal: Components.Modal? = nil
local sellButton: TextButton? = nil
local clearButton: TextButton? = nil
local storageLabel: TextLabel? = nil
local settingsGroup: Frame? = nil
local settingsNote: TextLabel? = nil
local settingsView: SettingsView? = nil
local emptyLabel: TextLabel? = nil
local isOpen = false
local pickSlot: string? = nil
local tierFilter: string? = nil -- nil = all tiers
local selected: { [string]: boolean } = {}
local renderQueued = false

local tiles: { [string]: TextButton } = {} -- card key -> its tile
local tileRarity: { [string]: string } = {} -- card key -> the section its tile lives in
local tileEntry: { [string]: Entry } = {} -- card key -> what its tile shows now (nil = the card is gone)
local sections: { [string]: Section } = {}
local toolbarKey = "" -- what the toolbar was last built for
local lastTapAt = -math.huge
local thawQueued = false

local function remoteEvent(name: string): RemoteEvent
	return Remotes:WaitForChild(name) :: RemoteEvent
end

local function remoteFunction(name: string): RemoteFunction
	return Remotes:WaitForChild(name) :: RemoteFunction
end

local function entries(): { Entry }
	local list: { Entry } = {}
	local villains = State.table("villains")
	local unlocked = State.table("unlockedTiers")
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
				then VillainValue.cardIncome(c, villains, unlocked)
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

local function selection(list: { Entry }): (number, number, boolean, { [string]: number })
	local count, coins, risky = 0, 0, false
	local request: { [string]: number } = {}
	for _, e in list do
		if selected[e.key] and e.sellable then
			request[e.key] = e.count
			count += e.count
			coins += e.value * e.count
			risky = risky or special(e)
		end
	end
	return count, coins, risky, request
end

local function updateFooter(list: { Entry })
	local button = sellButton
	if not button then
		return
	end
	local count, coins = selection(list)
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

-- Current auto-sell settings from the mirror (read at tap time, so a tap never sends a stale value).
local function currentSettings(): (boolean, number, number)
	local settings = State.table("settings")
	local autoSell = settings.autoSell ~= false
	local belowRank = if type(settings.autoSellBelowRank) == "number" then settings.autoSellBelowRank else 3
	local mutatedRank = if type(settings.keepMutatedFromRank) == "number" then settings.keepMutatedFromRank else 2
	return autoSell, belowRank, mutatedRank
end

local function buildSettings(parent: Instance, order: number)
	local group = Components.group("Settings", order, parent)
	local layout = Instance.new("UIGridLayout")
	layout.CellSize = UDim2.new(1 / 3, -Theme.sizes.gap, 0, Theme.sizes.touchTarget)
	layout.CellPadding = UDim2.fromOffset(Theme.sizes.gap, Theme.sizes.gap)
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Parent = group

	local toggle = Components.button("AutoSell", "", Theme.colors.off, UDim2.new(), group)
	toggle.LayoutOrder = 1
	toggle.TextScaled = true
	toggle.Activated:Connect(function()
		local autoSell = currentSettings()
		remoteEvent("SetSetting"):FireServer("autoSell", not autoSell)
	end)

	-- Cycle 1..5: keep the top (6 - rank) rarities. 0 would sell nothing, which the toggle already covers.
	local keep = Components.button("KeepFrom", "", Theme.colors.tile, UDim2.new(), group)
	keep.LayoutOrder = 2
	keep.TextScaled = true
	keep.Activated:Connect(function()
		local _, belowRank = currentSettings()
		remoteEvent("SetSetting"):FireServer("autoSellBelowRank", belowRank % 5 + 1)
	end)

	local mutated = Components.button("KeepMutated", "", Theme.colors.tile, UDim2.new(), group)
	mutated.LayoutOrder = 3
	mutated.TextScaled = true
	mutated.Activated:Connect(function()
		local _, _, mutatedRank = currentSettings()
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
	settingsGroup = group
	settingsNote = note
	settingsView = { toggle = toggle, keep = keep, mutated = mutated }
end

local function updateSettings()
	local v = settingsView
	if not v then
		return
	end
	local autoSell, belowRank, mutatedRank = currentSettings()
	v.toggle.Text = if autoSell then "Auto-sell: On" else "Auto-sell: Off"
	v.toggle.BackgroundColor3 = if autoSell then Theme.colors.good else Theme.colors.off
	v.keep.Text = "Keep " .. rarityAtRank(belowRank) .. "+"
	v.mutated.Text = "Mutated: keep " .. rarityAtRank(mutatedRank) .. "+"
end

-- Tiles --------------------------------------------------------------------------------------------------------------

local function textOn(color: Color3): Color3
	local luminance = 0.299 * color.R + 0.587 * color.G + 0.114 * color.B
	return if luminance > 0.5 then Color3.new(0.08, 0.08, 0.1) else Theme.colors.text
end

-- Tiles stay put while the player is choosing: some card is selected, or a tile was tapped a moment ago.
local function frozen(): boolean
	return next(selected) ~= nil or os.clock() - lastTapAt < FREEZE_SECONDS
end

local function onTileTap(key: string)
	local e = tileEntry[key]
	if not e then
		return -- a "Gone" tile: the card left since the tiles last moved
	end
	lastTapAt = os.clock()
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
	if selected[e.key] then
		selected[e.key] = nil
	else
		selected[e.key] = true
	end
	Inventory.refresh()
end

local function newTile(key: string, rarity: string): TextButton
	local button = Instance.new("TextButton")
	button.Name = "Card_" .. key
	button.Font = Theme.fonts.body
	button.TextScaled = true -- fills the tile; capped so short names don't get huge
	button.TextWrapped = true
	local cap = Instance.new("UITextSizeConstraint")
	cap.MaxTextSize = Theme.textSize.body + 2
	cap.MinTextSize = Theme.textSize.small - 3
	cap.Parent = button
	Components.padding(button, 6)
	Components.corner(button, Theme.sizes.smallCorner)
	Components.stroke(button, Theme.colors.selected)
	button.Activated:Connect(function()
		onTileTap(key)
	end)
	tiles[key] = button
	tileRarity[key] = rarity
	return button
end

local function updateTile(button: TextButton, e: Entry)
	local rarityRow = Rarities.byId[e.rarity]
	local color = if e.villain then Theme.colors.villainTile elseif rarityRow then rarityRow.color else Theme.colors.tile
	button.BackgroundColor3 = color
	button.TextColor3 = textOn(color)
	button.AutoButtonColor = true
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
	local stroke = button:FindFirstChildOfClass("UIStroke")
	if stroke then
		if e.villain then
			stroke.Enabled = true
			stroke.Color = Theme.colors.villainFrame -- villain cards' own frame
			stroke.Thickness = 3
		else
			stroke.Enabled = pickSlot == nil and selected[e.key] == true
			stroke.Color = Theme.colors.selected
			stroke.Thickness = 4
		end
	end
end

-- A card that left while tiles are frozen: keeps its place, does nothing when tapped, goes at the next re-sort.
local function markGone(button: TextButton)
	button.Text = "Gone"
	button.BackgroundColor3 = Theme.colors.locked
	button.TextColor3 = Theme.colors.textMuted
	button.AutoButtonColor = false
	local stroke = button:FindFirstChildOfClass("UIStroke")
	if stroke then
		stroke.Enabled = false
	end
end

-- Content order: storage 1, settings 2, note 3, empty 4, then one heading + grid per rarity, best first.
local function sectionOrder(rarity: string): number
	if rarity == VILLAIN_GROUP then
		return 10
	end
	local row = Rarities.byId[rarity]
	return 12 + 2 * (1000 - (if row then row.order else 0))
end

local function section(rarity: string, content: Instance): Section
	local existing = sections[rarity]
	if existing then
		return existing
	end
	local order = sectionOrder(rarity)
	local heading = Components.label("Heading_" .. rarity, "", "heading", order, content)
	local grid = Components.group("Grid_" .. rarity, order + 1, content)
	local layout = Instance.new("UIGridLayout")
	layout.CellSize = UDim2.new(1 / 3, -Theme.sizes.gap, 0, Theme.sizes.cardTileSize.Y)
	layout.CellPadding = UDim2.fromOffset(Theme.sizes.gap, Theme.sizes.gap)
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Parent = grid
	local s = { heading = heading, grid = grid }
	sections[rarity] = s
	return s
end

local function toolbar(list: { Entry })
	local m = modal :: Components.Modal
	local bar = m.toolbar :: GuiObject
	local present: { [string]: boolean } = {}
	for _, e in list do
		present[e.t] = true
	end
	local shownTiers: { Tiers.Tier } = {}
	local parts = { if pickSlot then "pick" else "browse", tierFilter or "*" }
	for _, tier in Tiers.list do
		if present[tier.id] then
			table.insert(shownTiers, tier)
			table.insert(parts, tier.id)
		end
	end
	-- Rebuild only when the buttons would change (not on every roll), so a toolbar tap is never lost.
	local key = table.concat(parts, "|")
	if key == toolbarKey then
		return
	end
	toolbarKey = key
	Components.clear(bar)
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
	for _, tier in shownTiers do
		filterButton(tier.id, tier.id, tier.order)
	end
end

local function render()
	renderQueued = false
	local m = modal
	if not m or not isOpen then
		return
	end
	m.title.Text = if pickSlot then "Choose a card for slot " .. pickSlot else "Cards"
	local list = entries() -- once per render
	toolbar(list)
	local content = m.content

	local browsing = pickSlot == nil
	local storage = storageLabel :: TextLabel
	storage.Visible = browsing
	if browsing then
		local used = player:GetAttribute("StorageUsed")
		local max = player:GetAttribute("StorageMax")
		storage.Text =
			string.format("Storage %s / %s (cards on your plot don't count)", tostring(used or 0), tostring(max or "?"))
		updateSettings()
	end
	(settingsGroup :: Frame).Visible = browsing;
	(settingsNote :: TextLabel).Visible = browsing

	-- Selected cards that are gone (sold, auto-sold, placed) stop counting as a selection.
	local present: { [string]: Entry } = {}
	for _, e in list do
		present[e.key] = e
	end
	for key in selected do
		if not present[key] then
			selected[key] = nil
		end
	end

	local hold = frozen()

	-- Cards that left: drop their tile, or (while frozen) leave a dead "Gone" tile in its place.
	for key, button in tiles do
		if not present[key] then
			tileEntry[key] = nil
			if hold then
				markGone(button)
			else
				button:Destroy()
				tiles[key] = nil
				tileRarity[key] = nil
			end
		end
	end

	-- While frozen, new tiles go after every tile already in their section.
	local lastOrder: { [string]: number } = {}
	if hold then
		for key, button in tiles do
			local rarity = tileRarity[key]
			lastOrder[rarity] = math.max(lastOrder[rarity] or 0, button.LayoutOrder)
		end
	end

	local counts: { [string]: number } = {}
	local shownTiles: { [string]: number } = {}
	local sortedIndex: { [string]: number } = {}
	for _, e in list do
		local s = section(e.rarity, content)
		sortedIndex[e.rarity] = (sortedIndex[e.rarity] or 0) + 1
		local existing = tiles[e.key]
		local button: TextButton
		if existing then
			button = existing
			if not hold then
				button.LayoutOrder = sortedIndex[e.rarity]
			end
		else
			button = newTile(e.key, e.rarity)
			if hold then
				lastOrder[e.rarity] = (lastOrder[e.rarity] or 0) + 1
				button.LayoutOrder = lastOrder[e.rarity]
			else
				button.LayoutOrder = sortedIndex[e.rarity]
			end
			button.Parent = s.grid
		end
		tileEntry[e.key] = e
		updateTile(button, e)
		local shown = tierFilter == nil or e.t == tierFilter
		button.Visible = shown
		if shown then
			counts[e.rarity] = (counts[e.rarity] or 0) + e.count
			shownTiles[e.rarity] = (shownTiles[e.rarity] or 0) + 1
		end
	end

	-- A section left with only "Gone" tiles stays while frozen, so nothing below it jumps.
	local goneIn: { [string]: boolean } = {}
	for key, button in tiles do
		if not tileEntry[key] and button.Visible then
			goneIn[tileRarity[key]] = true
		end
	end
	local any = false
	for rarity, s in sections do
		local heading = if rarity == VILLAIN_GROUP then "Villain cards" else rarity
		s.heading.Text = string.format("%s (%d)", heading, counts[rarity] or 0)
		local visible = (shownTiles[rarity] or 0) > 0 or goneIn[rarity] == true
		s.heading.Visible = visible
		s.grid.Visible = visible
		any = any or (shownTiles[rarity] or 0) > 0
	end
	(emptyLabel :: TextLabel).Visible = not any

	if hold and next(selected) == nil and not thawQueued then
		-- Re-sort once the last tap is FREEZE_SECONDS old (clearing or selling the selection refreshes by itself).
		thawQueued = true
		task.delay(FREEZE_SECONDS, function()
			thawQueued = false
			Inventory.refresh()
		end)
	end
	updateFooter(list)
end

function Inventory.refresh()
	if renderQueued or not isOpen then
		return
	end
	renderQueued = true
	task.defer(render)
end

local function sell()
	local count, coins, risky, request = selection(entries())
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
	-- Footer buttons share its width (Clear 34 %, Sell 62 %) so both fit a 360 px phone.
	local clear =
		Components.button("Clear", "Clear", Theme.colors.off, UDim2.new(0.34, -4, 0, Theme.sizes.touchTarget), footer)
	clear.LayoutOrder = 1
	Components.fitText(clear, Theme.textSize.button)
	clear.Activated:Connect(function()
		table.clear(selected)
		Inventory.refresh()
	end)
	clearButton = clear
	local button = Components.button(
		"Sell",
		"Tap cards to sell",
		Theme.colors.off,
		UDim2.new(0.62, -4, 0, Theme.sizes.touchTarget),
		footer
	)
	button.LayoutOrder = 2
	Components.fitText(button, Theme.textSize.button)
	button.Activated:Connect(sell)
	sellButton = button
	modal = m

	local content = m.content
	storageLabel = Components.label("Storage", "", "body", 1, content)
	buildSettings(content, 2)
	emptyLabel = Components.label("Empty", "No cards yet. Roll to get some!", "body", 4, content)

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
	lastTapAt = -math.huge
	toolbarKey = "" -- pick mode and browse mode have different toolbars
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
