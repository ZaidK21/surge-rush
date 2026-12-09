--!strict
-- DriverPassConfig (ModuleScript) — ReplicatedStorage/Config/DriverPassConfig
-- Season pass: a new season every 6 weeks with a free track and a Premium track.
-- Pacing: 50 tiers ≈ 30 hours of play, so a player doing ~5 h a week finishes in time.
-- Pass XP comes from playing (trips, quests, mastery, streak), never only from Robux.
-- Premium can be bought at ANY point and unlocks every Premium reward already reached.
-- Seasons are data: copy a season block, change rewards and dates, publish.

export type Reward = { Kind: string, Id: string?, Amount: number? }
-- Kind: "Cash" | "Cosmetic" | "PassXpBoost" | "Car" (event-style car, class-equal stats)

export type Season = {
	Id: string,
	Name: string,
	StartUtc: string, -- "YYYY-MM-DD"
	Weeks: number,
	Free: { [number]: Reward }, -- tier -> reward
	Premium: { [number]: Reward },
}

local DriverPassConfig = {}

DriverPassConfig.Tiers = 50
DriverPassConfig.XpPerTier = 300

-- Pass XP sources (DriverPassService listens to the same events as QuestService).
DriverPassConfig.Xp = {
	Trip = 8,
	FiveStarTrip = 4, -- on top of Trip
	SurgeTrip = 6, -- on top of Trip, during a surge in that district
	DailyQuest = 60,
	WeeklyQuest = 250,
	StreakDay = 40,
	AscendantLevel = 300,
	-- ≈ 30 trips/h * ~12 + quests ≈ 500 XP/h -> 15,000 XP (50 tiers) in ~30 h
}

local function cash(n: number): Reward
	return { Kind = "Cash", Amount = n }
end
local function cos(id: string): Reward
	return { Kind = "Cosmetic", Id = id }
end

-- Season 1. Free track: cash every 2 tiers + 5 cosmetics. Premium: a reward on every tier,
-- the season's signature car at tier 50 (stats = its class budget, so no power advantage).
DriverPassConfig.Seasons = {
	{
		Id = "s1",
		Name = "Season 1: Night Shift",
		StartUtc = "2027-01-15", -- set to the launch date
		Weeks = 6,
		Free = {
			[2] = cash(2000), [4] = cash(2500), [5] = cos("paint_mint"), [6] = cash(3000), [8] = cash(3500),
			[10] = cos("horn_truck"), [12] = cash(4000), [14] = cash(4500), [16] = cash(5000), [18] = cash(5500),
			[20] = cos("glow_white"), [22] = cash(6000), [24] = cash(6500), [26] = cash(7000), [28] = cash(7500),
			[30] = cos("rims_mesh"), [32] = cash(8000), [34] = cash(8500), [36] = cash(9000), [38] = cash(9500),
			[40] = cos("finish_metallic"), [42] = cash(10000), [44] = cash(10000), [46] = cash(10000), [48] = cash(10000),
			[50] = cash(25000),
		},
		Premium = {
			[1] = cos("s1_sign_night"), [3] = cos("s1_paint_neon_blue"), [5] = { Kind = "PassXpBoost", Amount = 0.1 },
			[7] = cos("s1_rims_night"), [10] = cos("finish_chrome"), [13] = cos("s1_paint_dusk"),
			[15] = cos("s1_glow_violet"), [18] = cos("s1_horn_siren_chime"), [20] = cos("s1_paint_aurora"),
			[25] = cos("s1_title_nightowl"), [30] = cos("s1_sign_moon"), [35] = cos("s1_rims_chrome"),
			[40] = cos("s1_paint_midnight_pearl"), [45] = cos("s1_glow_aurora"),
			[50] = { Kind = "Car", Id = "evt_nightowl" },
			-- every other Premium tier: cash 3000 (filled in by DriverPassConfig.RewardFor)
		},
	},
} :: { Season }

DriverPassConfig.PremiumFillerCash = 3000

-- Reward on a tier for a track, including the Premium cash filler.
function DriverPassConfig.RewardFor(season: Season, track: "Free" | "Premium", tier: number): Reward?
	local r = season[track][tier]
	if r then
		return r
	end
	if track == "Premium" then
		return cash(DriverPassConfig.PremiumFillerCash)
	end
	return nil
end

function DriverPassConfig.TierFor(xp: number): number
	return math.clamp(math.floor(xp / DriverPassConfig.XpPerTier), 0, DriverPassConfig.Tiers)
end

return DriverPassConfig
