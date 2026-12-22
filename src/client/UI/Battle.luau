--!strict
-- CMB-01c villain-stage battle panel: stage title, fight clock bar, enemy army / boss / team HP bars and a "cleared"
-- toast. No animation (PRD cut order allows "power vs HP with a progress bar").
--
-- Everything comes from the server's "BattleProgress" events (BattleService.Progress). The outcome is fixed when a
-- fight starts, so the bars are redrawn 10 times a second from BattleMath.progress, the same function the server
-- uses, on the shared server clock (Workspace:GetServerTimeNow); the redraw loop stops once every stage is done.
-- The panel sits on the left under the top bar and the weather chip, never over the bottom bar; on short landscape
-- screens it drops the status line and the fight clock. The client sends nothing about fights; the panel's "Team"
-- button opens the battle team picker (UI/BattleTeam, SetBattleTeam).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local BattleMath = require(Shared:WaitForChild("BattleMath"))
local VillainValue = require(Shared:WaitForChild("VillainValue"))

local Theme = require(script.Parent.Theme)
local Components = require(script.Parent.Components)
local Popup = require(script.Parent.Popup)
local BattleTeam = require(script.Parent.BattleTeam)

local player = Players.LocalPlayer
local Remotes = ReplicatedStorage:WaitForChild("Remotes")

local Battle = {}

-- Client copy of BattleService.Progress (validated field by field on arrival).
type Progress = {
	phase: string,
	tower: number,
	stage: number,
	stageId: string,
	stageCount: number,
	cleared: number,
	startedAt: number,
	endsAt: number,
	win: boolean,
	enemyLost: number,
	teamLost: number,
	duration: number,
	armyHp: number,
	bossHp: number,
	teamAttack: number,
	teamHp: number,
	reward: number,
	drop: string,
}

type Bar = { frame: Frame, fill: Frame, text: TextLabel }

local NUMBER_FIELDS = {
	"tower",
	"stage",
	"stageCount",
	"cleared",
	"startedAt",
	"endsAt",
	"enemyLost",
	"teamLost",
	"duration",
	"armyHp",
	"bossHp",
	"teamAttack",
	"teamHp",
	"reward",
}

local function parse(payload: unknown): Progress?
	if type(payload) ~= "table" then
		return nil
	end
	local p = payload :: { [string]: unknown }
	for _, field in NUMBER_FIELDS do
		local value = p[field]
		if type(value) ~= "number" or value ~= value then
			return nil
		end
	end
	if type(p.phase) ~= "string" or type(p.stageId) ~= "string" or type(p.drop) ~= "string" then
		return nil
	end
	if type(p.win) ~= "boolean" then
		return nil
	end
	return (p :: any) :: Progress
end

local panel: Frame? = nil
local title: TextLabel? = nil
local status: TextLabel? = nil
local bars: { [string]: Bar } = {}
local current: Progress? = nil
local loopToken = 0 -- bumped to stop the redraw loop
local REDRAW_SECONDS = 0.1

local function bar(name: string, color: Color3, order: number, parent: Instance): Bar
	local frame = Instance.new("Frame")
	frame.Name = name
	frame.LayoutOrder = order
	frame.Size = UDim2.new(1, 0, 0, Theme.sizes.battleBarHeight)
	frame.BackgroundColor3 = Theme.colors.barTrack
	frame.BorderSizePixel = 0
	Components.corner(frame, Theme.sizes.smallCorner)
	local fill = Instance.new("Frame")
	fill.Name = "Fill"
	fill.Size = UDim2.fromScale(1, 1)
	fill.BackgroundColor3 = color
	fill.BorderSizePixel = 0
	Components.corner(fill, Theme.sizes.smallCorner)
	fill.Parent = frame
	local text = Instance.new("TextLabel")
	text.Name = "Text"
	text.BackgroundTransparency = 1
	text.Size = UDim2.fromScale(1, 1)
	text.ZIndex = 2
	text.Font = Theme.fonts.heading
	text.TextSize = Theme.textSize.small
	text.TextColor3 = Theme.colors.text
	text.TextStrokeTransparency = 0.5
	text.Text = ""
	text.Parent = frame
	frame.Parent = parent
	return { frame = frame, fill = fill, text = text }
end

local function setBar(b: Bar, share: number, text: string)
	b.fill.Size = UDim2.fromScale(math.clamp(share, 0, 1), 1)
	b.fill.Visible = share > 0
	b.text.Text = text
end

local function percent(share: number): string
	return string.format("%d%%", math.ceil(math.clamp(share, 0, 1) * 100 - 1e-6))
end

