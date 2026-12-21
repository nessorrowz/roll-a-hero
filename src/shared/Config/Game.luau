--!strict
-- General game constants. Values marked (sheet) come from the balancing sheet.

local HOUR = 3600
-- Auto-roll interval is a PLAYER stat (ana, Dec 5): max(MIN, BASE - STEP x Roll Speed level) / pass speed-up.
-- Tier `rollInterval` values (sheet: ROLL SHOP) are stage averages for the sell formula only.
local ROLL_INTERVAL_STEP = 0.1

return table.freeze({
	MAX_PLAYERS = 8,

	-- rolling
	LUCK_EXPONENT = 0.4, -- (sheet: ROLL SHOP) weight x Luck^(0.4 x rank); must equal RollMath.LUCK_EXPONENT
	ROLL_INTERVAL_BASE = 3.0, -- seconds, Roll Speed level 0, no pass
	ROLL_INTERVAL_STEP = ROLL_INTERVAL_STEP, -- seconds off per Roll Speed level
	ROLL_INTERVAL_MIN = 1.0, -- floor of BASE - STEP x level (reached at level 20); pass speed-ups divide after it
	ROLL_TICK = 0.25, -- auto-roll server loop period, seconds
	ROLL_ACCUMULATOR_CAP = 2, -- max intervals banked, so lag cannot burst
	CHAIN_LUCK_STEPS = { 2, 4, 8, 16, 32 }, -- (PRD) "if time allows"; not wired yet

	-- inventory
	MAX_UNIQUE_CARDS = 500,
	BASE_STORAGE = 100, -- decided by ana (Dec 5); Character Storage skill adds 25 per level, max 350 (SKILL TREE)
	PLOT_SLOTS = 12, -- slot positions built on every plot (sheet: REBIRTH, slot 12 at rebirth 15); unlocked count: InventoryService.SlotCount

	-- card upgrades (sheet: CARD UPGRADES)
	MAX_CARD_LEVEL = 100,

	-- offline earnings (sheet: REBIRTH)
	OFFLINE_RATE = 0.25,
	OFFLINE_CAP = 12 * HOUR,
	OFFLINE_MIN = 60,

	-- skills (sheet: SKILL TREE). Only the effects the backend needs right now.
	SKILL = {
		LuckPower = { max = 20, perLevel = 0.05 }, -- +5% luck per level (additive bonus)
		RollSpeed = { max = 20, perLevel = ROLL_INTERVAL_STEP }, -- -0.1 s interval per level
		MoneyObtainment = { max = 20, perLevel = 0.05 }, -- +5% base money per level
		CharacterStorage = { max = 10, perLevel = 25 },
		GradeObtainment = { max = 3, perLevel = 1 },
		GradeLuck = { max = 10, perLevel = 0.05 },
	},

	-- saving
	AUTOSAVE_INTERVAL = 90,
})
