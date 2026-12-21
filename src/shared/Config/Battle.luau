--!strict
-- Villain-stage auto-battle settings that are NOT in the sheet (CMB-01). Fight numbers (enemy stats, min fight time,
-- retry time, cards per fight, drops) come from Generated/Raids; skill effects from Generated/SkillTree.
-- Constants marked (default) are open PM decisions (docs/SPRINT2.md section 6), (decided) ones were answered by ana:
-- change them here, nowhere else.
--
-- Decided by ana, Dec 22: the player picks their own team or uses "Auto (strongest)" (data.battleTeam, SetBattleTeam;
-- rules in shared/BattleMath), clearing a stage pays no money for now (drops are the reward), and every tower stays
-- open from the start (no unlock order). Towers 2-5 relic / potion data comes later.

return table.freeze({
	-- (decided, ana Dec 22) Which cards may fight: "owned" = cards placed OR stored, "placed" = plot only. "Auto"
	-- takes the strongest of these; a custom team's picks come first and its empty spots fill from these too.
	TEAM_SOURCE = "owned" :: "owned" | "placed",

	-- (decided, ana Dec 22) Drop kinds rolled on a boss kill. Relics and the LIMITED card are January non-goals (PRD),
	-- so only villain cards drop. Relic / potion data for towers 2-5 comes later: add "relic" = true once relics ship.
	DROP_KINDS = table.freeze({ villain = true }) :: { [string]: boolean },

	-- (decided, ana Dec 22) No money for clearing a stage for now: drops are the reward. A won fight pays this share
	-- of the player's online income over the stage's sheet clear time: coins = Income/s x stage.clearTime x
	-- CLEAR_PAY_SHARE. 0 pays nothing (the "cleared" toast then shows no coins).
	CLEAR_PAY_SHARE = 0,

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
