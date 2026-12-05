--!strict
-- Run from the repo root:  luau tests/Characters.spec.luau
-- Exits non-zero on any failure.
--
-- Guards the generated character table (tools/export_balancing.py -> Config/Generated/Characters.luau):
-- every card has all 8 tiers, its stats grow strictly tier over tier, and no sheet name leaks out.

local Characters = require("../src/shared/Config/Generated/Characters")

local passed, failed = 0, 0

local function test(name: string, fn: () -> ())
	local ok, err = pcall(fn)
	if ok then
		passed += 1
		print("  ok    " .. name)
	else
		failed += 1
		print("  FAIL  " .. name .. "\n        " .. tostring(err))
	end
end

local function check(condition: boolean, label: string?)
	if not condition then
		error(label or "check failed", 2)
	end
end

-- Kept inline (Config/Tiers.luau is the source of truth) so a renamed or dropped tier fails loudly here.
local TIERS = { "Coal", "Bronze", "Silver", "Gold", "Platinum", "Emerald", "Diamond", "Obsidian" }
local STATS = { "money", "attack", "hp" }

local function isPositiveInteger(v: any): boolean
	return type(v) == "number" and v > 0 and v == math.floor(v) and v < math.huge
end

print("Characters")

test("table is non-empty", function()
	check(#Characters > 0, "no characters exported")
end)

test("ids are unique and opaque (h###)", function()
	local seen: { [string]: boolean } = {}
	for i, c in Characters do
		check(type(c.id) == "string" and string.match(c.id, "^h%d%d%d$") ~= nil, `entry {i}: bad id {c.id}`)
		check(not seen[c.id], `duplicate id {c.id}`)
		seen[c.id] = true
	end
end)

test("no sheet name fields (name / workingName)", function()
	for _, c in Characters do
		local raw = c :: any
		check(raw.name == nil, `{c.id}: has a name field`)
		check(raw.workingName == nil, `{c.id}: has a workingName field`)
	end
end)

test("every character has exactly the 8 tiers", function()
	for _, c in Characters do
		for _, tier in TIERS do
			check(c.tiers[tier] ~= nil, `{c.id}: missing tier {tier}`)
		end
		local count = 0
		for tier in c.tiers do
			count += 1
			check(table.find(TIERS, tier) ~= nil, `{c.id}: unknown tier {tier}`)
		end
		check(count == #TIERS, `{c.id}: expected {#TIERS} tiers, got {count}`)
	end
end)

test("rarity is a non-empty string on every tier", function()
	for _, c in Characters do
		for _, tier in TIERS do
			local rarity = c.tiers[tier].rarity
			check(type(rarity) == "string" and rarity ~= "", `{c.id} {tier}: empty rarity`)
		end
	end
end)

test("money, attack and hp are positive integers", function()
	for _, c in Characters do
		for _, tier in TIERS do
			local s = c.tiers[tier] :: any
			for _, stat in STATS do
				check(isPositiveInteger(s[stat]), `{c.id} {tier}: {stat} = {s[stat]} is not a positive integer`)
			end
		end
	end
end)

test("money, attack and hp grow strictly tier over tier", function()
	for _, c in Characters do
		for i = 2, #TIERS do
			local prev = c.tiers[TIERS[i - 1]] :: any
			local cur = c.tiers[TIERS[i]] :: any
			for _, stat in STATS do
				check(cur[stat] > prev[stat], `{c.id} {stat}: {TIERS[i]} {cur[stat]} <= {TIERS[i - 1]} {prev[stat]}`)
			end
		end
	end
end)

print(string.format("\n%d passed, %d failed", passed, failed))
if failed > 0 then
	error(string.format("%d test(s) failed", failed))
end
