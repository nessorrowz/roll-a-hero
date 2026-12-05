--!strict
-- Economy constants that are design decisions rather than sheet numbers.
--
-- Selling (decided Dec 5, see docs/BRIEF.md): sellPrice = max(1, floor(cardIncome x sellSeconds[cardTier])).
--   cardIncome = the money/s shown on the card (tier money x level mult x grade mult x mutation money), without
--   player-wide boosts, so a card sells for the same price whoever owns it.
--   sellSeconds is NOT typed here: tools/export_balancing.py derives it per tier from ROLL SHOP + STATS
--   (Generated/RollShop.luau) using SELL_INCOME_SHARE below:
--     sellSeconds[t] = s / (1 - s) x stageIncome[t] x rollInterval[t] / avgCardMoney[t]
--   Change SELL_INCOME_SHARE, then re-run the export (the script reads the line below).

local RollShop = require(script.Parent.Generated.RollShop)

local SELL_INCOME_SHARE = 0.05 -- target share of income that comes from selling cards

assert(
	RollShop.sellIncomeShare == SELL_INCOME_SHARE,
	"Economy: Generated/RollShop was exported with a different sellIncomeShare; re-run tools/export_balancing.py"
)

local sellSeconds: { [string]: number } = {}
for _, tier in RollShop.tiers do
	sellSeconds[tier.id] = tier.sellSeconds
end
table.freeze(sellSeconds)

local Economy = {
	sellIncomeShare = SELL_INCOME_SHARE,
	sellSeconds = sellSeconds, -- by tier id
}

-- Coins for selling one card of `tierId` whose own income is `cardIncome` money/s. Unknown tier -> 0 (not sellable).
function Economy.sellPrice(cardIncome: number, tierId: string): number
	local seconds = sellSeconds[tierId]
	if not seconds then
		return 0
	end
	return math.max(1, math.floor(cardIncome * seconds))
end

return table.freeze(Economy)
