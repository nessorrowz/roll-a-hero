--!strict
-- Grades (sheet: GRADES). Weight is percent. `luckBoosted` = affected by the Grade Luck skill
-- (+5% weight per level on B and above, confirmed by the SKILL TREE tab).

export type Grade = {
	id: string,
	weight: number,
	income: number, -- income multiplier
	luckBoosted: boolean,
}

local list: { Grade } = {
	{ id = "D", weight = 40, income = 1.2, luckBoosted = false },
	{ id = "C", weight = 28, income = 1.5, luckBoosted = false },
	{ id = "B", weight = 19, income = 2, luckBoosted = true },
	{ id = "A", weight = 9, income = 4, luckBoosted = true },
	{ id = "S", weight = 3, income = 10, luckBoosted = true },
	{ id = "SS", weight = 0.9, income = 30, luckBoosted = true },
	{ id = "SSS", weight = 0.1, income = 100, luckBoosted = true },
}

local byId: { [string]: Grade } = {}
for _, grade in list do
	byId[grade.id] = grade
end

return {
	list = list,
	byId = byId,
	LUCK_PER_LEVEL = 0.05,
	MAX_LUCK_LEVEL = 10,
	UNGRADED_INCOME = 1, -- a card with no grade yet
}
