--!strict
-- Own-plot interaction (3a) and floating "+money" (3b). The server builds and labels the stands; this only reads
-- their attributes and sends the existing PlaceCard / UnplaceCard requests.
--   tap a card stand   -> confirm, then UnplaceCard(slot)
--   tap an empty slot  -> inventory card picker -> PlaceCard(source, slot)
--   tap a locked slot  -> toast with the unlock rule

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local Rebirths = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"):WaitForChild("Rebirths"))

local Theme = require(script.Parent.Theme)
local Components = require(script.Parent.Components)
local Inventory = require(script.Parent.Inventory)
local Popup = require(script.Parent.Popup)
local State = require(script.Parent.Parent.State)

local player = Players.LocalPlayer
local Remotes = ReplicatedStorage:WaitForChild("Remotes")

local PlotClient = {}

local FLOAT_EVERY = 3 -- seconds between "+money" pops per stand
local connections: { RBXScriptConnection } = {}
local stands: { BasePart } = {}

local function remote(name: string): RemoteEvent
	return Remotes:WaitForChild(name) :: RemoteEvent
end

local function onTap(target: BasePart)
	local slot = target:GetAttribute("Slot")
	if type(slot) ~= "number" then
		return
	end
	local plot = target.Parent
	local stand = if plot then plot:FindFirstChild("Stand" .. slot) else nil
	local state = if stand then stand:GetAttribute("State") else nil
	if state == "card" then
		Popup.confirm(
			"Take this card off?",
			"It goes back to your cards (and counts toward storage).",
			"Take off",
			function()
				remote("UnplaceCard"):FireServer(tostring(slot))
			end
		)
	elseif state == "empty" then
		Inventory.pick(slot)
	else
		Popup.toast("This slot unlocks with a rebirth")
	end
end

local function float(stand: BasePart, amount: number)
	local billboard = Instance.new("BillboardGui")
	billboard.Name = "Earned"
	billboard.Size = UDim2.fromOffset(160, 40)
	billboard.StudsOffset = Vector3.new(0, stand.Size.Y / 2 + 1, 0)
	billboard.AlwaysOnTop = false
	billboard.Adornee = stand
	local label = Instance.new("TextLabel")
	label.BackgroundTransparency = 1
	label.Size = UDim2.fromScale(1, 1)
	label.Font = Theme.fonts.heading
	label.TextScaled = true
	label.TextColor3 = Theme.colors.money
	label.TextStrokeTransparency = 0.4
	label.Text = "+" .. Components.money(amount)
	label.Parent = billboard
	billboard.Parent = stand
	local info = TweenInfo.new(1.2, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
	TweenService:Create(billboard, info, { StudsOffset = billboard.StudsOffset + Vector3.new(0, 3, 0) }):Play()
	TweenService:Create(label, info, { TextTransparency = 1, TextStrokeTransparency = 1 }):Play()
	task.delay(1.3, function()
		billboard:Destroy()
	end)
end

local function bind(index: number)
	for _, c in connections do
		c:Disconnect()
	end
	table.clear(connections)
	table.clear(stands)
	local folder = Workspace:WaitForChild("Plots", 30)
	local plot = if folder then folder:WaitForChild("Plot" .. index, 30) else nil
	if not plot then
		warn("[PlotClient] plot " .. index .. " not found")
		return
	end
	for _, child in plot:GetChildren() do
		if child:IsA("BasePart") and type(child:GetAttribute("Slot")) == "number" then
			local click = child:FindFirstChildOfClass("ClickDetector") or child:WaitForChild("ClickDetector", 10)
			if click and click:IsA("ClickDetector") then
				table.insert(
					connections,
					click.MouseClick:Connect(function()
						onTap(child)
					end)
				)
			end
			if string.sub(child.Name, 1, 5) == "Stand" then
				table.insert(stands, child)
			end
		end
	end
end

function PlotClient.start()
	local function onPlot()
		local index = player:GetAttribute("PlotIndex")
		if type(index) == "number" then
			task.spawn(bind, index)
		end
	end
	player:GetAttributeChangedSignal("PlotIndex"):Connect(onPlot)
	onPlot()

	-- "+money" over each card stand, every FLOAT_EVERY seconds: the card's income x rebirth money over that time.
	task.spawn(function()
		while true do
			task.wait(FLOAT_EVERY)
			local rebirths = State.get("rebirths")
			local mult = Rebirths.moneyMultiplier(if type(rebirths) == "number" then rebirths else 0)
			for _, stand in stands do
				local income = stand:GetAttribute("Income")
				if stand:GetAttribute("State") == "card" and type(income) == "number" and income > 0 then
					float(stand, income * mult * FLOAT_EVERY)
				end
			end
		end
	end)
end

return PlotClient
