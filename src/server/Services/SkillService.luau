--!strict
-- Skill tree purchases (PROG-02) and the Walkspeed skill.
--
-- BuySkill(skillId): validates the id (offered skills only, see Config/Skills), level < maxLevel and
-- money >= prices[level + 1] from Generated/SkillTree (final prices, no extra factor). Deducts through
-- EconomyService.SpendMoney, bumps data.skills[id] and replicates skills + money.
--
-- Effects are read where they apply: LuckPower (LuckService), RollSpeed (RollService.Interval), MoneyObtainment
-- (EconomyService.Income), CharacterStorage (InventoryService). UnitHealth, UnitDamage and RaidFightSpeed are only
-- stored for now (CMB-01 reads them). Walkspeed is applied here on spawn and on level-up.

local Players = game:GetService("Players")
local StarterPlayer = game:GetService("StarterPlayer")

local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Skills = require(Shared.Config.Skills)
local SkillMath = require(Shared.SkillMath)

local Remotes = require(script.Parent.Parent.Remotes)
local DataService = require(script.Parent.DataService)
local EconomyService = require(script.Parent.EconomyService)
local InventoryService = require(script.Parent.InventoryService)
local LuckService = require(script.Parent.LuckService)

local SkillService = {}

local MAX_ID_LENGTH = 40
-- Purchases at or above this price (or the last level of a skill) save right away. Cheaper levels are earned
-- back in minutes and the 90 s autosave covers them; from 1M up (Luck Power level 7, Walkspeed level 5) a lost
-- purchase would hurt. DataService spaces writes itself, so a burst of big buys cannot exceed the DataStore budget.
local SAVE_NOW_PRICE = 1_000_000

local function notify(player: Player, message: string)
	Remotes.event("Notify"):FireClient(player, message)
end

-- Humanoid.WalkSpeed = StarterPlayer default x (1 + 1% per Walkspeed level). Always from the default, so
-- re-applying never compounds.
local function applyWalkspeed(player: Player)
	local profile = DataService.Get(player)
	local skill = Skills.byId.Walkspeed
	local character = player.Character
	if not profile or not skill or not character then
		return
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if not humanoid then
		return
	end
	local level = SkillMath.level(skill, profile.data.skills.Walkspeed)
	humanoid.WalkSpeed = StarterPlayer.CharacterWalkSpeed * SkillMath.walkSpeedMultiplier(skill, level)
end

local function onCharacterAdded(player: Player, character: Model)
	-- The Humanoid can arrive a moment after the model.
	if not character:FindFirstChildOfClass("Humanoid") then
		character:WaitForChild("Humanoid", 10)
	end
	if character.Parent and player.Character == character then
		applyWalkspeed(player)
	end
end

local function onBuySkill(player: Player, skillId: unknown)
	if not Remotes.allow(player, "BuySkill", 3, 5) then
		return
	end
	if typeof(skillId) ~= "string" or #skillId > MAX_ID_LENGTH then
		return
	end
	local skill = Skills.byId[skillId]
	local profile = DataService.Get(player)
	if not skill or not profile then
		return
	end
	local data = profile.data
	local level = SkillMath.level(skill, data.skills[skill.id])
	local check, price = SkillMath.canBuy(skill, level, data.money)
	if check == "maxed" or price == nil then
		notify(player, skill.name .. " is maxed")
		return
	elseif check == "money" then
		notify(player, "Not enough money")
		return
	end
	if not EconomyService.SpendMoney(player, price) then
		notify(player, "Not enough money")
		return
	end
	data.skills[skill.id] = level + 1
	DataService.Replicate(player, { "money", "skills" })

	if SkillMath.LUCK_SKILLS[skill.id] then
		LuckService.refresh(player)
	elseif skill.id == "CharacterStorage" then
		InventoryService.PublishStorage(profile)
	elseif skill.id == "Walkspeed" then
		applyWalkspeed(player)
	end

	if price >= SAVE_NOW_PRICE or level + 1 >= skill.maxLevel then
		DataService.SaveNow(player, "buySkill")
	end
end

local function watchPlayer(player: Player)
	player.CharacterAdded:Connect(function(character)
		onCharacterAdded(player, character)
	end)
	if player.Character then
		task.spawn(onCharacterAdded, player, player.Character)
	end
end

function SkillService.Start()
	Remotes.event("BuySkill").OnServerEvent:Connect(onBuySkill)
	Remotes.expose("BuySkill", onBuySkill)
	-- The save can load after the first spawn: apply again once it is in.
	DataService.Loaded:Connect(function(player)
		applyWalkspeed(player)
	end)
	Players.PlayerAdded:Connect(watchPlayer)
	for _, player in Players:GetPlayers() do
		watchPlayer(player)
	end
end

return SkillService
