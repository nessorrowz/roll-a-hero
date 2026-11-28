--!strict
-- Server weather state. For now weather only changes through setActive (testing / admin).
--
-- TODO(schedule, brief section 4): replace manual control with a deterministic daily schedule so every
-- server agrees without messaging:
--   * Seed a Random from the UTC date (e.g. Random.new(year * 10000 + month * 100 + day) from
--     os.date("!*t")), so all servers compute the same schedule for the same day.
--   * Twelve 2-hour slots per day (Weather.SLOT_HOURS). Each slot gets one 30-min common/uncommon weather
--     at a random start inside the slot. The 12 picks are a shuffled bag of 4 Aurora, 4 Comix, 2 Eclipse,
--     2 BloodMoon (matches Weather.perDay).
--   * One 60-min Doomsday per 12-hour half (2 per day), at a random time in that half that does not
--     overlap a common/uncommon weather. Announce it Weather.DOOMSDAY_WARNING (5 min) ahead via
--     Remotes "Notify" / a dedicated warning remote.
--   * Start() computes today's schedule, then a loop (every ~1 s) calls setActive when a window starts
--     (with duration = time left in the window, so late-joining servers line up) and at UTC midnight
--     recomputes the next day's schedule.

local Players = game:GetService("Players")

local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Weather = require(Shared.Config.Weather)
local Signal = require(Shared.Util.Signal)

local Remotes = require(script.Parent.Parent.Remotes)

local WeatherService = {}

WeatherService.Changed = Signal.new() :: Signal.Signal<Weather.Weather?>

local current: Weather.Weather? = nil
local endsAt: number? = nil -- os.time() when the current weather ends
-- Bumped on every change, so a pending auto-expire from an older setActive does nothing.
local generation = 0

function WeatherService.active(): Weather.Weather?
	return current
end

-- os.time() at which the active weather ends, or nil if none.
function WeatherService.endsAt(): number?
	return endsAt
end

-- Sets (id) or clears (nil) the weather. Expires after `duration` seconds (default: the weather's own duration).
function WeatherService.setActive(id: string?, duration: number?)
	local weather: Weather.Weather? = nil
	if id ~= nil then
		weather = Weather.byId[id]
		if not weather then
			warn("[WeatherService] unknown weather " .. id)
			return
		end
	end

	generation += 1
	local myGeneration = generation
	current = weather
	if weather then
		local length = duration or weather.duration
		endsAt = os.time() + length
		task.delay(length, function()
			if generation == myGeneration then
				WeatherService.setActive(nil)
			end
		end)
	else
		endsAt = nil
	end

	WeatherService.Changed:Fire(weather)
	Remotes.event("WeatherChanged"):FireAllClients(if weather then weather.id else nil, endsAt)
end

function WeatherService.Start()
	-- Joining players get the current weather (RemoteEvents queue until the client connects a handler).
	local function sendCurrent(player: Player)
		Remotes.event("WeatherChanged"):FireClient(player, if current then current.id else nil, endsAt)
	end
	Players.PlayerAdded:Connect(sendCurrent)
	for _, player in Players:GetPlayers() do
		sendCurrent(player)
	end
end

return WeatherService
