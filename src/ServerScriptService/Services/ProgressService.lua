--!nonstrict
-- ProgressService (ModuleScript) — ServerScriptService/Services/ProgressService
-- Turns game facts (GameEvents) into progress:
--   cash + rating history, rank EXP (class + surge bonus), tier rewards, rank-up cash and
--   class unlocks, Ascendant Levels, car mastery, daily/weekly quests, promotion trials,
--   Driver Pass XP, weekly leaderboard stats, event tokens and event quests.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local RankConfig = require(ReplicatedStorage.Config.RankConfig)
local VehicleConfig = require(ReplicatedStorage.Config.VehicleConfig)
local QuestConfig = require(ReplicatedStorage.Config.QuestConfig)
local TuningConfig = require(ReplicatedStorage.Config.TuningConfig)
local GameConfig = require(ReplicatedStorage.Config.GameConfig)
local DriverPassConfig = require(ReplicatedStorage.Config.DriverPassConfig)
local Remotes = require(ReplicatedStorage.Shared.Remotes)
local Economy = require(ReplicatedStorage.Shared.Economy)
local Objectives = require(ReplicatedStorage.Shared.Objectives)
local TripMath = require(ReplicatedStorage.Shared.TripMath)
local DataService = require(script.Parent.DataService)
local GameEvents = require(script.Parent.GameEvents)
local DriverPassService = require(script.Parent.DriverPassService)
local LiveOpsService = require(script.Parent.LiveOpsService)

local ProgressService = {}

local function notify(player, kind, text)
	Remotes.Get("Notify"):FireClient(player, kind, text)
end

-- ── Rank events ──────────────────────────────────────────────────────────────
local function handleRankEvents(player, profile, events)
	for _, e in events do
		if e.Kind == "Tier" then
			local rank = RankConfig.Ranks[e.Rank]
			local reward = math.floor(rank.ExpToNext / rank.Tiers * 0.25) -- small cash nudge per tier (tools/pacing.py TIER_CASH)
			profile.Cash += reward
			Remotes.Get("TierReached"):FireClient(player, e.Rank, e.Tier, reward)
		elseif e.Kind == "RankUp" then
			local rank = RankConfig.Ranks[e.Rank]
			profile.Cash += rank.RankUpCash
			local msg = `Promoted to {rank.Name}! +{rank.RankUpCash} cash`
			if rank.UnlocksClass then
				msg ..= ` · {VehicleConfig.Classes[rank.UnlocksClass].DisplayName} cars are now at the dealership`
			end
			notify(player, "RankUp", msg)
			profile.TrialProgress = 0
		elseif e.Kind == "AscendantLevel" then
			DriverPassService.AddXp(player, DriverPassConfig.Xp.AscendantLevel)
			if e.Level == 25 then
				profile.Cosmetics["title_legend"] = true
			end
			profile.Cosmetics["sign_ascendant"] = true
			notify(player, "RankUp", `Ascendant Level {e.Level}`)
		end
	end
end

function ProgressService.AddExp(player: Player, amount: number)
	local profile = DataService.Get(player)
	if profile then
		handleRankEvents(player, profile, Economy.AddExp(profile, amount))
	end
end

-- ── Mastery ──────────────────────────────────────────────────────────────────
local function addMastery(player, profile, vehicleId, mxp)
	local car = profile.Cars[vehicleId]
	if not car then
		return
	end
	for _, level in Economy.AddMxp(car, mxp) do
		local r = TuningConfig.Mastery.Rewards[level]
		if r then
			if r.Kind == "Cash" then
				profile.Cash += r.Amount
			elseif r.Kind == "Cosmetic" then
				car.Unlocked[r.Id] = true
			elseif r.Kind == "PassXp" then
				DriverPassService.AddXp(player, r.Amount)
			elseif r.Kind == "Perk" then
				car.Perks = car.Perks or {}
				car.Perks[r.Stat] = (car.Perks[r.Stat] or 0) + r.Value
			elseif r.Kind == "Badge" then
				car.Mastered = true
			end
		end
		notify(player, "Mastery", `{VehicleConfig.Get(vehicleId).DisplayName} mastery {level}`)
	end
end

