--!strict
-- Grades (sheet: GRADES -> Generated/Grades.luau). Weight is percent. `luckBoosted` = affected by the Grade Luck
-- skill (+5% weight per level on B and above, from the SKILL TREE tab -> Generated/SkillTree.luau).
-- Thin wrapper: change the sheet and re-run tools/export_balancing.py.
-- Current sheet weights: D 43, C 30, B 21, A 5.4, S 0.5, SS 0.09, SSS 0.01 (tests/Generated.spec.luau pins them).

local Generated = require(script.Parent.Generated.Grades)
local SkillTree = require(script.Parent.Generated.SkillTree)

export type Grade = {
	id: string,
	weight: number,
	income: number, -- income multiplier
	luckBoosted: boolean,
}

local luckTargets: { string }? = nil
local luckPerLevel, luckMaxLevel = 0, 0
for _, skill in SkillTree.skills do
	if skill.id == "GradeLuck" then
		luckTargets, luckPerLevel, luckMaxLevel = skill.targets, skill.perLevel, skill.maxLevel
	end
end
assert(luckTargets, "Grades: SKILL TREE has no Grade Luck skill with target grades")
local targets: { string } = luckTargets

local list: { Grade } = {}
local byId: { [string]: Grade } = {}
for _, row in Generated.grades do
	local grade: Grade = {
		id = row.id,
		weight = row.weight,
		income = row.income,
		luckBoosted = table.find(targets, row.id) ~= nil,
	}
	table.insert(list, grade)
	byId[grade.id] = grade
end

return {
	list = list,
	byId = byId,
	LUCK_PER_LEVEL = luckPerLevel,
	MAX_LUCK_LEVEL = luckMaxLevel,
	UNGRADED_INCOME = Generated.ungradedIncome, -- a card with no grade yet
}
