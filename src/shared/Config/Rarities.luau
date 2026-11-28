--!strict
-- Global rarity ladder, lowest first. `order` is the global position (1 = Common).
-- Per-tier "rank" (0..5) is a different thing: see Tiers.luau.
-- The last four are reserved for future tiers and never roll at launch.

export type Rarity = {
	id: string,
	order: number,
	color: Color3,
	reserved: boolean,
}

local LIST: { { any } } = {
	{ "Common", "999999", false },
	{ "Uncommon", "00FF00", false },
	{ "Rare", "4A86E8", false },
	{ "Epic", "FF00FF", false },
	{ "Legendary", "FFFF00", false },
	{ "Mythic", "DD7E6B", false },
	{ "Celestial", "D0E0E3", false },
	{ "Cosmic", "8E7CC3", false },
	{ "Exotic", "EA9999", false },
	{ "Divine", "FFE599", true },
	{ "Transcendent", "741B47", true },
	{ "Eternal", "3D85C6", true },
	{ "Omniversal", "000000", true },
}

local Rarities = {
	list = {} :: { Rarity },
	byId = {} :: { [string]: Rarity },
}

for i, row in LIST do
	local rarity: Rarity = {
		id = row[1] :: string,
		order = i,
		color = Color3.fromHex(row[2] :: string),
		reserved = row[3] :: boolean,
	}
	table.insert(Rarities.list, rarity)
	Rarities.byId[rarity.id] = rarity
end

table.freeze(Rarities.list)
table.freeze(Rarities.byId)

return table.freeze(Rarities)
