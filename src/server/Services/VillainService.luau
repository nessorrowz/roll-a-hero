--!strict
-- CMB-02 villain card drops. Plain module (no Start): BattleService calls Grant when a boss drops a villain.
--
-- A villain is one unique card in `cards` (c = villain id, t = VillainValue.TIER), created on the first copy so it
-- can be placed on the plot like a hero (InventoryService.Place takes its uid). Later copies add stars
-- (data.villains[id]); copies past max stars become grade rerolls. Income: VillainValue (EconomyService.BaseIncome).
-- Villain cards are never sellable (CardValue.sellable is false without hero stats; auto-sell only sees stacks).

local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local VillainValue = require(Shared.VillainValue)

local Remotes = require(script.Parent.Parent.Remotes)
local DataService = require(script.Parent.DataService)
local InventoryService = require(script.Parent.InventoryService)

type Profile = DataService.Profile

local VillainService = {}

export type GrantResult = { villain: string, copies: number, stars: number, rerolls: number, new: boolean }

-- Uid of the player's card for villain `id`, or nil.
local function cardOf(profile: Profile, id: string): string?
	for uid, card in profile.data.cards do
		if card.c == id then
			return uid
		end
	end
	return nil
end

-- Gives one copy of villain `id`: creates the card on the first copy, else adds a star or grade rerolls.
-- Replicates, refreshes the plot if the card is placed, tells the player and saves. nil for an unknown id.
-- The unique-card cap does not apply (at most one card per villain).
function VillainService.Grant(profile: Profile, id: string): GrantResult?
	if not VillainValue.isVillain(id) then
		return nil
	end
	local player = profile.player
	local data = profile.data
	local before = data.villains[id] or 0
	local copies, rerolls = VillainValue.addCopy(id, before)
	data.villains[id] = copies
	data.gradeRerolls += rerolls

	local uid = cardOf(profile, id)
	local new = uid == nil
	if not uid then
		local created = tostring(data.nextCardUid)
		data.nextCardUid += 1
		data.cards[created] = { c = id, t = VillainValue.TIER, m = "", g = "", l = 1, at = os.time() }
		uid = created
	end

	DataService.Replicate(player, { "villains", "cards", "nextCardUid", "gradeRerolls" })
	InventoryService.PublishStorage(profile)
	for _, placedUid in data.plot do
		if placedUid == uid then
			InventoryService.PlotChanged:Fire(player) -- a placed villain's stars (income) changed
		end
	end

	local name = VillainValue.displayName(id)
	local stars = VillainValue.stars(copies)
	local message = if new
		then string.format("New villain card: %s! Place it on your plot to earn money.", name)
		elseif rerolls > 0 then string.format("%s is at max stars: +%d grade rerolls", name, rerolls)
		else string.format("%s is now %d stars!", name, stars)
	Remotes.event("Notify"):FireClient(player, message)
	task.spawn(DataService.SaveNow, player, "villain")

	return { villain = id, copies = copies, stars = stars, rerolls = rerolls, new = new }
end

return VillainService
