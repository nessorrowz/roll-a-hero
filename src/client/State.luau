--!strict
-- Client mirror of what the server sent. The client keeps NO game state of its own: this is only the last
-- DataSync payload per top-level save key, plus signals so screens can redraw. Main.client feeds it.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Signal = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Util"):WaitForChild("Signal"))
local Tiers = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Config"):WaitForChild("Tiers"))

local State = {}

local mirror: { [string]: any } = {}

-- Fired once per DataSync with the set of keys it carried.
State.Changed = Signal.new() :: Signal.Signal<{ [string]: boolean }>

function State.apply(payload: { [string]: any })
	local keys: { [string]: boolean } = {}
	for key, value in payload do
		mirror[key] = value
		keys[key] = true
	end
	State.Changed:Fire(keys)
end

function State.get(key: string): any
	return mirror[key]
end

function State.money(): number
	local money = mirror.money
	return if type(money) == "number" then money else 0
end

function State.selectedTier(): Tiers.Tier
	local id = mirror.selectedTier
	return (if type(id) == "string" then Tiers.byId[id] else nil) or Tiers.list[1]
end

function State.isUnlocked(tierId: string): boolean
	local unlocked = mirror.unlockedTiers
	return type(unlocked) == "table" and unlocked[tierId] == true
end

function State.table(key: string): { [string]: any }
	local value = mirror[key]
	return if type(value) == "table" then value else {}
end

-- Runs `fn` now and whenever a DataSync touches one of `keys`.
function State.watch(keys: { string }, fn: () -> ())
	State.Changed:Connect(function(changed)
		for _, key in keys do
			if changed[key] then
				fn()
				return
			end
		end
	end)
	fn()
end

return State
