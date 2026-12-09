--!strict
-- LiveOpsConfig (ModuleScript) — ReplicatedStorage/Config/LiveOpsConfig
-- The systems that bring players back: surge events, login streak, weekly leaderboards,
-- limited-time events. All times are UTC.

local LiveOpsConfig = {}

-- ── Surge events ─────────────────────────────────────────────────────────────
-- Every ~20 min one district goes into SURGE for 3 minutes. Trips that START or END
-- there pay double. Drivers see it on the minimap 45 s before it starts, so the city
-- has a heartbeat: everyone races to the same district. Open to all ranks.
LiveOpsConfig.Surge = {
	MinGapSeconds = 15 * 60,
	MaxGapSeconds = 25 * 60,
	WarningSeconds = 45,
	DurationSeconds = 180,
	FareMultiplier = 2.0,
	ExpMultiplier = 1.5,
	OfferRateMultiplier = 2.0, -- dispatch sends orders there twice as often
	-- Only districts at least one player in the server has unlocked; never the same twice in a row.
	ExcludedDistricts = { "surge_hub", "expressway" },
	-- Weekend Rush Hour: city-wide +25% fares Sat-Sun 18:00-22:00 UTC (stacks with a surge).
	RushHour = { Days = { 7, 1 }, StartHour = 18, EndHour = 22, FareMultiplier = 1.25 }, -- os.date wday: 1 = Sunday
}

-- ── Login streak ─────────────────────────────────────────────────────────────
-- Day N reward when the player logs in on consecutive UTC days. Missing ONE day keeps the
-- streak if they return the next day (grace). Cash scales with rank (RankScale per rank).
-- A 7-day cycle repeats; every completed week adds +1 to "WeeksCompleted" (shown on profile).
LiveOpsConfig.Streak = {
	GraceDays = 1,
	RankScale = 0.15,
	Days = {
		{ Cash = 2000 },
		{ PassXp = 150 },
		{ Cash = 4000 },
		{ Cosmetic = "random_solid_paint_unowned" }, -- a solid paint they don't own (shown before claiming)
		{ Cash = 6000 },
		{ PassXp = 300 },
		{ Cash = 15000, Cosmetic = "sign_streak" }, -- sign only the first time
	},
}

-- ── Weekly leaderboards ──────────────────────────────────────────────────────
-- OrderedDataStore per board per ISO week ("lb_<Id>_<year>w<week>"). Reset Monday 00:00 UTC.
-- Rewards are paid when the player next joins after the week closes.
LiveOpsConfig.Leaderboards = {
	{ Id = "cash", DisplayName = "Top Earners", Stat = "CashEarned" },
	{ Id = "stars", DisplayName = "Longest 5-Star Streak", Stat = "BestFiveStarStreak" },
	{ Id = "getaways", DisplayName = "Getaway Kings", Stat = "CriminalEscapes" },
	{ Id = "surge", DisplayName = "Surge Chasers", Stat = "SurgeTrips" },
}
LiveOpsConfig.LeaderboardRewards = {
	{ MaxPlace = 1, Cash = 100000, Cosmetics = { "sign_top10", "title_top10" } },
	{ MaxPlace = 10, Cash = 50000, Cosmetics = { "sign_top10", "title_top10" } },
	{ MaxPlace = 100, Cash = 15000 },
}
LiveOpsConfig.LeaderboardShowTop = 50

-- ── Limited-time events ──────────────────────────────────────────────────────
-- One event every 2 weeks between Driver Pass seasons' big beats. Each event:
--   * event quests that pay Event Tokens,
--   * an event car you can EARN with tokens (≈ 8-10 h over the 2 weeks) or buy with Robux,
--   * a decoration set for the Hub, and sometimes a special passenger type.
-- After the event the car moves to the Robux shop (MonetizationConfig.EventCarProducts).
LiveOpsConfig.Events = {
	{
		Id = "evt_launch",
		Name = "Grand Opening",
		StartUtc = "2027-01-15",
		Days = 14,
		Token = "Ribbons",
		Car = { Id = "evt_ribbon", TokenPrice = 1200, Robux = 299, ProductId = 0 }, -- ProductId from the Creator Dashboard
		Quests = {
			{ Id = "e_trips", Title = "Opening Week Rush", Objective = "CompleteTrips", Target = 40, Tokens = 300 },
			{ Id = "e_surge", Title = "Ride the Surge", Objective = "SurgeTrips", Target = 15, Tokens = 300 },
			{ Id = "e_5star", Title = "First Impressions", Objective = "FiveStarTrips", Target = 25, Tokens = 300 },
		},
		TokensPerTrip = 5,
		Decor = "ribbons_and_balloons",
	},
}

return LiveOpsConfig
