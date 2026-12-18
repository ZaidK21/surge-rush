--!nonstrict
-- LiveOpsService (ModuleScript) — ServerScriptService/Services/LiveOpsService
-- Surge events, weekend Rush Hour, login streak, weekly leaderboards, limited-time events.
--
-- Surge state is replicated through attributes on ReplicatedStorage.LiveOps:
--   SurgeDistrict (string, "" = none), SurgeStartsAt, SurgeEndsAt (unix time), RushHour (bool)
-- so every client's minimap/HUD reads the same thing without extra remotes.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CollectionService = game:GetService("CollectionService")
local DataStoreService = game:GetService("DataStoreService")
local UserService = game:GetService("UserService")

local LiveOpsConfig = require(ReplicatedStorage.Config.LiveOpsConfig)
local DistrictConfig = require(ReplicatedStorage.Config.DistrictConfig)
local CosmeticsConfig = require(ReplicatedStorage.Config.CosmeticsConfig)
local VehicleConfig = require(ReplicatedStorage.Config.VehicleConfig)
local Remotes = require(ReplicatedStorage.Shared.Remotes)
local Economy = require(ReplicatedStorage.Shared.Economy)
local DataService = require(script.Parent.DataService)
local DriverPassService = require(script.Parent.DriverPassService)
local MonetizationService = require(script.Parent.MonetizationService)

local LiveOpsService = {}
local state: Folder

local function notify(player, kind, text)
	Remotes.Get("Notify"):FireClient(player, kind, text)
end

-- ── Surge ────────────────────────────────────────────────────────────────────
function LiveOpsService.SurgeActive(districtId: string, t: number?): boolean
	t = t or os.time()
	return state:GetAttribute("SurgeDistrict") == districtId
		and t >= state:GetAttribute("SurgeStartsAt")
		and t < state:GetAttribute("SurgeEndsAt")
end

function LiveOpsService.RushHour(): boolean
	return state:GetAttribute("RushHour") == true
end

local function highestRankInServer(): number
	local best = 1
	for _, p in Players:GetPlayers() do
		local profile = DataService.Get(p)
		if profile and profile.Rank > best then
			best = profile.Rank
		end
	end
	return best
end

