--!nonstrict
-- DataService (ModuleScript) — ServerScriptService/Services/DataService
-- The ONLY module that touches player DataStores.
--   * One key per player, read-modify-write through UpdateAsync only.
--   * Session lock: a server claims the profile on join (JobId + time) and releases it on
--     leave/shutdown. If another server holds a fresh lock we retry, then kick with a
--     friendly message — loading anyway is how item dupes happen.
--   * Autosave staggered per player, plus save on leave and on BindToClose.
--   * If a load FAILS the player is kicked, never given a blank profile (that would
--     overwrite their real save on the next autosave).
--   * Schema is versioned; MIGRATIONS upgrade old saves inside the claiming UpdateAsync.
-- Gameplay code reads/writes the in-memory profile via DataService.Get(player) and then
-- calls DataService.Changed(player) so the client gets a fresh snapshot.

local Players = game:GetService("Players")
local DataStoreService = game:GetService("DataStoreService")
local RunService = game:GetService("RunService")
local HttpService = game:GetService("HttpService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local GameConfig = require(ReplicatedStorage.Config.GameConfig)
local Remotes = require(ReplicatedStorage.Shared.Remotes)
local Signal = require(ReplicatedStorage.Shared.Signal)
local Economy = require(ReplicatedStorage.Shared.Economy)
local SettingsSchema = require(ReplicatedStorage.Shared.SettingsSchema)

local CFG = GameConfig.DataStore
local CURRENT_VERSION = 1
local LOCK_STALE = math.max(CFG.SessionLockTimeout, CFG.AutosaveInterval * 3)
local JOB_ID = if RunService:IsStudio() then "studio-" .. HttpService:GenerateGUID(false) else game.JobId

local DataService = {}
DataService.Loaded = Signal.new() -- (player, profile)
DataService.Releasing = Signal.new() -- (player, profile) just before the final save

local store = nil
local profiles: { [Player]: any } = {}
local saving: { [Player]: boolean } = {}
local shuttingDown = false

local function defaultProfile(): any
	return {
		version = CURRENT_VERSION,
		Cash = 0,
		Rank = 1,
		Exp = 0,
		BankedExp = 0,
		TrialPassed = false,
		TrialProgress = 0,
		AscLevel = 0,
		AscExp = 0,
		RatingHistory = {}, -- last N trip stars (GameConfig.Rating.RollingWindow)
		Owned = { starter_sedan = true },
		Equipped = "starter_sedan",
		Cars = { starter_sedan = Economy.NewCarRecord("starter_sedan") },
		Cosmetics = {}, -- account-wide owned cosmetics: [id] = true
		Title = nil,
		Pass = { Season = "", Xp = 0, Premium = false, Claimed = { Free = {}, Premium = {} } },
		Streak = { LastDay = 0, Count = 0, Weeks = 0, SignGiven = false },
		Quests = { DailyDay = -1, Daily = {}, WeeklyKey = "", Weekly = {} },
		Weekly = { Key = "", CashEarned = 0, BestFiveStarStreak = 0, CriminalEscapes = 0, SurgeTrips = 0 },
		PendingRewards = {}, -- leaderboard payouts etc. waiting for the next join
		Events = {}, -- [eventId] = { Tokens, Quests = { [questId] = progress }, Claimed = {} }
		Stats = { Trips = 0, FiveStarStreak = 0, KmDriven = 0, CarsDriven = {} },
		Receipts = {}, -- recent PurchaseIds, newest last (capped)
		Settings = SettingsSchema.Defaults(), -- the gear in the menu (Shared/SettingsSchema)
		Sessions = 0, -- joins so far (first-sessions-only hints)
		Coins = {}, -- Surge coins found: [coinId] = true (StuntService)
	}
end

-- [fromVersion] = function(data) ... return data end
local MIGRATIONS: { [number]: (any) -> any } = {}

local function deepCopy(t)
	if type(t) ~= "table" then
		return t
	end
	local out = {}
	for k, v in t do
		out[k] = deepCopy(v)
	end
	return out
end

-- Fill fields added to the default after a save was written (non-destructive).
local function reconcile(data, template)
	for k, v in template do
		if data[k] == nil then
			data[k] = deepCopy(v)
		elseif type(v) == "table" and type(data[k]) == "table" and next(v) ~= nil and #v == 0 then
			reconcile(data[k], v)
		end
	end
end

local function migrate(data)
	data.version = data.version or 1
	if data.version > CURRENT_VERSION then
		-- saved by a newer server: this older code must not load it and write it back (the player is kicked to rejoin)
		error(`data version {data.version} is newer than this server's {CURRENT_VERSION}`)
	end
	while data.version < CURRENT_VERSION do
		local step = MIGRATIONS[data.version]
		if not step then
			error(`missing migration from v{data.version}`)
		end
		data = step(data)
		data.version += 1
	end
	return data
end

local function withRetry(attempts: number, fn: () -> any): (boolean, any)
	local wait = CFG.RetryBaseDelay
	local lastErr
	for attempt = 1, attempts do
		local ok, result = pcall(fn)
		if ok then
			return true, result
		end
		lastErr = result
		warn(`[DataService] attempt {attempt}/{attempts} failed: {result}`)
		if attempt < attempts then
			task.wait(wait)
			wait = math.min(wait * 2, 16)
		end
	end
	return false, lastErr
end

local function keyFor(player: Player): string
	return "u_" .. player.UserId
end

-- Claim + load in one UpdateAsync. Returns profile, or nil + reason ("locked" / "error").
local function claim(player: Player): (any, string?)
	local lockedBy = nil
	local loaded = nil
	local ok, err = withRetry(CFG.MaxRetries, function()
		lockedBy, loaded = nil, nil
		store:UpdateAsync(keyFor(player), function(old)
			local data = old
			if data == nil then
				data = defaultProfile()
			end
			local lock = data.lock
			local now = os.time()
			if lock and lock.JobId ~= JOB_ID and now - (lock.Time or 0) < LOCK_STALE then
				lockedBy = lock.JobId
				return nil -- abort the write; someone else owns it
			end
			if lock and lock.JobId == JOB_ID then
				-- our own lock: only ours to take once the last visit's final save is done (a quick rejoin to the
				-- same server loaded the data from before that save, then overwrote it)
				for p in profiles do
					if p ~= player and p.UserId == player.UserId then
						lockedBy = JOB_ID
						return nil
					end
				end
			end
			data = migrate(data)
			reconcile(data, defaultProfile())
			data.lock = { JobId = JOB_ID, Time = now }
			loaded = data
			return data
		end)
	end)
	if not ok then
		return nil, "error: " .. tostring(err)
	end
	if lockedBy then
		return nil, "locked"
	end
	return loaded, nil
