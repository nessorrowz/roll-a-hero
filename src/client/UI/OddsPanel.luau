--!strict
-- Odds panel (ROLL-05). One reusable modal that the roll HUD and the roll shop both open:
--
--   OddsPanel.open(tierId, luck?)   show the odds of one tier (reopening swaps tier/luck in place)
--   OddsPanel.close()
--
-- Roblox paid-random-items policy (all mandatory, see docs/ARCHITECTURE.md "Client UI"): percentages on every row
-- ("1 in X" only next to them), every rarity and every card listed with its own chance, the rounding notice when
-- the displayed values do not add up to 100, the luck breakdown in numbers, the mutation chance during weather,
-- and live updates while a boost changes.
--
-- The client keeps no game state: luck comes from the `Luck` / `LuckBreakdown` player attributes, the selected tier
-- and weather are whatever Main.client last received from DataSync / WeatherChanged (setSelectedTier / setWeather),
-- and the odds come from the same RollMath.currentOdds the server rolls with.

local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = Shared:WaitForChild("Config")
local RollMath = require(Shared:WaitForChild("RollMath"))
local OddsFormat = require(Shared:WaitForChild("Util"):WaitForChild("OddsFormat"))
local Tiers = require(Config:WaitForChild("Tiers"))
local Rarities = require(Config:WaitForChild("Rarities"))
local Weather = require(Config:WaitForChild("Weather"))
local Characters = require(Config:WaitForChild("Generated"):WaitForChild("Characters"))

local Theme = require(script.Parent.Theme)
local Components = require(script.Parent.Components)

local player = Players.LocalPlayer

local OddsPanel = {}

-- Mirrors of what the server last sent (fed by Main.client).
local selectedTierId: string? = nil
local weatherId: string? = nil

-- Open state.
local openTierId: string? = nil
local pinnedLuck: number? = nil
local renderQueued = false
local listeners: { RBXScriptConnection } = {}

-- Instances (built once, on first open).
local screen: ScreenGui? = nil
local titleLabel: TextLabel? = nil
local scroll: ScrollingFrame? = nil

-- Card names per tier and rarity -------------------------------------------------------------------------------

-- Player-facing card name: displayName, or the opaque id as "Hero h014". Never a sheet/working name.
local function cardName(character: Characters.Character): string
	return character.displayName or ("Hero " .. character.id)
end

local cardsByTier: { [string]: { [string]: { string } } }? = nil

-- Names of the cards that roll at `rarity` in `tierId`, sorted by id (all equally likely within the rarity).
local function cardNames(tierId: string, rarity: string): { string }
	local byTier: { [string]: { [string]: { string } } }
	if cardsByTier then
		byTier = cardsByTier
	else
		local built: { [string]: { [string]: { string } } } = {}
		local sorted = table.clone(Characters)
		table.sort(sorted, function(a: Characters.Character, b: Characters.Character): boolean
			return a.id < b.id
		end)
		for _, character in sorted do
			for id, stats in character.tiers do
				local byRarity = built[id]
				if not byRarity then
					byRarity = {}
					built[id] = byRarity
				end
				local names = byRarity[stats.rarity]
				if not names then
					names = {}
					byRarity[stats.rarity] = names
				end
				table.insert(names, cardName(character))
			end
		end
		cardsByTier = built
		byTier = built
	end
	local byRarity = byTier[tierId]
	return (if byRarity then byRarity[rarity] else nil) or {}
end

-- Luck (contracts: `Luck` number, `LuckBreakdown` JSON array of { source, kind, value }) ------------------------

local function selectedTier(): Tiers.Tier
	return (if selectedTierId then Tiers.byId[selectedTierId] else nil) or Tiers.list[1]
end

local function attributeLuck(): number
	local luck = player:GetAttribute("Luck")
	return if type(luck) == "number" and luck > 0 and luck == luck then luck else 1
end

