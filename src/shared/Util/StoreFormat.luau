--!strict
-- Pure helpers for the Robux store (MON-01 / MON-02): which items are visible, their names, perk text and price
-- text. No requires, no Roblox APIs: tests/StoreFormat.spec.luau loads this file with the plain `luau` CLI.
--
-- Rules:
--   * an item whose id is 0 (or not a positive whole number) is not created on the Creator Dashboard: hidden
--   * Robux prices are never stored in config; the client reads them with GetProductInfo and formats them here
--   * Rolls products are paid random items: the store must show or link the odds before the buy button

local StoreFormat = {}

export type LuckPerk = { kind: "add" | "mult", value: number }

-- The parts of Monetization.GamePass / DevProduct the store reads (structural, so the spec needs no Config).
export type PassLike = {
	key: string,
	id: number,
	luck: LuckPerk?,
	moneyMult: number?,
	rollSpeedMult: number?,
	rollsPerTick: number?,
	extraSlots: number?,
	extraStorage: number?,
}
export type ProductLike = {
	key: string,
	id: number,
	kind: "Rolls" | "Boost",
	rolls: number?,
	boost: string?,
	amount: number?,
	duration: number?,
}

export type ItemKind = "pass" | "product"
export type Item = {
	kind: ItemKind,
	key: string,
	id: number,
	name: string,
	lines: { string }, -- what the item does, one line per perk
	luck: LuckPerk?, -- passes with a luck perk: show the "Your luck: xA now -> xB" prompt
	rolls: boolean, -- Rolls products: paid random item, odds before the buy button
}

-- Price lookup state for one item: nil = not asked yet / loading.
export type PriceState = {
	ok: boolean, -- false = GetProductInfo failed twice
	price: number?, -- PriceInRobux
	forSale: boolean?, -- IsForSale (game passes); nil = unknown, treated as for sale when a price exists
}

StoreFormat.EMPTY_TITLE = "Store coming soon"
StoreFormat.EMPTY_BODY = "Passes and boosts are on their way. Check back soon!"

-- Player-facing names. Keys missing here fall back to splitting the key ("DoubleCash" -> "Double Cash").
local NAMES: { [string]: string } = {
	LuckPass = "Luck Pass",
	ExtraLuck = "Extra Luck",
	VIP = "VIP",
	DoubleCash = "Double Cash",
	RollSpeed = "Fast Rolls",
	DoubleRoll = "Double Roll",
	Rolls10 = "10 Rolls",
	Rolls100 = "100 Rolls",
	Luck15m = "Luck Boost (15 min)",
	Money15m = "Money Boost (15 min)",
}

-- Extra lines for perks that are not numeric fields.
local EXTRA_LINES: { [string]: { string } } = {
	VIP = { "VIP chat tag, name tag and trail" },
}

-- Valid created id: a positive whole number.
function StoreFormat.isCreated(id: any): boolean
	return type(id) == "number" and id > 0 and id == math.floor(id) and id < math.huge
end

function StoreFormat.displayName(key: string): string
	local name = NAMES[key]
	if name then
		return name
	end
	-- "DoubleCash" -> "Double Cash", "Rolls10" -> "Rolls 10"
	local spaced = string.gsub(key, "(%l)(%u)", "%1 %2")
	spaced = string.gsub(spaced, "(%a)(%d)", "%1 %2")
	return spaced
end

-- "x1.5", "x2", "x1.25" (same style as OddsFormat.formatMultiplier, kept local so this file has no requires).
function StoreFormat.formatFactor(value: number): string
	local text = string.format("%.2f", value)
	text = string.gsub(text, "0+$", "")
	text = string.gsub(text, "%.$", "")
	return "x" .. text
end

-- "15 min", "1 h", "1 h 30 min", "45 s".
function StoreFormat.formatDuration(seconds: number): string
	local s = math.max(0, math.floor(seconds))
	if s < 60 then
		return string.format("%d s", s)
	end
	local h = s // 3600
	local m = (s % 3600) // 60
	if h > 0 and m > 0 then
		return string.format("%d h %d min", h, m)
	elseif h > 0 then
		return string.format("%d h", h)
	end
	return string.format("%d min", m)
end

