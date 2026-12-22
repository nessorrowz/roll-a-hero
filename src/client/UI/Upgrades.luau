--!strict
-- Upgrades screen (PROG-02): every offered skill (Config/Skills) with its level, effect now -> next, the next price
-- and a Buy button. Buy sends BuySkill; the server checks the level and money, deducts and replicates `skills`.
-- The button is greyed out and does nothing when the skill is maxed or the player cannot afford it.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Skills = require(Shared:WaitForChild("Config"):WaitForChild("Skills"))
local SkillMath = require(Shared:WaitForChild("SkillMath"))

local Theme = require(script.Parent.Theme)
local Components = require(script.Parent.Components)
local State = require(script.Parent.Parent.State)

local player = Players.LocalPlayer
local Remotes = ReplicatedStorage:WaitForChild("Remotes")

local Upgrades = {}

local BUY_WIDTH = 130

local modal: Components.Modal? = nil
local moneyLabel: TextLabel? = nil
local isOpen = false
local renderQueued = false

local function remote(name: string): RemoteEvent
	return Remotes:WaitForChild(name) :: RemoteEvent
end

local function levelOf(skill: Skills.Skill): number
	return SkillMath.level(skill, State.table("skills")[skill.id])
end

-- One character per skill: whether its Buy button is live. Money redraws only when this changes.
local function buyableKey(): string
	local money = State.money()
	local parts = table.create(#Skills.list)
	for i, skill in Skills.list do
		parts[i] = if SkillMath.canBuy(skill, levelOf(skill), money) == "ok" then "1" else "0"
	end
	return table.concat(parts)
end

local function row(skill: Skills.Skill, order: number, parent: Instance)
	local level = levelOf(skill)
	local check, price = SkillMath.canBuy(skill, level, State.money())
	local maxed = check == "maxed"

	local frame = Instance.new("Frame")
	frame.Name = skill.id
	frame.LayoutOrder = order
	frame.Size = UDim2.new(1, 0, 0, Theme.sizes.shopRowHeight) -- minimum height; grows with wrapped text
	frame.AutomaticSize = Enum.AutomaticSize.Y
	frame.BackgroundColor3 = Theme.colors.section
	frame.BorderSizePixel = 0
	Components.corner(frame, Theme.sizes.smallCorner)
	Components.padding(frame, Theme.sizes.gap)
	frame.Parent = parent

	local info = Instance.new("Frame")
	info.Name = "Info"
	info.BackgroundTransparency = 1
	info.Size = UDim2.new(1, -(BUY_WIDTH + Theme.sizes.gap), 0, 0)
	info.AutomaticSize = Enum.AutomaticSize.Y
	info.Parent = frame
	Components.list(info, 2)
	Components.label("Name", string.format("%s  Lv %d/%d", skill.name, level, skill.maxLevel), "heading", 1, info)
	Components.label("Effect", SkillMath.effectLine(skill, level, Skills.context), "body", 2, info)
	Components.label("Description", skill.effect, "small", 3, info)

	local buy = Components.button(
		"Buy",
		if maxed then "Maxed" elseif price then Components.money(price) else "-",
		if check == "ok" then Theme.colors.good else Theme.colors.off,
		UDim2.fromOffset(BUY_WIDTH, Theme.sizes.touchTarget),
		frame
	)
	buy.AnchorPoint = Vector2.new(1, 0.5)
	buy.Position = UDim2.fromScale(1, 0.5)
	if check ~= "ok" then
		buy.AutoButtonColor = false
		buy.TextColor3 = Theme.colors.textMuted
	end
	buy.Activated:Connect(function()
		-- Re-check with the latest mirror; the server checks again anyway.
		if SkillMath.canBuy(skill, levelOf(skill), State.money()) == "ok" then
			remote("BuySkill"):FireServer(skill.id)
		end
	end)
end

local function updateMoney()
	local label = moneyLabel
	if label then
		label.Text = "You have " .. Components.money(State.money()) .. " coins."
	end
end

local function render()
	renderQueued = false
	local m = modal
	if not m or not isOpen then
		return
	end
	Components.clear(m.content)
	moneyLabel = Components.label("Money", "", "body", 0, m.content)
	updateMoney()
	for i, skill in Skills.list do
		row(skill, i, m.content)
	end
end

function Upgrades.refresh()
	if renderQueued or not isOpen then
		return
	end
	renderQueued = true
	task.defer(render)
end

function Upgrades.open()
	if not modal then
		modal = Components.modal("Upgrades", "Upgrades", Theme.displayOrder.screen, false, false, function()
			Upgrades.close()
		end, player:WaitForChild("PlayerGui"))
		-- Money changes every second; only redraw when a Buy button would flip or a level changes.
		local lastKey = ""
		State.Changed:Connect(function(keys)
			if keys.skills then
				lastKey = buyableKey()
				Upgrades.refresh()
			elseif keys.money then
				updateMoney()
				local key = buyableKey()
				if key ~= lastKey then
					lastKey = key
					Upgrades.refresh()
				end
			end
		end)
	end
	isOpen = true
	(modal :: Components.Modal).gui.Enabled = true
	Upgrades.refresh()
end

function Upgrades.close()
	isOpen = false
	if modal then
		modal.gui.Enabled = false
	end
end

return Upgrades