-- Decoded and validated LuckBreakdown, or nil if missing/invalid (the panel then shows the luck total only).
local function attributeSources(): { OddsFormat.LuckSource }?
	local raw = player:GetAttribute("LuckBreakdown")
	if type(raw) ~= "string" or raw == "" then
		return nil
	end
	local ok, decoded = pcall(HttpService.JSONDecode, HttpService, raw)
	if not ok then
		return nil
	end
	return OddsFormat.parseSources(decoded)
end

-- Luck for `tier`. `Luck` is the selected tier's luck; any other tier (shop) assumes every non-tier source is
-- tier-independent: luck = tier.luckPower x (Luck / selectedTier.luckPower).
local function luckFor(tier: Tiers.Tier): number
	if pinnedLuck then
		return pinnedLuck
	end
	local selected = selectedTier()
	local luck = attributeLuck()
	if tier.id == selected.id then
		return luck
	end
	return OddsFormat.scaleLuck(tier.luckPower, selected.luckPower, luck)
end

-- Building ------------------------------------------------------------------------------------------------------

local function capitalise(text: string): string
	return string.upper(string.sub(text, 1, 1)) .. string.sub(text, 2)
end

local function build(): ScrollingFrame
	local gui = Instance.new("ScreenGui")
	gui.Name = "OddsPanel"
	gui.ResetOnSpawn = false
	gui.Enabled = false
	gui.DisplayOrder = Theme.displayOrder.modal
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets

	-- Sinks taps behind the panel. It does not close the panel: only the Close button does (no accidental closes).
	local backdrop = Instance.new("TextButton")
	backdrop.Name = "Backdrop"
	backdrop.Text = ""
	backdrop.AutoButtonColor = false
	backdrop.Selectable = false
	backdrop.Size = UDim2.fromScale(1, 1)
	backdrop.BackgroundColor3 = Theme.colors.backdrop
	backdrop.BackgroundTransparency = Theme.transparency.backdrop
	backdrop.BorderSizePixel = 0
	backdrop.Parent = gui

	local panel = Instance.new("Frame")
	panel.Name = "Panel"
	panel.AnchorPoint = Vector2.new(0.5, 0.5)
	panel.Position = UDim2.fromScale(0.5, 0.5)
	panel.Size = Theme.sizes.panel
	panel.BackgroundColor3 = Theme.colors.panel
	panel.BorderSizePixel = 0
	Components.corner(panel)
	Components.stroke(panel)
	local maxSize = Instance.new("UISizeConstraint")
	maxSize.MaxSize = Theme.sizes.panelMaxSize
	maxSize.Parent = panel
	panel.Parent = gui

	local header = Instance.new("Frame")
	header.Name = "Header"
	header.Size = UDim2.new(1, 0, 0, Theme.sizes.headerHeight)
	header.BackgroundColor3 = Theme.colors.header
	header.BorderSizePixel = 0
	Components.corner(header)
	header.Parent = panel

	local pad = Theme.sizes.padding
	local title = Instance.new("TextLabel")
	title.Name = "Title"
	title.BackgroundTransparency = 1
	title.Position = UDim2.fromOffset(pad, 0)
	title.Size = UDim2.new(1, -(Theme.sizes.closeButtonWidth + 3 * pad), 1, 0)
	title.Font = Theme.fonts.title
	title.TextSize = Theme.textSize.title
	title.TextColor3 = Theme.colors.text
	title.TextXAlignment = Enum.TextXAlignment.Left
	title.TextTruncate = Enum.TextTruncate.AtEnd
	title.Text = "Odds"
	title.Parent = header
	titleLabel = title

	local close = Components.button(
		"Close",
		"Close",
		Theme.colors.closeButton,
		UDim2.fromOffset(Theme.sizes.closeButtonWidth, Theme.sizes.touchTarget),
		header
	)
	close.AnchorPoint = Vector2.new(1, 0.5)
	close.Position = UDim2.new(1, -pad, 0.5, 0)
	close.Activated:Connect(function()
		OddsPanel.close()
	end)

	local list = Instance.new("ScrollingFrame")
	list.Name = "Content"
	list.BackgroundTransparency = 1
	list.BorderSizePixel = 0
	list.Position = UDim2.fromOffset(0, Theme.sizes.headerHeight)
	list.Size = UDim2.new(1, 0, 1, -Theme.sizes.headerHeight)
	list.CanvasSize = UDim2.new()
	list.AutomaticCanvasSize = Enum.AutomaticSize.Y
	list.ScrollingDirection = Enum.ScrollingDirection.Y
	list.ScrollBarThickness = Theme.sizes.scrollBar
	list.ElasticBehavior = Enum.ElasticBehavior.WhenScrollable
	Components.padding(list)
	Components.list(list)
	list.Parent = panel

	-- Scale up on big screens; the scale-sized panel shrinks by the same factor so it always fits.
	Components.bindScale(panel, function(scale: number)
		local base = Theme.sizes.panel
		panel.Size = UDim2.fromScale(base.X.Scale / scale, base.Y.Scale / scale)
	end)

	gui.Parent = player:WaitForChild("PlayerGui")
	screen = gui
	scroll = list
	return list
