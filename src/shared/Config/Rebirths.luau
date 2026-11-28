--!strict
-- Rebirths (sheet: REBIRTH). Each rebirth resets money and adds +10% money and +2% luck, stacking.
-- costs[n] = coins needed to perform rebirth n. slotUnlocks[n] = plot slot unlocked by rebirth n (if any).

local Rebirths = {
	MAX = 15,
	MONEY_PER_REBIRTH = 0.10,
	LUCK_PER_REBIRTH = 0.02,
	BASE_SLOTS = 1,

	costs = {
		81_600,
		122_000,
		1_430_000,
		8_040_000,
		12_000_000,
		46_100_000,
		69_100_000,
		374_000_000,
		558_000_000,
		886_000_000,
		1_320_000_000,
		2_210_000_000,
		11_500_000_000,
		17_200_000_000,
		114_000_000_000,
	} :: { number },

	slotUnlocks = {
		[1] = 2,
		[2] = 3,
		[3] = 4,
		[4] = 5,
		[5] = 6,
		[7] = 7,
		[9] = 8,
		[12] = 9,
		[15] = 10,
	} :: { [number]: number },
}

function Rebirths.moneyMultiplier(rebirths: number): number
	return 1 + Rebirths.MONEY_PER_REBIRTH * rebirths
end

-- additive luck bonus (feeds RollMath.luck bonuses)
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