end

-- Writes the in-memory profile; release=true clears the lock.
local function save(player: Player, release: boolean): boolean
	local profile = profiles[player]
	if not profile or not store then
		return false
	end
	while saving[player] do
		task.wait(0.1)
	end
	-- An autosave queued behind the leave save must not write again: it would put the lock back
	-- and lock the player out of their next server.
	if not release and (profiles[player] ~= profile or shuttingDown) then
		return false
	end
	saving[player] = true
	local lost = false
	local ok = withRetry(CFG.MaxRetries, function()
		store:UpdateAsync(keyFor(player), function(old)
			if old and old.lock and old.lock.JobId ~= JOB_ID then
				-- Another server took over (our lock went stale). Never overwrite it.
				warn(`[DataService] lock lost for {player.UserId}; not saving`)
				lost = true
				return nil
			end
			lost = false
			local data = deepCopy(profile)
			data.lock = if release then nil else { JobId = JOB_ID, Time = os.time() }
			return data
		end)
	end)
	saving[player] = nil
	return ok and not lost -- a cancelled write is not a save (Robux purchases retry on false)
end

function DataService.Get(player: Player): any
	return profiles[player]
end

-- Force a save now (used after Robux purchases). Returns true on success.
function DataService.SaveNow(player: Player): boolean
	return save(player, false)
end

-- Client-safe snapshot (no lock, no receipts).
function DataService.Snapshot(profile: any): any
	local s = deepCopy(profile)
	s.lock = nil
	s.Receipts = nil
	s.OverallRating = Economy.OverallRating(profile)
	return s
end

