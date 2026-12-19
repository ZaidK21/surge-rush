--!strict
-- CarSoundConfig (ModuleScript) — ReplicatedStorage/Config/CarSoundConfig
-- Driving sounds: original loops made by tools/make_car_sounds.py and uploaded by the experience
-- owner. Volume is the loudest each plays; the "Car sounds" setting scales it.
--   Engine: one loop pitched by speed through fake gears (PlaybackSpeed IdlePitch..TopPitch per gear)
--   Squeal: tyre squeal, louder the more the car slides sideways (and while drifting)
--   Crash: a thump when your car loses a lot of speed at once (hitting a wall, a pole, the police)
-- Other players' cars play their engine too, as a 3D sound within OtherMaxDistance.

return {
	Engine = { Id = "rbxassetid://115640255492396", Volume = 0.45 },
	Squeal = { Id = "rbxassetid://131607620936059", Volume = 0.35 },
	Crash = { Id = "rbxassetid://91037500648456", Volume = 0.6 },
	Gears = 5,
	IdlePitch = 0.7, -- standing still
	LowPitch = 0.85, -- each gear after the first starts here
	TopPitch = 1.75, -- each gear ends here
	SlideStart = 6, -- studs/s of sideways speed before the tyres squeal
	SlideFull = 26, -- squeal at full volume
	CrashDrop = 30, -- studs/s lost within CrashWindow that counts as a hit
	CrashWindow = 0.15,
	OtherMaxDistance = 220,
}
