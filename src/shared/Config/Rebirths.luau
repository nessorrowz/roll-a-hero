--!strict
-- Rebirths (sheet: REBIRTH, exported to Generated/Rebirth.luau). Each rebirth resets money and adds +10% money and
-- +2% luck, stacking. costs[n] = coins needed to perform rebirth n. slotUnlocks[n] = plot slot unlocked by
-- rebirth n (if any). Thin wrapper: change the sheet and re-run tools/export_balancing.py.

local Generated = require(script.Parent.Generated.Rebirth)

local Rebirths = {
	MAX = Generated.max,
	MONEY_PER_REBIRTH = Generated.moneyPerRebirth,
	LUCK_PER_REBIRTH = Generated.luckPerRebirth,
	BASE_SLOTS = Generated.baseSlots,

	costs = Generated.costs :: { number },

	slotUnlocks = Generated.slotUnlocks :: { [number]: number },
}

function Rebirths.moneyMultiplier(rebirths: number): number
	return 1 + Rebirths.MONEY_PER_REBIRTH * rebirths
end

-- additive luck bonus (LuckService "rebirth" add source)
function Rebirths.luckBonus(rebirths: number): number
	return Rebirths.LUCK_PER_REBIRTH * rebirths
end

function Rebirths.slots(rebirths: number): number
	local slots = Rebirths.BASE_SLOTS
	for rebirth, slot in Rebirths.slotUnlocks do
		if rebirth <= rebirths and slot > slots then
			slots = slot
		end
	end
	return slots
end

return Rebirths
