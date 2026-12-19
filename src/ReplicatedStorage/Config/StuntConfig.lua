--!strict
-- StuntConfig (ModuleScript) — ReplicatedStorage/Config/StuntConfig
-- Stunt bonuses and Surge coins (City round 4).
--   Stunts: a jump (real airtime), a drift (a long slide) or a near miss (passing traffic close at
--   speed) pays a small bonus by rank, at most once a minute. Jumps and drifts are seen by the
--   server from the car's own motion (Shared/Stunts); a near miss is claimed by the client (traffic
--   lives only on each client) and the server checks the car is really driving fast before paying.
--   Since every stunt shares the one-a-minute cap, a false claim earns no more than honest driving.
--   Surge coins: 10 hidden in each built district (MapBuilder places them, tag SR_Coin). Finding
--   all 10 of a district unlocks its paint (CosmeticsConfig, Source "Collect").

local StuntConfig = {}

StuntConfig.Cooldown = 60 -- seconds between paid stunts (any kind)
StuntConfig.CashMin, StuntConfig.CashMax = 25, 100
StuntConfig.ExpMin, StuntConfig.ExpMax = 5, 20
StuntConfig.MaxRank = 10

-- Detection (Shared/Stunts)
-- Tuned by replaying the yard ramps with ArcadeChassis' numbers: the big kicker flies 0.4-0.6 s for
-- every car, the 5-stud kickers and kerb hops stay at or under 0.31 s.
StuntConfig.JumpAir = 0.35 -- seconds with no wheel near the ground
StuntConfig.JumpDistance = 15 -- studs flown (flat)
StuntConfig.JumpTakeoff = 30 -- studs/s at take-off
StuntConfig.DriftAngle = 18 -- degrees between where the car points and where it goes
StuntConfig.DriftEnd = 8 -- the slide ends below this angle
StuntConfig.DriftSpeed = 35 -- studs/s
StuntConfig.DriftTime = 2 -- seconds of sliding (the chassis holds a drift by itself, so it takes a while to count)
StuntConfig.NearMissSpeed = 40 -- studs/s the server must see when a near miss is claimed
StuntConfig.Teleport = 60 -- studs in one 0.1 s step: a respawn or a reset, not driving

-- Surge coins
StuntConfig.CoinsPerDistrict = 10
StuntConfig.CoinRadius = 12 -- studs from the car (or the player on foot) to the coin
StuntConfig.CoinDistricts = { "downtown", "old_town", "neon_market", "airport", "coast", "expressway" }
StuntConfig.DistrictPaint = {
	downtown = "paint_coin_downtown",
	old_town = "paint_coin_old_town",
	neon_market = "paint_coin_neon_market",
	airport = "paint_coin_airport",
	coast = "paint_coin_coast",
	expressway = "paint_coin_expressway",
}

-- Bonus for a stunt at this rank: $25 and 5 EXP at Novice up to $100 and 20 EXP at Ascendant.
function StuntConfig.Reward(rank: number): (number, number)
	local t = math.clamp((rank - 1) / (StuntConfig.MaxRank - 1), 0, 1)
	return math.round(StuntConfig.CashMin + (StuntConfig.CashMax - StuntConfig.CashMin) * t),
		math.round(StuntConfig.ExpMin + (StuntConfig.ExpMax - StuntConfig.ExpMin) * t)
end

return StuntConfig
