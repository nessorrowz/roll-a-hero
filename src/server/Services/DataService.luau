--!strict
-- DataService: loads, session-locks, autosaves and releases each player's save.
--
-- Storage: one DataStore ("PlayerData_v1"), one key per player ("u_<UserId>"), holding a record
--   { data = <save>, lock = { jobId, placeId, time }? }
--
-- Why a session lock: when a player hops servers, the old server may still be writing its final save
-- while the new server loads. Without a lock the new server could load stale data, the old server's
-- late write would then be overwritten (or vice versa), and items could duplicate or vanish. So:
--   * Loading claims the lock inside UpdateAsync (an atomic read-modify-write; never GetAsync + SetAsync).
--     If another server holds a fresh lock we back off and retry: it is usually mid-release.
--   * Every save is also an UpdateAsync that only writes while the lock is still ours. If another server
--     took it (ours went stale), we must not write: that server has newer data. We kick instead.
--   * Leaving / shutdown writes the final save and clears the lock in the same atomic write.
--
-- Why writes are serialised: Roblox allows ~1 write per key per 6 s, and two overlapping UpdateAsync
-- calls from the same server can finish in either order. So each player has at most one write in flight;
-- requests that arrive meanwhile are folded into one follow-up write, whose result all of them receive.

local DataStoreService = game:GetService("DataStoreService")
local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Signal = require(Shared:WaitForChild("Util"):WaitForChild("Signal"))
local Game = require(Shared:WaitForChild("Config"):WaitForChild("Game"))

local DataTemplate = require(script.Parent.DataTemplate)
local Remotes = require(script.Parent.Parent.Remotes)

local STORE_NAME = "PlayerData_v1"
local KEY_PREFIX = "u_"
local LOCK_STALE_AFTER = 5 * 60 -- a lock older than this is treated as abandoned (crashed server)
local LOCKED_RETRIES = 6
local LOCKED_RETRY_DELAY = 5
local MIN_WRITE_GAP = 6.5 -- seconds between writes to the same key (Roblox limit: 1 per 6 s)
local RETRY_BACKOFF = { 1, 2, 4, 8 } -- waits between failed tries => at most 5 tries
local SIZE_WARN_BYTES = 3 * 1024 * 1024
local SIZE_LIMIT_BYTES = 4 * 1024 * 1024
local SHUTDOWN_TIMEOUT = 25
local PREVIOUS_SESSION_TIMEOUT = 30 -- max wait for this server's own release of a rejoining player

local KICK_LOCKED = "Your data is still being saved by another server. Please rejoin in a minute!"
local KICK_LOAD_FAILED = "We couldn't load your data right now. Please rejoin in a moment!"
local KICK_REFUSED = "Your save is from a newer version of the game. Please rejoin to get an updated server!"
local KICK_SESSION_LOST = "Your data was opened on another server. Please rejoin!"
local KICK_UNAVAILABLE = "Saving is unavailable right now, so we can't let you play without losing progress. "
	.. "Please try again soon!"

-- Studio sessions all report JobId "", which would make two Studio clients sharing a real DataStore
-- think they own each other's locks. Give them a unique id instead.
local JOB_ID = if game.JobId ~= "" then game.JobId else "studio-" .. HttpService:GenerateGUID(false)

export type Profile = {
	player: Player,
	userId: number,
	data: DataTemplate.Save,
	isNew: boolean, -- true if no save existed
	loaded: boolean,
	sessionLost: boolean,
}

type Lock = { jobId: string, placeId: number, time: number }
type Record = { data: unknown, lock: Lock? }
-- Returning nil cancels the write (UpdateAsync semantics). The second value is the GDPR user id list.
type Transform = (old: unknown) -> (Record?, { number }?)
type Store = {
	isMock: boolean,
	update: (key: string, transform: Transform) -> (),
}

-- One pending write. Requests made while another write is in flight join the single queued request.
type WriteRequest = {
	release: boolean, -- clear the lock in this write (final write of the session)
	reasons: { string },
	waiters: { thread },
}

type Session = {
	player: Player,
	userId: number,
	key: string,
	profile: Profile?, -- set once the load succeeded
	pendingReceipts: { [string]: true }, -- purchase ids granted in memory but not yet in a successful write
	queued: WriteRequest?, -- next write to run (at most one)
	writerActive: boolean,
	releaseRequested: boolean, -- the final (lock-clearing) write is queued or in flight
	releasing: boolean, -- releaseSession started
	released: boolean, -- Releasing fired; Get() now returns nil
	finished: boolean, -- final write done (or abandoned); no more writes
	leaving: boolean, -- PlayerRemoving fired
	lastWrite: number, -- os.clock() of the last write attempt to this key
}

