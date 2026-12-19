--!strict
-- TripMath (ModuleScript) — ReplicatedStorage/Shared/TripMath
-- Pure trip rules: ETA, stars, fare, tip, EXP, party size, passenger choice, bust penalty.
-- No Instances, no services, no yielding, so Tests/TripSpec can check every number.
-- TripService (server) is the only caller that pays out; the client only shows results.

local Config = script.Parent.Parent:WaitForChild("Config")
local GameConfig = require(Config.GameConfig)
local PassengerConfig = require(Config.PassengerConfig)
local RankConfig = require(Config.RankConfig)

local TripMath = {}

-- ── Route ────────────────────────────────────────────────────────────────────
-- Length of a polyline on the ground plane (studs).
function TripMath.RouteLength(points: { Vector3 }): number
	local total = 0
	for i = 1, #points - 1 do
		local a, b = points[i], points[i + 1]
		total += Vector3.new(b.X - a.X, 0, b.Z - a.Z).Magnitude
	end
	return total
end

-- Target ride time. The on-time limit is this * GameConfig.Trip.EtaGraceFactor.
function TripMath.EtaSeconds(routeStuds: number, etaFactor: number): number
	local T = GameConfig.Trip
	return (T.EtaBaseSeconds + routeStuds / T.EtaSpeedAssumption) * etaFactor
end