local function pickDistrict(previous: string): string?
	local choices = {}
	for _, d in DistrictConfig.Unlocked(highestRankInServer()) do
		if d.Id ~= previous and not table.find(LiveOpsConfig.Surge.ExcludedDistricts, d.Id) then
			table.insert(choices, d.Id)
		end
	end
	if #choices == 0 then
		return nil
	end
	return choices[math.random(#choices)]
end

-- Where a district is, for the minimap ring: any BasePart tagged "DistrictAnchor" with a
-- DistrictId attribute (placed by the map). No anchor -> no ring; the banner still names it.
local function districtCenter(districtId: string): Vector3?
	for _, part in CollectionService:GetTagged("DistrictAnchor") do
		if part:IsA("BasePart") and part:GetAttribute("DistrictId") == districtId then
			return part.Position
		end
	end
	return nil
end

local function surgeLoop()
	local S = LiveOpsConfig.Surge
	local previous = ""
	while true do
		task.wait(math.random(S.MinGapSeconds, S.MaxGapSeconds))
		local district = pickDistrict(previous)
		if district then
			previous = district
			local startsAt = os.time() + S.WarningSeconds
			state:SetAttribute("SurgeDistrict", district)
			state:SetAttribute("SurgeStartsAt", startsAt)
			state:SetAttribute("SurgeEndsAt", startsAt + S.DurationSeconds)
			state:SetAttribute("SurgeCenter", districtCenter(district))
			task.wait(S.WarningSeconds + S.DurationSeconds)
			state:SetAttribute("SurgeDistrict", "")
			state:SetAttribute("SurgeCenter", nil)
		end
	end
end

local function rushHourLoop()
	while true do
		state:SetAttribute("RushHour", Economy.RushHourActive(os.time()))
		task.wait(30)
	end
end

-- ── Login streak ─────────────────────────────────────────────────────────────
local function streakReward(player, profile, dayIndex: number)
	local day = LiveOpsConfig.Streak.Days[dayIndex]
	local scale = 1 + LiveOpsConfig.Streak.RankScale * (profile.Rank - 1)
	local parts = {}
	if day.Cash then
		local cash = math.floor(day.Cash * scale)
		profile.Cash += cash
		table.insert(parts, `{cash} cash`)
	end
	if day.PassXp then
		DriverPassService.AddXp(player, day.PassXp)
		table.insert(parts, `{day.PassXp} Pass XP`)
	end
	if day.Cosmetic == CosmeticsConfig.RandomSolidPaintToken then
		local options = {}
		for id, c in CosmeticsConfig.Items do
			if c.Kind == "Paint" and c.Source == "Cash" and not profile.Cosmetics[id] then
				table.insert(options, id)
			end
		end
		table.sort(options)
		if #options > 0 then
			local id = options[math.random(#options)]
			profile.Cosmetics[id] = true
			table.insert(parts, CosmeticsConfig.Get(id).DisplayName .. " paint")
		else
			profile.Cash += math.floor(3000 * scale)
			table.insert(parts, "bonus cash")
		end
	elseif day.Cosmetic and not profile.Streak.SignGiven then
		profile.Cosmetics[day.Cosmetic] = true
		profile.Streak.SignGiven = true
		table.insert(parts, CosmeticsConfig.Get(day.Cosmetic).DisplayName)
	end
	DriverPassService.AddXp(player, require(ReplicatedStorage.Config.DriverPassConfig).Xp.StreakDay)
	notify(player, "Streak", `Day {profile.Streak.Count} streak: ` .. table.concat(parts, ", "))
end

local function claimStreak(player: Player)
	local profile = DataService.Get(player)
	if not profile then
		return
	end
	local new, dayIndex = Economy.StreakStep(profile.Streak, Economy.UtcDay(os.time()))
	if not dayIndex then
		return
	end
	profile.Streak = new
	streakReward(player, profile, dayIndex)
	DataService.Changed(player)
end

-- Streak Saver product. Its prompt is refused unless there is something to save (canRepair), so a purchase never
-- does nothing: either today's join popup already reset the streak (give the lost days back), or the gap is still
-- open (treat yesterday as claimed so the next claim continues the streak).
local function canRepair(profile): boolean
	local s, today = profile.Streak, Economy.UtcDay(os.time())
	return (s.Broken or 0) > 0 and s.BrokenDay == today
		or s.Count > 0 and today - s.LastDay > 1 + LiveOpsConfig.Streak.GraceDays
end

local function repairStreak(_player, profile)
	local s, today = profile.Streak, Economy.UtcDay(os.time())
	if (s.Broken or 0) > 0 and s.BrokenDay == today then
		s.Count += s.Broken
		s.Broken, s.BrokenDay = nil, nil
	elseif today - s.LastDay > 1 + LiveOpsConfig.Streak.GraceDays then
		s.LastDay = today - 1
	end
end

-- ── Weekly leaderboards ──────────────────────────────────────────────────────
local boards = {}

local function boardStore(id: string, weekKey: string)
	local name = (if RunService:IsStudio() then "studio_" else "") .. `lb_{id}_{weekKey}` -- Studio never touches live boards
	if not boards[name] then
		boards[name] = DataStoreService:GetOrderedDataStore(name)
	end
	return boards[name]
end

-- Rolls the weekly counters; returns true if a new week began.
local function rollWeek(profile): boolean
	local key = Economy.WeekKey(os.time())
	if profile.Weekly.Key == key then
		return false
	end
	if profile.Weekly.Key ~= "" then
		table.insert(profile.PendingRewards, { Kind = "Leaderboard", Week = profile.Weekly.Key })
	end
	profile.Weekly = { Key = key, CashEarned = 0, BestFiveStarStreak = 0, CriminalEscapes = 0, SurgeTrips = 0 }
	return true
end

function LiveOpsService.AddWeekly(player: Player, stat: string, value: number, mode: "add" | "max")
	local profile = DataService.Get(player)
	if not profile then
		return
	end
	rollWeek(profile)
	if mode == "max" then
		profile.Weekly[stat] = math.max(profile.Weekly[stat] or 0, value)
	else
		profile.Weekly[stat] = (profile.Weekly[stat] or 0) + value
	end
end

local function pushScores(player: Player)
	local profile = DataService.Get(player)
	if not profile then
		return
	end
	rollWeek(profile)
	for _, b in LiveOpsConfig.Leaderboards do
		local v = math.floor(profile.Weekly[b.Stat] or 0)
		if v > 0 then
			pcall(function()
				boardStore(b.Id, profile.Weekly.Key):SetAsync(tostring(player.UserId), v)
			end)
		end
	end
end

-- Pays leaderboard places for finished weeks (rank lookup is best-effort: top 100 only).
local function payPending(player: Player, profile)
	local keep = {}
	local snapshot = table.clone(profile.PendingRewards)
	for _, r in snapshot do
		if r.Kind == "Leaderboard" then
			local best = math.huge
			for _, b in LiveOpsConfig.Leaderboards do
				local ok, pages = pcall(function()
					return boardStore(b.Id, r.Week):GetSortedAsync(false, 100)
				end)
				if ok then
					for i, entry in pages:GetCurrentPage() do
						if entry.key == tostring(player.UserId) then
							best = math.min(best, i)
						end
					end
				else
					table.insert(keep, r) -- try again next join
					best = nil
					break
				end
			end
			if best and best < math.huge then
				for _, tier in LiveOpsConfig.LeaderboardRewards do
					if best <= tier.MaxPlace then
						profile.Cash += tier.Cash
						for _, c in tier.Cosmetics or {} do
							profile.Cosmetics[c] = true
						end
						notify(player, "Leaderboard", `Week {r.Week}: you placed #{best}! +{tier.Cash} cash`)
						break
					end
				end
			end
		end
	end
	-- remove only what this pass handled: rollWeek can add an entry while GetSortedAsync yields
	for i = #profile.PendingRewards, 1, -1 do
		local r = profile.PendingRewards[i]
		if table.find(snapshot, r) and not table.find(keep, r) then
			table.remove(profile.PendingRewards, i)
		end
	end
end

function LiveOpsService.GetLeaderboards(): any
	local out = {}
	for _, b in LiveOpsConfig.Leaderboards do
		local rows = {}
		local ok, pages = pcall(function()
			return boardStore(b.Id, Economy.WeekKey(os.time())):GetSortedAsync(false, LiveOpsConfig.LeaderboardShowTop)
		end)
		if ok then
			local page = pages:GetCurrentPage()
			local ids = {}
			for _, entry in page do
				table.insert(ids, tonumber(entry.key))
			end
			local names = {}
			pcall(function()
				for _, info in UserService:GetUserInfosByUserIdsAsync(ids) do
					names[info.Id] = info.DisplayName
				end
			end)
			for i, entry in page do
				table.insert(rows, { Place = i, UserId = tonumber(entry.key), Name = names[tonumber(entry.key)] or "Driver", Value = entry.value })
			end
		end
		out[b.Id] = { DisplayName = b.DisplayName, Rows = rows }
	end
	return out
end

-- ── Limited-time events ──────────────────────────────────────────────────────
function LiveOpsService.ActiveEvent(t: number?): any
	t = t or os.time()
	for _, e in LiveOpsConfig.Events do
		local start = Economy.ParseUtcDate(e.StartUtc)
		if t >= start and t < start + e.Days * 86400 then
			return e
		end
	end
	return nil
end

function LiveOpsService.EventRecord(profile, event)
	profile.Events[event.Id] = profile.Events[event.Id] or { Tokens = 0, Quests = {}, Claimed = {} }
	return profile.Events[event.Id]
end

function LiveOpsService.AddTokens(player: Player, amount: number)
	local profile = DataService.Get(player)
	local event = LiveOpsService.ActiveEvent()
	if profile and event and amount > 0 then
		local rec = LiveOpsService.EventRecord(profile, event)
		rec.Tokens += amount
	end
end

local function buyEventCar(player: Player)
	local profile = DataService.Get(player)
	local event = LiveOpsService.ActiveEvent()
	if not profile or not event or not event.Car then
		return
	end
	local rec = LiveOpsService.EventRecord(profile, event)
	local carId = event.Car.Id
	if profile.Owned[carId] then
		return
	end
	if rec.Tokens < event.Car.TokenPrice then
		notify(player, "Error", `You need {event.Car.TokenPrice} {event.Token}`)
		return
	end
	rec.Tokens -= event.Car.TokenPrice
	profile.Owned[carId] = true
	profile.Cars[carId] = Economy.NewCarRecord(carId)
	notify(player, "Purchase", `{VehicleConfig.Get(carId).DisplayName} earned!`)
	DataService.Changed(player)
end

function LiveOpsService.Start()
	state = Instance.new("Folder")
	state.Name = "LiveOps"
	state:SetAttribute("SurgeDistrict", "")
	state:SetAttribute("SurgeStartsAt", 0)
	state:SetAttribute("SurgeEndsAt", 0)
	state:SetAttribute("RushHour", false)
	local event = LiveOpsService.ActiveEvent()
	state:SetAttribute("EventId", event and event.Id or "")
	state.Parent = ReplicatedStorage

	task.spawn(surgeLoop)
	task.spawn(rushHourLoop)

	Remotes.Get("ClaimStreak").OnServerEvent:Connect(claimStreak)
	Remotes.Get("BuyEventCar").OnServerEvent:Connect(buyEventCar)
	-- one fetch at a time, shared by every caller: per-call fetches let a spammer use up the leaderboard read budget
	local lbCache, lbAt, lbBusy = nil, -math.huge, false
	Remotes.Get("GetLeaderboards").OnServerInvoke = function()
		if not lbBusy and (not lbCache or os.clock() - lbAt > 60) then
			lbBusy, lbAt = true, os.clock()
			local ok, result = pcall(LiveOpsService.GetLeaderboards)
			if ok then
				lbCache = result
			end
			lbBusy = false
		end
		while lbBusy do
			task.wait(0.2)
		end
		return lbCache
	end
	MonetizationService.OnGrant("StreakRepair", repairStreak)
	MonetizationService.OnCanBuy("StreakRepair", function(_player, profile)
		return if canRepair(profile) then nil else "Your streak doesn't need saving."
	end)

	DataService.Loaded:Connect(function(player, profile)
		rollWeek(profile)
		task.spawn(payPending, player, profile)
		-- Offer today's streak reward (client shows the popup and calls ClaimStreak).
		local _, dayIndex = Economy.StreakStep(profile.Streak, Economy.UtcDay(os.time()))
		if dayIndex then
			Remotes.Get("StreakOffered"):FireClient(player, dayIndex, LiveOpsConfig.Streak.Days[dayIndex])
		end
	end)
	DataService.Releasing:Connect(function(player)
		pushScores(player)
	end)
	task.spawn(function()
		while true do
			task.wait(300) -- push scores every 5 min (1 write per board per player)
			for _, p in Players:GetPlayers() do
				task.spawn(pushScores, p)
			end
		end
	end)
end

return LiveOpsService
