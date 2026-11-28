--!strict
-- Character roles (sheet: STATS "CHARACTER ROLE GUIDE").
-- These multipliers are already baked into the generated character stats; they are kept here
-- for UI (role icons/descriptions) and for future formula-based content.

export type Role = { id: string, moneyMult: number, hpMult: number }

local list: { Role } = {
	{ id = "Support", moneyMult = 1.6, hpMult = 0.8 },
	{ id = "Tech", moneyMult = 1.5, hpMult = 0.7 },
	{ id = "Fighter", moneyMult = 0.7, hpMult = 0.9 },
	{ id = "Blaster", moneyMult = 0.9, hpMult = 0.6 },
	{ id = "Tank", moneyMult = 0.7, hpMult = 1.5 },
	{ id = "Balanced", moneyMult = 1.0, hpMult = 1.0 },
}

local byId: { [string]: Role } = {}
for _, role in list do
	byId[role.id] = role
end

return {
	list = list,
	byId = byId,
}
