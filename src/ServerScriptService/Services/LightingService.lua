--!nonstrict
-- LightingService (ModuleScript) — ServerScriptService/Services/LightingService
-- Server owns time of day (Lighting replicates to everyone). Tweens between
-- LightingConfig presets and switches street/car/window lights at night.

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

function LightingService.Apply(name: string, duration: number)
	local p = LightingConfig.Presets[name]
	if not p then
		return
	end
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

	-- Clock only moves forward (23:00 -> 13:30 goes through midnight, not backwards)
	local target = p.ClockTime
	while target < clock.Value do
		target += 24
	end
	TweenService:Create(clock, info, { Value = target }):Play()

	-- Lights switch at the midpoint of the transition
	task.delay(duration / 2, setLights, p.StreetLightsOn)
	Workspace:SetAttribute("Preset", name)
	Workspace:SetAttribute("Rain", p.Rain)
end

function LightingService.Start()
	effects.Atmosphere = ensure("Atmosphere", "Atmosphere")
	effects.ColorCorrection = ensure("ColorCorrectionEffect", "ColorCorrection")
	effects.Bloom = ensure("BloomEffect", "Bloom")
	effects.SunRays = ensure("SunRaysEffect", "SunRays")

	clock.Changed:Connect(function(v)
		Lighting.ClockTime = v % 24
	end)

	local cycle = LightingConfig.Cycle
	clock.Value = LightingConfig.Presets[cycle.Order[1]].ClockTime
	LightingService.Apply(cycle.Order[1], 0)

	Remotes.Get("DebugSetPreset").OnServerEvent:Connect(function(_player, name)
		if RunService:IsStudio() and typeof(name) == "string" and LightingConfig.Presets[name] then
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
				local name = cycle.Order[index]
				if (name == "Day" or name == "Evening") and math.random() < cycle.RainChancePerCycle then
					name = "Rain"
				end
				LightingService.Apply(name, cycle.TransitionSeconds)
			end
		end
	end)
end

return LightingService