local function build()
	local gui = Instance.new("ScreenGui")
	gui.Name = "Battle"
	gui.ResetOnSpawn = false
	gui.DisplayOrder = Theme.displayOrder.battle
	gui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets

	local frame = Instance.new("Frame")
	frame.Name = "Panel"
	frame.Size = UDim2.fromOffset(Theme.sizes.battlePanelWidth, 0)
	frame.AutomaticSize = Enum.AutomaticSize.Y
	frame.ClipsDescendants = true
	local cap = Instance.new("UISizeConstraint")
	cap.Parent = frame
	frame.BackgroundColor3 = Theme.colors.panel
	frame.BackgroundTransparency = 0.15
	frame.BorderSizePixel = 0
	frame.Visible = false
	Components.corner(frame)
	Components.stroke(frame)
	Components.padding(frame, Theme.sizes.gap)
	Components.list(frame, 6)
	frame.Parent = gui

	local titleLabel = Components.label("Title", "", "heading", 1, frame)
	titleLabel.AutomaticSize = Enum.AutomaticSize.None
	titleLabel.Size = UDim2.new(1, 0, 0, Theme.textSize.heading + 2)
	titleLabel.TextWrapped = false
	Components.fitText(titleLabel, Theme.textSize.heading, 11)
	title = titleLabel
	status = Components.label("Status", "", "small", 2, frame)
	bars.time = bar("Time", Theme.colors.battleTime, 3, frame)
	bars.army = bar("Army", Theme.colors.battleEnemy, 4, frame)
	bars.boss = bar("Boss", Theme.colors.battleBoss, 5, frame)
	bars.team = bar("Team", Theme.colors.battleTeam, 6, frame)

	local teamButton =
		Components.button("TeamButton", "Team", Theme.colors.button, UDim2.new(1, 0, 0, Theme.sizes.touchTarget), frame)
	teamButton.LayoutOrder = 7
	teamButton.Activated:Connect(BattleTeam.open)
	local teamMin = teamButton:FindFirstChildOfClass("UISizeConstraint")
	if teamMin then
		teamMin.MinSize = Vector2.new(44, 44) -- the compact panel's 44 px button (policy floor)
	end

	-- Below the top bar + weather chip, above the bottom bar; short screens (landscape phones) get the compact panel.
	local function layout()
		local scale = Components.currentScale()
		local top = Components.hudTopClearance(scale, true)
		local room = (gui.AbsoluteSize.Y - top - Components.hudBottomClearance(scale)) / scale
		local compact = gui.AbsoluteSize.Y < Theme.sizes.compactHeight
		frame.Position = UDim2.fromOffset(Theme.sizes.gap, top)
		cap.MaxSize = Vector2.new(math.huge, math.max(room, Theme.sizes.touchTarget))
		local barHeight = if compact then Theme.sizes.battleBarCompact else Theme.sizes.battleBarHeight
		for _, b in bars do
			b.frame.Size = UDim2.new(1, 0, 0, barHeight)
		end
		if status then
			status.Visible = not compact
		end
		bars.time.frame.Visible = not compact
		teamButton.Size = UDim2.new(1, 0, 0, if compact then 44 else Theme.sizes.touchTarget)
	end
	gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(layout)
	Components.bindScale(frame, function()
		layout()
	end)
	gui.Parent = player:WaitForChild("PlayerGui")
	panel = frame
	layout()
end

local function render()
	local p = current
	local frame = panel
	if not p or not frame then
		return
	end
	local now = Workspace:GetServerTimeNow()
	local result: BattleMath.Result = {
		win = p.win,
		duration = p.duration,
		killTime = 0,
		surviveTime = 0,
		enemyLost = p.enemyLost,
		teamLost = p.teamLost,
	}
	-- During a retry the last fight's end state stays on screen.
	local elapsed = if p.phase == "fight" then now - p.startedAt else p.duration
	local enemyLeft, teamLeft = BattleMath.progress(result, elapsed)
	local armyLeft, bossLeft = BattleMath.splitHp(p.armyHp, p.bossHp, enemyLeft)

	local timeShare = if p.duration > 0 then math.clamp(elapsed / p.duration, 0, 1) else 1
	setBar(bars.time, timeShare, string.format("Fight %ds / %ds", math.floor(elapsed), math.ceil(p.duration)))
	bars.army.frame.Visible = p.armyHp > 0
	setBar(bars.army, armyLeft, "Villain army " .. percent(armyLeft))
	bars.boss.frame.Visible = p.bossHp > 0
	setBar(bars.boss, bossLeft, "Villain " .. percent(bossLeft))
	setBar(bars.team, teamLeft, "Your team " .. percent(teamLeft))

	local s = status :: TextLabel
	if not s.Visible then
		return
	end
	if p.phase == "retry" then
		s.Text = string.format("Defeated. Retrying in %ds", math.max(0, math.ceil(p.endsAt - now)))
	elseif p.phase == "done" then
		s.Text = "Every stage cleared"
	else
		s.Text = string.format("Team: %s attack, %s HP", Components.money(p.teamAttack), Components.money(p.teamHp))
	end
end

local function stopRender()
	loopToken += 1
end

-- Redraws at 10 Hz while a fight or a retry countdown runs (a "done" panel never changes, so it draws once).
local function startRender()
	stopRender()
	local token = loopToken
	task.spawn(function()
		while token == loopToken do
			render()
			task.wait(REDRAW_SECONDS)
		end
	end)
end

local function onProgress(payload: unknown)
	local p = parse(payload)
	if not p then
		return
	end
	if not panel then
		build()
	end
	local frame = panel :: Frame

	if p.phase == "cleared" then
		-- Stages pay no money for now (Battle.CLEAR_PAY_SHARE = 0, ana Dec 22): coins only show if a clear pays some.
		local text = string.format("Villain stage %d: %s cleared!", p.tower, p.stageId)
		if p.reward > 0 then
			text ..= " +" .. Components.money(p.reward)
		end
		if p.drop ~= "" then
			text ..= " Drop: " .. VillainValue.displayName(p.drop) .. "!"
		end
		Popup.toast(text)
		return -- the next fight's event follows right away
	end

	if p.phase == "idle" then
		current = nil
		frame.Visible = false
		stopRender()
		return
	end

	current = p
	frame.Visible = true
	local t = title :: TextLabel
	t.Text = string.format("Villain stage %d · %s (%d/%d)", p.tower, p.stageId, p.stage, p.stageCount)
	if p.phase == "fight" or p.phase == "retry" then
		startRender()
	else
		stopRender()
		render()
	end
end

function Battle.start()
	local remote = Remotes:WaitForChild("BattleProgress") :: RemoteEvent
	remote.OnClientEvent:Connect(onProgress)
end

return Battle
