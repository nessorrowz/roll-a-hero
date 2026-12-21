--!strict
-- Pure skill-tree math for SkillService and the Upgrades screen: level clamping, next price, buy checks, effect
-- values and the "now -> next" effect text.
-- No requires, no Roblox APIs: tests/SkillMath.spec.luau loads this file with the plain `luau` CLI.
--
-- Prices come straight from Generated/SkillTree.luau: prices[n] is the cost of level n. They are final (the export
-- spot-checks them against the sheet), so no factor is applied here.

local SkillMath = {}

-- The part of a Generated/SkillTree skill this module reads.
export type SkillLike = {
	id: string,
	maxLevel: number,
	perLevel: number,
	prices: { number },
}

-- Values the effect text needs that live in Config/Game.luau (passed in so this module stays require-free).
export type Context = {
	rollIntervalBase: number, -- seconds at Roll Speed level 0
	rollIntervalMin: number, -- floor of the interval
	baseStorage: number, -- storage before Character Storage
}

export type BuyCheck = "ok" | "maxed" | "money"

-- How each skill's effect is shown. Anything not listed is a plain "+x%" per level.
export type EffectKind = "percent" | "interval" | "storage" | "count"
local KIND: { [string]: EffectKind } = {
	RollSpeed = "interval",
	CharacterStorage = "storage",
	GradeObtainment = "count",
}

-- Skills whose level is a luck source (LuckService.refresh after a purchase). Grade Luck changes grade weights,
-- not roll luck, so it is not one.
SkillMath.LUCK_SKILLS = table.freeze({ LuckPower = true }) :: { [string]: boolean }

local function isFinite(n: number): boolean
	return n == n and n ~= math.huge and n ~= -math.huge
end

-- A saved level as a whole number in 0..maxLevel (bad or missing values read as 0).
function SkillMath.level(skill: SkillLike, raw: unknown): number
	if type(raw) ~= "number" or not isFinite(raw) then
		return 0
	end
	return math.clamp(math.floor(raw), 0, skill.maxLevel)
end

function SkillMath.isMaxed(skill: SkillLike, level: number): boolean
	return level >= skill.maxLevel
end

-- Price of the next level, or nil when maxed (or the sheet has no price for it).
function SkillMath.nextPrice(skill: SkillLike, level: number): number?
	if SkillMath.isMaxed(skill, level) then
		return nil
	end
	return skill.prices[level + 1]
end

-- Whether a player at `level` with `money` can buy the next level. Returns the check and the price.
function SkillMath.canBuy(skill: SkillLike, level: number, money: number): (BuyCheck, number?)
	local price = SkillMath.nextPrice(skill, level)
	if price == nil then
		return "maxed", nil
	end
	if not isFinite(money) or money < price then
		return "money", price
	end
	return "ok", price
end

-- Coins already spent to reach `level` (sum of prices[1..level]).
function SkillMath.spent(skill: SkillLike, level: number): number
	local total = 0
	for i = 1, math.min(level, #skill.prices) do
		total += skill.prices[i]
	end
	return total
end

-- Raw effect at `level`: level x perLevel (a fraction for percent skills, seconds for Roll Speed, slots for
-- storage, rerolls for Grade Obtainment).
function SkillMath.effect(skill: SkillLike, level: number): number
	return level * skill.perLevel
end

-- Humanoid.WalkSpeed multiplier from the Walkspeed skill level (1 + level x perLevel).
function SkillMath.walkSpeedMultiplier(skill: SkillLike, level: number): number
	return 1 + SkillMath.effect(skill, level)
end

function SkillMath.kind(skill: SkillLike): EffectKind
	return KIND[skill.id] or "percent"
end

local function formatPercent(fraction: number): string
	local pct = fraction * 100
	local rounded = math.floor(pct * 10 + 0.5) / 10
	if rounded == math.floor(rounded) then
		return string.format("+%d%%", rounded)
	end
	return string.format("+%.1f%%", rounded)
end

-- Effect text at `level`: "+15%", "2.7 s", "175 slots", "+2 per drop".
function SkillMath.formatEffect(skill: SkillLike, level: number, ctx: Context): string
	local kind = SkillMath.kind(skill)
	local value = SkillMath.effect(skill, level)
	if kind == "interval" then
		-- perLevel is negative (-0.1 s per level).
		local interval = math.max(ctx.rollIntervalMin, ctx.rollIntervalBase + value)
		return string.format("%.1f s", interval)
	elseif kind == "storage" then
		return string.format("%d slots", ctx.baseStorage + value)
	elseif kind == "count" then
		return string.format("+%d per drop", value)
	end
	return formatPercent(value)
end

-- "now -> next" text: "+5% -> +10%", or "+100% (max)" when maxed.
function SkillMath.effectLine(skill: SkillLike, level: number, ctx: Context): string
	local now = SkillMath.formatEffect(skill, level, ctx)
	if SkillMath.isMaxed(skill, level) then
		return now .. " (max)"
	end
	return now .. " -> " .. SkillMath.formatEffect(skill, level + 1, ctx)
end

-- Whether a skill is offered (UI and server). Grade skills wait for the PM's call (`showGradeSkills`).
local GRADE_SKILLS: { [string]: boolean } = { GradeObtainment = true, GradeLuck = true }
function SkillMath.isOffered(skill: SkillLike, showGradeSkills: boolean): boolean
	return showGradeSkills or not GRADE_SKILLS[skill.id]
end

return SkillMath
