--!strict
-- BASE-01 plots: 8 plots on the shared map, one per player, each with Game.PLOT_SLOTS card stands.
--
-- Map: if Workspace has a `Plots` folder with Plot1..Plot8 (each holding Slot1..SlotN pads, a `Sign` part and a
-- `Spawn` part), those are used (art can replace the grey boxes keeping these names). Otherwise grey boxes are built.
--
-- Server-authoritative look: stands are server parts, so every player sees every plot. Taps are handled by the
-- owner's client (ClickDetector fires on the client too), which only sends the existing PlaceCard / UnplaceCard
-- requests; the server validates them like any other request.
--
-- Attributes:  Player.PlotIndex (1..8)   Plot model: OwnerUserId (0 = free), Index
--              Stand part: Slot (number), State ("locked" | "empty" | "card"), Uid (string), Income (money/s)

local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")

local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Game = require(Shared.Config.Game)
local Rarities = require(Shared.Config.Rarities)
local Rebirths = require(Shared.Config.Rebirths)
local CardValue = require(Shared.CardValue)
local Weather = require(Shared.Config.Weather)
local VillainValue = require(Shared.VillainValue)

local CardCatalog = require(script.Parent.CardCatalog)
local DataService = require(script.Parent.DataService)
local GamePasses = require(script.Parent.GamePasses)
local InventoryService = require(script.Parent.InventoryService)

local PlotService = {}

local PLOT_COUNT = Game.MAX_PLAYERS
local PLOT_SIZE = 56
local PLOT_SPACING = 64
local ROW_OFFSET = 50 -- distance of each row of plots from the street in the middle
local STAND_SIZE = Vector3.new(6, 8, 0.5)
local PAD_SIZE = Vector3.new(8, 0.4, 8)
local CLICK_DISTANCE = 120

local COLORS = {
	base = Color3.fromRGB(110, 114, 122),
	pad = Color3.fromRGB(150, 154, 162),
	stand = Color3.fromRGB(60, 62, 70),
	locked = Color3.fromRGB(40, 42, 48),
	empty = Color3.fromRGB(70, 74, 86),
	sign = Color3.fromRGB(45, 48, 60),
	text = Color3.fromRGB(240, 242, 248),
	muted = Color3.fromRGB(180, 184, 196),
	villain = Color3.fromRGB(90, 30, 40),
}

type Plot = {
	index: number,
	model: Model,
	sign: BasePart,
	spawn: BasePart,
	stands: { BasePart }, -- by slot number
	owner: Player?,
}

local plots: { Plot } = {}
local plotOf: { [Player]: Plot } = {}

-- Map building -----------------------------------------------------------------------------------------------------

local function part(name: string, size: Vector3, cframe: CFrame, color: Color3, parent: Instance): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Anchored = true
	p.Size = size
	p.CFrame = cframe
	p.Color = color
	p.Material = Enum.Material.SmoothPlastic
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Parent = parent
	return p
end

local function textLabel(name: string, parent: Instance, size: UDim2, position: UDim2, color: Color3): TextLabel
	local label = Instance.new("TextLabel")
	label.Name = name
	label.BackgroundTransparency = 1
	label.Size = size
	label.Position = position
	label.TextScaled = true
	label.TextWrapped = true
	label.Font = Enum.Font.BuilderSansBold
	label.TextColor3 = color
	label.Text = ""
	label.Parent = parent
	return label
end

-- SurfaceGui with Title / Body / Footer labels on the part's Front face.
local function surface(target: BasePart, pixelsPerStud: number)
	local gui = Instance.new("SurfaceGui")
	gui.Name = "Display"
	gui.Face = Enum.NormalId.Front
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = pixelsPerStud
	gui.LightInfluence = 0
	local bg = Instance.new("Frame")
	bg.Name = "Background"
	bg.Size = UDim2.fromScale(1, 1)
	bg.BackgroundColor3 = COLORS.sign
	bg.BorderSizePixel = 0
	bg.Parent = gui
	textLabel("Title", bg, UDim2.fromScale(0.9, 0.3), UDim2.fromScale(0.05, 0.06), COLORS.text)
	textLabel("Body", bg, UDim2.fromScale(0.9, 0.3), UDim2.fromScale(0.05, 0.38), COLORS.text)
	textLabel("Footer", bg, UDim2.fromScale(0.9, 0.2), UDim2.fromScale(0.05, 0.74), COLORS.muted)
	gui.Parent = target
