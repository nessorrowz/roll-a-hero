--!strict
-- The save shape, its schema version and migrations.
-- RULE: every table key in the save must be a string (DataStore JSON). Plot slots are "1".."12" (Game.PLOT_SLOTS).
-- Pure (no require, no Roblox services) so tests/DataTemplate.spec.luau runs it under the plain luau CLI.

local DataTemplate = {}

DataTemplate.SCHEMA_VERSION = 3

-- A unique card: only exists once a card is placed on the plot, levelled or graded.
-- c = character id, t = tier id, m = mutation id ("" = none), g = grade id ("" = none),
-- l = level (1..100), at = os.time() it became unique.
export type Card = { c: string, t: string, m: string, g: string, l: number, at: number }

export type Boost = { amount: number, expires: number } -- expires = os.time()

export type Save = {
	schemaVersion: number,
	money: number,
	rebirths: number,
	unlockedTiers: { [string]: boolean },
	selectedTier: string,
	autoRoll: boolean,
	-- identical fresh pulls: stacks["charId|tier|mutation"] = count
	stacks: { [string]: number },
	cards: { [string]: Card }, -- by uid (string)
	nextCardUid: number,
	plot: { [string]: string }, -- slot ("1".."12") -> card uid
	gradeRerolls: number,
	gradeLuckLevel: number,
	skills: { [string]: number }, -- skill id -> level
	relics: { [string]: number }, -- relic id -> count (later)
	potions: { [string]: number }, -- potion id -> count (later)
	-- villain-stage progress (CMB-01): tower id ("1".."5") -> stages cleared (0..4; 4 = boss beaten)
	battle: { [string]: number },
	-- villain cards (CMB-02): villain id -> copies owned (stars come from copies; capped at the max-star count).
	-- The card itself is one unique card in `cards` (c = villain id, t = VillainValue.TIER).
	villains: { [string]: number },
	-- battle team choice (ana, Dec 22): "auto" = strongest cards; "custom" = these unique card uids first (at most
	-- Raids.cardsPerFight), empty spots auto-filled. Rules: shared/BattleMath (resolveTeam, validateTeam).
	-- New in schema 3 without a bump: reconcile fills the default into older saves.
	battleTeam: { mode: string, uids: { string } },
	boosts: { [string]: Boost }, -- "luck", "money", ... timed boosts
	settings: {
		-- Auto-sell (shared/CardRules.luau): fresh pulls below autoSellBelowRank are sold on the spot, except
		-- DOOMED, top-rank, and mutated cards at rank >= keepMutatedFromRank.
		autoSell: boolean,
		autoSellBelowRank: number, -- 0..5 per-tier rank; default 3 keeps the tier's top 3 rarities
		keepMutatedFromRank: number, -- 0..5; default 2 keeps mutated cards from the tier's 3rd rarity up
		music: boolean,
	},
	stats: {
		totalRolls: number,
		bestPull: { key: string, order: number }, -- stack key + global rarity order of the best card
		firstJoin: number,
		playSeconds: number,
	},
	receipts: { [string]: number }, -- PurchaseId -> os.time() granted
	lastOnline: number,
}

local function template(): Save
	return {
		schemaVersion = DataTemplate.SCHEMA_VERSION,
		money = 0,
		rebirths = 0,
		unlockedTiers = { Coal = true },
		selectedTier = "Coal",
		autoRoll = false,
		stacks = {},
		cards = {},
		nextCardUid = 1,
		plot = {},
		gradeRerolls = 0,
		gradeLuckLevel = 0,
		skills = {},
		relics = {},
		potions = {},
		battle = {},
		villains = {},
		battleTeam = { mode = "auto", uids = {} },
		boosts = {},
		settings = {
			autoSell = true,
			autoSellBelowRank = 3,
			keepMutatedFromRank = 2,
			music = true,
		},
		stats = {
			totalRolls = 0,
			bestPull = { key = "", order = 0 },
			firstJoin = 0,
			playSeconds = 0,
		},
		receipts = {},
		lastOnline = 0,
	}
end

-- Migrations[n] upgrades a save from schema n to n + 1, in place. New keys are filled by reconcile afterwards.
DataTemplate.Migrations = {} :: { [number]: (save: { [string]: any }) -> () }

