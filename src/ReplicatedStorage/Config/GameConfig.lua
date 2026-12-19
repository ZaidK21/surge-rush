--!strict
-- GameConfig (ModuleScript) — ReplicatedStorage/Config/GameConfig
-- Global tuning knobs. Balance changes should only touch tables like this one.

local GameConfig = {}

-- Distance display: arcade scale (not real-world 0.28 m/stud) so trips "feel" longer.
GameConfig.STUDS_PER_KM = 1000

GameConfig.DataStore = {
	Name = "PlayerData_v1", -- bump suffix only with a migration in DataService
	AutosaveInterval = 120, -- seconds
	MaxRetries = 5,
	RetryBaseDelay = 1, -- exponential backoff: base * 2^(attempt-1)
	SessionLockTimeout = 360, -- seconds before a stale lock is ignored (autosave renews it every 120 s, so 3 missed autosaves = the server is gone)
}

GameConfig.Dispatch = {
	OfferExpireSeconds = 15,
	MinSecondsBetweenOffers = 6,
	MaxSecondsBetweenOffers = 18,
	FirstOfferDelay = 4, -- new players get an order almost immediately
	CriminalBaseChance = 0.06, -- per offer, scaled by RankConfig.CriminalChanceMultiplier
	DeclineCooldown = 3,
	-- Where orders come from (flat studs). Pickups are near the car; trips are sized so the
	-- average route is ~1.5 km, the length tools/pacing.py assumes (BASE_TRIP_CASH).
	PickupMinStuds = 120,
	PickupMaxStuds = 700,
	TripMinStuds = 700,
	TripMaxStuds = 2000,
	SpotSamples = 48, -- random kerb spots tried per pickup / drop-off search
	LandmarkChance = 0.3, -- odds a pickup or drop-off is at a landmark (hospital, stadium...) when one is in range
	RiderWeights = { 60, 28, 12 }, -- odds of 1, 2 or 3 riders (capped by the car's seats)
}

-- The guided first trip (a player with no completed trips): one easy, short order, ~2 min.
GameConfig.Tutorial = {
	Passenger = "standard",
	OfferExpireSeconds = 60, -- time to read the phone and find the accept button
	PickupMaxStuds = 400,
	TripMinStuds = 500,
	TripMaxStuds = 900,
	EtaScale = 1.6, -- a first-timer still gets five stars when driving carefully
	Bonus = 600, -- paid once on top of the first fare: one Economy tune level (TuningConfig.BaseCost.Economy)
}

GameConfig.Trip = {
	PickupRadius = 18, -- studs
	PickupMaxSpeed = 10, -- studs/s; must be at or below to board passenger
	DropoffRadius = 20,
	DropoffMaxSpeed = 8, -- a rolling stop is enough (the TooFast check still guards the payout)
	DropoffHoldSeconds = 0.4,
	-- Anti-cheat: a ride faster than the straight line at this multiple of the car's top speed is not paid
	-- (a real route is longer and slower; a teleported or car-called ride is not).
	MinTripSpeedFactor = 1.2,
	EtaSpeedAssumption = 70, -- studs/s used to compute target ETA from route length
	EtaGraceFactor = 1.25, -- ETA * this = on-time limit
	EtaBaseSeconds = 8, -- added to every ETA: pulling away and the final stop
	BoardSeconds = 1.0, -- riders need this long, car stopped in the ring, to get in
	PickupWaitBase = 45, -- seconds a rider waits for you, plus...
	PickupWaitFactor = 3, -- ...this many times the drive to them (at EtaSpeedAssumption)
	AbandonEtaFraction = 3.0, -- riders give up at 3x the ETA: counts as a cancelled ride
	CancelStars = 1, -- rating a rider gives when the ride is cancelled after pickup
	TipMinStars = 4, -- riders only tip a 4- or 5-star ride
}

GameConfig.Progression = {
	BaseTripExp = 30, -- * PassengerConfig.ExpMultiplier * (1 + RankScalePerRank * (rank-1))
	BaseFare = 50,
	FarePerKm = 120, -- fare = (BaseFare + km*FarePerKm) * rank payout * rating multiplier
	RankScalePerRank = 0.15,
	TrialOverflowCap = 0.25, -- EXP banked past a full bar while a trial is pending (fraction of next rank)
	AscendantLevelExp = 27000, -- ~5 h per endless Ascendant Level; each level gives a cosmetic + Pass XP (prestige)
}

GameConfig.Rating = {
	StartRating = 5.0,
	RollingWindow = 50, -- overall rating = average of last N trips
	CrashImpulseThreshold = 45, -- studs/s velocity drop vs static world = 1 crash
	CrashWindowSeconds = 0.3, -- ...within this window, with something solid touching the car
	CrashCooldownSeconds = 1.5, -- one impact never counts twice
	CrashProbeStuds = 2, -- how close "touching" is (studs around the car's box)
	CrashPenaltyPerHit = 0.5,
	LatePenaltyPerTenPercent = 0.4,
	-- Overall rating -> fare multiplier (linear interpolation between points)
	FareMultiplierCurve = {
		{ Rating = 1.0, Multiplier = 0.70 },
		{ Rating = 3.0, Multiplier = 0.90 },
		{ Rating = 4.0, Multiplier = 1.00 },
		{ Rating = 4.5, Multiplier = 1.10 },
		{ Rating = 5.0, Multiplier = 1.25 },
	},
	-- Explicitly NOT penalized: speed, weaving through traffic, red lights.
}

GameConfig.Criminal = {
	-- Getaway orders: PoliceService chases you (heat, escape: Config/PoliceConfig). Studio key 6
	-- forces one for testing (DebugService). Busted = lose the fare, no other penalty.
	OffersEnabled = true,
	BustRadius = 20,
	BustMaxSpeed = 6, -- player slower than this near police...
	BustSeconds = 3, -- ...for this long = busted
}

GameConfig.Camera = {
	-- First person (cockpit view) is off at launch: car interiors come in a later update. Off = no V / Y toggle,
	-- no touch "View" button and no hint; the cockpit code stays for that update.
	FirstPerson = false,
	ToggleKey = Enum.KeyCode.V,
	GamepadToggle = Enum.KeyCode.ButtonY,
	-- Chase camera (matches the third-person reference: low, car in lower third)
	ChaseDistance = 17, -- studs behind the car's centre
	ChaseHeight = 5.5,
	LookAhead = 12, -- studs in front of the car the camera aims at
	FollowStiffness = 9, -- higher = tighter; lower = more lag in turns
	FovBase = 70,
	FovMaxSpeed = 85, -- reached at the car's TopSpeed
	MotionBlurStart = 0.7, -- fraction of TopSpeed
}

-- Speedometer: arcade display, independent of the map distance scale.
-- Starter (95 studs/s) shows ~152 km/h; top-rank cars show ~280.
GameConfig.Hud = {
	SpeedoKmhPerStudPerSec = 1.6,
}

return GameConfig
