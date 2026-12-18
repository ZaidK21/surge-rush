--!strict
-- AmbienceConfig (ModuleScript) — ReplicatedStorage/Config/AmbienceConfig
-- The city's background sounds: original loops made by tools/make_ambience.py and uploaded by
-- the experience owner. Volume is the loudest each plays; the "City sounds" setting scales it.
--   City: a quiet bed everywhere (far traffic, cars passing, a few birds)
--   Waves: from the shoreline (ShoreZ, MapBuilder's SEA_Z), fading out within MaxDistance

return {
	City = { Id = "rbxassetid://111568637527409", Volume = 0.35 },
	Waves = { Id = "rbxassetid://72245269648699", Volume = 0.6, MinDistance = 60, MaxDistance = 450 },
	ShoreZ = 2140,
	ShoreHalfWidth = 3000, -- the beach runs x -3000..3000
}
