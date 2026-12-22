--!strict
-- Battle team picker (ana, Dec 22): "Auto (strongest)" or the player's own team of up to Raids.cardsPerFight cards.
--
--   BattleTeam.open()   opened from the battle panel's "Team" button and the inventory's "Battle team" button
--
-- The picker edits a local draft and sends it with SetBattleTeam(mode, uids) on Save; the server validates it and
-- replicates data.battleTeam back ("Battle team saved" shows on that echo; a rejection comes as a Notify). Rules
-- (shared/BattleMath): only unique hero cards (ones that have been on the plot, levelled or graded) can be picked;
-- cards still in a stack and villain cards can't. Picks the player no longer owns drop out at the next fight and
-- every empty spot fills with the strongest remaining card. The preview runs the same BattleMath.candidates /
-- resolveTeam as the server on the DataSync mirror. Totals are the cards' own attack and HP, before skills and the
-- weather buff.
--
-- Everything is built once; a DataSync (every roll touches `stacks`) only updates texts. Card tiles are keyed by uid
-- and keep their place for FREEZE_SECONDS after a tap, and every handler looks its card up at tap time, so a tap
-- always acts on the card shown under the finger.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = Shared:WaitForChild("Config")
local Raids = require(Config:WaitForChild("Generated"):WaitForChild("Raids"))
local Rarities = require(Config:WaitForChild("Rarities"))
local Weather = require(Config:WaitForChild("Weather"))
local BattleMath = require(Shared:WaitForChild("BattleMath"))
local CardValue = require(Shared:WaitForChild("CardValue"))

local Theme = require(script.Parent.Theme)
local Components = require(script.Parent.Components)
local Popup = require(script.Parent.Popup)
local State = require(script.Parent.Parent.State)

local player = Players.LocalPlayer
local Remotes = ReplicatedStorage:WaitForChild("Remotes")

local BattleTeam = {}

local SIZE = Raids.cardsPerFight
local FREEZE_SECONDS = 1.2
local SAVE_ECHO_SECONDS = 10 -- how long a Save waits for the server's battleTeam echo

type View = {
	auto: TextButton,
	custom: TextButton,
	slots: { TextButton },
	totals: TextLabel,
	listHeading: TextLabel,
	empty: TextLabel,
	list: Frame,
}

local modal: Components.Modal? = nil
local view: View? = nil
local isOpen = false
local renderQueued = false
local draftMode: BattleMath.TeamMode = "auto"
local draftUids: { string } = {}

local slotKey: { [number]: string } = {} -- slot -> the picked uid it shows (only for removable picks)
local tiles: { [string]: TextButton } = {} -- uid -> its tile in the card list
local tileLive: { [string]: boolean } = {} -- uid -> still pickable (false = "Gone" tile while frozen)
local lastTapAt = -math.huge
local thawQueued = false
local pendingSave: { mode: BattleMath.TeamMode, uids: { string }, at: number }? = nil

-- Cards' own attack and HP (the weather buff and skills apply to the whole team on the server).
local function statsOf(charId: string, tier: string, _mutation: string): { attack: number, hp: number }?
	local stats = CardValue.stats(charId, tier)
	return if stats then { attack = stats.attack, hp = stats.hp } else nil
end

local function mirrorCards(): { [string]: { c: string, t: string, m: string } }
	local cards: { [string]: { c: string, t: string, m: string } } = {}
	for uid, card in State.table("cards") do
		if
			type(uid) == "string"
			and type(card) == "table"
			and type(card.c) == "string"
			and type(card.t) == "string"
		then
			cards[uid] = { c = card.c, t = card.t, m = if type(card.m) == "string" then card.m else "" }
		end
	end
	return cards
end

local function mirrorStacks(): { [string]: number }
	local stacks: { [string]: number } = {}
	for key, count in State.table("stacks") do
		if type(key) == "string" and type(count) == "number" then
			stacks[key] = count
		end
	end
	return stacks
end

