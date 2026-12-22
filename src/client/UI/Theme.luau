--!strict
-- Every colour, font and size the code-built UI uses. Art restyles here (or replaces a screen with an .rbxmx that
-- keeps the same element names); screen modules never hard-code a look.
--
-- Mobile first: layouts use scale sizes capped by `maxSize`, text and touch targets are in px at UIScale 1, and
-- UIScale only ever scales UP (large screens), so a touch target is never below `touchTarget` px.

local Theme = {}

Theme.colors = {
	backdrop = Color3.fromRGB(0, 0, 0),
	panel = Color3.fromRGB(28, 30, 38),
	panelStroke = Color3.fromRGB(70, 74, 92),
	header = Color3.fromRGB(38, 41, 52),
	section = Color3.fromRGB(38, 41, 52),
	tile = Color3.fromRGB(48, 52, 66),
	text = Color3.fromRGB(240, 242, 248),
	textMuted = Color3.fromRGB(170, 176, 194),
	accent = Color3.fromRGB(255, 200, 70),
	notice = Color3.fromRGB(255, 214, 120),
	weather = Color3.fromRGB(140, 200, 255),
	button = Color3.fromRGB(70, 110, 230),
	buttonText = Color3.fromRGB(255, 255, 255),
	closeButton = Color3.fromRGB(200, 70, 80),
	-- HUD and screens (Sprint 1)
	hudBar = Color3.fromRGB(28, 30, 38),
	money = Color3.fromRGB(120, 230, 120),
	good = Color3.fromRGB(60, 170, 90),
	bad = Color3.fromRGB(200, 70, 80),
	off = Color3.fromRGB(90, 94, 110),
	selected = Color3.fromRGB(255, 200, 70),
	locked = Color3.fromRGB(60, 62, 72),
	storageBar = Color3.fromRGB(70, 110, 230),
	storageFull = Color3.fromRGB(220, 90, 70),
	-- villain-stage battle panel (Sprint 2)
	battleTime = Color3.fromRGB(255, 200, 70),
	battleEnemy = Color3.fromRGB(220, 90, 70),
	battleBoss = Color3.fromRGB(170, 60, 200),
	battleTeam = Color3.fromRGB(60, 170, 90),
	barTrack = Color3.fromRGB(48, 52, 66),
	-- villain cards in the inventory (CMB-02)
	villainTile = Color3.fromRGB(90, 30, 40),
	villainFrame = Color3.fromRGB(255, 80, 90),
}

Theme.transparency = {
	backdrop = 0.45,
}

Theme.fonts = {
	title = Enum.Font.BuilderSansBold,
	heading = Enum.Font.BuilderSansBold,
	body = Enum.Font.BuilderSans,
	button = Enum.Font.BuilderSansBold,
}

Theme.textSize = {
	title = 26,
	heading = 21,
	body = 18,
	small = 15,
	button = 20,
}

Theme.sizes = {
	touchTarget = 48, -- min height/width of anything tappable (policy: >= 44 px)
	padding = 12,
	gap = 8,
	corner = UDim.new(0, 12),
	smallCorner = UDim.new(0, 8),
	stroke = 2,
	rarityStrip = 6, -- coloured bar on the left of each rarity section
	scrollBar = 6,
	-- odds panel
	panel = UDim2.fromScale(0.94, 0.9), -- at UIScale 1; divided by the current scale so it always fits
	panelMaxSize = Vector2.new(560, 820),
	headerHeight = 60,
	closeButtonWidth = 104,
	cardTileHeight = 40,
	cardColumns = 3,
	-- "Odds" open button (temporary debug HUD)
	oddsButton = UDim2.fromOffset(104, 48),
	-- HUD
	hudTopHeight = 56,
	hudBottomHeight = 64,
	hudButtonWidth = 96,
	storageBarHeight = 10,
	-- generic modal screens (inventory, shop)
	toolbarHeight = 56,
	footerHeight = 68,
	cardTileSize = Vector2.new(150, 112),
	shopRowHeight = 112,
	-- roll reveal
	revealCard = UDim2.fromOffset(260, 340),
	tickerTile = UDim2.fromOffset(120, 48),
	tickerMax = 6,
	revealSeconds = 2.2,
	-- popups and toasts
	popup = UDim2.fromOffset(420, 260),
	toastSeconds = 3,
	-- battle panel
	battlePanelWidth = 300,
	battleBarHeight = 22,
	battleBarCompact = 18, -- short landscape screens
	-- weather chip under the top bar (UI/WeatherBanner)
	weatherChip = UDim2.fromOffset(190, 36),
	-- below this many px of safe-area height (landscape phones) panels drop their less important lines
	compactHeight = 450,
	-- below this many px of width the top bar hides the tier label (Luck and the Roll Shop still show the tier)
	topBarTierMinWidth = 600,
	toastMax = 3,
}

-- UIScale = clamp(viewport short side / referenceShortSide, minScale, maxScale). minScale stays 1 (see header).
Theme.scale = {
	referenceShortSide = 720,
	minScale = 1,
	maxScale = 1.5,
}

Theme.displayOrder = {
	hud = 10,
	battle = 11, -- above the HUD so its panel draws over the plot view, under every screen
	screen = 30, -- inventory, shop
	reveal = 40,
	modal = 50, -- odds panel
	popup = 60, -- confirm, offline earnings
	toast = 70,
}

return Theme
