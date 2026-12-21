--!strict
-- VIP cosmetics (MON-01): an overhead name tag (BillboardGui) and a trail on every character of a VIP owner.
-- Ownership comes from GamePasses only (server truth). The chat tag is drawn by the client
-- (client/VipChat.luau, TextChatService.OnIncomingMessage) from the `Pass_VIP` attribute GamePasses sets.
-- Cosmetic only: no perk numbers here (VIP luck and money are Monetization perks read by LuckService / Economy).

local Players = game:GetService("Players")

local GamePasses = require(script.Parent.GamePasses)

local VIP_KEY = "VIP"
local TAG_NAME = "VipTag"
local TRAIL_NAME = "VipTrail"
local GOLD = Color3.fromRGB(255, 200, 70)
local GOLD_DARK = Color3.fromRGB(255, 140, 40)

local VipPerks = {}

local function addTag(player: Player, character: Model)
	local head = character:FindFirstChild("Head")
	if not head or not head:IsA("BasePart") or head:FindFirstChild(TAG_NAME) then
		return
	end
	local gui = Instance.new("BillboardGui")
	gui.Name = TAG_NAME
	gui.Size = UDim2.fromOffset(200, 50)
	gui.StudsOffset = Vector3.new(0, 2.6, 0)
	gui.AlwaysOnTop = false
	gui.MaxDistance = 80
	gui.LightInfluence = 0

	local label = Instance.new("TextLabel")
	label.Name = "Label"
	label.BackgroundTransparency = 1
	label.Size = UDim2.fromScale(1, 1)
	label.Font = Enum.Font.BuilderSansBold
	label.TextScaled = true
	label.RichText = true
	label.TextColor3 = Color3.fromRGB(255, 255, 255)
	label.TextStrokeTransparency = 0.4
	-- DisplayName is Roblox-filtered; escape it anyway because RichText is on.
	local name = string.gsub(player.DisplayName, "[<>&]", "")
	label.Text = string.format('<font color="#FFC846">[VIP]</font> %s', name)
	label.Parent = gui

	gui.Adornee = head
	gui.Parent = head
end

local function addTrail(character: Model)
	local root = character:FindFirstChild("HumanoidRootPart")
	if not root or not root:IsA("BasePart") or root:FindFirstChild(TRAIL_NAME) then
		return
	end
	local top = Instance.new("Attachment")
	top.Name = TRAIL_NAME .. "Top"
	top.Position = Vector3.new(0, 0.8, 0)
	top.Parent = root
	local bottom = Instance.new("Attachment")
	bottom.Name = TRAIL_NAME .. "Bottom"
	bottom.Position = Vector3.new(0, -0.8, 0)
	bottom.Parent = root

	local trail = Instance.new("Trail")
	trail.Name = TRAIL_NAME
	trail.Attachment0 = top
	trail.Attachment1 = bottom
	trail.Color = ColorSequence.new(GOLD, GOLD_DARK)
	trail.Transparency = NumberSequence.new(0.2, 1)
	trail.Lifetime = 0.5
	trail.LightEmission = 0.5
	trail.FaceCamera = true
	trail.Parent = root
end

local function decorate(player: Player, character: Model)
	if not GamePasses.Owns(player, VIP_KEY) then
		return
	end
	-- Head and root may stream in a moment after CharacterAdded.
	character:WaitForChild("Head", 5)
	character:WaitForChild("HumanoidRootPart", 5)
	if player.Character ~= character or not character.Parent then
		return
	end
	addTag(player, character)
	addTrail(character)
end

local function onPlayerAdded(player: Player)
	player.CharacterAdded:Connect(function(character)
		decorate(player, character)
	end)
	local character = player.Character
	if character then
		task.spawn(decorate, player, character)
	end
end

local started = false

-- Idempotent. Start after GamePasses.Start.
function VipPerks.Start()
	if started then
		return
	end
	started = true
	Players.PlayerAdded:Connect(onPlayerAdded)
	for _, player in Players:GetPlayers() do
		onPlayerAdded(player)
	end
	-- Ownership resolves asynchronously after join (and on a purchase in-game): decorate the current character then.
	GamePasses.Changed:Connect(function(player: Player, key: string)
		if key == VIP_KEY and player.Character then
			task.spawn(decorate, player, player.Character)
		end
	end)
end

return VipPerks