local DataService = {}

DataService.Loaded = Signal.new() :: Signal.Signal<Player, Profile>
DataService.Releasing = Signal.new() :: Signal.Signal<Player, Profile>

local store: Store? = nil
local started = false
local shuttingDown = false
local sessions: { [Player]: Session } = {}
local sessionsByUserId: { [number]: Session } = {}
local autosaveRandom = Random.new()

----------------------------------------------------------------------------------------------------
-- Store backends
----------------------------------------------------------------------------------------------------

local function realStore(dataStore: DataStore): Store
	return {
		isMock = false,
		update = function(key: string, transform: Transform)
			dataStore:UpdateAsync(key, function(old: unknown)
				local new, userIds = transform(old)
				if new == nil then
					return nil -- cancel: nothing is written
				end
				return new, userIds
			end)
		end,
	}
end

-- In-memory stand-in for Studio without API access. Same UpdateAsync contract (nil cancels), and values
-- round-trip through JSON so anything the real store would reject or mangle shows up here too.
local function mockStore(): Store
	-- Hard guard: a live server must never silently skip saving. Live failures kick players instead.
	assert(RunService:IsStudio(), "[DataService] the in-memory mock store is Studio-only")
	local memory: { [string]: string } = {}
	return {
		isMock = true,
		update = function(key: string, transform: Transform)
			task.wait() -- real calls yield; keep that so ordering bugs also reproduce in Studio
			local encoded = memory[key]
			local old: unknown = if encoded then HttpService:JSONDecode(encoded) else nil
			local new = transform(old)
			if new ~= nil then
				memory[key] = HttpService:JSONEncode(new)
			end
		end,
	}
end

local function warnMock(why: string)
	warn(string.rep("!", 70))
	warn("[DataService] DataStores unavailable in Studio (" .. why .. ").")
	warn("[DataService] Using an IN-MEMORY mock store: NOTHING WILL PERSIST after this session.")
	warn("[DataService] Enable 'Studio Access to API Services' in Game Settings > Security to test saving.")
	warn(string.rep("!", 70))
end

local function resolveStore(): Store?
	local ok, result = pcall(function(): DataStore
		return DataStoreService:GetDataStore(STORE_NAME)
	end)
	if not ok then
		if RunService:IsStudio() then
			warnMock(tostring(result))
			return mockStore()
		end
		warn("[DataService] GetDataStore failed on a live server: " .. tostring(result))
		return nil
	end
	local dataStore = result :: DataStore
	if RunService:IsStudio() then
		-- GetDataStore can succeed in Studio while every request fails; probe once to find out.
		local probeOk, probeErr = pcall(function()
			dataStore:GetAsync("__studio_probe")
		end)
		if not probeOk then
			warnMock(tostring(probeErr))
			return mockStore()
		end
	end
	return realStore(dataStore)
end

----------------------------------------------------------------------------------------------------
-- Helpers
----------------------------------------------------------------------------------------------------

local function newLock(): Lock
	return { jobId = JOB_ID, placeId = game.PlaceId, time = os.time() }
end

local function readLock(value: unknown): Lock?
	if type(value) ~= "table" then
		return nil
	end
	local t = value :: { [string]: unknown }
	local jobId, placeId, time = t.jobId, t.placeId, t.time
	if type(jobId) == "string" and type(time) == "number" then
		return { jobId = jobId, placeId = if type(placeId) == "number" then placeId else 0, time = time }
	end
	return nil
end

-- Normalise whatever is stored under the key. A non-table value is passed through as `data` so that
-- DataTemplate.prepare reports it as corrupt (instead of us silently treating it as a new player).
local function asRecord(old: unknown): Record
	if old == nil then
		return { data = nil, lock = nil }
	end
	if type(old) ~= "table" then
		return { data = old, lock = nil }
	end
	local t = old :: { [string]: unknown }
	return { data = t.data, lock = readLock(t.lock) }
end

-- Runs `call` with up to 5 tries, waiting 1, 2, 4, 8 s between failures.
local function withRetries(label: string, call: () -> ()): (boolean, string?)
	local tries = #RETRY_BACKOFF + 1
	local lastError: string? = nil
	for attempt = 1, tries do
		local ok, err = pcall(call)
		if ok then
			return true, nil
		end
		lastError = tostring(err)
		warn(string.format("[DataService] %s failed (try %d/%d): %s", label, attempt, tries, tostring(err)))
		if attempt < tries then
			task.wait(RETRY_BACKOFF[attempt])
		end
	end
	return false, lastError