-- ── Quests ───────────────────────────────────────────────────────────────────
local function roll(pool, count, rank, seed)
	local eligible = {}
	for _, q in pool do
		if q.MinRank <= rank then
			table.insert(eligible, q)
		end
	end
	local rng = Random.new(seed)
	local picked = {}
	while #picked < count and #eligible > 0 do
		table.insert(picked, table.remove(eligible, rng:NextInteger(1, #eligible)))
	end
	return picked
end

local function questRecord(q)
	return { Id = q.Id, Progress = 0, Done = false, Claimed = false }
end

-- Rolls new daily/weekly quests when the reset time has passed.
local function refreshQuests(player, profile)
	local Q = profile.Quests
	local now = os.time()
	local today = Economy.UtcDay(now - QuestConfig.Daily.ResetHourUTC * 3600)
	if Q.DailyDay ~= today then
		Q.DailyDay = today
		Q.Daily = {}
		for _, q in roll(QuestConfig.Daily.Pool, QuestConfig.Daily.ActiveCount, profile.Rank, player.UserId + today) do
			table.insert(Q.Daily, questRecord(q))
		end
	end
	local week = Economy.WeekKey(now)
	if Q.WeeklyKey ~= week then
		Q.WeeklyKey = week
		Q.Weekly = {}
		for _, q in roll(QuestConfig.Weekly.Pool, QuestConfig.Weekly.ActiveCount, profile.Rank, player.UserId + today * 7) do
			table.insert(Q.Weekly, questRecord(q))
		end
	end
end

local questById = {}
for _, q in QuestConfig.Daily.Pool do
	questById[q.Id] = q
end
for _, q in QuestConfig.Weekly.Pool do
	questById[q.Id] = q
end

local function progressQuests(profile, fact)
	for _, list in { profile.Quests.Daily, profile.Quests.Weekly } do
		for _, rec in list do
			local q = questById[rec.Id]
			if q and not rec.Done then
				rec.Progress = Objectives.Apply(q.Objective, q.Filter, rec, fact)
				rec.Done = rec.Progress >= q.Target
			end
		end
	end
end

local function claimQuest(player: Player, questId: any)
	local profile = DataService.Get(player)
	if not profile or type(questId) ~= "string" then
		return
	end
	refreshQuests(player, profile)
	for listName, list in { Daily = profile.Quests.Daily, Weekly = profile.Quests.Weekly } do
		for _, rec in list do
			if rec.Id == questId and rec.Done and not rec.Claimed then
				local q = questById[questId]
				local scale = 1 + QuestConfig.RankRewardScale * (profile.Rank - 1)
				rec.Claimed = true
				profile.Cash += math.floor(q.RewardCash * scale)
				handleRankEvents(player, profile, Economy.AddExp(profile, math.floor(q.RewardExp * scale)))
				DriverPassService.AddXp(player, if listName == "Daily" then DriverPassConfig.Xp.DailyQuest else DriverPassConfig.Xp.WeeklyQuest)
				DataService.Changed(player)
				return
			end
		end
	end
end

-- ── Promotion trial ──────────────────────────────────────────────────────────
local function progressTrial(player, profile, fact)
	local rank = RankConfig.Ranks[profile.Rank]
	local trial = rank and rank.PromotionTrial
	if not trial or profile.TrialPassed then
		return
	end
	local rec = { Progress = profile.TrialProgress or 0, Seen = profile.TrialSeen }
	profile.TrialProgress = Objectives.Apply(trial.Objective, trial.Filter, rec, fact)
	profile.TrialSeen = rec.Seen
	Remotes.Get("TrialUpdated"):FireClient(player, trial.Title, profile.TrialProgress, trial.Target)
	if profile.TrialProgress >= trial.Target then
		profile.TrialPassed = true
		notify(player, "Trial", `Trial passed: {trial.Title}`)
		handleRankEvents(player, profile, Economy.TryPromote(profile))
	end
end

-- ── Events ───────────────────────────────────────────────────────────────────
local function progressEvent(player, profile, fact)
	local event = LiveOpsService.ActiveEvent()
	if not event then
		return
	end
	local rec = LiveOpsService.EventRecord(profile, event)
	if fact.Kind == "Trip" then
		rec.Tokens += event.TokensPerTrip or 0
	end
	for _, q in event.Quests do
		local qr = rec.Quests[q.Id] or { Progress = 0 }
		if not rec.Claimed[q.Id] then
			qr.Progress = Objectives.Apply(q.Objective, q.Filter, qr, fact)
			if qr.Progress >= q.Target then
				rec.Claimed[q.Id] = true
				rec.Tokens += q.Tokens
				notify(player, "Event", `{q.Title} complete: +{q.Tokens} {event.Token}`)
			end
		end
		rec.Quests[q.Id] = qr
	end
end

-- ── Trip completed ───────────────────────────────────────────────────────────
local function onTrip(player: Player, s)
	local profile = DataService.Get(player)
	if not profile then
		return
	end
	refreshQuests(player, profile)
	local fact = { Kind = "Trip", Summary = s }

	-- Cash + rating (riders who don't rate — getaway crews — leave the rating and streak alone)
	local rated = s.Rated ~= false
	profile.Cash += s.Fare + s.Tip
	if rated then
		table.insert(profile.RatingHistory, s.Stars)
		while #profile.RatingHistory > GameConfig.Rating.RollingWindow do
			table.remove(profile.RatingHistory, 1)
		end
	end

	-- Stats
	local st = profile.Stats
	st.Trips += 1
	st.KmDriven += s.Km
	if rated then
		st.FiveStarStreak = if s.Stars >= 5 then st.FiveStarStreak + 1 else 0
	end
	st.CarsDriven[s.VehicleId] = true

	-- EXP
	local exp = math.floor(s.BaseExp * Economy.ExpMultiplier(s.VehicleId, s.Surge))
	handleRankEvents(player, profile, Economy.AddExp(profile, exp))

	-- Mastery: 1 + km driven on the trip
	addMastery(player, profile, s.VehicleId, 1 + s.Km)

	-- Driver Pass
	local X = DriverPassConfig.Xp
	DriverPassService.AddXp(player, X.Trip + (if rated and s.Stars >= 5 then X.FiveStarTrip else 0) + (if s.Surge then X.SurgeTrip else 0))

	-- Weekly leaderboards
	LiveOpsService.AddWeekly(player, "CashEarned", s.Fare + s.Tip, "add")
	LiveOpsService.AddWeekly(player, "BestFiveStarStreak", st.FiveStarStreak, "max")
	if s.Surge then
		LiveOpsService.AddWeekly(player, "SurgeTrips", 1, "add")
	end

	progressQuests(profile, fact)
	progressTrial(player, profile, fact)
	progressEvent(player, profile, fact)
	DataService.Changed(player)
end

-- A ride cancelled after pickup: no pay, but the rider's rating counts (so cancelling can't
-- be used to dodge a bad rating) and the 5-star streak ends.
local function onCancelled(player: Player, s)
	local profile = DataService.Get(player)
	if not profile or type(s.Stars) ~= "number" then
		return
	end
	table.insert(profile.RatingHistory, s.Stars)
	while #profile.RatingHistory > GameConfig.Rating.RollingWindow do
		table.remove(profile.RatingHistory, 1)
	end
	profile.Stats.FiveStarStreak = 0
	DataService.Changed(player)
end

-- Caught on a getaway: cash fine + a slice of the rank bar (never de-ranks).
local function onBusted(player: Player)
	local profile = DataService.Get(player)
	if not profile then
		return
	end
	local fine, expLost, ascendant = TripMath.BustPenalty(profile)
	profile.Cash -= fine
	if ascendant then
		profile.AscExp -= expLost
	else
		profile.Exp -= expLost
	end
	Remotes.Get("Busted"):FireClient(player, fine, expLost)
	notify(player, "Error", `Busted! Fined {fine} cash and {expLost} EXP.`)
	DataService.Changed(player)
end

local function onEscape(player: Player)
	local profile = DataService.Get(player)
	if not profile then
		return
	end
	local fact = { Kind = "Escape" }
	LiveOpsService.AddWeekly(player, "CriminalEscapes", 1, "add")
	progressQuests(profile, fact)
	progressTrial(player, profile, fact)
	progressEvent(player, profile, fact)
	DataService.Changed(player)
end

function ProgressService.Start()
	GameEvents.TripCompleted:Connect(onTrip)
	GameEvents.CriminalEscaped:Connect(onEscape)
	GameEvents.TripCancelled:Connect(onCancelled)
	GameEvents.Busted:Connect(onBusted)
	Remotes.Get("ClaimQuest").OnServerEvent:Connect(claimQuest)
	DataService.Loaded:Connect(function(player, profile)
		refreshQuests(player, profile)
		-- A rating that recovered, or a trial passed last session, may release a promotion.
		handleRankEvents(player, profile, Economy.TryPromote(profile))
		DataService.Changed(player)
	end)
	-- Quests roll over at midnight for players who stay online.
	task.spawn(function()
		while true do
			task.wait(60)
			for _, p in Players:GetPlayers() do
				local profile = DataService.Get(p)
				if profile then
					local before = profile.Quests.DailyDay .. profile.Quests.WeeklyKey
					refreshQuests(p, profile)
					if profile.Quests.DailyDay .. profile.Quests.WeeklyKey ~= before then
						Remotes.Get("QuestsUpdated"):FireClient(p)
						DataService.Changed(p)
					end
				end
			end
		end
	end)
end

return ProgressService
