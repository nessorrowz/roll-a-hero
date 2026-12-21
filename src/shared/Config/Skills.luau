--!strict
-- Skill tree (sheet: SKILL TREE -> Generated/SkillTree.luau). Thin wrapper: sheet order, lookup by id, the effect
-- text context and which skills are offered. Change numbers in the sheet and re-run tools/export_balancing.py.

local SkillTree = require(script.Parent.Generated.SkillTree)
local Game = require(script.Parent.Game)
local SkillMath = require(script.Parent.Parent.SkillMath)

export type Skill = SkillTree.Skill

-- Grade skills (GradeObtainment, GradeLuck): grades are post-launch (PRD). Hidden in the UI and refused by the
-- server until ana decides. Flip to true to offer them.
local SHOW_GRADE_SKILLS = false

local list: { Skill } = {} -- offered skills, sheet order
local byId: { [string]: Skill } = {} -- offered skills only
for _, skill in SkillTree.skills do
	if SkillMath.isOffered(skill, SHOW_GRADE_SKILLS) then
		table.insert(list, skill)
		byId[skill.id] = skill
	end
end

local context: SkillMath.Context = table.freeze({
	rollIntervalBase = Game.ROLL_INTERVAL_BASE,
	rollIntervalMin = Game.ROLL_INTERVAL_MIN,
	baseStorage = Game.BASE_STORAGE,
})

return table.freeze({
	SHOW_GRADE_SKILLS = SHOW_GRADE_SKILLS,
	list = table.freeze(list),
	byId = table.freeze(byId),
	context = context,
})
