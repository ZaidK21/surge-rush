--!strict
-- PoliceConfig (ModuleScript) — ReplicatedStorage/Config/PoliceConfig
-- The chase on a Getaway job (Services/PoliceService). Heat starts at 1 when the crew boards
-- and rises the longer the police keep you in sight. Escape = no police car can see you for
-- LoseSightSeconds. Busted = slow (GameConfig.Criminal) next to a police car: lose the fare,
-- nothing else. Speeds in studs/s (the starter car's top speed is 92).

return {
	Heat = {
		{ Cars = 2, Roadblocks = 0, Speed = 86 },
		{ Cars = 3, Roadblocks = 1, Speed = 95 },
		{ Cars = 4, Roadblocks = 2, Speed = 104 },
	},
	HeatRiseSeconds = 20, -- seconds in sight per heat level
	LoseSightSeconds = 4, -- out of every police car's sight this long = escaped
	StartGraceSeconds = 6, -- extra unseen time needed before the police first spot you
	SightRange = 320, -- studs; buildings and hills block sight
	SpawnMinStuds = 160,
	SpawnMaxStuds = 340,
	DirectChaseStuds = 130, -- closer than this and in sight: drive straight at you
	BoxGapStuds = 9, -- where they settle around you: behind, left, right
	TurnRate = 4, -- how fast a police car turns (higher = sharper)
	RepathSeconds = 1,
	RoadblockAheadMin = 280, -- studs along your road route to the drop-off
	RoadblockAheadMax = 560,
	RoadblockClearStuds = 650, -- more than RoadblockAheadMax, so a new block is never cleared at once -- a roadblock this far behind you is taken away
	-- Siren on every chasing car (roadblocks stay quiet). An original wail made by
	-- tools/make_siren.py, uploaded to the owner's account. Heard up to MaxDistance studs.
	Siren = { Id = "rbxassetid://116534314214986", Volume = 0.5, MinDistance = 40, MaxDistance = 700 },
	Body = "PolicePhoenix", -- converted model (ReplicatedStorage.Bodies, see ModelLibrary); a box car until it loads
}
