--!strict
-- Server weather state, driven by the daily schedule (shared/WeatherSchedule.luau, rules in its header):
-- twelve 2-hour UTC slots, each weather hitting its perDay count through a per-day shuffle seeded from the UTC day
-- number, plus two 1-hour Doomsdays that preempt normal weather. Every server computes the same schedule, so they
-- agree without messaging, and a server that starts mid-window joins it with the time left.
--
-- A tick every second applies the scheduled window and sends the Doomsday warning (Notify to everyone,
-- Weather.DOOMSDAY_WARNING seconds ahead, once per Doomsday).
--
-- Manual override (setActive, used by the `/weather` dev command): a manual weather replaces the scheduled one until
-- its own duration runs out; `setActive(nil)` clears the sky until the current scheduled window would have ended.
-- After that the schedule takes over again.

local Players = game:GetService("Players")

local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Weather = require(Shared.Config.Weather)
local WeatherSchedule = require(Shared.WeatherSchedule)
-- The generated table has more fields than WeatherSchedule.Data reads; the cast keeps the arrays' types simple.
local GeneratedWeather: WeatherSchedule.Data = require(Shared.Config.Generated.Weather) :: any
local Signal = require(Shared.Util.Signal)

local Remotes = require(script.Parent.Parent.Remotes)

local WeatherService = {}

WeatherService.Changed = Signal.new() :: Signal.Signal<Weather.Weather?>

local TICK_SECONDS = 1

local current: Weather.Weather? = nil
local endsAt: number? = nil -- os.time() when the current weather ends
-- Manual override: weather id ("" = clear sky) until os.time() reaches `untilTime`.
local manual: { id: string, untilTime: number }? = nil
local warnedStartsAt: number? = nil -- startsAt of the last Doomsday whose warning was sent

function WeatherService.active(): Weather.Weather?
	return current
end

-- os.time() at which the active weather ends, or nil if none.
function WeatherService.endsAt(): number?
	return endsAt
end

-- Today's schedule (UTC), for dev tools.
function WeatherService.today(): { WeatherSchedule.Window }
	return WeatherSchedule.forDay(GeneratedWeather, WeatherSchedule.dayOf(os.time()), Weather.ENABLED)
end

-- Changes the state and tells everyone, only if something changed.
local function apply(weather: Weather.Weather?, newEndsAt: number?)
	if weather == current and newEndsAt == endsAt then
		return
	end
	current = weather
	endsAt = if weather then newEndsAt else nil
	WeatherService.Changed:Fire(weather)
	Remotes.event("WeatherChanged"):FireAllClients(if weather then weather.id else nil, endsAt)
end

local function tick()
	local now = os.time()

	if manual and now >= manual.untilTime then
		manual = nil
	end
	if manual then
		local weather = if manual.id ~= "" then Weather.byId[manual.id] else nil
		apply(weather, if weather then manual.untilTime else nil)
	else
		local window = WeatherSchedule.at(GeneratedWeather, now, Weather.ENABLED)
		local weather = if window then Weather.byId[window.id] else nil
		apply(weather, if window and weather then window.endsAt else nil)
	end

	local pending = WeatherSchedule.pendingDoomsday(GeneratedWeather, now, Weather.ENABLED)
	if pending and pending.startsAt ~= warnedStartsAt then
		warnedStartsAt = pending.startsAt
		local minutes = math.max(1, math.ceil((pending.startsAt - now) / 60))
		Remotes.event("Notify")
			:FireAllClients(string.format("Doomsday begins in %d minute%s!", minutes, if minutes == 1 then "" else "s"))
	end
end

-- Manual override (dev / admin): sets `id` for `duration` seconds (default: the weather's own duration), or with
-- id nil clears the sky until the current scheduled window ends.
function WeatherService.setActive(id: string?, duration: number?)
	local now = os.time()
	if id ~= nil then
		local weather = Weather.byId[id]
		if not weather then
			warn("[WeatherService] unknown weather " .. id)
			return
		end
		manual = { id = id, untilTime = now + math.max(1, duration or weather.duration) }
	else
		local window = WeatherSchedule.at(GeneratedWeather, now, Weather.ENABLED)
		manual = if window then { id = "", untilTime = window.endsAt } else nil
	end
	tick()
end

function WeatherService.Start()
	-- Joining players get the current weather (RemoteEvents queue until the client connects a handler).
	local function sendCurrent(player: Player)
		Remotes.event("WeatherChanged"):FireClient(player, if current then current.id else nil, endsAt)
	end
	Players.PlayerAdded:Connect(sendCurrent)

	tick()
	for _, player in Players:GetPlayers() do
		sendCurrent(player)
	end
	task.spawn(function()
		while true do
			task.wait(TICK_SECONDS)
			local ok, err = pcall(tick)
			if not ok then
				warn("[WeatherService] tick failed: " .. tostring(err))
			end
		end
	end)
end

return WeatherService
