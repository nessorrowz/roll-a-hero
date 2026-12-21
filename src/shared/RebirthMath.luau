--!strict
-- What the next rebirth costs and gives, for the rebirth panel and the HUD progress bar (PROG-03).
-- Pure and require-free (the plain `luau` CLI tests it: tests/RebirthMath.spec.luau): callers pass the numbers from
-- Config/Rebirths. The server's onRebirth stays the authority; this only describes it.

local RebirthMath = {}

export type Config = {
	MAX: number,
	MONEY_PER_REBIRTH: number,
	LUCK_PER_REBIRTH: number,
	costs: { number },
	slotUnlocks: { [number]: number },
}

export type Next = {
	rebirths: number, -- rebirths done so far
	isMax: boolean, -- no further rebirth exists
	cost: number?, -- coins for the next rebirth (nil at max)
	progress: number, -- money / cost, clamped 0..1 (1 at max)
	canAfford: boolean,
	moneyFrom: number, -- money multiplier now
	moneyTo: number, -- money multiplier after the next rebirth
	luckFrom: number, -- additive luck bonus now (0.02 = +2%)
	luckTo: number,
	unlockSlot: number?, -- plot slot the next rebirth unlocks, if any
}

-- money / cost clamped to 0..1. A missing or non-positive cost counts as full.
function RebirthMath.progress(money: number, cost: number?): number
	if cost == nil or cost <= 0 then
		return 1
	end
	if money ~= money or money <= 0 then
		return 0
	end
	return math.clamp(money / cost, 0, 1)
end

function RebirthMath.next(config: Config, rebirths: number, money: number): Next
	local n = math.max(0, math.floor(rebirths))
	local cost: number? = if n < config.MAX then config.costs[n + 1] else nil
	local isMax = cost == nil
	local target = if isMax then n else n + 1
	return {
		rebirths = n,
		isMax = isMax,
		cost = cost,
		progress = RebirthMath.progress(money, cost),
		canAfford = cost ~= nil and money >= cost,
		moneyFrom = 1 + config.MONEY_PER_REBIRTH * n,
		moneyTo = 1 + config.MONEY_PER_REBIRTH * target,
		luckFrom = config.LUCK_PER_REBIRTH * n,
		luckTo = config.LUCK_PER_REBIRTH * target,
		unlockSlot = if isMax then nil else config.slotUnlocks[n + 1],
	}
end

-- "x1.1", "x2", "x1.25" (at most 2 decimals, trailing zeros dropped).
function RebirthMath.formatMultiplier(value: number): string
	local text = string.format("%.2f", value)
	text = string.gsub(text, "0+$", "")
	text = string.gsub(text, "%.$", "")
	return "x" .. text
end

-- "+2%", "+30%", "+0%".
function RebirthMath.formatPercent(value: number): string
	return string.format("+%d%%", math.floor(value * 100 + 0.5))
end

-- Lines shown under "You gain" for the next rebirth (empty at max).
function RebirthMath.gainLines(info: Next): { string }
	if info.isMax then
		return {}
	end
	local lines = {
		string.format(
			"Money %s -> %s",
			RebirthMath.formatMultiplier(info.moneyFrom),
			RebirthMath.formatMultiplier(info.moneyTo)
		),
		string.format(
			"Luck %s (total %s -> %s)",
			RebirthMath.formatPercent(info.luckTo - info.luckFrom),
			RebirthMath.formatPercent(info.luckFrom),
			RebirthMath.formatPercent(info.luckTo)
		),
	}
	if info.unlockSlot then
		table.insert(lines, string.format("Unlocks plot slot %d", info.unlockSlot))
	end
	return lines
end

return RebirthMath