end

local function checkSize(profile: Profile)
	local ok, json = pcall(function(): string
		return HttpService:JSONEncode(profile.data)
	end)
	if not ok then
		warn(string.format("[DataService] save of %d cannot be JSON-encoded: %s", profile.userId, tostring(json)))
		return
	end
	local size = #json
	if size > SIZE_WARN_BYTES then
		warn(
			string.format(
				"[DataService] save of %d is %.2f MB (limit %.0f MB); trim inventory before it fails to save",
				profile.userId,
				size / (1024 * 1024),
				SIZE_LIMIT_BYTES / (1024 * 1024)
			)
		)
	end
end

local function dropSession(session: Session)
	session.finished = true
	if sessions[session.player] == session then
		sessions[session.player] = nil
	end
	if sessionsByUserId[session.userId] == session then
		sessionsByUserId[session.userId] = nil
	end
end

local function kick(player: Player, message: string)
	if player.Parent == Players then
		player:Kick(message)
	end
end

----------------------------------------------------------------------------------------------------
-- Writing
----------------------------------------------------------------------------------------------------

-- One guarded UpdateAsync. Only called by the writer loop (or the abandoned-load path, when nothing
-- else can write), so at most one runs per player at a time.
local function performWrite(session: Session, release: boolean, touchLastOnline: boolean, reason: string): boolean
	local maybeStore, maybeProfile = store, session.profile
	if not maybeStore or not maybeProfile then
		return false
	end
	-- Typed locals (not just refined ones) so the closures below see non-optional types.
	local activeStore: Store = maybeStore
	local profile: Profile = maybeProfile
	if profile.sessionLost then
		return false
	end

	local gap = session.lastWrite + MIN_WRITE_GAP - os.clock()
	if gap > 0 then
		task.wait(gap)
	end

	checkSize(profile)
	-- Every id in this snapshot already has its receipts[] entry in profile.data, and the transform below
	-- reads profile.data after this point, so a successful write is guaranteed to contain them all.
	-- Ids marked later stay pending until the next successful write.
	local included = table.clone(session.pendingReceipts)
	local lost = false

	local ok, err = withRetries(string.format("save %s (%s)", session.key, reason), function()
		activeStore.update(session.key, function(old: unknown): (Record?, { number }?)
			local record = asRecord(old)
			local lock = record.lock
			-- A missing lock also counts as lost: someone cleared it, so we no longer own this key.
			if not lock or lock.jobId ~= JOB_ID then
				lost = true
				return nil
			end
			lost = false
			if touchLastOnline then
				profile.data.lastOnline = os.time()
			end
			record.data = profile.data
			record.lock = if release then nil else newLock() -- refresh lock.time so it never goes stale
			return record, { session.userId }
		end)
	end)
	session.lastWrite = os.clock()

	if not ok then
		warn(string.format("[DataService] giving up on save %s (%s): %s", session.key, reason, tostring(err)))
		return false
	end
	if lost then
		profile.sessionLost = true
		warn(string.format("[DataService] session lost for %s: another server owns the lock; not writing", session.key))
		kick(session.player, KICK_SESSION_LOST)
		return false
	end
	for id in included do
		session.pendingReceipts[id] = nil
	end
	return true
end

local function writerLoop(session: Session)
	while true do
		local request = session.queued
		if not request then
			break
		end
		session.queued = nil -- new requests from here on fold into the NEXT write
		local ok = performWrite(session, request.release, true, table.concat(request.reasons, ","))
		if request.release then
			session.finished = true
		end
		for _, waiter in request.waiters do
			if coroutine.status(waiter) == "suspended" then
				task.defer(waiter, ok)
			end
		end
	end
	session.writerActive = false
end

-- Queue a write and yield until it completes. Returns that write's success.
local function requestWrite(session: Session, release: boolean, reason: string): boolean
	local profile = session.profile
	if session.finished or not profile or not profile.loaded then
		return false
	end
	local request = session.queued
	if not request then
		if session.releaseRequested then
			-- The final write is already in flight; anything after it would find the lock cleared.
			-- It may or may not contain the caller's changes, so report failure (safe for receipts).
			return false
		end
		request = { release = false, reasons = {}, waiters = {} }
		session.queued = request
	end
	assert(request, "unreachable")
	if release then
		request.release = true
		session.releaseRequested = true
	end
	table.insert(request.reasons, reason)
	table.insert(request.waiters, coroutine.running())
	if not session.writerActive then
		session.writerActive = true
		-- Deferred so this thread is already suspended when the writer resumes it, even if the
		-- write returns without yielding.
		task.defer(writerLoop, session)
	end
	local ok = coroutine.yield()
	return ok == true
