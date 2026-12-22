--!strict
-- Card inventory: stacks of identical fresh pulls vs unique cards, the plot, storage and selling.
-- Plain module (no Start). Callers own replication, money and saving.
--
-- Pin point (brief, "inventory size"): auto-roll can pull ~1,200+ cards per hour, so fresh pulls are only
-- counted in stacks["charId|tier|mutation"]. A card becomes its own entry cards[uid] only when it is
-- placed on the plot, levelled or graded (Promote). Unique cards are capped at Game.MAX_UNIQUE_CARDS.
--
-- Storage and auto-sell rules live in shared/CardRules.luau (pure, unit tested); prices in shared/CardValue.luau.

local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Game = require(Shared.Config.Game)
local Playtest = require(Shared.Config.Playtest)
local Rebirths = require(Shared.Config.Rebirths)
local Tiers = require(Shared.Config.Tiers)
local Weather = require(Shared.Config.Weather)
local CardRules = require(Shared.CardRules)
local CardValue = require(Shared.CardValue)
local Signal = require(Shared.Util.Signal)

local CardCatalog = require(script.Parent.CardCatalog)
local DataService = require(script.Parent.DataService)
local DataTemplate = require(script.Parent.DataTemplate)
local GamePasses = require(script.Parent.GamePasses)

type Profile = DataService.Profile
type Card = DataTemplate.Card

local InventoryService = {}

