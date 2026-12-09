--!strict
-- LightingConfig (ModuleScript) — ReplicatedStorage/Config/LightingConfig
-- Time-of-day / weather presets applied by the client LightingController (tweened).
-- Values are STARTING POINTS for Lighting.Technology = Future; tune in Studio.
-- Style rule: shadows never pure black (lifted Ambient), slightly rich saturation.

export type Preset = {
	ClockTime: number,
	Brightness: number,
	ExposureCompensation: number,
	Ambient: Color3,
	OutdoorAmbient: Color3,
	Atmosphere: { Density: number, Haze: number, Glare: number, Color: Color3, Decay: Color3 },
	ColorCorrection: { Saturation: number, Contrast: number, Brightness: number, TintColor: Color3 },
	Bloom: { Intensity: number, Size: number, Threshold: number },
	SunRays: { Intensity: number, Spread: number },
	StreetLightsOn: boolean,
	Rain: boolean,
}

local rgb = Color3.fromRGB

local LightingConfig = {}

LightingConfig.Presets = {
	Day = {
		ClockTime = 13.5, Brightness = 3.2, ExposureCompensation = 0.15,
		Ambient = rgb(70, 74, 84), OutdoorAmbient = rgb(140, 146, 160),
		Atmosphere = { Density = 0.28, Haze = 1.2, Glare = 0.3, Color = rgb(208, 228, 243), Decay = rgb(110, 130, 160) },
		ColorCorrection = { Saturation = 0.12, Contrast = 0.08, Brightness = 0.02, TintColor = rgb(255, 253, 248) },
		Bloom = { Intensity = 0.6, Size = 24, Threshold = 1.6 },
		SunRays = { Intensity = 0.05, Spread = 0.6 },
		StreetLightsOn = false, Rain = false,
	},
	GoldenHour = {
		ClockTime = 17.6, Brightness = 2.6, ExposureCompensation = 0.25,
		Ambient = rgb(80, 66, 70), OutdoorAmbient = rgb(150, 120, 110),
		Atmosphere = { Density = 0.34, Haze = 2.0, Glare = 1.2, Color = rgb(255, 196, 150), Decay = rgb(160, 100, 120) },
		ColorCorrection = { Saturation = 0.18, Contrast = 0.10, Brightness = 0.02, TintColor = rgb(255, 236, 214) },
		Bloom = { Intensity = 0.9, Size = 30, Threshold = 1.4 },
		SunRays = { Intensity = 0.12, Spread = 0.8 },
		StreetLightsOn = false, Rain = false,
	},
	Evening = {
		ClockTime = 18.9, Brightness = 1.4, ExposureCompensation = 0.3,
		Ambient = rgb(60, 58, 80), OutdoorAmbient = rgb(96, 92, 130),
		Atmosphere = { Density = 0.36, Haze = 2.2, Glare = 0.6, Color = rgb(200, 150, 190), Decay = rgb(70, 60, 120) },
		ColorCorrection = { Saturation = 0.14, Contrast = 0.12, Brightness = 0.0, TintColor = rgb(240, 232, 255) },
		Bloom = { Intensity = 1.0, Size = 32, Threshold = 1.2 },
		SunRays = { Intensity = 0.06, Spread = 0.7 },
		StreetLightsOn = true, Rain = false,
	},
	Night = {
		ClockTime = 23.0, Brightness = 0.6, ExposureCompensation = 0.4,
		Ambient = rgb(40, 44, 62), OutdoorAmbient = rgb(56, 62, 90), -- lifted: night stays readable
		Atmosphere = { Density = 0.32, Haze = 1.4, Glare = 0.0, Color = rgb(70, 80, 120), Decay = rgb(30, 34, 60) },
		ColorCorrection = { Saturation = 0.20, Contrast = 0.14, Brightness = 0.0, TintColor = rgb(225, 232, 255) },
		Bloom = { Intensity = 1.3, Size = 36, Threshold = 0.9 }, -- neon + headlights glow
		SunRays = { Intensity = 0.0, Spread = 0.0 },
		StreetLightsOn = true, Rain = false,
	},
	Rain = {
		ClockTime = 14.0, Brightness = 1.6, ExposureCompensation = 0.1,
		Ambient = rgb(70, 76, 86), OutdoorAmbient = rgb(110, 118, 132),
		Atmosphere = { Density = 0.45, Haze = 3.0, Glare = 0.0, Color = rgb(170, 182, 196), Decay = rgb(110, 120, 135) },
		ColorCorrection = { Saturation = -0.05, Contrast = 0.06, Brightness = -0.02, TintColor = rgb(232, 240, 250) },
		Bloom = { Intensity = 0.8, Size = 28, Threshold = 1.2 },
		SunRays = { Intensity = 0.0, Spread = 0.0 },
		StreetLightsOn = true, Rain = true, -- rain particles, wet-road material swap, windshield drops in FPV
	},
} :: { [string]: Preset }

-- Server picks the cycle; all clients follow it.
LightingConfig.Cycle = {
	Enabled = true,
	Order = { "Day", "GoldenHour", "Evening", "Night" },
	SecondsPerPreset = 360, -- full cycle = 24 min
	TransitionSeconds = 45,
	RainChancePerCycle = 0.3, -- rain replaces Day or Evening when rolled
}

return LightingConfig