local pendingPush: { [Player]: boolean } = {}
-- Mark the profile dirty; the client snapshot is pushed at most ~5 times a second.
function DataService.Changed(player: Player)
	if pendingPush[player] then
		return
	end
	pendingPush[player] = true
	task.delay(0.2, function()
		pendingPush[player] = nil
		local p = profiles[player]
		if p and player.Parent then
			Remotes.Get("ProfileUpdated"):FireClient(player, DataService.Snapshot(p))
		end
	end)
end

local function onPlayerAdded(player: Player)
	if not store then
		player:Kick("Saving is unavailable on this server. Please rejoin in a moment.")
		return
	end
	local profile, reason
	for attempt = 1, 5 do
		profile, reason = claim(player)
		if profile or reason ~= "locked" then
			break
		end
		task.wait(attempt * 2) -- the old server may still be releasing
	end
	if not player.Parent then
		if profile then
			profiles[player] = profile
			save(player, true)
			profiles[player] = nil
		end
		return
	end
	if not profile then
		player:Kick(if reason == "locked"
			then "Your data is still saving from your last server. Please rejoin in a moment."
			else "Your data couldn't load. Please rejoin.")
		return
	end
	profiles[player] = profile
	profile.Sessions = (tonumber(profile.Sessions) or 0) + 1
	profile.Settings = SettingsSchema.Sanitize(profile.Settings, nil)
	DataService.Loaded:Fire(player, profile)
	DataService.Changed(player)

	-- Staggered autosave
	local offset = player.UserId % CFG.AutosaveInterval
	task.delay(offset, function()
		while profiles[player] == profile and not shuttingDown do
			save(player, false)
			task.wait(CFG.AutosaveInterval)
		end
	end)
end

local function onPlayerRemoving(player: Player)
	local profile = profiles[player]
	if not profile then
		return
	end
	DataService.Releasing:Fire(player, profile)
	save(player, true)
	profiles[player] = nil
end

function DataService.Start()
	local ok, result = pcall(function()
		-- Studio gets its own store: test keys and fake trips must never reach a real profile or the leaderboards
		return DataStoreService:GetDataStore(CFG.Name .. (if RunService:IsStudio() then "_Studio" else ""))
	end)
	if ok then
		store = result
	else
		warn("[DataService] DataStore unavailable (enable Studio API access?): " .. tostring(result))
	end

	local lastProfile: { [Player]: number } = {}
	Remotes.Get("GetProfile").OnServerInvoke = function(player)
		local now = os.clock()
		if lastProfile[player] and now - lastProfile[player] < 0.5 then
			return nil -- a full deep copy per call: don't let a spammer burn server time
		end
		lastProfile[player] = now
		local p = profiles[player]
		return p and DataService.Snapshot(p) or nil
	end

	-- Settings: the client sends the keys it changed; only a clean copy is ever stored. No snapshot
	-- push (the client already shows what it sent); the next autosave writes it.
	local lastSettings: { [Player]: number } = {}
	Remotes.Get("SaveSettings").OnServerEvent:Connect(function(player, raw)
		local p = profiles[player]
		local now = os.clock()
		if not p or type(raw) ~= "table" or (lastSettings[player] and now - lastSettings[player] < 0.5) then
			return
		end
		lastSettings[player] = now
		p.Settings = SettingsSchema.Sanitize(raw, p.Settings)
	end)
	Players.PlayerRemoving:Connect(function(player)
		lastSettings[player] = nil
		lastProfile[player] = nil
	end)

	Players.PlayerAdded:Connect(onPlayerAdded)
	Players.PlayerRemoving:Connect(onPlayerRemoving)
	for _, p in Players:GetPlayers() do
		task.spawn(onPlayerAdded, p)
	end

	game:BindToClose(function()
		shuttingDown = true
		local remaining = 0
		for player in profiles do
			remaining += 1
			task.spawn(function()
				save(player, true)
				remaining -= 1
			end)
		end
		local deadline = os.clock() + (if RunService:IsStudio() then 3 else 25)
		while remaining > 0 and os.clock() < deadline do
			task.wait(0.1)
		end
	end)
end

-- Exposed for tests
DataService._defaultProfile = defaultProfile

return DataService