-- What a pass does, one line per perk, in a fixed order.
function StoreFormat.passLines(pass: PassLike): { string }
	local lines = {}
	local luck = pass.luck
	if luck then
		if luck.kind == "mult" then
			table.insert(lines, "Luck " .. StoreFormat.formatFactor(luck.value))
		else
			table.insert(lines, string.format("Luck +%d%%", math.floor(luck.value * 100 + 0.5)))
		end
	end
	if pass.moneyMult and pass.moneyMult ~= 1 then
		table.insert(lines, "Money " .. StoreFormat.formatFactor(pass.moneyMult))
	end
	if pass.rollSpeedMult and pass.rollSpeedMult ~= 1 then
		table.insert(lines, "Rolls " .. StoreFormat.formatFactor(pass.rollSpeedMult) .. " faster")
	end
	if pass.rollsPerTick and pass.rollsPerTick > 1 then
		table.insert(lines, string.format("%d cards per auto-roll", pass.rollsPerTick))
	end
	if pass.extraSlots and pass.extraSlots > 0 then
		table.insert(lines, string.format("+%d plot slots", pass.extraSlots))
	end
	if pass.extraStorage and pass.extraStorage > 0 then
		table.insert(lines, string.format("+%d card storage", pass.extraStorage))
	end
	for _, line in EXTRA_LINES[pass.key] or {} do
		table.insert(lines, line)
	end
	return lines
end

-- What a developer product gives.
function StoreFormat.productLines(product: ProductLike): { string }
	if product.kind == "Rolls" then
		return { string.format("%d instant rolls of your selected tier", product.rolls or 0) }
	end
	local amount = product.amount or 0
	local duration = StoreFormat.formatDuration(product.duration or 0)
	if product.boost == "luck" then
		return { string.format("Luck %s for %s", StoreFormat.formatFactor(amount), duration) }
	elseif product.boost == "money" then
		return { string.format("+%d%% money for %s", math.floor(amount * 100 + 0.5), duration) }
	end
	return { string.format("%s boost for %s", tostring(product.boost), duration) }
end

-- Store entries in config order (passes first, then products), skipping every item whose id is not created.
function StoreFormat.visibleItems(passes: { PassLike }, products: { ProductLike }): { Item }
	local items: { Item } = {}
	for _, pass in passes do
		if StoreFormat.isCreated(pass.id) then
			local item: Item = {
				kind = "pass",
				key = pass.key,
				id = pass.id,
				name = StoreFormat.displayName(pass.key),
				lines = StoreFormat.passLines(pass),
				luck = pass.luck,
				rolls = false,
			}
			table.insert(items, item)
		end
	end
	for _, product in products do
		if StoreFormat.isCreated(product.id) then
			local item: Item = {
				kind = "product",
				key = product.key,
				id = product.id,
				name = StoreFormat.displayName(product.key),
				lines = StoreFormat.productLines(product),
				luck = nil,
				rolls = product.kind == "Rolls",
			}
			table.insert(items, item)
		end
	end
	return items
end

-- Cache key for a price lookup (a pass and a product may share a number).
function StoreFormat.priceKey(kind: ItemKind, id: number): string
	return kind .. ":" .. tostring(id)
end

-- Reads GetProductInfo's result into a PriceState. Anything malformed counts as a failed lookup.
function StoreFormat.parseInfo(info: any): PriceState
	if type(info) ~= "table" then
		return { ok = false, price = nil, forSale = nil }
	end
	local price = info.PriceInRobux
	local forSale = info.IsForSale
	return {
		ok = true,
		price = if type(price) == "number" and price >= 0 then price else nil,
		forSale = if type(forSale) == "boolean" then forSale else nil,
	}
end

-- Whether the buy button can be pressed: a known price and not marked off sale.
function StoreFormat.canBuy(state: PriceState?): boolean
	return state ~= nil and state.ok and state.price ~= nil and state.forSale ~= false
end

-- Text next to the buy button. Never a number from config: only what GetProductInfo returned.
function StoreFormat.priceText(state: PriceState?): string
	if state == nil then
		return "Loading price..."
	end
	if not state.ok then
		return "Price unavailable"
	end
	if state.forSale == false or state.price == nil then
		return "Not for sale"
	end
	return "R$ " .. tostring(math.floor(state.price))
end

-- Buy button label: owned passes cannot be bought again.
function StoreFormat.buyText(item: Item, owned: boolean, state: PriceState?): string
	if item.kind == "pass" and owned then
		return "Owned"
	end
	return if StoreFormat.canBuy(state) then "Buy" else "..."
end

-- Line shown above a Rolls product's buttons (policy: odds before spending).
function StoreFormat.rollsOddsLine(tierId: string): string
	return string.format("Rolls the %s tier. Tap Odds to see every chance before you buy.", tierId)
end

return StoreFormat