-- Draft uids the player still owns as pickable cards, in order.
local function ownedDraft(cards: { [string]: { c: string, t: string, m: string } }): { string }
	local list: { string } = {}
	for _, uid in draftUids do
		local card = cards[uid]
		if card and statsOf(card.c, card.t, card.m) and not table.find(list, uid) then
			table.insert(list, uid)
		end
	end
	return list
end

-- "Name" and "Tier · mutation" for a candidate key (a uid, or "stackKey#n" for a stack copy).
local function describe(key: string, cards: { [string]: { c: string, t: string, m: string } }): (string, string, string)
	local card = cards[key]
	local c, t, m
	if card then
		c, t, m = card.c, card.t, card.m
	else
		c, t, m = string.match(key, "^([^|]*)|([^|]*)|([^|#]*)#%d+$")
	end
	if not c or not t then
		return "?", "", "Common"
	end
	local tags = { t }
	if m and m ~= "" then
		table.insert(tags, Weather.mutationLabel(m))
	end
	local stats = CardValue.stats(c, t)
	return CardValue.displayName(c), table.concat(tags, " · "), if stats then stats.rarity else "Common"
end

local function textOn(color: Color3): Color3
	local luminance = 0.299 * color.R + 0.587 * color.G + 0.114 * color.B
	return if luminance > 0.5 then Color3.new(0.08, 0.08, 0.1) else Theme.colors.text
end

local function tileButton(name: string, order: number, parent: Instance): TextButton
	local button = Instance.new("TextButton")
	button.Name = name
	button.LayoutOrder = order
	button.AutoButtonColor = true
	button.Font = Theme.fonts.body
	button.TextScaled = true
	button.TextWrapped = true
	local cap = Instance.new("UITextSizeConstraint")
	cap.MaxTextSize = Theme.textSize.body
	cap.MinTextSize = Theme.textSize.small - 3
	cap.Parent = button
	Components.padding(button, 6)
	Components.corner(button, Theme.sizes.smallCorner)
	Components.stroke(button, Theme.colors.selected)
	button.Parent = parent
	return button
end

local function paint(button: TextButton, text: string, color: Color3, outlined: boolean, strokeThickness: number)
	button.Text = text
	button.BackgroundColor3 = color
	button.TextColor3 = textOn(color)
	local stroke = button:FindFirstChildOfClass("UIStroke")
	if stroke then
		stroke.Enabled = outlined
		stroke.Thickness = strokeThickness
	end
end

local function grid(name: string, columns: number, cellHeight: number, order: number, parent: Instance): Frame
	local frame = Components.group(name, order, parent)
	local layout = Instance.new("UIGridLayout")
	layout.CellSize = UDim2.new(1 / columns, -Theme.sizes.gap, 0, cellHeight)
	layout.CellPadding = UDim2.fromOffset(Theme.sizes.gap, Theme.sizes.gap)
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Parent = frame
	return frame
end

local function statLine(card: BattleMath.CardStats): string
	return string.format("ATK %s · HP %s", Components.money(card.attack), Components.money(card.hp))
end

local function togglePick(uid: string)
	lastTapAt = os.clock()
	local cards = mirrorCards()
	local list = ownedDraft(cards)
	local at = table.find(list, uid)
	if at then
		table.remove(list, at)
	elseif #list >= SIZE then
		Popup.toast(string.format("Your team is full (%d cards). Tap a slot to free it.", SIZE))
		return
	else
		table.insert(list, uid)
	end
	draftUids = list
	draftMode = "custom"
	BattleTeam.refresh()
end

local function onCardTap(uid: string)
	if tileLive[uid] then
		togglePick(uid)
	end
end

