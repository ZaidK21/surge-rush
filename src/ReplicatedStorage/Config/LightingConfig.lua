--!strict
-- LightingConfig (ModuleScript) — ReplicatedStorage/Config/LightingConfig
-- Time-of-day presets, tweened by the server's LightingService. Rain is an overlay on any of them.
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
	CloudColor: Color3, -- the clouds take the light of the hour (pink-gold at golden hour, blue at night)
}

local rgb = Color3.fromRGB

local LightingConfig = {}

LightingConfig.Presets = {
	Day = {
		-- bright stylised: warm clear light, soft blue haze far off, colours a touch richer
		ClockTime = 13.5, Brightness = 3.4, ExposureCompensation = 0.2,
		Ambient = rgb(78, 80, 90), OutdoorAmbient = rgb(152, 154, 166),
		Atmosphere = { Density = 0.26, Haze = 1.0, Glare = 0.35, Color = rgb(214, 232, 246), Decay = rgb(120, 146, 178) },
		ColorCorrection = { Saturation = 0.2, Contrast = 0.07, Brightness = 0.03, TintColor = rgb(255, 250, 240) },
		Bloom = { Intensity = 0.7, Size = 24, Threshold = 1.5 },
		SunRays = { Intensity = 0.08, Spread = 0.6 },
		StreetLightsOn = false,
		CloudColor = rgb(255, 255, 255),
	},
	GoldenHour = {
		ClockTime = 17.6, Brightness = 2.6, ExposureCompensation = 0.25,
		Ambient = rgb(80, 66, 70), OutdoorAmbient = rgb(150, 120, 110),
		Atmosphere = { Density = 0.34, Haze = 2.0, Glare = 1.2, Color = rgb(255, 196, 150), Decay = rgb(160, 100, 120) },
		ColorCorrection = { Saturation = 0.22, Contrast = 0.10, Brightness = 0.03, TintColor = rgb(255, 236, 214) },
		Bloom = { Intensity = 0.9, Size = 30, Threshold = 1.4 },
		SunRays = { Intensity = 0.12, Spread = 0.8 },
		StreetLightsOn = false,
		CloudColor = rgb(255, 196, 170),
	},
	Evening = {
		ClockTime = 18.9, Brightness = 1.4, ExposureCompensation = 0.3,
		Ambient = rgb(60, 58, 80), OutdoorAmbient = rgb(96, 92, 130),
		Atmosphere = { Density = 0.36, Haze = 2.2, Glare = 0.6, Color = rgb(200, 150, 190), Decay = rgb(70, 60, 120) },
		ColorCorrection = { Saturation = 0.14, Contrast = 0.12, Brightness = 0.0, TintColor = rgb(240, 232, 255) },
		Bloom = { Intensity = 1.0, Size = 32, Threshold = 1.2 },
		SunRays = { Intensity = 0.06, Spread = 0.7 },
		StreetLightsOn = true,
		CloudColor = rgb(220, 160, 200),
	},
	Night = {
		ClockTime = 23.0, Brightness = 0.6, ExposureCompensation = 0.4,
		Ambient = rgb(40, 44, 62), OutdoorAmbient = rgb(56, 62, 90), -- lifted: night stays readable
		Atmosphere = { Density = 0.32, Haze = 1.4, Glare = 0.0, Color = rgb(70, 80, 120), Decay = rgb(30, 34, 60) },
		ColorCorrection = { Saturation = 0.20, Contrast = 0.14, Brightness = 0.0, TintColor = rgb(225, 232, 255) },
		Bloom = { Intensity = 1.3, Size = 36, Threshold = 0.9 }, -- neon + headlights glow
		SunRays = { Intensity = 0.0, Spread = 0.0 },
		StreetLightsOn = true,
		CloudColor = rgb(90, 100, 150),
	},
} :: { [string]: Preset }

-- The sky: a bigger, stylised sun and moon and a starry night (Lighting.Sky, made by LightingService).
LightingConfig.Sky = { SunAngularSize = 16, MoonAngularSize = 11, StarCount = 3500 }

-- Server picks the cycle; all clients follow it.
LightingConfig.Cycle = {
	Enabled = true,
	Order = { "Day", "GoldenHour", "Evening", "Night" },
	SecondsPerPreset = 360, -- full cycle = 24 min
	TransitionSeconds = 45,
	RainChance = 0.15, -- rolled at every preset change; rain then lasts that preset (about 1 in 7 slots rains)
}

-- Rain, laid over whichever time of day is showing (rain at night keeps the night).
LightingConfig.Rain = {
	BrightnessScale = 0.55,
	Atmosphere = { Density = 0.45, Haze = 3.0, Glare = 0 }, -- replaces these fields
	GreyMix = 0.6, -- atmosphere colours move this far toward Grey
	Grey = rgb(150, 160, 172),
	SaturationAdd = -0.2,
	RoadReflectance = 0.18, -- wet look on asphalt (Workspace.Map.Roads)
	Clouds = { Cover = 0.9, Density = 0.75 },
	DryClouds = { Cover = 0.45, Density = 0.35 },
	-- client (RainController): drops per second around the camera; phones get PhoneScale of it
	DropsPerSecond = 900,
	PhoneScale = 0.4,
}

return LightingConfig