-- v2 (Sprint 1 selling): settings.autoDeleteBelowRank (discard) became auto-sell. Old saves get the new defaults.
DataTemplate.Migrations[1] = function(save)
	local settings = save.settings
	if type(settings) == "table" then
		settings.autoDeleteBelowRank = nil
	end
end

-- v3 (Sprint 2 villain stages): battle progress and villain card copies. Nothing cleared, no villains.
DataTemplate.Migrations[2] = function(save)
	if type(save.battle) ~= "table" then
		save.battle = {}
	end
	if type(save.villains) ~= "table" then
		save.villains = {}
	end
end

-- Fresh save for a new player.
function DataTemplate.new(): Save
	local save = template()
	save.stats.firstJoin = os.time()
	return save
end

-- Where prepare reports repaired values. Roblox `warn` on the server, `print` under the plain luau CLI; tests may
-- replace it to capture messages.
DataTemplate.onWarning = ((warn :: any) or print) :: (message: string) -> ()

local function deepCopy(value: any): any
	if type(value) ~= "table" then
		return value
	end
	local copy = {}
	for key, inner in value do
		copy[key] = deepCopy(inner)
	end
	return copy
end

-- Fill keys missing from `target` with copies from `defaults` (recursively for tables that exist in both), and
-- replace a saved value whose type differs from the template default (a corrupt save) with that default.
-- Map-like tables in the template are empty, so their saved entries are kept untouched.
local function reconcile(target: { [any]: any }, defaults: { [any]: any }, path: string)
	for key, value in defaults do
		local current = target[key]
		if current == nil then
			target[key] = deepCopy(value)
		elseif type(current) ~= type(value) then
			DataTemplate.onWarning(
				string.format(
					"[DataTemplate] %s%s was a %s, expected %s: reset to default",
					path,
					tostring(key),
					type(current),
					type(value)
				)
			)
			target[key] = deepCopy(value)
		elseif type(value) == "table" then
			reconcile(current, value, path .. tostring(key) .. ".")
		end
	end
end

-- Drops timed boosts that are not { amount: number, expires: number } (LuckService reads both fields).
local function cleanBoosts(boosts: { [any]: any })
	for key, boost in boosts do
		local valid = type(key) == "string"
			and type(boost) == "table"
			and type(boost.amount) == "number"
			and boost.amount == boost.amount
			and type(boost.expires) == "number"
			and boost.expires == boost.expires
		if not valid then
			DataTemplate.onWarning(string.format("[DataTemplate] boosts.%s is malformed: dropped", tostring(key)))
			boosts[key] = nil
		end
	end
end

-- Turn raw DataStore data into a current-version save.
-- Returns nil + reason if the save is from a NEWER schema than this server knows (rolling update):
-- the caller must refuse to load so an old server cannot overwrite new data.
function DataTemplate.prepare(raw: any): (Save?, string?)
	if raw == nil then
		return DataTemplate.new(), nil
	end
	if type(raw) ~= "table" then
		return nil, "corrupt save (not a table)"
	end
	local version = tonumber(raw.schemaVersion) or 1
	if version > DataTemplate.SCHEMA_VERSION then
		return nil, string.format("save schema %d is newer than server schema %d", version, DataTemplate.SCHEMA_VERSION)
	end
	while version < DataTemplate.SCHEMA_VERSION do
		local migrate = DataTemplate.Migrations[version]
		if not migrate then
			return nil, string.format("missing migration from schema %d", version)
		end
		migrate(raw)
		version += 1
	end
	raw.schemaVersion = DataTemplate.SCHEMA_VERSION
	reconcile(raw, template(), "")
	cleanBoosts(raw.boosts)
	return raw :: Save, nil
end

-- Stack key helpers ("charId|tier|mutation"; mutation "" = none)
function DataTemplate.stackKey(charId: string, tier: string, mutation: string): string
	return charId .. "|" .. tier .. "|" .. mutation
end

function DataTemplate.parseStackKey(key: string): (string, string, string)
	local charId, tier, mutation = string.match(key, "^([^|]*)|([^|]*)|([^|]*)$")
	assert(charId and tier and mutation, "bad stack key " .. key)
	return charId, tier, mutation
end

return DataTemplate