end

local function setDisplay(target: BasePart, color: Color3, title: string, body: string, footer: string)
	local gui = target:FindFirstChild("Display")
	if not gui then
		return
	end
	local bg = gui:FindFirstChild("Background") :: Frame?
	if not bg then
		return
	end
	bg.BackgroundColor3 = color
	local t = bg:FindFirstChild("Title") :: TextLabel?
	local b = bg:FindFirstChild("Body") :: TextLabel?
	local f = bg:FindFirstChild("Footer") :: TextLabel?
	if t then
		t.Text = title
	end
	if b then
		b.Text = body
	end
	if f then
		f.Text = footer
	end
end

-- One grey-box plot. `origin` is the plot centre on the ground, looking at the street.
local function buildPlot(index: number, origin: CFrame, parent: Instance): Model
	local model = Instance.new("Model")
	model.Name = "Plot" .. index

	part("Base", Vector3.new(PLOT_SIZE, 1, PLOT_SIZE), origin * CFrame.new(0, 0.5, 0), COLORS.base, model)

	local sign = part("Sign", Vector3.new(20, 8, 1), origin * CFrame.new(0, 7, PLOT_SIZE / 2 - 2), COLORS.sign, model)
	surface(sign, 25)

	local spawnPart =
		part("Spawn", Vector3.new(4, 1, 4), origin * CFrame.new(0, 1.5, -PLOT_SIZE / 2 + 6), COLORS.pad, model)
	spawnPart.Transparency = 1
	spawnPart.CanCollide = false
	spawnPart.CanQuery = false

	-- Two rows of pads (six each at 12 slots), row 1 nearest the street.
	local perRow = math.ceil(Game.PLOT_SLOTS / 2)
	for slot = 1, Game.PLOT_SLOTS do
		local row = if slot <= perRow then 0 else 1
		local column = (slot - 1) % perRow
		local x = (column - (perRow - 1) / 2) * 9 -- 6 pads x 9 studs fit the 56-stud base
		local z = -12 + row * 16
		local pad = part("Slot" .. slot, PAD_SIZE, origin * CFrame.new(x, 1.2, z), COLORS.pad, model)
		pad:SetAttribute("Slot", slot)
	end

	model.PrimaryPart = model:FindFirstChild("Base") :: BasePart
	model.Parent = parent
	return model
end

local function buildMap(): Folder
	local folder = Instance.new("Folder")
	folder.Name = "Plots"
	if not Workspace:FindFirstChild("Baseplate") then
		local ground =
			part("Ground", Vector3.new(600, 1, 400), CFrame.new(0, -0.5, 0), Color3.fromRGB(90, 120, 80), folder)
		ground.Material = Enum.Material.Grass
	end
	local perRow = PLOT_COUNT // 2
	for i = 1, PLOT_COUNT do
		local row = if i <= perRow then 0 else 1
		local column = (i - 1) % perRow
		local x = (column - (perRow - 1) / 2) * PLOT_SPACING
		local z = if row == 0 then -ROW_OFFSET else ROW_OFFSET
		local position = Vector3.new(x, 0, z)
		-- Each plot looks at the street (z = 0), so row 0 faces +z and row 1 faces -z.
		local origin = CFrame.lookAt(position, Vector3.new(x, 0, 0))
		buildPlot(i, origin, folder)
	end
	folder.Parent = Workspace
	return folder
end

