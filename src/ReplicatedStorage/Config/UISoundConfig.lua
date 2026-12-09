--!strict
-- UISoundConfig (ModuleScript) — ReplicatedStorage/Config/UISoundConfig
-- The menu and HUD sounds. Built-in Roblox sounds (rbxasset://) so they work with no upload.
-- To use your own: upload the sound, then put "rbxassetid://<id>" in Id. Volume is the
-- loudest it ever plays; the player's "Menu sounds" slider scales it down.
-- Keep them short and soft: a menu that clicks loudly feels cheap.

return {
	Tap = { Id = "rbxasset://sounds/clickfast.wav", Volume = 0.35, Speed = 1.1 }, -- a button or tile
	Tab = { Id = "rbxasset://sounds/switch.wav", Volume = 0.3, Speed = 1.25 }, -- tabs, class pills
	Toggle = { Id = "rbxasset://sounds/switch.wav", Volume = 0.3, Speed = 1.4 }, -- settings controls
	Buy = { Id = "rbxasset://sounds/electronicpingshort.wav", Volume = 0.45, Speed = 0.9 }, -- a purchase goes through
	Claim = { Id = "rbxasset://sounds/electronicpingshort.wav", Volume = 0.4, Speed = 1.15 }, -- quest / pass reward
	Error = { Id = "rbxasset://sounds/button.wav", Volume = 0.3, Speed = 0.7 }, -- can't do that
	Open = { Id = "rbxasset://sounds/swoosh.wav", Volume = 0.18, Speed = 1.3 }, -- menu opens
	Offer = { Id = "rbxasset://sounds/electronicpingshort.wav", Volume = 0.5, Speed = 1.0 }, -- a job offer arrives
	Surge = { Id = "rbxasset://sounds/electronicpingshort.wav", Volume = 0.4, Speed = 0.8 }, -- surge banner
	-- GPS (uses the "GPS chime" toggle instead of the menu slider)
	Chime = { Id = "rbxasset://sounds/electronicpingshort.wav", Volume = 0.35, Speed = 1.35 }, -- a turn is coming
}
