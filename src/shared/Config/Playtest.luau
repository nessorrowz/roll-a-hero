--!strict
-- Playtest knobs so QA can run the whole loop in 15 minutes without touching real prices.
-- Honoured ONLY in Studio or in a place listed in TEST_PLACE_IDS. Everywhere else `active` is false and the
-- values below are ignored (income x1, normal slot count).

local RunService = game:GetService("RunService")

-- TODO: the test experience's PlaceId once it is published (never the live place).
local TEST_PLACE_IDS: { number } = {}

local active = RunService:IsStudio() or table.find(TEST_PLACE_IDS, game.PlaceId) ~= nil

return table.freeze({
	active = active,
	incomeMultiplier = 1, -- online and offline income x this
	-- Minimum plot slots while testing. Only has an effect above the player's real count (Rebirths.BASE_SLOTS and up),
	-- so 1 = off. To go lower, or change it mid-session, use the /slots dev command.
	startSlots = 1,
})