-- A stand for every pad: an upright card behind the pad, facing the same way as the plot.
local function buildStand(pad: BasePart, model: Model, slot: number): BasePart
	local existing = model:FindFirstChild("Stand" .. slot)
	if existing and existing:IsA("BasePart") then
		return existing
	end
	local cframe = pad.CFrame * CFrame.new(0, pad.Size.Y / 2 + STAND_SIZE.Y / 2, pad.Size.Z / 2 - 1)
	local stand = part("Stand" .. slot, STAND_SIZE, cframe, COLORS.stand, model)
	surface(stand, 40)
	return stand
end

local function addClick(target: BasePart)
	if target:FindFirstChildOfClass("ClickDetector") then
		return
	end
	local click = Instance.new("ClickDetector")
	click.MaxActivationDistance = CLICK_DISTANCE
	click.Parent = target
end

local function loadPlots()
	local folder = Workspace:FindFirstChild("Plots")
	if not folder then
		folder = buildMap()
	end
	assert(folder, "PlotService: no Plots folder")
	for i = 1, PLOT_COUNT do
		local model = folder:FindFirstChild("Plot" .. i)
		assert(model and model:IsA("Model"), "PlotService: Workspace.Plots needs Plot" .. i)
		local sign = model:FindFirstChild("Sign")
		local spawnPart = model:FindFirstChild("Spawn")
		assert(sign and sign:IsA("BasePart"), "PlotService: Plot" .. i .. " needs a Sign part")
		assert(spawnPart and spawnPart:IsA("BasePart"), "PlotService: Plot" .. i .. " needs a Spawn part")
		if not sign:FindFirstChild("Display") then
			surface(sign, 25)
		end
		local stands: { BasePart } = {}
		for slot = 1, Game.PLOT_SLOTS do
			local pad = model:FindFirstChild("Slot" .. slot)
			assert(pad and pad:IsA("BasePart"), "PlotService: Plot" .. i .. " needs Slot" .. slot)
			pad:SetAttribute("Slot", slot)
			local stand = buildStand(pad, model, slot)
			stand:SetAttribute("Slot", slot)
			addClick(pad)
			addClick(stand)
			stands[slot] = stand
		end
		model:SetAttribute("Index", i)
		model:SetAttribute("OwnerUserId", 0)
		table.insert(plots, { index = i, model = model, sign = sign, spawn = spawnPart, stands = stands, owner = nil })
	end
end

-- Rendering ---------------------------------------------------------------------------------------------------------

local function formatMoney(n: number): string
	local units = { "", "K", "M", "B", "T", "Qa" }
	local i = 1
	while math.abs(n) >= 1000 and i < #units do
		n /= 1000
		i += 1
	end
	if i == 1 then
		return tostring(math.floor(n))
	end
	return string.format("%.2f%s", n, units[i])
end

local function nextUnlockRebirth(slot: number): number?
	local best: number? = nil
	for rebirth, unlocked in Rebirths.slotUnlocks do
		if unlocked >= slot and (best == nil or rebirth < best) then
			best = rebirth
		end
	end
	return best
end

local function renderFree(plot: Plot)
	setDisplay(plot.sign, COLORS.sign, "Free plot", "", "")
	for slot, stand in plot.stands do
		stand:SetAttribute("State", "locked")
		stand:SetAttribute("Uid", "")
		stand:SetAttribute("Income", 0)
		setDisplay(stand, COLORS.locked, "", "", "Slot " .. slot)
	end
end

