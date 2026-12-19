--!strict
-- TrafficConfig (ModuleScript) — ReplicatedStorage/Config/TrafficConfig
-- AI traffic. Each client simulates its own traffic around its camera (Shared/Traffic,
-- Controllers/TrafficController), so phones can run fewer cars and the server pays nothing.
-- Speeds in studs/s (the starter car's top speed is 92).

return {
	Count = 22, -- medium traffic on PC / console
	PhoneCount = 9,
	SaverShare = 0.55, -- "Saver" graphics setting: this share of the cars (phones 5, PC 13)
	LaneOffset = 7, -- studs right of the road centre: the inner right lane (lanes are 14 wide)
	LaneHalfWidth = 6, -- something this close to a car's lane line counts as "in my lane"
	SpawnMin = 220, -- studs from the camera
	SpawnMax = 620,
	Despawn = 760,
	SpeedMin = 38,
	SpeedMax = 52,
	CornerSlow = 0.4, -- fraction of its speed a car keeps through a U-turn (straight on = 1)
	Accel = 18,
	Brake = 60,
	Gap = 14, -- studs a car stops behind whatever is in front of it
	MaxGreen = 6, -- seconds one road may keep a junction while cars from other roads wait
	-- Converted models (ReplicatedStorage.Bodies, see ModelLibrary), shared out over the traffic cars.
	Bodies = { "Fairheaven", "LumoHatch", "MarevaSaloon", "KazeSedan", "Trailo", "NordvikEstate", "VoltaQ" },
	Colors = {
		Color3.fromRGB(226, 224, 218), Color3.fromRGB(46, 50, 56), Color3.fromRGB(132, 138, 146),
		Color3.fromRGB(150, 36, 40), Color3.fromRGB(34, 70, 128), Color3.fromRGB(64, 100, 78),
		Color3.fromRGB(196, 180, 150), Color3.fromRGB(20, 22, 26),
	},
}