end

local function startAutosave(session: Session)
	task.spawn(function()
		-- Random first offset so players who joined together don't all save on the same tick.
		task.wait(autosaveRandom:NextNumber(0, Game.AUTOSAVE_INTERVAL))
		while not session.released and not session.finished do
			requestWrite(session, false, "autosave")
			local profile = session.profile
			if not profile or profile.sessionLost then
				break
			end
			task.wait(Game.AUTOSAVE_INTERVAL)
		end
	end)
end

-- Final save + lock release. Idempotent; yields until the write is done.
local function releaseSession(session: Session, reason: string)
	if session.releasing then
		return
	end
	session.releasing = true
	local profile = session.profile
	if profile then
		-- Fired before `released` so handlers can still use Get() for last-second updates (e.g. playtime).
		DataService.Releasing:Fire(session.player, profile)
	end
	session.released = true
	local ok = requestWrite(session, true, reason)
	if not ok then
		warn(string.format("[DataService] final save failed for %s (%s)", session.key, reason))
	end
	dropSession(session)
end

----------------------------------------------------------------------------------------------------
-- Loading
----------------------------------------------------------------------------------------------------

type LoadStatus = "ok" | "locked" | "refused" | "error"

local function loadSession(session: Session)
	local player = session.player

	-- If this player rejoined this same server, our previous session's release may still be writing.
	-- It holds a lock with OUR JobId, so the lock check alone would not stop us loading stale data.
	local deadline = os.clock() + PREVIOUS_SESSION_TIMEOUT
	while true do
		local previous = sessionsByUserId[session.userId]
		if previous == nil or previous == session then
			break
		end
		if session.leaving or os.clock() > deadline then
			kick(player, KICK_LOCKED)
			dropSession(session)
			return
		end
		task.wait(0.25)
	end
	sessionsByUserId[session.userId] = session

	local maybeStore = store
	if not maybeStore then
		kick(player, KICK_UNAVAILABLE)
		dropSession(session)
		return
	end
	local activeStore: Store = maybeStore

	local status: LoadStatus = "error"
	local save: DataTemplate.Save? = nil
	local isNew = false
	local reason: string? = nil

	for attempt = 0, LOCKED_RETRIES do
		if attempt > 0 then
			task.wait(LOCKED_RETRY_DELAY)
		end
		if session.leaving or shuttingDown then
			dropSession(session) -- no lock was taken, nothing to release
			return
		end
		local ok, err = withRetries("load " .. session.key, function()
			activeStore.update(session.key, function(old: unknown): (Record?, { number }?)
				local record = asRecord(old)
				local lock = record.lock
				if lock and lock.jobId ~= JOB_ID and os.time() - lock.time < LOCK_STALE_AFTER then
					status = "locked" -- another live server owns it (probably mid-release)
					return nil
				end
				local prepared, why = DataTemplate.prepare(record.data)
				if not prepared then
					-- Newer schema or corrupt: never write, an older server must not clobber it.
					status = "refused"
					reason = why
					return nil
				end
				status = "ok"
				save = prepared
				isNew = record.data == nil
				record.data = prepared
				record.lock = newLock()
				return record, { session.userId }
			end)
		end)
		session.lastWrite = os.clock()
		if not ok then
			status = "error"
			reason = err
			break
		end
		if status ~= "locked" then
			break
		end
	end

	if status == "locked" then
		warn(string.format("[DataService] %s still locked by another server after retries", session.key))
		kick(player, KICK_LOCKED)
		dropSession(session)
		return
	elseif status == "refused" then
		warn(string.format("[DataService] refusing to load %s: %s", session.key, tostring(reason)))
		kick(player, KICK_REFUSED)
		dropSession(session)
		return
	end
	local loadedSave = save
	if status ~= "ok" or loadedSave == nil then
		warn(string.format("[DataService] failed to load %s: %s", session.key, tostring(reason)))
		kick(player, KICK_LOAD_FAILED)
		dropSession(session)
		return
	end

	local profile: Profile = {
		player = player,
		userId = session.userId,
		data = loadedSave,
		isNew = isNew,
		loaded = false,
		sessionLost = false,
	}
	session.profile = profile

	if session.leaving or shuttingDown then
		-- Player left (or server closing) while we were acquiring: hand the lock back right away.
		-- Data is written back unchanged (not even lastOnline, they never really played).
		session.releasing = true
		session.released = true
		session.releaseRequested = true
		performWrite(session, true, false, "abandoned load")
		dropSession(session)
		return
	end

	profile.loaded = true
	DataService.Loaded:Fire(player, profile)
	-- Full snapshot for the client. If its script is not listening yet, it asks again with RequestSync.
	DataService.Replicate(player)
	startAutosave(session)
