--!nonstrict
-- LightingService (ModuleScript) — ServerScriptService/Services/LightingService
-- Server owns time of day (Lighting replicates to everyone). Tweens between
-- LightingConfig presets, lays rain over them (darker, greyer, wet roads, heavy clouds),
-- and switches street/car/window lights at night or in rain. Clients draw the drops (RainController).

local Lighting = game:GetService("Lighting")
local TweenService = game:GetService("TweenService")
local CollectionService = game:GetService("CollectionService")
local Workspace = game:GetService("Workspace")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local LightingConfig = require(ReplicatedStorage.Config.LightingConfig)
local Remotes = require(ReplicatedStorage.Shared.Remotes)

local LightingService = {}

local clock = Instance.new("NumberValue")
local effects = {}
local overrideUntil = 0
local current = "Day"
local raining = false

local function ensure(className: string, name: string)
	local e = Lighting:FindFirstChild(name)
	if not e then
		e = Instance.new(className)
		e.Name = name
		e.Parent = Lighting
	end
	return e
end

local function setLights(on: boolean)
	Workspace:SetAttribute("LightsOn", on)
	for _, light in CollectionService:GetTagged("SR_NightLight") do
		light.Enabled = on
	end
	for _, p in CollectionService:GetTagged("SR_NightGlow") do
		if p:IsA("BasePart") then
			p.Material = if on then Enum.Material.Neon else Enum.Material.SmoothPlastic
			p.Color = (if on then p:GetAttribute("GlowColor") else p:GetAttribute("DayColor")) or p.Color
		end
	end
end

-- The look of a preset, with the rain overlay when raining. Pure: tested in Tests/LightingSpec.
function LightingService.Compose(p: any, wet: boolean)
	if not wet then
		return p
	end
	local r = LightingConfig.Rain
	local out = table.clone(p)
	out.Brightness = p.Brightness * r.BrightnessScale
	out.Atmosphere = table.clone(p.Atmosphere)
	for k, v in r.Atmosphere do
		out.Atmosphere[k] = v
	end
	out.Atmosphere.Color = p.Atmosphere.Color:Lerp(r.Grey, r.GreyMix)
	out.Atmosphere.Decay = p.Atmosphere.Decay:Lerp(r.Grey, r.GreyMix)
	out.ColorCorrection = table.clone(p.ColorCorrection)
	out.ColorCorrection.Saturation += r.SaturationAdd
	out.SunRays = { Intensity = 0, Spread = p.SunRays.Spread }
	out.StreetLightsOn = true -- headlights and street lamps on in rain
	out.CloudColor = p.CloudColor:Lerp(r.Grey, r.GreyMix)
	return out
end

local function setWetRoads(wet: boolean)
	local roads = Workspace:FindFirstChild("Map") and Workspace.Map:FindFirstChild("Roads")
	if not roads then
		return
	end
	local value = if wet then LightingConfig.Rain.RoadReflectance else 0
	for _, part in roads:GetDescendants() do
		if part:IsA("BasePart") and part.Material == Enum.Material.Asphalt then
			part.Reflectance = value
		end
	end
end

function LightingService.Apply(name: string, duration: number)
	local preset = LightingConfig.Presets[name]
	if not preset then
		return
	end
	current = name
	local p = LightingService.Compose(preset, raining)
	local info = TweenInfo.new(math.max(duration, 0.01), Enum.EasingStyle.Sine, Enum.EasingDirection.InOut)
	TweenService:Create(Lighting, info, {
		Brightness = p.Brightness,
		ExposureCompensation = p.ExposureCompensation,
		Ambient = p.Ambient,
		OutdoorAmbient = p.OutdoorAmbient,
	}):Play()
	TweenService:Create(effects.Atmosphere, info, p.Atmosphere):Play()
	TweenService:Create(effects.ColorCorrection, info, p.ColorCorrection):Play()
	TweenService:Create(effects.Bloom, info, p.Bloom):Play()
	TweenService:Create(effects.SunRays, info, p.SunRays):Play()
	local clouds = table.clone(if raining then LightingConfig.Rain.Clouds else LightingConfig.Rain.DryClouds)
	clouds.Color = p.CloudColor
	TweenService:Create(effects.Clouds, info, clouds):Play()

	-- Clock only moves forward (23:00 -> 13:30 goes through midnight, not backwards)
	local target = p.ClockTime
	while target < clock.Value do
		target += 24
	end
	if target ~= clock.Value then
		TweenService:Create(clock, info, { Value = target }):Play()
	end

	-- Lights, wet roads and the drops all switch at the midpoint of the transition
	local wet = raining
	task.delay(duration / 2, function()
		setLights(p.StreetLightsOn)
		setWetRoads(wet)
		Workspace:SetAttribute("Rain", wet)
	end)
	Workspace:SetAttribute("Preset", name)
end

-- Rain on or off over the current time of day.
function LightingService.SetRain(on: boolean, duration: number)
	raining = on
	LightingService.Apply(current, duration)
end

function LightingService.Start()
	effects.Atmosphere = ensure("Atmosphere", "Atmosphere")
	effects.ColorCorrection = ensure("ColorCorrectionEffect", "ColorCorrection")
	effects.Bloom = ensure("BloomEffect", "Bloom")
	effects.SunRays = ensure("SunRaysEffect", "SunRays")
	effects.Clouds = Workspace.Terrain:FindFirstChildOfClass("Clouds") or Instance.new("Clouds")
	effects.Clouds.Parent = Workspace.Terrain
	local sky = Lighting:FindFirstChildOfClass("Sky") or Instance.new("Sky")
	for k, v in LightingConfig.Sky do
		sky[k] = v
	end
	sky.Parent = Lighting

	clock.Changed:Connect(function(v)
		Lighting.ClockTime = v % 24
	end)

	local cycle = LightingConfig.Cycle
	clock.Value = LightingConfig.Presets[cycle.Order[1]].ClockTime
	LightingService.Apply(cycle.Order[1], 0)

	Remotes.Get("DebugSetPreset").OnServerEvent:Connect(function(_player, name)
		if not RunService:IsStudio() or typeof(name) ~= "string" then
			return
		end
		if name == "Rain" then -- the L key's "Rain" step toggles rain over the current preset
			overrideUntil = os.clock() + 120
			LightingService.SetRain(not raining, 3)
		elseif LightingConfig.Presets[name] then
			overrideUntil = os.clock() + 120
			LightingService.Apply(name, 3)
		end
	end)

	if not cycle.Enabled then
		return
	end
	task.spawn(function()
		local index = 1
		while true do
			task.wait(cycle.SecondsPerPreset)
			if os.clock() >= overrideUntil then
				index = index % #cycle.Order + 1
				raining = math.random() < cycle.RainChance
				LightingService.Apply(cycle.Order[index], cycle.TransitionSeconds)
			end
		end
	end)
end

return LightingService