-- Fired after anything that changes what a plot shows (place, unplace, slot count, a placed card's grade).
-- PlotService listens and rebuilds that player's stands.
InventoryService.PlotChanged = Signal.new() :: Signal.Signal<Player>

-- Studio dev command /slots n: per-player slot override (DevCommands only; ignored outside Studio).
InventoryService._devSlots = {} :: { [Player]: number }

local function uniqueCount(profile: Profile): number
	local count = 0
	for _ in profile.data.cards do
		count += 1
	end
	return count
end

local function rankOf(charId: string, tier: string): number?
	local stats = CardCatalog.stats(charId, tier)
	return if stats then CardCatalog.rank(tier, stats.rarity) else nil
end

local function alwaysKept(profile: Profile, rank: number, mutation: string): boolean
	return CardRules.alwaysKept(rank, mutation, profile.data.settings, Tiers.TOP_RANK, Weather.NONE, Weather.DOOMED)
end

-- Cards in storage: stack copies + unique cards that are not on the plot.
function InventoryService.StorageUsed(profile: Profile): number
	local data = profile.data
	return CardRules.storageUsed(data.stacks, data.cards, data.plot)
end

-- 100 + Character Storage skill x 25 + pass extraStorage.
function InventoryService.StorageMax(profile: Profile): number
	return CardRules.storageMax(
		Game.BASE_STORAGE,
		profile.data.skills.CharacterStorage or 0,
		Game.SKILL.CharacterStorage.perLevel,
		GamePasses.perk(profile.player, "extraStorage")
	)
end

-- Publishes the StorageUsed / StorageMax Player attributes (the client's storage bar).
function InventoryService.PublishStorage(profile: Profile)
	local player = profile.player
	player:SetAttribute("StorageUsed", InventoryService.StorageUsed(profile))
	player:SetAttribute("StorageMax", InventoryService.StorageMax(profile))
end

-- Coins one fresh (ungraded, level 1) copy from this stack sells for.
local function stackValue(charId: string, tier: string, mutation: string): number
	return CardValue.sellPrice(charId, tier, mutation, "", 1)
end

-- Most fresh cards one pull may sell to bring storage back under its limit (storage can sit far over it after an
-- Unplace, a villain grant or a lost storage pass; it recovers over a few pulls instead of in one huge sale).
local MAX_SALES_PER_PULL = 50

-- Sells up to `count` of the lowest-value fresh cards that are not always-kept (cheapest first, ties by stack key,
-- like CardRules.lowestValue). Returns the coins and the stack keys sold from. Sells fewer if every other fresh
-- card is always-kept (storage then stays over the limit: those cards are never sold automatically).
local function sellLowestFresh(profile: Profile, count: number): (number, { [string]: boolean })
	local data = profile.data
	local candidates: { CardRules.Candidate } = {}
	for key, copies in data.stacks do
		if copies > 0 then
			local charId, tier, mutation = DataTemplate.parseStackKey(key)
			local rank = rankOf(charId, tier)
			if rank and CardValue.sellable(charId, tier) and not alwaysKept(profile, rank, mutation) then
				table.insert(candidates, { key = key, value = stackValue(charId, tier, mutation) })
			end
		end
	end
	table.sort(candidates, function(a, b)
		if a.value ~= b.value then
			return a.value < b.value
		end
		return a.key < b.key
	end)

	local coins = 0
	local soldKeys: { [string]: boolean } = {}
	local left = count
	for _, victim in candidates do
		if left <= 0 then
			break
		end
		local copies = data.stacks[victim.key]
		local take = math.min(copies, left)
		data.stacks[victim.key] = if copies <= take then nil else copies - take
		coins += victim.value * take
		soldKeys[victim.key] = true
		left -= take
	end
	return coins, soldKeys
end

export type PullOutcome = "stacked" | "sold"

-- Adds one fresh pull. Returns "sold" if the pull itself was sold (auto-sell, or a copy of its own stack was among
-- the cheapest cards sold for room), and the coins earned by any sale (the caller pays them out).
-- Auto-sell sells pulls below settings.autoSellBelowRank; DOOMED, top-rank and mutated cards at rank >=
-- settings.keepMutatedFromRank are always kept. While storage is over its limit, the lowest-value fresh cards that
-- are not always-kept are sold (that may be this pull), up to MAX_SALES_PER_PULL per pull. This applies with
-- auto-sell off too: storage never grows past the limit with sellable cards, and storage that is over the limit
-- for another reason (unplace, villain grant, lost pass) recovers on the next pulls.
function InventoryService.AddPull(
	profile: Profile,
	charId: string,
	tier: string,
	mutation: string
): (PullOutcome, number)
	local data = profile.data
	local rank = rankOf(charId, tier)
	assert(rank, string.format("InventoryService.AddPull: %s does not roll in %s", charId, tier))

	if CardRules.autoSells(rank, mutation, data.settings, Tiers.TOP_RANK, Weather.NONE, Weather.DOOMED) then
		return "sold", stackValue(charId, tier, mutation)
	end

	local key = DataTemplate.stackKey(charId, tier, mutation)
	data.stacks[key] = (data.stacks[key] or 0) + 1

	local over = InventoryService.StorageUsed(profile) - InventoryService.StorageMax(profile)
	if over > 0 then
		local coins, soldKeys = sellLowestFresh(profile, math.min(over, MAX_SALES_PER_PULL))
		-- Copies in a stack are identical: selling one from the pull's own stack is selling the pull.
		return if soldKeys[key] then "sold" else "stacked", coins
	end
	return "stacked", 0
end

-- Sells cards for a SellCards request ({ [stackKeyOrUid]: count }). All or nothing. Returns the coins (the caller
-- pays them out) and the number of cards sold, or nil and a player-facing reason.
function InventoryService.Sell(profile: Profile, request: unknown): (number?, number | string)
	local data = profile.data
	local function sellable(key: string, unique: boolean): boolean
		if unique then
			local card = data.cards[key]
			return card ~= nil and CardValue.sellable(card.c, card.t)
		end
		local charId, tier = string.match(key, "^([^|]*)|([^|]*)|[^|]*$")
		return charId ~= nil and tier ~= nil and CardValue.sellable(charId, tier)
	end
	local lines, reason = CardRules.validateSell(request, data.stacks, data.cards, data.plot, sellable)
	if not lines then
		return nil, reason or "Bad request"
	end

	local coins, sold = 0, 0
	for _, line in lines do
		if line.unique then
			local card = data.cards[line.key]
			coins += CardValue.sellPrice(card.c, card.t, card.m, card.g, card.l)
			data.cards[line.key] = nil
		else
			local charId, tier, mutation = DataTemplate.parseStackKey(line.key)
			coins += stackValue(charId, tier, mutation) * line.count
			local left = data.stacks[line.key] - line.count
			data.stacks[line.key] = if left <= 0 then nil else left
		end
		sold += line.count
	end
	return coins, sold
end

-- Takes one card off a stack and makes it a unique card. Returns its uid, or nil if the stack is empty
-- or the unique-card cap is reached (nothing changes in that case).
function InventoryService.Promote(profile: Profile, stackKey: string): string?
	local data = profile.data
	local count = data.stacks[stackKey]
	-- Only the server writes stacks, so an existing key with count > 0 is also a well-formed key.
	if type(count) ~= "number" or count < 1 then
		return nil
	end
	if uniqueCount(profile) >= Game.MAX_UNIQUE_CARDS then
		return nil
	end
	local charId, tier, mutation = DataTemplate.parseStackKey(stackKey)
	if not CardCatalog.stats(charId, tier) then
		return nil -- character/tier removed from the catalog since the save was written
	end

	if count <= 1 then
		data.stacks[stackKey] = nil
	else
		data.stacks[stackKey] = count - 1
	end

	local uid = tostring(data.nextCardUid)
	data.nextCardUid += 1
	data.cards[uid] = { c = charId, t = tier, m = mutation, g = "", l = 1, at = os.time() }
	return uid
end

-- Number of plot slots the player has: rebirth unlocks + game pass extra slots, capped at the slots a plot has.
-- Playtest (Studio / test place only): at least Playtest.startSlots, or the /slots dev override.
function InventoryService.SlotCount(profile: Profile, player: Player): number
	local slots = Rebirths.slots(profile.data.rebirths) + GamePasses.perk(player, "extraSlots")
	if Playtest.active then
		slots = math.max(slots, Playtest.startSlots)
		local override = InventoryService._devSlots[player]
		if override then
			slots = override
		end
	end
	return math.clamp(slots, 0, Game.PLOT_SLOTS)
end

-- Slot string -> slot number, only for the canonical form "1".."SlotCount" (rejects "01", "1.0", " 1").
local function parseSlot(profile: Profile, slot: string): number?
	if not string.match(slot, "^[1-9]%d?$") then
		return nil
	end
	local n = tonumber(slot) :: number
	if n > InventoryService.SlotCount(profile, profile.player) then
		return nil
	end
	return n
end

-- Unique cards currently on usable plot slots. Slots above SlotCount (e.g. a pass was revoked) do not count.
function InventoryService.PlotCards(profile: Profile): { Card }
	local data = profile.data
	local result: { Card } = {}
	for slot, uid in data.plot do
		local card = data.cards[uid]
		if card and parseSlot(profile, slot) then
			table.insert(result, card)
		end
	end
	return result
end

-- Puts a card on a plot slot. `source` is a unique card uid or a stack key (promoted to a unique card).
-- A card already on another slot moves; a card already on the target slot is taken off (stays in cards).
function InventoryService.Place(profile: Profile, source: string, slot: string): (boolean, string?)
	local data = profile.data
	if not parseSlot(profile, slot) then
		return false, "invalid slot"
	end

	local uid: string
	if data.cards[source] then
		uid = source
	elseif (data.stacks[source] or 0) > 0 then
		local promoted = InventoryService.Promote(profile, source)
		if not promoted then
			return false, "card storage full"
		end
		uid = promoted
	else
		return false, "card not owned"
	end

	if data.plot[slot] == uid then
		return true, nil
	end
	-- A card can only be in one slot: clear any slot that already holds it.
	for otherSlot, otherUid in data.plot do
		if otherUid == uid then
			data.plot[otherSlot] = nil
		end
	end
	data.plot[slot] = uid
	InventoryService.PlotChanged:Fire(profile.player)
	return true, nil
end

-- Takes the card off a slot. The card stays a unique card in `cards`.
function InventoryService.Unplace(profile: Profile, slot: string): (boolean, string?)
	local data = profile.data
	-- Plain string match (not parseSlot) so a card on a slot above SlotCount can still be taken off.
	if not string.match(slot, "^[1-9]%d?$") then
		return false, "invalid slot"
	end
	if data.plot[slot] == nil then
		return false, "slot empty"
	end
	data.plot[slot] = nil
	InventoryService.PlotChanged:Fire(profile.player)
	return true, nil
end

return InventoryService
