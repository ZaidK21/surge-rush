--!strict
-- RankConfig (ModuleScript) — ReplicatedStorage/Config/RankConfig
-- Ranks are the driver's CAREER. They unlock car CLASSES at the dealership (cars are bought
-- with in-game cash, VehicleConfig), districts, passenger types and police heat.
-- Robux can never buy a rank or skip a class gate.
--
-- Pacing target: 50-70 active hours Novice -> Ascendant (tools/pacing.py says 59 h).
--   Hours spent in each rank: 0.25, 1, 2, 3.5, 5, 7, 9.5, 13, 18
-- Promotion needs ALL of: full EXP bar + MinRating + PromotionTrial (if any).
-- Each rank is split into Tiers (e.g. "Vanguard III") that pay small rewards,
-- so the bar visibly moves every ~15 min early and every ~4–5 h late.
-- After Ascendant: endless Ascendant Levels (GameConfig.Progression.AscendantLevelExp).

export type Trial = {
	Title: string,
	Description: string,
	Objective: string, -- same objective strings as QuestConfig
	Target: number,
	Filter: { [string]: any }?,
}

export type Rank = {
	Id: number,
	Name: string,
	ExpToNext: number, -- EXP to fill this rank's bar (0 = max rank)
	Tiers: number, -- sub-tiers inside this rank (bar split evenly)
	MinRating: number, -- overall star rating needed to be promoted OUT of this rank
	PromotionTrial: Trial?, -- skill check to be promoted OUT of this rank
	PayoutMultiplier: number,
	PassengerTier: number,
	PoliceTier: number, -- 1..5 (PoliceConfig, Phase 4)
	CriminalChanceMultiplier: number,
	UnlocksClass: string?, -- VehicleConfig class opened at the dealership when REACHING this rank
	RankUpCash: number, -- one-off gift when reaching this rank (helps buy the new class)
}

local RankConfig = {}

RankConfig.Ranks = {
	{ Id = 1, Name = "Novice", ExpToNext = 600, Tiers = 1, MinRating = 0,
		PayoutMultiplier = 1.00, PassengerTier = 1, PoliceTier = 1, CriminalChanceMultiplier = 0.0,
		UnlocksClass = "Economy", RankUpCash = 0 }, -- no trial: first rank-up in ~15 min

	{ Id = 2, Name = "Initiate", ExpToNext = 2500, Tiers = 2, MinRating = 0,
		PromotionTrial = { Title = "Clockwork", Description = "Finish 3 trips in a row on time.",
			Objective = "OnTimeStreak", Target = 3 },
		PayoutMultiplier = 1.12, PassengerTier = 2, PoliceTier = 1, CriminalChanceMultiplier = 1.0,
		UnlocksClass = "Comfort", RankUpCash = 5000 },

	{ Id = 3, Name = "Apprentice", ExpToNext = 6000, Tiers = 3, MinRating = 0,
		PromotionTrial = { Title = "Five Star Service", Description = "Earn 5 stars on 3 trips in a row.",
			Objective = "FiveStarTrips", Target = 3, Filter = { Consecutive = true } },
		PayoutMultiplier = 1.25, PassengerTier = 3, PoliceTier = 2, CriminalChanceMultiplier = 1.1,
		RankUpCash = 7500 },

	{ Id = 4, Name = "Adept", ExpToNext = 11500, Tiers = 3, MinRating = 4.0,
		PromotionTrial = { Title = "Final Call", Description = "Deliver 2 Airport Rush passengers on time.",
			Objective = "SpecialPassengers", Target = 2, Filter = { PassengerId = "airport_rush", OnTime = true } },
		PayoutMultiplier = 1.40, PassengerTier = 4, PoliceTier = 2, CriminalChanceMultiplier = 1.2,
		UnlocksClass = "Vintage", RankUpCash = 10000 },

	{ Id = 5, Name = "Vanguard", ExpToNext = 18500, Tiers = 4, MinRating = 4.0,
		PromotionTrial = { Title = "Clean Getaway", Description = "Escape the police on a Getaway Job.",
			Objective = "CriminalEscapes", Target = 1 },
		PayoutMultiplier = 1.58, PassengerTier = 5, PoliceTier = 3, CriminalChanceMultiplier = 1.3,
		UnlocksClass = "Luxury", RankUpCash = 15000 },

	{ Id = 6, Name = "Champion", ExpToNext = 28000, Tiers = 4, MinRating = 4.3,
		PromotionTrial = { Title = "Red Carpet", Description = "Give 3 VIP clients a 5-star ride.",
			Objective = "FiveStarTrips", Target = 3, Filter = { PassengerId = "vip" } },
		PayoutMultiplier = 1.78, PassengerTier = 6, PoliceTier = 3, CriminalChanceMultiplier = 1.4,
		RankUpCash = 20000 },

	{ Id = 7, Name = "Paragon", ExpToNext = 42000, Tiers = 5, MinRating = 4.3,
		PromotionTrial = { Title = "Untouched", Description = "Finish 5 trips in a row without a single crash.",
			Objective = "NoCrashTrips", Target = 5, Filter = { Consecutive = true } },
		PayoutMultiplier = 2.00, PassengerTier = 7, PoliceTier = 4, CriminalChanceMultiplier = 1.5,
		RankUpCash = 25000 },

	{ Id = 8, Name = "Grandmaster", ExpToNext = 61000, Tiers = 6, MinRating = 4.5,
		PromotionTrial = { Title = "Most Wanted", Description = "Escape 2 Getaway Jobs.",
			Objective = "CriminalEscapes", Target = 2 },
		PayoutMultiplier = 2.25, PassengerTier = 8, PoliceTier = 4, CriminalChanceMultiplier = 1.6,
		UnlocksClass = "Super", RankUpCash = 40000 },

	{ Id = 9, Name = "Mythic", ExpToNext = 91000, Tiers = 7, MinRating = 4.5,
		PromotionTrial = { Title = "The Ascension Run", Description = "Earn 5 stars on 8 trips in a row, any passengers.",
			Objective = "FiveStarTrips", Target = 8, Filter = { Consecutive = true } },
		PayoutMultiplier = 2.55, PassengerTier = 9, PoliceTier = 5, CriminalChanceMultiplier = 1.7,
		RankUpCash = 50000 },

	{ Id = 10, Name = "Ascendant", ExpToNext = 0, Tiers = 1, MinRating = 0,
		PayoutMultiplier = 2.90, PassengerTier = 10, PoliceTier = 5, CriminalChanceMultiplier = 1.8,
		RankUpCash = 75000 }, -- then endless Ascendant Levels (GameConfig.Progression.AscendantLevelExp)
} :: { Rank }

function RankConfig.Get(rankId: number): Rank?
	return RankConfig.Ranks[rankId]
end

function RankConfig.MaxRank(): number
	return #RankConfig.Ranks
end

-- Returns the 1-based tier the player is in, given EXP earned inside the current rank.
function RankConfig.TierFor(rankId: number, expInRank: number): number
	local rank = RankConfig.Ranks[rankId]
	if not rank or rank.ExpToNext <= 0 then
		return 1
	end
	local perTier = rank.ExpToNext / rank.Tiers
	return math.clamp(math.floor(expInRank / perTier) + 1, 1, rank.Tiers)
end

return RankConfig