end

-- One rarity: header with colour swatch, per-card line, mutation line (weather), card grid.
-- `row.p` is the OVERALL chance per roll (landing chance x rarity chance); `within` = the rarity chance inside its
-- tier, shown when the roll can land on more than one tier.
local function raritySection(
	parent: Instance,
	order: number,
	tierId: string,
	row: OddsFormat.Odds,
	weather: Weather.Weather?,
	within: number?
)
	local rarity = Rarities.byId[row.rarity]
	local color = if rarity then rarity.color else Theme.colors.textMuted
	local names = cardNames(tierId, row.rarity)

	local section = Components.group("Rarity_" .. row.rarity, order, parent)
	section.BackgroundTransparency = 0
	section.BackgroundColor3 = Theme.colors.section
	Components.corner(section, Theme.sizes.smallCorner)
	Components.stroke(section, color)
	Components.padding(section)
	Components.list(section, Theme.sizes.gap)

	local head = Components.group("Header", 1, section)
	local headLayout = Instance.new("UIListLayout")
	headLayout.FillDirection = Enum.FillDirection.Horizontal
	headLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	headLayout.SortOrder = Enum.SortOrder.LayoutOrder
	headLayout.Padding = UDim.new(0, Theme.sizes.gap)
	headLayout.Parent = head

	local swatchSize = Theme.textSize.heading
	local swatch = Instance.new("Frame")
	swatch.Name = "Swatch"
	swatch.LayoutOrder = 1
	swatch.Size = UDim2.fromOffset(swatchSize, swatchSize)
	swatch.BackgroundColor3 = color
	swatch.BorderSizePixel = 0
	Components.corner(swatch, UDim.new(0.25, 0))
	local square = Instance.new("UIAspectRatioConstraint")
	square.AspectRatio = 1
	square.Parent = swatch
	swatch.Parent = head

	local rowLabel = Components.label("Odds", OddsFormat.formatRow(row.rarity, row.p), "heading", 2, head)
	rowLabel.Size = UDim2.new(1, -(swatchSize + Theme.sizes.gap), 0, 0)

	if within then
		Components.label(
			"Within",
			string.format("%s of %s cards", OddsFormat.formatPercent(within), tierId),
			"small",
			2,
			section
		)
	end
	if #names > 0 then
		Components.label("PerCard", capitalise(OddsFormat.formatEachCard(row.p, #names)), "body", 2, section)
	end

	if weather then
		local chance = RollMath.mutationChance(
			weather.mutationChance,
			row.rank,
			Weather.MUTATION_RANK_MULT,
			weather.mutationChanceTop
		)
		local mutation = Components.label(
			"Mutation",
			string.format(
				"%s mutation: %s of these rolls",
				OddsFormat.sourceLabel(weather.mutation.id),
				OddsFormat.formatPercent(chance)
			),
			"body",
			3,
			section
		)
		mutation.TextColor3 = Theme.colors.weather
	end

	local grid = Components.group("Cards", 4, section)
	local gridLayout = Instance.new("UIGridLayout")
	local gap = Theme.sizes.gap
	gridLayout.CellPadding = UDim2.fromOffset(gap, gap)
	gridLayout.CellSize = UDim2.new(1 / Theme.sizes.cardColumns, -gap, 0, Theme.sizes.cardTileHeight)
	gridLayout.SortOrder = Enum.SortOrder.LayoutOrder
	gridLayout.Parent = grid
	for i, name in names do
		local tile = Instance.new("TextLabel")
		tile.Name = "Card"
		tile.LayoutOrder = i
		tile.BackgroundColor3 = Theme.colors.tile
		tile.BorderSizePixel = 0
		tile.Text = name
		tile.Font = Theme.fonts.body
		tile.TextSize = Theme.textSize.small
		tile.TextColor3 = Theme.colors.text
		tile.TextTruncate = Enum.TextTruncate.AtEnd
		Components.corner(tile, Theme.sizes.smallCorner)
		Components.stroke(tile, color)
		tile.Parent = grid
	end
end

local function render()
	local list = scroll
	local tier = if openTierId then Tiers.byId[openTierId] else nil
	if not list or not tier then
		return
	end
	for _, child in list:GetChildren() do
		if child:IsA("GuiObject") then
			child:Destroy()
		end
	end

	local selected = selectedTier()
	local isSelected = tier.id == selected.id
	local luck = luckFor(tier)
	local landing = Tiers.landing(tier.id)
	local weather = if weatherId then Weather.byId[weatherId] else nil

	if titleLabel then
		titleLabel.Text = "Odds: " .. tier.id
	end

	local order = 0
	local function nextOrder(): number
		order += 1
		return order
	end

	Components.label(
		"Intro",
		if isSelected
			then "Chances for your next roll. A roll first lands on a tier (yours or a lower one), then a rarity is "
				.. "rolled with that tier's odds. Cards within a rarity are equally likely."
			else string.format(
				"Chances for a %s roll with your current boosts. A roll first lands on a tier (this one or a lower "
					.. "one), then a rarity is rolled with that tier's odds. Cards within a rarity are equally likely.",
				tier.id
			),
		"small",
		nextOrder(),
		list
	)

	-- Luck and its breakdown.
	Components.label("Luck", "Luck " .. OddsFormat.formatMultiplier(luck), "heading", nextOrder(), list)
	local sources = if pinnedLuck then nil else attributeSources()
	if sources then
		local shown = sources
		if not isSelected then
			local retargeted, found = OddsFormat.retargetTier(sources, tier.luckPower)
			shown = retargeted
			if not found then
				Components.label(
					"BreakdownNote",
					string.format("Boosts below are for your selected tier (%s).", selected.id),
					"small",
					nextOrder(),
					list
				)
			end
		end
		local lines = OddsFormat.formatBreakdown(shown)
		Components.label("Breakdown", table.concat(lines, "\n"), "body", nextOrder(), list)
	end

	if weather then
		local line = Components.label(
			"Weather",
			string.format(
				"Weather: %s (%s luck). %s mutations can roll now.",
				OddsFormat.sourceLabel(weather.id),
				OddsFormat.formatBonus(weather.luck),
				OddsFormat.sourceLabel(weather.mutation.id)
			),
			"body",
			nextOrder(),
			list
		)
		line.TextColor3 = Theme.colors.weather
	end

	-- Overall chance of every outcome = landing chance x rarity chance in the landed tier (the server's two steps).
	type Section = { tierId: string, landing: number, rows: { OddsFormat.Odds }, within: { number } }
	local sections: { Section } = {}
	local ps: { number } = {}
	local counts: { number } = {}
	for _, entry in landing do
		local rows: { OddsFormat.Odds } = {}
		local within: { number } = {}
		for _, row in RollMath.currentOdds(entry.tier, luck) do
			table.insert(rows, { rarity = row.rarity, rank = row.rank, p = entry.p * row.p })
			within[#rows] = row.p
			table.insert(ps, entry.p * row.p)
			table.insert(counts, #cardNames(entry.tier.id, row.rarity))
		end
		table.insert(sections, { tierId = entry.tier.id, landing = entry.p, rows = rows, within = within })
	end

	-- Rounding notice (policy wording, exact) before the rows so it is seen without scrolling.
	if OddsFormat.needsRoundingNotice(ps, counts) then
		local notice = Components.label("RoundingNotice", OddsFormat.ROUNDING_NOTICE, "small", nextOrder(), list)
		notice.TextColor3 = Theme.colors.notice
	end

	-- Own tier first, then each lower tier; inside a tier every rarity, rarest first.
	local multi = #sections > 1
	for _, section in sections do
		if multi then
			Components.label(
				"Tier_" .. section.tierId,
				string.format("%s cards: %s of rolls", section.tierId, OddsFormat.formatPercent(section.landing)),
				"heading",
				nextOrder(),
				list
			)
		end
		local order_ = {}
		for i in section.rows do
			table.insert(order_, i)
		end
		table.sort(order_, function(a: number, b: number): boolean
			return section.rows[a].rank > section.rows[b].rank
		end)
		for _, i in order_ do
			raritySection(
				list,
				nextOrder(),
				section.tierId,
				section.rows[i],
				weather,
				if multi then section.within[i] else nil
			)
		end
	end
end

-- Coalesces Luck + LuckBreakdown changes that land in the same frame into one rebuild.
local function queueRender()
	if renderQueued or not openTierId then
		return
	end
	renderQueued = true
	task.defer(function()
		renderQueued = false
		render()
	end)
end

local function disconnectListeners()
	for _, connection in listeners do
		connection:Disconnect()
	end
	table.clear(listeners)
end

-- Public API ----------------------------------------------------------------------------------------------------

-- Opens (or retargets) the panel for `tierId`. `luck` = nil follows the live `Luck` attribute (scaled for a tier
-- that is not the selected one); a number pins the luck (preview) and hides the breakdown.
function OddsPanel.open(tierId: string, luck: number?)
	if not Tiers.byId[tierId] then
		warn("[OddsPanel] unknown tier " .. tostring(tierId))
		return
	end
	openTierId = tierId
	pinnedLuck = if luck and luck > 0 then luck else nil
	local list = scroll or build()
	if #listeners == 0 then
		table.insert(listeners, player:GetAttributeChangedSignal("Luck"):Connect(queueRender))
		table.insert(listeners, player:GetAttributeChangedSignal("LuckBreakdown"):Connect(queueRender))
	end
	render()
	list.CanvasPosition = Vector2.zero
	if screen then
		screen.Enabled = true
	end
end

function OddsPanel.close()
	openTierId = nil
	pinnedLuck = nil
	disconnectListeners()
	if screen then
		screen.Enabled = false
	end
end

function OddsPanel.isOpen(): boolean
	return openTierId ~= nil
end

-- Tier currently shown, or nil when closed.
function OddsPanel.openTier(): string?
	return openTierId
end

-- Main.client forwards the DataSync `selectedTier` here (nil = unknown, treated as the first tier).
function OddsPanel.setSelectedTier(tierId: string?)
	if selectedTierId == tierId then
		return
	end
	selectedTierId = tierId
	queueRender()
end

-- Main.client forwards every WeatherChanged here. `endsAt` is accepted for future countdowns and not shown yet.
function OddsPanel.setWeather(id: string?, _endsAt: number?)
	weatherId = if id and Weather.byId[id] then id else nil
	queueRender()
end

-- Pass purchase prompt for the selected tier: "Your luck: xA now -> xB with it" plus the top two rarities before and
-- after. nil when LuckBreakdown is missing or invalid (callers then show the pass's numeric effect only).
function OddsPanel.passPrompt(pass: { kind: "add" | "mult", value: number }): OddsFormat.PassPrompt?
	local sources = attributeSources()
	if not sources then
		return nil
	end
	-- Overall chances: the selected tier's rarities only drop when the roll lands on that tier.
	local tier = selectedTier()
	local own = Tiers.landing(tier.id)[1].p
	local function overallOdds(t: OddsFormat.TierLike, luck: number): { OddsFormat.Odds }
		local rows = RollMath.currentOdds(t, luck)
		for _, row in rows do
			row.p *= own
		end
		return rows
	end
	return OddsFormat.passPrompt(sources, pass, tier, overallOdds)
end

return OddsPanel
