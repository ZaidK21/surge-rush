--!strict
-- QuestConfig (ModuleScript) — ReplicatedStorage/Config/QuestConfig
-- Quests are the main EXP source. QuestService rolls from these pools at reset.
-- Objective types are fixed strings that QuestService listens for:
--   "CompleteTrips", "FiveStarTrips", "OnTimeStreak", "EarnCash", "DriveDistanceKm",
--   "SpecialPassengers", "CriminalEscapes", "NoCrashTrips", "FastTrips", "SurgeTrips",
--   "ClassTrips" (Filter.Class), "TipsEarned", "DistinctCarsDriven" (finish a trip in N different cars)
-- Every quest also pays Driver Pass XP (DriverPassConfig.Xp.DailyQuest / WeeklyQuest).
-- Common Filter keys: PassengerId, OnTime, Consecutive, MaxEtaFraction

export type Quest = {
	Id: string,
	Title: string,
	Objective: string,
	Target: number,
	Filter: { [string]: any }?, -- e.g. { PassengerId = "vip" }
	MinRank: number,
	RewardCash: number,
	RewardExp: number,
}

local QuestConfig = {}

QuestConfig.Daily = {
	ResetHourUTC = 0,
	ActiveCount = 3,
	Pool = {
		{ Id = "d_trips5",    Title = "Morning Shift",   Objective = "CompleteTrips",   Target = 5,  MinRank = 1, RewardCash = 400,  RewardExp = 120 },
		{ Id = "d_5star3",    Title = "Smooth Operator", Objective = "FiveStarTrips",   Target = 3,  MinRank = 1, RewardCash = 500,  RewardExp = 150 },
		{ Id = "d_km10",      Title = "Road Warrior",    Objective = "DriveDistanceKm", Target = 10, MinRank = 1, RewardCash = 350,  RewardExp = 100 },
		{ Id = "d_special2",  Title = "Special Delivery",Objective = "SpecialPassengers",Target = 2, MinRank = 2, RewardCash = 700,  RewardExp = 200 },
		{ Id = "d_nocrash4",  Title = "Clean Hands",     Objective = "NoCrashTrips",    Target = 4,  MinRank = 1, RewardCash = 450,  RewardExp = 130 },
		{ Id = "d_surge3",    Title = "Surge Chaser",    Objective = "SurgeTrips",      Target = 3,  MinRank = 1, RewardCash = 600,  RewardExp = 160 },
		{ Id = "d_fast3",     Title = "Ahead of Time",   Objective = "FastTrips",       Target = 3,  Filter = { MaxEtaFraction = 0.75 }, MinRank = 2, RewardCash = 550, RewardExp = 150 },
		{ Id = "d_vintage4",  Title = "Sunday Drive",    Objective = "ClassTrips",      Target = 4,  Filter = { Class = "Vintage" }, MinRank = 4, RewardCash = 700, RewardExp = 220 },
		{ Id = "d_tips",      Title = "Good Company",    Objective = "TipsEarned",      Target = 1500, MinRank = 3, RewardCash = 500, RewardExp = 150 },
	} :: { Quest },
}

QuestConfig.Weekly = {
	ResetWeekdayUTC = 2, -- Monday (os.date "*t" wday: 1 = Sunday)
	ActiveCount = 3, -- spec: max 2–3
	Pool = {
		{ Id = "w_trips60",   Title = "Full-Time Driver", Objective = "CompleteTrips",   Target = 60, MinRank = 1, RewardCash = 6000,  RewardExp = 1500 },
		{ Id = "w_streak10",  Title = "Punctual Pro",     Objective = "OnTimeStreak",    Target = 10, MinRank = 1, RewardCash = 5000,  RewardExp = 1300 },
		{ Id = "w_vip5",      Title = "Red Carpet",       Objective = "SpecialPassengers",Target = 5, Filter = { PassengerId = "vip" }, MinRank = 3, RewardCash = 9000, RewardExp = 2200 },
		{ Id = "w_getaway3",  Title = "Wheelman",         Objective = "CriminalEscapes", Target = 3,  MinRank = 2, RewardCash = 12000, RewardExp = 2800 },
		{ Id = "w_surge25",   Title = "Storm Rider",      Objective = "SurgeTrips",      Target = 25, MinRank = 1, RewardCash = 7000,  RewardExp = 1600 },
		{ Id = "w_garage3",   Title = "Fleet Manager",    Objective = "DistinctCarsDriven", Target = 3, MinRank = 3, RewardCash = 6000, RewardExp = 1400 },
	} :: { Quest },
}

-- Rewards scale with rank so quests stay relevant (matches trip EXP scaling).
QuestConfig.RankRewardScale = 0.15 -- +15% per rank above 1

return QuestConfig
