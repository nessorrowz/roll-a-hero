--!strict
-- Pure inventory rules (no require, no Roblox APIs), shared by InventoryService and the client, and covered by
-- tests/CardRules.spec.luau. Decided by ana (Dec 5):
--   * Storage starts at 100. Every card in the inventory counts (stack copies included); cards on the plot do not.
--   * Auto-sell is on by default and sells fresh pulls below `autoSellBelowRank` (default 3: keep the tier's top 3
--     rarities, e.g. Epic and up in Coal).
--   * Always kept: DOOMED cards, top-rank pulls, and mutated cards at rank >= `keepMutatedFromRank` (default 2: the
--     tier's 3rd rarity, Rare and up in Coal). Lower mutated cards sell like any other card.
--   * When storage is still full after a pull, the lowest-value fresh card that is not always-kept is sold.
--   * Villain and LIMITED cards are never sellable (trade only, later).

local CardRules = {}

export type Settings = {
	autoSell: boolean,
	autoSellBelowRank: number,
	keepMutatedFromRank: number,
}

CardRules.DEFAULT_AUTO_SELL_BELOW_RANK = 3
CardRules.DEFAULT_KEEP_MUTATED_FROM_RANK = 2
CardRules.MAX_SELL_ENTRIES = 300 -- most entries one SellCards request may carry

-- Cards that auto-sell and the storage-full sale never touch.
function CardRules.alwaysKept(
	rank: number,
	mutation: string,
	settings: Settings,
	topRank: number,
	noMutation: string,
	doomed: string
): boolean
	if rank >= topRank or mutation == doomed then
		return true
	end
	return mutation ~= noMutation and rank >= settings.keepMutatedFromRank
end

-- True if a fresh pull should be sold on the spot instead of going into storage.
function CardRules.autoSells(
	rank: number,
	mutation: string,
	settings: Settings,
	topRank: number,
	noMutation: string,
	doomed: string
): boolean
	if not settings.autoSell then
		return false
	end
	if CardRules.alwaysKept(rank, mutation, settings, topRank, noMutation, doomed) then
		return false
	end
	return rank < settings.autoSellBelowRank
end

-- Cards that take up storage: every stack copy plus every unique card that is not on a plot slot.
function CardRules.storageUsed(
	stacks: { [string]: number },
	cards: { [string]: any },
	plot: { [string]: string }
): number
	local used = 0
	for _, count in stacks do
		used += count
	end
	local placed: { [string]: boolean } = {}
	for _, uid in plot do
		placed[uid] = true
	end
	for uid in cards do
		if not placed[uid] then
			used += 1
		end
	end
	return used
end

function CardRules.storageMax(base: number, storageSkillLevel: number, perLevel: number, extra: number): number
	return base + math.max(0, storageSkillLevel) * perLevel + math.max(0, extra)
end

export type Candidate = { key: string, value: number }

-- Lowest-value candidate (ties: smallest key, so the choice does not depend on table order). nil if none.
function CardRules.lowestValue(candidates: { Candidate }): Candidate?
	local best: Candidate? = nil
	for _, candidate in candidates do
		if
			best == nil
			or candidate.value < best.value
			or (candidate.value == best.value and candidate.key < best.key)
		then
			best = candidate
		end
	end
	return best
end

export type SellLine = { key: string, count: number, unique: boolean }

-- Validates a SellCards request ({ [stackKeyOrUid]: count }) against the save. Nothing is changed.
-- `sellable(key, unique)` says whether that card may be sold at all (villain / LIMITED / unknown cards may not).
-- Returns the lines to sell, or nil and a player-facing reason. All or nothing: one bad entry rejects the request.
function CardRules.validateSell(
	request: unknown,
	stacks: { [string]: number },
	cards: { [string]: any },
	plot: { [string]: string },
	sellable: (key: string, unique: boolean) -> boolean
): ({ SellLine }?, string?)
	if type(request) ~= "table" then
		return nil, "Bad request"
	end
	local placed: { [string]: boolean } = {}
	for _, uid in plot do
		placed[uid] = true
	end
	local lines: { SellLine } = {}
	for key, count in request :: { [unknown]: unknown } do
		if #lines >= CardRules.MAX_SELL_ENTRIES then
			return nil, "Too many cards at once"
		end
		if type(key) ~= "string" or #key > 100 then
			return nil, "Bad request"
		end
		if type(count) ~= "number" or count ~= math.floor(count) or count < 1 then
			return nil, "Bad request"
		end
		if cards[key] ~= nil then
			if count ~= 1 then
				return nil, "Bad request"
			end
			if placed[key] then
				return nil, "Take the card off your plot first"
			end
			if not sellable(key, true) then
				return nil, "This card can't be sold"
			end
			table.insert(lines, { key = key, count = 1, unique = true })
		else
			local owned = stacks[key]
			if type(owned) ~= "number" or owned < count then
				return nil, "You don't own that many"
			end
			if not sellable(key, false) then
				return nil, "This card can't be sold"
			end
			table.insert(lines, { key = key, count = count, unique = false })
		end
	end
	if #lines == 0 then
		return nil, "Nothing to sell"
	end
	return lines, nil
end

return CardRules
