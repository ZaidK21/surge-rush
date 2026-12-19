--!nonstrict
-- TripService (ModuleScript) — ServerScriptService/Services/TripService
-- The trip loop, server-authoritative from end to end:
--   dispatch an order to the phone -> accept -> drive to the kerb -> stop in the ring and the
--   riders (1-3) get in -> drive to the drop-off -> slow down in the ring -> fare, tip, stars ->
--   GameEvents.TripCompleted (ProgressService pays EXP, quests, pass, leaderboards, mastery).
-- Clients only send intent (RespondToOrder, CancelTrip). Every check — where the car is, how
-- fast it goes, how long the ride took, how many crashes — is measured here.
--
-- Rules (numbers in GameConfig.Dispatch / Trip / Rating / Criminal):
--   * Orders come only while you sit in your own car's driver seat, every 6-18 s (faster while
--     you drive inside a surging district). An order expires after 15 s; declining gives a new
--     one after 3 s.
--   * Distance, fare and ETA come from the planned road route pickup -> drop-off, never from
--     how far you actually drove (driving in circles earns nothing).
--   * The ride clock starts when the riders are in and stops when you slow down (DropoffMaxSpeed) in
--     the drop-off ring.
--   * A crash = the car loses >= 45 studs/s within 0.3 s AND something solid is right in front
--     of where it was going (so braking, drifting or a hard landing never count).
--   * A player's first order (player attribute FirstTrip, from profile.Stats.Trips == 0) is the guided
--     first trip: a Commuter, one rider, close pickup, short ride, a generous clock (GameConfig.Tutorial).
--   * Cancel before pickup: free. After pickup (or the riders give up at 3x the ETA): no pay,
--     the rider rates 1 star (GameEvents.TripCancelled).

local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local CollectionService = game:GetService("CollectionService")
local RunService = game:GetService("RunService")

local GameConfig = require(ReplicatedStorage.Config.GameConfig)
local PassengerConfig = require(ReplicatedStorage.Config.PassengerConfig)
local DistrictConfig = require(ReplicatedStorage.Config.DistrictConfig)
local VehicleConfig = require(ReplicatedStorage.Config.VehicleConfig)
local LiveOpsConfig = require(ReplicatedStorage.Config.LiveOpsConfig)
local Remotes = require(ReplicatedStorage.Shared.Remotes)
local RoadGraph = require(ReplicatedStorage.Shared.RoadGraph)
local MathUtil = require(ReplicatedStorage.Shared.MathUtil)
local TripMath = require(ReplicatedStorage.Shared.TripMath)
local Districts = require(ReplicatedStorage.Shared.Districts)
local Economy = require(ReplicatedStorage.Shared.Economy)
local DataService = require(script.Parent.DataService)
local VehicleService = require(script.Parent.VehicleService)
local LiveOpsService = require(script.Parent.LiveOpsService)
local MonetizationService = require(script.Parent.MonetizationService)
local GameEvents = require(script.Parent.GameEvents)
local Riders = require(script.Parent.Riders)

local TripService = {}

local D = GameConfig.Dispatch
local T = GameConfig.Trip
local TUT = GameConfig.Tutorial
local R = GameConfig.Rating

local TICK = 0.1
local REMOTE_MIN_GAP = 0.25 -- seconds between accepted client requests per player
local LANE_WIDTH = 14 -- MapBuilder lane width: stop spots sit in the kerb lane
local KERB_OUT = 4.5 -- riders wait this far past the road edge, on the pavement
local MIN_EDGE_STUDS = 90 -- road pieces shorter than this get no pickups (junction clutter; organic links are ~110 per half)
local MAX_ROAD_Y = 4 -- no pickups on elevated roads

local rng = Random.new()
local graph = nil
local edges = {} -- road edges that have a kerb
local anchors = {} -- Shared/Districts anchors
local states: { [Player]: any } = {}
local nextOrderId = 0
local behaviorCache = {}

-- ── Helpers ──────────────────────────────────────────────────────────────────
local function remote(name: string)
	return Remotes.Get(name)
end

local function notify(player: Player, kind: string, text: string)
	remote("Notify"):FireClient(player, kind, text)
end

local function districtName(id: string): string
	local d = DistrictConfig.Get(id)
	return if d then d.DisplayName else id
end

-- What the player is told a spot is: the landmark's name, else its district's.
local function spotName(spot): string
	return spot.Place or districtName(spot.District)
end

local function unlocked(id: string, rank: number): boolean
	local d = DistrictConfig.Get(id)
	return d ~= nil and d.UnlockRank <= rank
end

local function surgeAt(districtId: string): boolean
	return LiveOpsService.SurgeActive(districtId)
end

local function serverNow(): number
	return Workspace:GetServerTimeNow()
end

-- The player's own car, but only while they sit in its driver seat.
local function drivingCar(player: Player): (Model?, BasePart?)
	local car = VehicleService.GetCar(player)
	if not car or not car.Parent then
		return nil, nil
	end
	local body = car.PrimaryPart
	local seat = car:FindFirstChild("DriverSeat")
	local hum = player.Character and player.Character:FindFirstChildOfClass("Humanoid")
	if not body or not seat or not hum or seat.Occupant ~= hum then
		return nil, nil
	end
	return car, body
