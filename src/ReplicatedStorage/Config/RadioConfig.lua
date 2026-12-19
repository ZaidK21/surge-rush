--!strict
-- RadioConfig (ModuleScript) — ReplicatedStorage/Config/RadioConfig
-- Car Radio pass stations: original loops made by tools/make_radio.py and uploaded by the
-- experience owner. Every player hears the same spot in a station (it runs on server time), like
-- real radio. Volume is the loudest it plays; the "Radio" setting scales it.

return {
	Volume = 0.5,
	Stations = {
		{ Name = "Surge FM", Id = "rbxassetid://86001234306933" }, -- synthwave
		{ Name = "Neon Lo-Fi", Id = "rbxassetid://139489563340049" }, -- lo-fi beats
		{ Name = "Coast Drive", Id = "rbxassetid://74153928136238" }, -- funk-house
	},
}