function PlotService.Refresh(player: Player)
	local plot = plotOf[player]
	if not plot then
		return
	end
	setDisplay(plot.sign, COLORS.sign, player.DisplayName .. "'s Base", "@" .. player.Name, "")
	local profile = DataService.Get(player)
	if not profile then
		return
	end
	local data = profile.data
	local unlocked = InventoryService.SlotCount(profile, player)
	for slot, stand in plot.stands do
		local uid = data.plot[tostring(slot)]
		local card = if uid then data.cards[uid] else nil
		if slot > unlocked then
			local rebirth = nextUnlockRebirth(slot)
			stand:SetAttribute("State", "locked")
			stand:SetAttribute("Uid", "")
			stand:SetAttribute("Income", 0)
			setDisplay(stand, COLORS.locked, "Locked", if rebirth then "Rebirth " .. rebirth else "", "Slot " .. slot)
		elseif card and uid and VillainValue.isVillain(card.c) then
			local income = VillainValue.cardIncome(card.c, data.villains, data.unlockedTiers)
			stand:SetAttribute("State", "card")
			stand:SetAttribute("Uid", uid)
			stand:SetAttribute("Income", income)
			local stars = VillainValue.stars(data.villains[card.c] or 0)
			setDisplay(
				stand,
				COLORS.villain,
				VillainValue.displayName(card.c),
				"+" .. formatMoney(income) .. "/s",
				string.format("Villain · %d/%d stars", stars, VillainValue.MAX_STARS)
			)
		elseif card and uid then
			local stats = CardCatalog.stats(card.c, card.t)
			local rarity = if stats then Rarities.byId[stats.rarity] else nil
			local income = CardValue.income(card.c, card.t, card.m, card.g, card.l)
			stand:SetAttribute("State", "card")
			stand:SetAttribute("Uid", uid)
			stand:SetAttribute("Income", income)
			local tags = { card.t }
			if stats then
				table.insert(tags, stats.rarity)
			end
			if card.m ~= "" then
				table.insert(tags, Weather.mutationLabel(card.m))
			end
			if card.g ~= "" then
				table.insert(tags, "Grade " .. card.g)
			end
			setDisplay(
				stand,
				if rarity then rarity.color else COLORS.stand,
				CardValue.displayName(card.c),
				"+" .. formatMoney(income) .. "/s",
				table.concat(tags, " · ")
			)
		else
			stand:SetAttribute("State", "empty")
			stand:SetAttribute("Uid", "")
			stand:SetAttribute("Income", 0)
			setDisplay(stand, COLORS.empty, "Slot " .. slot, "Tap to place", "")
		end
	end
end

-- Assignment --------------------------------------------------------------------------------------------------------

local function spawnAtPlot(player: Player, character: Model)
	local plot = plotOf[player]
	if not plot then
		return
	end
	-- Wait a frame so the default spawn has finished positioning the character.
	task.defer(function()
		if character.Parent then
			character:PivotTo(plot.spawn.CFrame * CFrame.new(0, 3, 0))
		end
	end)
end

local function assign(player: Player)
	if plotOf[player] then
		return
	end
	for _, plot in plots do
		if plot.owner == nil then
			plot.owner = player
			plotOf[player] = plot
			plot.model:SetAttribute("OwnerUserId", player.UserId)
			player:SetAttribute("PlotIndex", plot.index)
			PlotService.Refresh(player)
			player.CharacterAdded:Connect(function(character)
				spawnAtPlot(player, character)
			end)
			if player.Character then
				spawnAtPlot(player, player.Character)
			end
			return
		end
	end
	warn("[PlotService] no free plot for " .. player.Name)
end

local function release(player: Player)
	local plot = plotOf[player]
	if not plot then
		return
	end
	plotOf[player] = nil
	plot.owner = nil
	plot.model:SetAttribute("OwnerUserId", 0)
	renderFree(plot)
end

function PlotService.PlotOf(player: Player): number?
	local plot = plotOf[player]
	return if plot then plot.index else nil
end

function PlotService.Start()
	loadPlots()
	for _, plot in plots do
		renderFree(plot)
	end
	Players.PlayerAdded:Connect(assign)
	Players.PlayerRemoving:Connect(release)
	for _, player in Players:GetPlayers() do
		assign(player)
	end
	DataService.Loaded:Connect(function(player)
		PlotService.Refresh(player)
	end)
	InventoryService.PlotChanged:Connect(PlotService.Refresh)
	GamePasses.Changed:Connect(function(player)
		PlotService.Refresh(player) -- extra-slot passes
		local profile = DataService.Get(player)
		if profile then
			InventoryService.PublishStorage(profile) -- extra-storage passes
		end
	end)
	print("[Plots] " .. #plots .. " plots ready")
end

return PlotService