end

-- Raycasts that ignore characters and riders, plus `extra` (only collidable parts count).
local function rayParams(extra: { Instance }): RaycastParams
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	local ignore = table.clone(extra)
	local riders = Workspace:FindFirstChild("Riders")
	if riders then
		table.insert(ignore, riders)
	end
	for _, p in Players:GetPlayers() do
		if p.Character then
			table.insert(ignore, p.Character)
		end
	end
	params.FilterDescendantsInstances = ignore
	params.RespectCanCollide = true
	return params
end

-- Ground height under a point near road level (starts low so lamp heads are never "ground";
-- cars are ignored so a parked car never lifts a rider onto its roof).
local function groundAt(pos: Vector3): Vector3
	local vehicles = Workspace:FindFirstChild("Vehicles")
	local hit = Workspace:Raycast(pos + Vector3.new(0, 6, 0), Vector3.new(0, -20, 0), rayParams(if vehicles then { vehicles } else {}))
	return if hit then hit.Position else pos + Vector3.new(0, 0.6, 0)
end

-- ── Kerb spots ───────────────────────────────────────────────────────────────
-- spot = { Stop = where the car stops (kerb lane), Kerb = pavement point, Out = unit vector
--          from the road to the pavement, District = district id, Place = landmark name or nil }
local function makeSpot(edge, t: number, side: number)
	local a, b = edge.A.Position, edge.B.Position
	local dir = MathUtil.FlatUnit(b - a)
	local out = Vector3.new(-dir.Z, 0, dir.X) * side
	local center = a:Lerp(b, t)
	local half = edge.Width / 2
	local stop = center + out * (half - LANE_WIDTH / 2)
	return { Stop = stop, Kerb = center + out * (half + KERB_OUT), Out = out, District = Districts.At(stop, anchors) }
end