local function render()
	renderQueued = false
	local m = modal
	local v = view
	if not m or not v or not isOpen then
		return
	end

	local cards = mirrorCards()
	local picks = ownedDraft(cards)
	local pool = BattleMath.candidates(cards, mirrorStacks(), SIZE, statsOf)
	local team, kept = BattleMath.resolveTeam(pool, if draftMode == "custom" then picks else {}, SIZE)

	v.auto.BackgroundColor3 = if draftMode == "auto" then Theme.colors.good else Theme.colors.off
	v.custom.BackgroundColor3 = if draftMode == "custom" then Theme.colors.good else Theme.colors.off

	-- Slots: picks first, then the auto-filled cards. Only picks can be tapped (removes them).
	table.clear(slotKey)
	for i = 1, SIZE do
		local button = v.slots[i]
		local card = team[i]
		if card then
			local name, tags, rarity = describe(card.key, cards)
			local picked = draftMode == "custom" and i <= kept
			local rarityRow = Rarities.byId[rarity]
			local color = if picked and rarityRow then rarityRow.color else Theme.colors.tile
			paint(
				button,
				string.format(
					"%s\n%s\n%s\n%s",
					name,
					tags,
					statLine(card),
					if picked then "Tap to remove" else "Auto: strongest left"
				),
				color,
				picked,
				2
			)
			button.AutoButtonColor = picked
			if picked then
				slotKey[i] = card.key
			end
		else
			paint(button, "Empty\n(no card to fill it)", Theme.colors.locked, false, 2)
			button.AutoButtonColor = false
		end
	end
	local attack, hp = 0, 0
	for _, card in team do
		attack += card.attack
		hp += card.hp
	end
	v.totals.Text = string.format(
		"Team: %s attack, %s HP (cards' own stats, before skills and weather)",
		Components.money(attack),
		Components.money(hp)
	)

	-- Pickable cards, strongest first.
	local pickable: { BattleMath.CardStats } = {}
	for _, card in pool do
		if cards[card.key] then
			table.insert(pickable, card)
		end
	end
	pickable = BattleMath.pickTeam(pickable, #pickable)
	v.listHeading.Text = string.format("Your cards (%d), strongest first", #pickable)
	v.empty.Visible = #pickable == 0

	local hold = os.clock() - lastTapAt < FREEZE_SECONDS
	local present: { [string]: boolean } = {}
	for _, card in pickable do
		present[card.key] = true
	end
	for uid, button in tiles do
		if not present[uid] then
			tileLive[uid] = nil
			if hold then
				paint(button, "Gone", Theme.colors.locked, false, 2)
				button.AutoButtonColor = false
			else
				button:Destroy()
				tiles[uid] = nil
			end
		end
	end
	local last = 0
	if hold then
		for _, button in tiles do
			last = math.max(last, button.LayoutOrder)
		end
	end
	for i, card in pickable do
		local existing = tiles[card.key]
		local button: TextButton
		if existing then
			button = existing
			if not hold then
				button.LayoutOrder = i
			end
		else
			local uid = card.key
			button = tileButton("Card_" .. uid, 0, v.list)
			button.Activated:Connect(function()
				onCardTap(uid)
			end)
			tiles[uid] = button
			if hold then
				last += 1
				button.LayoutOrder = last
			else
				button.LayoutOrder = i
			end
		end
		tileLive[card.key] = true
		local name, tags, rarity = describe(card.key, cards)
		local inTeam = draftMode == "custom" and table.find(picks, card.key) ~= nil
		local rarityRow = Rarities.byId[rarity]
		paint(
			button,
			string.format("%s\n%s\n%s%s", name, tags, statLine(card), if inTeam then "\nIn team" else ""),
			if rarityRow then rarityRow.color else Theme.colors.tile,
			inTeam,
			4
		)
		button.AutoButtonColor = true
	end

	if hold and not thawQueued then
		thawQueued = true
		task.delay(FREEZE_SECONDS, function()
			thawQueued = false
			BattleTeam.refresh()
		end)
	end
end

function BattleTeam.refresh()
	if renderQueued or not isOpen then
		return
	end
	renderQueued = true
	task.defer(render)
end

-- Copies the saved choice into the draft.
local function loadDraft()
	local saved = State.table("battleTeam")
	draftMode = if saved.mode == "custom" then "custom" else "auto"
	draftUids = {}
	if type(saved.uids) == "table" then
		for _, uid in saved.uids do
			if type(uid) == "string" then
				table.insert(draftUids, uid)
			end
		end
	end
end

local function save()
	local uids = ownedDraft(mirrorCards())
	local remote = Remotes:WaitForChild("SetBattleTeam") :: RemoteEvent
	pendingSave = { mode = draftMode, uids = uids, at = os.clock() }
	remote:FireServer(draftMode, uids)
	BattleTeam.close()
end

-- The server replicates battleTeam after every SetBattleTeam, accepted or not (a rejection also sends a Notify
-- saying why). Confirm only when the echo matches what was sent.
local function onTeamEcho()
	local pending = pendingSave
	if not pending then
		return
	end
	pendingSave = nil
	if os.clock() - pending.at > SAVE_ECHO_SECONDS then
		return
	end
	local saved = State.table("battleTeam")
	local uids = if type(saved.uids) == "table" then saved.uids else {}
	if saved.mode ~= pending.mode or #uids ~= #pending.uids then
		return
	end
	for i, uid in pending.uids do
		if uids[i] ~= uid then
			return
		end
	end
	Popup.toast(if pending.mode == "auto" then "Battle team: Auto (strongest)" else "Battle team saved")
end

local function build()
	local m = Components.modal("BattleTeam", "Battle team", Theme.displayOrder.screen, false, true, function()
		BattleTeam.close()
	end, player:WaitForChild("PlayerGui"))
	local footer = m.footer :: Frame
	local button = Components.button(
		"Save",
		"Save team",
		Theme.colors.good,
		UDim2.fromOffset(200, Theme.sizes.touchTarget),
		footer
	)
	button.Activated:Connect(save)
	modal = m

	local content = m.content
	local modes = grid("Mode", 2, Theme.sizes.touchTarget, 1, content)
	local auto = Components.button("Auto", "Auto (strongest)", Theme.colors.off, UDim2.new(), modes)
	auto.LayoutOrder = 1
	auto.TextScaled = true
	auto.Activated:Connect(function()
		draftMode = "auto"
		BattleTeam.refresh()
	end)
	local custom = Components.button("Custom", "Pick my team", Theme.colors.off, UDim2.new(), modes)
	custom.LayoutOrder = 2
	custom.TextScaled = true
	custom.Activated:Connect(function()
		draftMode = "custom"
		BattleTeam.refresh()
	end)

	Components.label("SlotsHeading", "Team", "heading", 2, content)
	local slotGrid = grid("Slots", 2, Theme.sizes.cardTileSize.Y, 3, content)
	local slots: { TextButton } = {}
	for i = 1, SIZE do
		local slot = tileButton("Slot" .. i, i, slotGrid)
		slot.Activated:Connect(function()
			local uid = slotKey[i]
			if uid then
				togglePick(uid)
			end
		end)
		slots[i] = slot
	end
	local totals = Components.label("Totals", "", "body", 4, content)
	Components.label(
		"Rules",
		"Only cards that have been on your plot (or levelled / graded) can be picked: cards still in a stack and "
			.. "villain cards can't. Sold or missing cards drop out, and empty spots fill with your strongest cards. "
			.. "Changes apply from the next fight.",
		"small",
		5,
		content
	)
	local listHeading = Components.label("ListHeading", "", "heading", 6, content)
	local empty = Components.label(
		"Empty",
		"No pickable cards yet. Place a card on your plot to make it pickable.",
		"body",
		7,
		content
	)
	local list = grid("Cards", 3, Theme.sizes.cardTileSize.Y, 8, content)
	view = {
		auto = auto,
		custom = custom,
		slots = slots,
		totals = totals,
		listHeading = listHeading,
		empty = empty,
		list = list,
	}

	State.Changed:Connect(function(keys)
		if keys.battleTeam then
			onTeamEcho()
		end
		if keys.cards or keys.stacks then
			BattleTeam.refresh()
		end
	end)
end

function BattleTeam.open()
	if not modal then
		build()
	end
	loadDraft()
	lastTapAt = -math.huge
	isOpen = true
	(modal :: Components.Modal).gui.Enabled = true
	BattleTeam.refresh()
end

function BattleTeam.close()
	isOpen = false
	if modal then
		modal.gui.Enabled = false
	end
end

function BattleTeam.isOpen(): boolean
	return isOpen
end

return BattleTeam
