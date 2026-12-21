--!strict
-- Villain-stage auto-battle settings that are NOT in the sheet (CMB-01). Fight numbers (enemy stats, min fight time,
-- retry time, cards per fight, drops) come from Generated/Raids; skill effects from Generated/SkillTree.
-- Constants marked (default) are open PM decisions (docs/SPRINT2.md section 6): change them here, nowhere else.

return table.freeze({
	-- (default) Which cards make the team: "owned" = the strongest cards placed OR stored, "placed" = plot only.
	TEAM_SOURCE = "owned" :: "owned" | "placed",

	-- (default) Drop kinds rolled on a boss kill. Relics and the LIMITED card are January non-goals (PRD), so only
	-- villain cards drop. Add "relic" = true once relics ship.
	DROP_KINDS = table.freeze({ villain = true }) :: { [string]: boolean },

	-- (default) The sheet has no money reward per stage. A won fight pays this share of the player's online income
	-- over the stage's sheet clear time: coins = Income/s x stage.clearTime x CLEAR_PAY_SHARE.
	CLEAR_PAY_SHARE = 0.5,

	-- (default) "weather": the active weather's mutation buff (Raids.mutationBuffs) applies to the whole team.
	-- "card": each card's own mutation buffs that card instead.
	MUTATION_BUFF_SOURCE = "weather" :: "weather" | "card",

	-- Card / weather mutation id (Config/Weather mutation ids) -> Raids.mutationBuffs name (the raid tab's wording).
	-- Aurora has no battle buff on the raid tab.
	MUTATION_BUFF_NAMES = table.freeze({
		Eclipse = "Eclipsed",
		BloodMoon = "Bloodstained",
		Doomed = "DOOMED",
		Comix = "Comix",
	}) :: { [string]: string },

	-- (default) A fully cleared tower keeps fighting its Boss stage (farming villain drops and money).
	FARM_BOSS_AFTER_CLEAR = true,

	-- Server loop: zone membership and fight clock, seconds.
	TICK = 0.25,
	-- Zone height above the pad that still counts as standing in it (studs).
	ZONE_HEIGHT = 14,
})