local function randomSpot()
	local e = edges[rng:NextInteger(1, #edges)]
	return makeSpot(e, rng:NextNumber(0.3, 0.7), if rng:NextNumber() < 0.5 then -1 else 1)
end

-- Landmark spots (MapBuilder tags an anchor "SR_Landmark" with a Place name in front of each):
-- the kerb of the nearest kerbside road on the landmark's side, worked out once per anchor.
local LANDMARK_REACH = 200 -- anchors further than this from any kerbside road get no spot
local landmarkSpots: { [Instance]: any } = {}
local function landmarkSpot(anchor: BasePart)
	local cached = landmarkSpots[anchor]
	if cached ~= nil then
		return cached or nil
	end
	local p = anchor.Position
	local best, bestT, bestD = nil, 0, LANDMARK_REACH
	for _, e in edges do
		local a, b = e.A.Position, e.B.Position
		local ab = Vector3.new(b.X - a.X, 0, b.Z - a.Z)
		local t = math.clamp(Vector3.new(p.X - a.X, 0, p.Z - a.Z):Dot(ab) / ab:Dot(ab), 0.15, 0.85)
		local d = MathUtil.FlatDistance(a:Lerp(b, t), p)
		if d < bestD then
			best, bestT, bestD = e, t, d
		end
	end
	local spot = false
	if best then
		local a, b = best.A.Position, best.B.Position
		local dir = MathUtil.FlatUnit(b - a)
		local side = if Vector3.new(-dir.Z, 0, dir.X):Dot(p - a:Lerp(b, bestT)) >= 0 then 1 else -1
		spot = makeSpot(best, bestT, side)
		spot.Place = anchor:GetAttribute("Place")
	end
	landmarkSpots[anchor] = spot
	return spot or nil
end

-- A landmark spot between minStuds and maxStuds from `from` in an unlocked district, or nil.
local function findLandmark(from: Vector3, rank: number, minStuds: number, maxStuds: number)
	local list = {}
	for _, anchor in CollectionService:GetTagged("SR_Landmark") do
		local s = anchor:IsA("BasePart") and type(anchor:GetAttribute("Place")) == "string" and landmarkSpot(anchor)
		if s and unlocked(s.District, rank) then
			local d = MathUtil.FlatDistance(from, s.Stop)
			if d >= minStuds and d <= maxStuds then
				table.insert(list, s)
			end
		end
	end
	return if #list > 0 then list[rng:NextInteger(1, #list)] else nil
end

-- Where riders stand: on the pavement, facing the road.
local function kerbCFrame(spot): CFrame
	local p = groundAt(spot.Kerb)
	return CFrame.lookAt(p, p - spot.Out)
end

-- A pavement-side point next to a car (riders getting out of a cancelled ride).
local function kerbBeside(car: Model): CFrame?
	local body = car.PrimaryPart
	if not body then
		return nil
	end
	local right = MathUtil.FlatUnit(body.CFrame.RightVector)
	local p = groundAt(body.Position + right * (car:GetExtentsSize().X / 2 + 2))
	return CFrame.lookAt(p, p - right)
end

local function pickWeighted(list, weightOf)
	local total = 0
	for _, x in list do
		total += weightOf(x)
	end
	if total <= 0 then
		return nil
	end
	local r = rng:NextNumber() * total
	for _, x in list do
		r -= weightOf(x)
		if r < 0 then
			return x
		end
	end
	return list[#list]
end

-- A pickup near the car, in a district the rank has unlocked. Surging districts are
-- OfferRateMultiplier times as likely.
local function findPickup(from: Vector3, rank: number, maxStuds: number)
	if rng:NextNumber() < D.LandmarkChance then
		local s = findLandmark(from, rank, D.PickupMinStuds, maxStuds)
		if s then
			return s
		end
	end
	local good, fallback, fallbackD = {}, nil, math.huge
	for _ = 1, D.SpotSamples do
		local s = randomSpot()
		if unlocked(s.District, rank) then
			local d = MathUtil.FlatDistance(from, s.Stop)
			if d >= D.PickupMinStuds and d <= maxStuds then
				table.insert(good, s)
			elseif d >= D.PickupMinStuds and d < fallbackD then
				fallback, fallbackD = s, d
			end
		end
	end
	if #good > 0 then
		return pickWeighted(good, function(s)
			return if surgeAt(s.District) then LiveOpsConfig.Surge.OfferRateMultiplier else 1
		end)
	end
	return if fallbackD <= maxStuds * 2.5 then fallback else nil
end

local function findDropoff(from: Vector3, rank: number, minStuds: number, maxStuds: number)
	if rng:NextNumber() < D.LandmarkChance then
		local s = findLandmark(from, rank, minStuds, maxStuds)
		if s then
			return s
		end
	end
	local good, fallback, fallbackD = {}, nil, 0
	for _ = 1, D.SpotSamples do
		local s = randomSpot()
		if unlocked(s.District, rank) then
			local d = MathUtil.FlatDistance(from, s.Stop)
			if d >= minStuds and d <= maxStuds then
				table.insert(good, s)
			elseif d > fallbackD then
				fallback, fallbackD = s, d
			end
		end
	end
	if #good > 0 then
		return good[rng:NextInteger(1, #good)]
	end
	return if fallbackD >= 300 then fallback else nil
end

-- Planned road distance (studs) between two points.
local function routeStuds(from: Vector3, to: Vector3): number
	local nodes = graph and graph:FindBestPath(from, to)
	if not nodes then
		return MathUtil.FlatDistance(from, to) * 1.4
	end
	local pts = { from }
	for _, n in nodes do
		table.insert(pts, n.Position)
	end
	table.insert(pts, to)
	return TripMath.RouteLength(pts)
end

-- Seconds until the next order. Inside a surging district orders come OfferRateMultiplier x as often.
local function nextGap(player: Player): number
	local gap = rng:NextNumber(D.MinSecondsBetweenOffers, D.MaxSecondsBetweenOffers)
	local car = VehicleService.GetCar(player)
	local body = car and car.PrimaryPart
	if body and surgeAt(Districts.At(body.Position, anchors)) then
		gap /= LiveOpsConfig.Surge.OfferRateMultiplier
	end
	return gap
end

-- ── Passenger behaviours (optional modules, PassengerConfig.Behavior) ───────
local function loadBehavior(ptype)
	local name = ptype.Behavior
	if not name then
		return nil
	end
	if behaviorCache[name] == nil then
		local folder = ServerScriptService:FindFirstChild("PassengerBehaviors")
		local module = folder and folder:FindFirstChild(name)
		local ok, mod = false, nil
		if module and module:IsA("ModuleScript") then
			ok, mod = pcall(require, module)
			if not ok then
				warn(`[TripService] behaviour {name} failed to load: {mod}`)
			end
		end
		behaviorCache[name] = if ok and type(mod) == "table" then mod else false
	end
	return behaviorCache[name] or nil
end

local function callBehavior(trip, hook: string, ...)
	local fn = trip.Behavior and trip.Behavior[hook]
	if type(fn) == "function" then
		local ok, err = pcall(fn, ...)
		if not ok then
			warn(`[TripService] {trip.Passenger.Behavior}.{hook}: {err}`)
		end
	end
end

-- ── Riders in and out ────────────────────────────────────────────────────────
-- Riders follow whichever car the player has (pressing C mid-ride respawns the car: they
-- move over). No car = they wait, unseen.
local function syncRiders(player: Player, trip, car: Model?)
	if not car or not car.Parent or not car.PrimaryPart then
		Riders.Stash(trip.Riders)
		return
	end
	if Riders.SeatAll(trip.Riders, car) and not car:GetAttribute("Frozen") then
		-- New welds join the car's assembly: keep the driver as its network owner.
		local body = car.PrimaryPart
		pcall(function()
			body:SetNetworkOwner(player)
		end)
	end
end

local function clientTrip(trip, extra)
	local p = trip.Passenger
	local info = {
		Id = trip.Id,
		PassengerId = p.Id,
		Name = p.DisplayName,
		Category = p.Category,
		Color = p.PhoneColor,
		Riders = trip.RiderCount,
		Criminal = p.Category == "Criminal",
	}
	for k, v in extra do
		info[k] = v
	end
	return info
end

local function goIdle(player: Player, st)
	st.Trip = nil
	player:SetAttribute("OnTrip", nil)
	st.NextOfferAt = os.clock() + nextGap(player)
	remote("TripStateChanged"):FireClient(player, "Idle", {})
end

-- Before pickup: the order is simply gone. No penalty.
local function dropOrder(player: Player, st, reason: string)
	local trip = st.Trip
	Riders.Leave(trip.Riders, kerbCFrame(trip.Pickup))
	goIdle(player, st)
	notify(player, "Trip", reason)
end

-- After pickup: riders get out where the car is; the rider rates CancelStars (if it rates).
local function cancelRide(player: Player, st, reason: string)
	local trip = st.Trip
	local car = VehicleService.GetCar(player)
	Riders.Leave(trip.Riders, (car and kerbBeside(car)) or kerbCFrame(trip.Dropoff), "Unhappy")
	goIdle(player, st)
	local stars = if trip.Passenger.RatingStrictness > 0 then T.CancelStars else nil
	GameEvents.TripCancelled:Fire(player, {
		PassengerId = trip.Passenger.Id,
		Stars = stars,
		Criminal = trip.Passenger.Category == "Criminal",
	})
	notify(player, "Error", if stars then `{reason} The rider rated you {stars} star.` else reason)
end

-- ── Orders ───────────────────────────────────────────────────────────────────
local function estimateFare(player: Player, profile, vehicleId: string, ptype, km: number, surge: boolean): number
	local mult = Economy.FareMultiplier({
		Rank = profile.Rank,
		RatingMultiplier = TripMath.RatingMultiplier(Economy.OverallRating(profile)),
		VehicleId = vehicleId,
		Surge = surge,
		RushHour = LiveOpsService.RushHour(),
		Vip = player:GetAttribute("Pass_VIP") == true, -- cached pass ownership; the payout re-checks
	})
	return TripMath.Fare(km, ptype.PayoutMultiplier, mult)
end

local function makeOffer(player: Player, st, now: number): boolean
	if #edges == 0 then
		return false
	end
	local profile = DataService.Get(player)
	local car, body = drivingCar(player)
	if not profile or not car then
		return false
	end
	local vehicleId = car:GetAttribute("VehicleId")
	local vehicle = VehicleConfig.Get(vehicleId)
	if not vehicle then
		return false
	end
	local first = player:GetAttribute("FirstTrip") == true
	local pickup = findPickup(body.Position, profile.Rank, if first then TUT.PickupMaxStuds else D.PickupMaxStuds)
	local dropoff = pickup and if first
		then findDropoff(pickup.Stop, profile.Rank, TUT.TripMinStuds, TUT.TripMaxStuds)
		else findDropoff(pickup.Stop, profile.Rank, D.TripMinStuds, D.TripMaxStuds)
	if not pickup or not dropoff then
		return false
	end

	local district = DistrictConfig.Get(pickup.District)
	local forced = PassengerConfig.Get(if first then TUT.Passenger else st.ForcePassenger or "")
	st.ForcePassenger = nil
	local ptype = forced or TripMath.PickPassenger(
		profile.Rank,
		district and district.PassengerBias,
		VehicleConfig.Classes[vehicle.Class].VipWeight,
		district and district.CriminalChanceMultiplier or 1,
		GameConfig.Criminal.OffersEnabled,
		rng
	)
	if not ptype then
		return false
	end

	local seatsInCar = #Riders.Seats(car)
	local maxRiders = math.min(vehicle.Seats, ptype.MaxRiders or 3, if seatsInCar > 0 then seatsInCar else vehicle.Seats)
	local riders = if first then 1 else TripMath.RiderCount(maxRiders, rng:NextNumber())
	local route = routeStuds(pickup.Stop, dropoff.Stop)
	local km = math.floor(route / GameConfig.STUDS_PER_KM * 100 + 0.5) / 100
	local surge = surgeAt(pickup.District) or surgeAt(dropoff.District)

	local expire = if first then TUT.OfferExpireSeconds else D.OfferExpireSeconds
	local mood = if first or ptype.Category == "Criminal" then nil else TripMath.PickMood(rng)
	nextOrderId += 1
	local offer = {
		Id = "o" .. nextOrderId,
		Passenger = ptype,
		RiderCount = riders,
		Pickup = pickup,
		Dropoff = dropoff,
		RouteStuds = route,
		Km = km,
		ExpiresAt = now + expire,
		Tutorial = first,
		Mood = mood,
	}
	st.Offer = offer
	remote("OrderOffered"):FireClient(player, {
		Id = offer.Id,
		PassengerId = ptype.Id,
		Name = ptype.DisplayName,
		Category = ptype.Category,
		Color = ptype.PhoneColor,
		Riders = riders,
		Pickup = pickup.Stop,
		PickupDistrict = spotName(pickup),
		DropoffDistrict = spotName(dropoff),
		Km = km,
		EstFare = estimateFare(player, profile, vehicleId, ptype, km, surge),
		Surge = surge,
		Criminal = ptype.Category == "Criminal",
		Mood = if mood then { Label = mood.Label, Line = mood.Line } else nil,
		ExpiresAt = serverNow() + expire,
		Seconds = expire,
	})
	return true
end

local function acceptOffer(player: Player, st)
	local offer = st.Offer
	st.Offer = nil
	local now = os.clock()
	local _, body = drivingCar(player)
	local driveStuds = if body then routeStuds(body.Position, offer.Pickup.Stop) else D.PickupMaxStuds
	local wait = T.PickupWaitBase + T.PickupWaitFactor * driveStuds / T.EtaSpeedAssumption
	local trip = {
		Id = offer.Id,
		Phase = "ToPickup",
		Passenger = offer.Passenger,
		RiderCount = offer.RiderCount,
		Pickup = offer.Pickup,
		Dropoff = offer.Dropoff,
		RouteStuds = offer.RouteStuds,
		Km = offer.Km,
		Riders = {},
		PickupDeadline = now + wait,
		Crashes = 0,
		Samples = {},
		CrashCooldownUntil = 0,
		Behavior = loadBehavior(offer.Passenger),
		Tutorial = offer.Tutorial,
		Mood = offer.Mood,
		Stunted = false, -- a stunt during the ride (PassengerConfig.StuntTip)
	}
	st.Trip = trip
	player:SetAttribute("OnTrip", true) -- VehicleService leaves the car alone while this is set

	local standCF = kerbCFrame(offer.Pickup)
	local seed = rng:NextInteger(1, 2 ^ 30)
	task.spawn(function()
		local function alive()
			return states[player] == st and st.Trip == trip
		end
		local list = Riders.Spawn(trip.RiderCount, standCF, Random.new(seed), alive, player.UserId)
		if alive() then
			for _, m in list do
				table.insert(trip.Riders, m)
			end
		else
			Riders.DestroyAll(list)
		end
	end)

	remote("TripStateChanged"):FireClient(player, "ToPickup", clientTrip(trip, {
		Target = offer.Pickup.Stop,
		District = spotName(offer.Pickup),
		Deadline = serverNow() + wait,
	}))
end

-- ── Trip steps (every TICK) ──────────────────────────────────────────────────
local function board(player: Player, st, trip, car: Model)
	local now = os.clock()
	trip.Phase = "ToDropoff"
	trip.BoardStart = nil
	trip.BoardedAt = now
	trip.Car = car
	trip.EtaSeconds = TripMath.EtaSeconds(trip.RouteStuds, trip.Passenger.EtaFactor) * (if trip.Tutorial then TUT.EtaScale else 1)
		* (if trip.Mood and trip.Mood.EtaFactor then trip.Mood.EtaFactor else 1)
	trip.SurgeAtStart = surgeAt(trip.Pickup.District)
	table.clear(trip.Samples)
	syncRiders(player, trip, car)
	callBehavior(trip, "OnPickup", player, trip)
	remote("TripStateChanged"):FireClient(player, "ToDropoff", clientTrip(trip, {
		Target = trip.Dropoff.Stop,
		District = spotName(trip.Dropoff),
		EtaSeconds = trip.EtaSeconds,
		OnTimeSeconds = trip.EtaSeconds * T.EtaGraceFactor,
		StartedAt = serverNow(),
		Crashes = 0,
	}))
	if trip.Passenger.TriggersPolice then
		GameEvents.PursuitStarted:Fire(player, trip.Dropoff.Stop)
		notify(player, "Error", "Getaway! Lose the police, then reach the drop-off.")
	end
end

local function stepPickup(player: Player, st, trip, now: number)
	if now > trip.PickupDeadline then
		dropOrder(player, st, "Your rider found another ride.")
		return
	end
	local car, body = drivingCar(player)
	local ready = false
	if car and not car:GetAttribute("Frozen") then
		ready = MathUtil.FlatDistance(body.Position, trip.Pickup.Stop) <= T.PickupRadius
			and body.AssemblyLinearVelocity.Magnitude <= T.PickupMaxSpeed
	end
	if ready then
		if not trip.BoardStart then
			trip.BoardStart = now
			Riders.Approach(trip.Riders, car)
		end
		if now - trip.BoardStart >= T.BoardSeconds then
			board(player, st, trip, car)
		end
	elseif trip.BoardStart then
		trip.BoardStart = nil
		Riders.Retreat(trip.Riders)
	end
end

local finish -- forward declaration (defined below)

local function stepDropoff(player: Player, st, trip, now: number)
	local owned = VehicleService.GetCar(player)
	if owned ~= trip.Car then
		trip.Car = owned
		table.clear(trip.Samples)
	end
	syncRiders(player, trip, owned) -- idempotent; also seats riders that finished spawning late

	-- a getaway crew never gives up: the chase can take longer than any clock
	if trip.Passenger.Category ~= "Criminal" and now - trip.BoardedAt > trip.EtaSeconds * T.AbandonEtaFraction then
		cancelRide(player, st, "Your riders gave up and got out.")
		return
	end
	callBehavior(trip, "OnTick", player, trip, TICK)

	local car, body = drivingCar(player)
	if car and not car:GetAttribute("Frozen")
		and (player:GetAttribute("Heat") or 0) == 0 -- lose the police first (PoliceService)
		and MathUtil.FlatDistance(body.Position, trip.Dropoff.Stop) <= T.DropoffRadius
		and body.AssemblyLinearVelocity.Magnitude <= T.DropoffMaxSpeed
	then
		trip.HoldStart = trip.HoldStart or now
		if now - trip.HoldStart >= T.DropoffHoldSeconds then
			local straight = MathUtil.FlatDistance(trip.Pickup.Stop, trip.Dropoff.Stop)
			if TripMath.TooFast(straight, trip.HoldStart - trip.BoardedAt, car:GetAttribute("TopSpeed") or 100, T.MinTripSpeedFactor) then
				warn(`[TripService] {player.UserId}: ride too fast to be real ({straight} studs in {trip.HoldStart - trip.BoardedAt}s)`)
				cancelRide(player, st, "That ride was impossibly fast, so it wasn't paid.")
				return
			end
			trip.Phase = "Completing" -- the loop leaves it alone from here
			task.spawn(function()
				local ok, err = pcall(finish, player, st, trip, car)
				if not ok then
					warn("[TripService] payout failed: " .. tostring(err))
					Riders.DestroyAll(trip.Riders)
					if states[player] == st and st.Trip == trip then
						goIdle(player, st)
					end
				end
			end)
		end
		return
	end
	trip.HoldStart = nil
end

-- Pays the trip. Runs in its own thread (the VIP pass check may yield).
function finish(player: Player, st, trip, car: Model)
	local profile = DataService.Get(player)
	local vehicleId = car:GetAttribute("VehicleId")
	if not profile or not VehicleConfig.Get(vehicleId) then
		error("no profile or unknown car")
	end
	local vip = MonetizationService.OwnsPass(player, "VIP")
	if states[player] ~= st or st.Trip ~= trip or DataService.Get(player) ~= profile then
		Riders.DestroyAll(trip.Riders) -- the player left while we waited
		return
	end

	local p = trip.Passenger
	local tuned = Economy.TunedStats(vehicleId, profile.Cars[vehicleId])
	local etaFraction = math.floor((trip.HoldStart - trip.BoardedAt) / trip.EtaSeconds * 1000 + 0.5) / 1000
	local onTime = etaFraction <= T.EtaGraceFactor
	local toughness = 100 / math.max(tuned.Durability or 100, 1) -- Toughness: tougher cars shrug off bumps
	local strict = p.RatingStrictness * (if trip.Mood and trip.Mood.Strictness then trip.Mood.Strictness else 1)
	local stars = TripMath.Stars(trip.Crashes * toughness, etaFraction, strict, tuned.RatingLeniency)
	local surge = trip.SurgeAtStart or surgeAt(trip.Dropoff.District)
	local rushHour = LiveOpsService.RushHour()
	local mult = Economy.FareMultiplier({
		Rank = profile.Rank,
		RatingMultiplier = TripMath.RatingMultiplier(Economy.OverallRating(profile)),
		VehicleId = vehicleId,
		Surge = surge,
		RushHour = rushHour,
		Vip = vip,
	})
	local fare = TripMath.Fare(trip.Km, p.PayoutMultiplier, mult)
	local tip = TripMath.Tip(fare, stars, p.TipChance, p.TipRange, tuned.TipBonus, function()
		return rng:NextNumber()
	end)
	local criminal = p.Category == "Criminal"
	if not criminal then
		tip += TripMath.MoodBonus(trip.Mood, fare, etaFraction, trip.Crashes, trip.Stunted)
	end
	local summary = {
		VehicleId = vehicleId,
		PassengerId = p.Id,
		Stars = stars,
		OnTime = onTime,
		EtaFraction = etaFraction,
		Km = trip.Km,
		Crashes = trip.Crashes,
		Fare = fare,
		Tip = tip,
		BaseExp = TripMath.BaseExp(profile.Rank, p.ExpMultiplier),
		StartDistrict = trip.Pickup.District,
		EndDistrict = trip.Dropoff.District,
		Surge = surge,
		Criminal = criminal,
		Rated = p.RatingStrictness > 0, -- false: the rider doesn't rate (getaway crews); no rating effects
		Bonus = if trip.Tutorial then TUT.Bonus else 0, -- the welcome bonus (ProgressService pays it with the fare)
	}
	callBehavior(trip, "OnDropoff", player, summary)
	summary.Fare = math.max(0, math.floor(tonumber(summary.Fare) or 0))
	summary.Tip = math.max(0, math.floor(tonumber(summary.Tip) or 0))

	Riders.Leave(trip.Riders, kerbCFrame(trip.Dropoff), if stars == nil then nil elseif stars >= 4 then "Happy" elseif stars <= 2 then "Unhappy" else nil)
	goIdle(player, st)
	GameEvents.TripCompleted:Fire(player, summary)
	if criminal then
		GameEvents.CriminalEscaped:Fire(player)
	end
	remote("TripCompleted"):FireClient(player, {
		Name = p.DisplayName,
		Stars = summary.Stars,
		Fare = summary.Fare,
		Tip = summary.Tip,
		Exp = math.floor(summary.BaseExp * Economy.ExpMultiplier(vehicleId, surge)), -- what ProgressService adds
		OnTime = onTime,
		EtaFraction = etaFraction,
		Km = trip.Km,
		Crashes = trip.Crashes,
		Surge = surge,
		RushHour = rushHour,
		Vip = vip,
		Criminal = criminal,
		Rated = summary.Rated,
		FirstTrip = trip.Tutorial,
		Bonus = summary.Bonus,
	})
	if trip.Tutorial then
		player:SetAttribute("FirstTrip", false)
	end
end

local function step(player: Player, st, now: number)
	local trip = st.Trip
	if trip then
		if trip.Phase == "ToPickup" then
			stepPickup(player, st, trip, now)
		elseif trip.Phase == "ToDropoff" then
			stepDropoff(player, st, trip, now)
		end
		return
	end
	local offer = st.Offer
	if offer then
		if now >= offer.ExpiresAt then
			st.Offer = nil
			st.NextOfferAt = now + nextGap(player)
			remote("OrderExpired"):FireClient(player, offer.Id)
		end
		return
	end
	if not DataService.Get(player) or not drivingCar(player) then
		st.NextOfferAt = math.max(st.NextOfferAt, now + D.FirstOfferDelay)
		return
	end
	if now >= st.NextOfferAt and not makeOffer(player, st, now) then
		st.NextOfferAt = now + 3 -- nowhere to send you right now; try again shortly
	end
end

-- ── Crash detection (every Heartbeat, riding trips only) ─────────────────────
-- Did the car hit something solid where it was heading? Six short rays from the car's box
-- (two heights x three across) along the old direction of travel. Exact geometry, only
-- collidable parts, never the car itself, characters, riders or terrain.
local function hitSomething(car: Model, dir: Vector3): boolean
	local cf, size = car:GetBoundingBox()
	local right, look = cf.RightVector, cf.LookVector
	local along = math.abs(dir:Dot(right)) * size.X / 2 + math.abs(dir:Dot(look)) * size.Z / 2
	local side = Vector3.yAxis:Cross(dir)
	local across = math.abs(side:Dot(right)) * size.X / 2 + math.abs(side:Dot(look)) * size.Z / 2
	local params = rayParams({ car, Workspace.Terrain, Workspace:FindFirstChild("Vehicles") or car }) -- player cars are ghosts to each other; police and the world count
	local reach = along + R.CrashProbeStuds
	for _, h in { -size.Y / 2 + 1.5, 0 } do
		for _, s in { -0.8, 0, 0.8 } do
			local origin = cf.Position + cf.UpVector * h + side * (across * s)
			if Workspace:Raycast(origin, dir * reach, params) then
				return true
			end
		end
	end
	return false
end

local function sampleCrash(player: Player, trip, now: number)
	local car = trip.Car
	local body = car and car.Parent and car.PrimaryPart
	local samples = trip.Samples
	if not body or car:GetAttribute("Frozen") then
		table.clear(samples)
		return
	end
	local v = body.AssemblyLinearVelocity
	local flat = Vector3.new(v.X, 0, v.Z)
	local speed = flat.Magnitude
	local pos = body.Position
	local last = samples[#samples]
	if last then
		local dt = now - last.T
		-- A jump in position faster than the car moves = a reset/teleport, not a crash.
		if (pos - last.P).Magnitude > math.max(last.S, speed) * dt + 3 then
			table.clear(samples)
		end
	end
	table.insert(samples, { T = now, S = speed, P = pos, Dir = if speed > 1 then flat.Unit else nil })
	while #samples > 1 and now - samples[1].T > R.CrashWindowSeconds do
		table.remove(samples, 1)
	end
	if now < trip.CrashCooldownUntil then
		return
	end
	local peak = samples[1]
	for _, s in samples do
		if s.S > peak.S then
			peak = s
		end
	end
	if peak.Dir and peak.S - speed >= R.CrashImpulseThreshold and hitSomething(car, peak.Dir) then
		trip.Crashes += 1
		trip.CrashCooldownUntil = now + R.CrashCooldownSeconds
		table.clear(samples)
		remote("TripStateChanged"):FireClient(player, "Crash", { Crashes = trip.Crashes })
	end
end

-- ── Client requests ──────────────────────────────────────────────────────────
local function throttled(st): boolean
	local now = os.clock()
	if now - st.LastRequest < REMOTE_MIN_GAP then
		return true
	end
	st.LastRequest = now
	return false
end

local function onRespond(player: Player, orderId: any, accept: any)
	if type(orderId) ~= "string" or type(accept) ~= "boolean" then
		return
	end
	local st = states[player]
	if not st or throttled(st) then
		return
	end
	local offer = st.Offer
	if not offer or offer.Id ~= orderId or st.Trip or os.clock() >= offer.ExpiresAt then
		return
	end
	if accept then
		acceptOffer(player, st)
	else
		st.Offer = nil
		st.NextOfferAt = os.clock() + D.DeclineCooldown
		remote("OrderExpired"):FireClient(player, offer.Id)
	end
end

local function onCancel(player: Player)
	local st = states[player]
	if not st or throttled(st) then
		return
	end
	local trip = st.Trip
	if not trip then
		return
	end
	if trip.Phase == "ToPickup" then
		dropOrder(player, st, "Trip cancelled.")
	elseif trip.Phase == "ToDropoff" then
		cancelRide(player, st, "Trip cancelled.")
	end
end

-- ── Public API ───────────────────────────────────────────────────────────────
-- For PoliceService: a getaway driver was caught. Ends the ride (the crew is arrested, no pay,
-- no other penalty) and fires GameEvents.Busted.
function TripService.Bust(player: Player): boolean
	local st = states[player]
	local trip = st and st.Trip
	if not trip or trip.Phase ~= "ToDropoff" or trip.Passenger.Category ~= "Criminal" then
		return false
	end
	local car = VehicleService.GetCar(player)
	Riders.Leave(trip.Riders, car and kerbBeside(car))
	goIdle(player, st)
	GameEvents.Busted:Fire(player)
	return true
end

-- Studio test helper (DebugService): the next order is this passenger type.
function TripService.ForceNextOffer(player: Player, passengerId: string): boolean
	local st = states[player]
	if not st or not PassengerConfig.Get(passengerId) or st.Trip then
		return false
	end
	st.ForcePassenger = passengerId
	if st.Offer then
		local id = st.Offer.Id
		st.Offer = nil
		remote("OrderExpired"):FireClient(player, id)
	end
	st.NextOfferAt = os.clock()
	return true
end

-- Is the player on a getaway job with the crew aboard? (PoliceService ends a chase when not.)
function TripService.HasGetaway(player: Player): boolean
	local st = states[player]
	local trip = st and st.Trip
	return trip ~= nil and trip.Phase ~= "ToPickup" and trip.Passenger.Category == "Criminal"
end

function TripService.HasTrip(player: Player): boolean
	local st = states[player]
	return st ~= nil and st.Trip ~= nil
end

-- ── Start ────────────────────────────────────────────────────────────────────
local function collectAnchors()
	anchors = Districts.Collect(CollectionService:GetTagged("DistrictAnchor"))
end

function TripService.Start()
	graph = RoadGraph.FromFolder(ReplicatedStorage:WaitForChild("RoadGraph"))
	for _, e in graph.Edges do
		local a, b = e.A.Position, e.B.Position
		if a.Y < MAX_ROAD_Y and b.Y < MAX_ROAD_Y and MathUtil.FlatDistance(a, b) >= MIN_EDGE_STUDS then
			table.insert(edges, e)
		end
	end
	if #edges == 0 then
		warn("[TripService] the road graph has no kerbside roads: no orders will be sent")
	end
	collectAnchors()
	CollectionService:GetInstanceAddedSignal("DistrictAnchor"):Connect(collectAnchors)
	CollectionService:GetInstanceRemovedSignal("DistrictAnchor"):Connect(collectAnchors)

	local function addPlayer(player: Player)
		if not states[player] then
			states[player] = { NextOfferAt = os.clock() + D.FirstOfferDelay, LastRequest = 0 }
		end
	end
	Players.PlayerAdded:Connect(addPlayer)
	local function markFirstTrip(player: Player, profile)
		player:SetAttribute("FirstTrip", profile.Stats.Trips == 0)
	end
	DataService.Loaded:Connect(markFirstTrip)
	for _, p in Players:GetPlayers() do
		local profile = DataService.Get(p)
		if profile then
			markFirstTrip(p, profile)
		end
	end
	for _, p in Players:GetPlayers() do
		addPlayer(p)
	end
	Players.PlayerRemoving:Connect(function(player)
		local st = states[player]
		states[player] = nil
		if st and st.Trip then
			Riders.DestroyAll(st.Trip.Riders)
		end
	end)

	-- a stunt with riders on board: one tip per ride, paid at the drop-off
	GameEvents.Stunt:Connect(function(player: Player)
		local st = states[player]
		local trip = st and st.Trip
		if trip and trip.Phase == "ToDropoff" and not trip.Stunted and trip.Passenger.Category ~= "Criminal" then
			trip.Stunted = true
			notify(player, "Stunt", "Your riders loved that! Tip at the drop-off")
		end
	end)

	remote("RespondToOrder").OnServerEvent:Connect(onRespond)
	remote("CancelTrip").OnServerEvent:Connect(onCancel)

	task.spawn(function()
		local lastWarn = 0
		while true do
			task.wait(TICK)
			local now = os.clock()
			for player, st in states do
				local ok, err = pcall(step, player, st, now)
				if not ok and now - lastWarn > 5 then
					lastWarn = now
					warn(`[TripService] {player.Name}: {err}`)
				end
			end
		end
	end)

	RunService.Heartbeat:Connect(function()
		local now = os.clock()
		for player, st in states do
			local trip = st.Trip
			if trip and trip.Phase == "ToDropoff" then
				local ok, err = pcall(sampleCrash, player, trip, now)
				if not ok then
					table.clear(trip.Samples)
					warn("[TripService] crash check: " .. tostring(err))
				end
			end
		end
	end)
end

return TripService
