--!strict
-- Card inventory: stacks of identical fresh pulls vs unique cards, and the plot.
-- Plain module (no Start). Callers own replication and saving.
--
-- Pin point (brief, "inventory size"): auto-roll can pull ~3,300 cards per hour, so fresh pulls are only
-- counted in stacks["charId|tier|mutation"]. A card becomes its own entry cards[uid] only when it is
-- placed on the plot, levelled or graded (Promote). Unique cards are capped at Game.MAX_UNIQUE_CARDS.

local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Game = require(Shared.Config.Game)
local Rebirths = require(Shared.Config.Rebirths)
local Tiers = require(Shared.Config.Tiers)
local Weather = require(Shared.Config.Weather)

local CardCatalog = require(script.Parent.CardCatalog)
local DataService = require(script.Parent.DataService)
local DataTemplate = require(script.Parent.DataTemplate)
local GamePasses = require(script.Parent.GamePasses)

type Profile = DataService.Profile
type Card = DataTemplate.Card

local InventoryService = {}

local function uniqueCount(profile: Profile): number
	local count = 0
	for _ in profile.data.cards do
		count += 1
	end
	return count
end

-- Adds one fresh pull. Pulls whose per-tier rank is below settings.autoDeleteBelowRank are discarded,
-- except mutated cards and top-rank pulls, which are always kept.
function InventoryService.AddPull(
	profile: Profile,
	charId: string,
	tier: string,
	mutation: string
): "stacked" | "deleted"
	local data = profile.data
	local stats = CardCatalog.stats(charId, tier)
	local rank = if stats then CardCatalog.rank(tier, stats.rarity) else nil
	assert(rank, string.format("InventoryService.AddPull: %s does not roll in %s", charId, tier))
	-- Auto-delete never touches a mutated card (only drops during its own weather) or a top-rank pull.
	local protected = mutation ~= Weather.NONE or rank == Tiers.TOP_RANK
	if not protected and rank < data.settings.autoDeleteBelowRank then
		return "deleted"
	end
	local key = DataTemplate.stackKey(charId, tier, mutation)
	data.stacks[key] = (data.stacks[key] or 0) + 1
	return "stacked"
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

-- Number of plot slots the player has: rebirth unlocks + game pass extra slots.
function InventoryService.SlotCount(profile: Profile, player: Player): number
	return Rebirths.slots(profile.data.rebirths) + GamePasses.perk(player, "extraSlots")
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
	return true, nil
end

return InventoryService