end

----------------------------------------------------------------------------------------------------
-- Player lifecycle
----------------------------------------------------------------------------------------------------

local function onPlayerAdded(player: Player)
	if sessions[player] then
		return
	end
	local session: Session = {
		player = player,
		userId = player.UserId,
		key = KEY_PREFIX .. tostring(player.UserId),
		profile = nil,
		pendingReceipts = {},
		queued = nil,
		writerActive = false,
		releaseRequested = false,
		releasing = false,
		released = false,
		finished = false,
		leaving = false,
		lastWrite = -math.huge,
	}
	sessions[player] = session
	loadSession(session)
end

local function onPlayerRemoving(player: Player)
	local session = sessions[player]
	if not session then
		return
	end
	session.leaving = true
	local profile = session.profile
	if profile and profile.loaded then
		releaseSession(session, "leave")
	end
	-- Still loading: loadSession sees `leaving` and releases (or abandons) on its own.
end

local function onClose()
	shuttingDown = true
	for _, session in table.clone(sessions) do
		local profile = session.profile
		if profile and profile.loaded and not session.releasing then
			task.spawn(releaseSession, session, "shutdown")
		end
	end
	if store ~= nil and store.isMock then
		return -- the mock dies with the server anyway; don't stall closing Studio
	end
	-- Loading sessions release themselves (shuttingDown) and drop out of `sessions` too.
	local deadline = os.clock() + SHUTDOWN_TIMEOUT
	while next(sessions) ~= nil and os.clock() < deadline do
		task.wait(0.25)
	end
	if next(sessions) ~= nil then
		warn("[DataService] shutdown timed out with saves still in flight")
	end
end

----------------------------------------------------------------------------------------------------
-- Public API
----------------------------------------------------------------------------------------------------

function DataService.Start()
	assert(not started, "DataService.Start called twice")
	started = true
	store = resolveStore()
	Remotes.event("RequestSync").OnServerEvent:Connect(function(player)
		if Remotes.allow(player, "RequestSync", 0.2, 2) then
			DataService.Replicate(player) -- no-op until the profile is loaded; the load sends one itself
		end
	end)
	Players.PlayerAdded:Connect(onPlayerAdded)
	Players.PlayerRemoving:Connect(onPlayerRemoving)
	for _, player in Players:GetPlayers() do
		task.spawn(onPlayerAdded, player)
	end
	game:BindToClose(onClose)
end

-- nil unless loaded and not released.
function DataService.Get(player: Player): Profile?
	local session = sessions[player]
	if not session or session.released then
		return nil
	end
	local profile = session.profile
	if profile and profile.loaded then
		return profile
	end
	return nil
end

function DataService.WaitForProfile(player: Player, timeout: number): Profile?
	local deadline = os.clock() + timeout
	while true do
		local profile = DataService.Get(player)
		if profile then
			return profile
		end
		if player.Parent ~= Players or os.clock() >= deadline then
			return nil
		end
		task.wait(0.1)
	end
end

-- Yields. Serialised per player; returns true only if a write containing the current data succeeded.
function DataService.SaveNow(player: Player, reason: string): boolean
	local session = sessions[player]
	if not session then
		return false
	end
	local profile = session.profile
	if not profile or not profile.loaded or profile.sessionLost then
		return false
	end
	return requestWrite(session, false, reason)
end

function DataService.MarkReceiptPending(player: Player, purchaseId: string)
	local session = sessions[player]
	if session then
		session.pendingReceipts[purchaseId] = true
	end
end

function DataService.IsReceiptPending(player: Player, purchaseId: string): boolean
	local session = sessions[player]
	return session ~= nil and session.pendingReceipts[purchaseId] == true
end

-- Sends top-level save keys to the owning client. nil = whole save except `receipts`.
function DataService.Replicate(player: Player, keys: { string }?)
	local profile = DataService.Get(player)
	if not profile or player.Parent ~= Players then
		return
	end
	local fields = (profile.data :: any) :: { [string]: unknown }
	local payload: { [string]: unknown } = {}
	if keys then
		for _, key in keys do
			if key ~= "receipts" then
				payload[key] = fields[key]
			end
		end
	else
		for key, value in fields do
			if key ~= "receipts" then
				payload[key] = value
			end
		end
	end
	Remotes.event("DataSync"):FireClient(player, payload)
end

return DataService