-- ── Rating ───────────────────────────────────────────────────────────────────
-- Overall rating -> fare multiplier (GameConfig.Rating.FareMultiplierCurve, linear, clamped).
function TripMath.RatingMultiplier(rating: number): number
	local curve = GameConfig.Rating.FareMultiplierCurve
	if rating <= curve[1].Rating then
		return curve[1].Multiplier
	end
	for i = 2, #curve do
		local a, b = curve[i - 1], curve[i]
		if rating <= b.Rating then
			local t = (rating - a.Rating) / (b.Rating - a.Rating)
			return a.Multiplier + (b.Multiplier - a.Multiplier) * t
		end
	end
	return curve[#curve].Multiplier
end

-- 1-5 stars. Half a star per crash, 0.4 per 10% past the on-time limit, scaled by how strict
-- the passenger is and reduced by the car's leniency (class + Comfort tuning). Speed, drifting
-- and red lights are never penalised. Rounds half up, so one bump on a normal rider is forgiven.
function TripMath.Stars(crashes: number, etaFraction: number, strictness: number, leniency: number): number
	local R = GameConfig.Rating
	local penalty = crashes * R.CrashPenaltyPerHit
	local over = etaFraction - GameConfig.Trip.EtaGraceFactor
	if over > 0 then
		penalty += over / 0.1 * R.LatePenaltyPerTenPercent
	end
	penalty *= strictness * (1 - math.clamp(leniency, 0, 0.9))
	return math.clamp(math.floor(5 - penalty + 0.5), 1, 5)
end

-- ── Money and EXP ────────────────────────────────────────────────────────────
-- fareMultiplier = Economy.FareMultiplier(mods): rank, rating, class, surge, rush hour, VIP.
function TripMath.Fare(km: number, payoutMultiplier: number, fareMultiplier: number): number
	local P = GameConfig.Progression
	return math.floor((P.BaseFare + km * P.FarePerKm) * payoutMultiplier * fareMultiplier + 0.5)
end

-- roll() returns a number in [0, 1); two rolls: does the rider tip, and how much.
function TripMath.Tip(fare: number, stars: number, tipChance: number, tipRange: { number }, tipBonus: number, roll: () -> number): number
	if stars < GameConfig.Trip.TipMinStars then
		return 0
	end
	local chance = math.clamp(tipChance + tipBonus, 0, 1)
	if roll() >= chance then
		return 0
	end
	local lo, hi = tipRange[1] or 0, tipRange[2] or 0
	return math.max(0, math.floor(fare * (lo + (hi - lo) * roll()) + 0.5))
end

-- Bonus at the drop-off for the ride's mood (nil = none) and a stunt during the ride
-- (PassengerConfig.Moods / StuntTip). Shares of the fare, rounded down.
function TripMath.MoodBonus(mood: PassengerConfig.Mood?, fare: number, etaFraction: number, crashes: number, stunted: boolean): number
	local share = 0
	if stunted then
		share += if mood and mood.StuntTip then mood.StuntTip else PassengerConfig.StuntTip
	end
	if mood and mood.EarlyTip and etaFraction < 1 then
		share += mood.EarlyTip * (1 - math.max(etaFraction, 0))
	end
	if mood and mood.CleanTip and crashes == 0 then
		share += mood.CleanTip
	end
	return math.max(0, math.floor(fare * share))
end

-- A mood for a new ride, or nil (MoodChance of rides get one).
function TripMath.PickMood(rng: Random): PassengerConfig.Mood?
	if rng:NextNumber() >= PassengerConfig.MoodChance then
		return nil
	end
	local total = 0
	for _, m in PassengerConfig.Moods do
		total += m.Weight
	end
	local pick = rng:NextNumber() * total
	for _, m in PassengerConfig.Moods do
		pick -= m.Weight
		if pick < 0 then
			return m
		end
	end
	return PassengerConfig.Moods[#PassengerConfig.Moods]
end

-- ProgressService multiplies this by Economy.ExpMultiplier (class + surge).
function TripMath.BaseExp(rank: number, expMultiplier: number): number
	local P = GameConfig.Progression
	return math.floor(P.BaseTripExp * expMultiplier * (1 + P.RankScalePerRank * (rank - 1)) + 0.5)
end

-- ── Dispatch ─────────────────────────────────────────────────────────────────
-- Party size from GameConfig.Dispatch.RiderWeights, capped by seats and the passenger type.
function TripMath.RiderCount(maxRiders: number, roll: number): number
	local weights = GameConfig.Dispatch.RiderWeights
	local cap = math.clamp(math.floor(maxRiders), 1, #weights)
	local total = 0
	for i = 1, cap do
		total += weights[i]
	end
	local pick = roll * total
	for i = 1, cap do
		pick -= weights[i]
		if pick < 0 then
			return i
		end
	end
	return cap
end

-- Picks a passenger type for an order.
--   bias: the pickup district's PassengerBias (or nil); vipWeight: the car class's VipWeight;
--   criminalMultiplier: the district's CriminalChanceMultiplier (1 if none);
--   allowCriminal: GameConfig.Criminal.OffersEnabled (or a Studio test override).
function TripMath.PickPassenger(rank: number, bias: { [string]: number }?, vipWeight: number, criminalMultiplier: number,
	allowCriminal: boolean, rng: Random): PassengerConfig.PassengerType?
	if allowCriminal then
		local r = RankConfig.Ranks[rank]
		local chance = GameConfig.Dispatch.CriminalBaseChance * (if r then r.CriminalChanceMultiplier else 0) * criminalMultiplier
		if rng:NextNumber() < chance then
			local crooks = PassengerConfig.Eligible(rank, "Criminal")
			if #crooks > 0 then
				return crooks[rng:NextInteger(1, #crooks)]
			end
		end
	end
	local pool, total = {}, 0
	for _, t in PassengerConfig.Eligible(rank) do
		if t.Category ~= "Criminal" then
			-- VehicleConfig ClassInfo.VipWeight scales the "vip" type (Luxury cars meet VIPs twice as often).
			local w = t.Weight * (if bias and bias[t.Id] then bias[t.Id] else 1) * (if t.Id == "vip" then vipWeight else 1)
			if w > 0 then
				total += w
				table.insert(pool, { Type = t, W = total })
			end
		end
	end
	if total <= 0 then
		return nil
	end
	local pick = rng:NextNumber() * total
	for _, e in pool do
		if pick < e.W then
			return e.Type
		end
	end
	return pool[#pool].Type
end

-- True when a ride was faster than physically possible: the straight line from pickup to drop-off at
-- speedFactor x the car's top speed (studs/s) takes longer than the ride did.
function TripMath.TooFast(straightStuds: number, rideSeconds: number, topSpeed: number, speedFactor: number): boolean
	return rideSeconds < straightStuds / (math.max(topSpeed, 1) * speedFactor)
end

return TripMath
