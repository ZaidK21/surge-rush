--!strict
-- AmbientController (ModuleScript) — StarterPlayerScripts/Controllers
-- Moves this client's copies of the airport's flying airliner (tag "SR_Flight", path in
-- Shared/FlightPath) and the coast's sailboats (tag "SR_Boat": circles about their Centre
-- attribute) and turns the coast's Ferris wheel (tag "SR_Spin": about its Axle attribute, one
-- turn every Period seconds; its "Pod" gondolas keep hanging upright), timed on the server's clock so every player sees them in the same place. Also
-- plays the city's background sounds (Config/AmbienceConfig): a quiet city bed everywhere and
-- surf from the nearest point of the shoreline, both scaled by the "City sounds" setting. On phones it
-- thins the outer woods (tag "SR_Thin") to half.

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local AmbienceConfig = require(ReplicatedStorage.Config.AmbienceConfig)
local FlightPath = require(ReplicatedStorage.Shared.FlightPath)
local SettingsController = require(script.Parent.SettingsController)

local AmbientController = {}

local movers: { [Model]: string } = {}
-- Ferris gondolas: each pod's hinge (its top centre) in the axle's frame, and the pod relative to its hinge.
-- Read from the server's pose (wheel at angle 0), which a Persistent model shows when it first arrives.
type Pod = { Part: BasePart, Hinge: Vector3, Rel: CFrame }
local pods: { [Model]: { Pod } } = {}

local function readPods(m: Model)
	local axle = m:GetAttribute("Axle")
	if typeof(axle) ~= "CFrame" then
		return
	end
	local list = {}
	for _, p in m:GetDescendants() do
		if p:IsA("BasePart") and string.match(p.Name, "^Pod") then
			local hinge = p.Position + Vector3.new(0, p.Size.Y / 2, 0)
			table.insert(list, { Part = p, Hinge = axle:PointToObjectSpace(hinge), Rel = CFrame.new(hinge):ToObjectSpace(p.CFrame) })
		end
	end
	pods[m] = list
end

local function watch(tag: string)
	local function add(m: Instance)
		if m:IsA("Model") then
			movers[m] = tag
			if tag == "SR_Spin" then
				readPods(m)
			end
		end
	end
	for _, m in CollectionService:GetTagged(tag) do
		add(m)
	end
	CollectionService:GetInstanceAddedSignal(tag):Connect(add)
	CollectionService:GetInstanceRemovedSignal(tag):Connect(function(m)
		movers[m :: Model] = nil
		pods[m :: Model] = nil
	end)
end

local function boatAt(m: Model, now: number): CFrame?
	local c, r, period, phase = m:GetAttribute("Centre"), m:GetAttribute("Radius"), m:GetAttribute("Period"), m:GetAttribute("Phase")
	if typeof(c) ~= "Vector3" or type(r) ~= "number" or type(period) ~= "number" or type(phase) ~= "number" then
		return nil
	end
	local a = 2 * math.pi * ((now / period + phase) % 1)
	local pos = c + Vector3.new(math.cos(a), 0, math.sin(a)) * r
	local heading = Vector3.new(-math.sin(a), 0, math.cos(a)) -- round the circle (nose is -Z)
	local swell = now * 1.3 + phase * 10
	return CFrame.lookAt(pos, pos + heading) * CFrame.new(0, 0.25 * math.sin(swell), 0) * CFrame.Angles(0, 0, 0.04 * math.sin(swell * 0.7))
end

local function spinAt(m: Model, now: number): CFrame?
	local axle, period = m:GetAttribute("Axle"), m:GetAttribute("Period")
	if typeof(axle) ~= "CFrame" or type(period) ~= "number" then
		return nil
	end
	return axle * CFrame.Angles(0, 0, 2 * math.pi * ((now / period) % 1)) -- the axle is the model's Z
end

local function startSounds(): BasePart
	local city = Instance.new("Sound")
	city.Name = "CityAmbience"
	city.SoundId = AmbienceConfig.City.Id
	city.Looped = true
	city.Parent = game:GetService("SoundService")
	-- surf: a local emitter that slides along the shoreline to the point nearest the camera
	local shore = Instance.new("Part")
	shore.Name = "ShoreSound"
	shore.Anchored, shore.CanCollide, shore.CanQuery, shore.CanTouch = true, false, false, false
	shore.Transparency, shore.Size = 1, Vector3.one
	local waves = Instance.new("Sound")
	waves.SoundId = AmbienceConfig.Waves.Id
	waves.Looped = true
	waves.RollOffMode = Enum.RollOffMode.InverseTapered
	waves.RollOffMinDistance = AmbienceConfig.Waves.MinDistance
	waves.RollOffMaxDistance = AmbienceConfig.Waves.MaxDistance
	waves.Parent = shore
	shore.Parent = Workspace
	local function volume()
		local v = SettingsController.CityVolume()
		city.Volume = AmbienceConfig.City.Volume * v
		waves.Volume = AmbienceConfig.Waves.Volume * v
	end
	volume()
	SettingsController.Changed:Connect(function(key)
		if key == "CitySounds" then
			volume()
		end
	end)
	city:Play()
	waves:Play()
	return shore
end

-- Phones draw half the woods: every other "SR_Thin" tree (by its position, the same on every phone) is removed
-- from this client's copy, again each time it streams back in.
local PHONE = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled
local function thin(m: Instance)
	if m:IsA("Model") then
		local p = m:GetPivot().Position
		if (math.floor(p.X) + math.floor(p.Z)) % 2 == 0 then
			m:Destroy()
		end
	end
end

function AmbientController.Start()
	if PHONE then
		for _, m in CollectionService:GetTagged("SR_Thin") do
			thin(m)
		end
		CollectionService:GetInstanceAddedSignal("SR_Thin"):Connect(thin)
	end
	watch("SR_Flight")
	watch("SR_Boat")
	watch("SR_Spin")
	local shore = startSounds()
	RunService.Heartbeat:Connect(function()
		local now = Workspace:GetServerTimeNow()
		local cam = Workspace.CurrentCamera
		if cam then
			local w = AmbienceConfig.ShoreHalfWidth
			shore.CFrame = CFrame.new(math.clamp(cam.CFrame.Position.X, -w, w), 1, AmbienceConfig.ShoreZ)
		end
		for m, tag in movers do
			if not m.Parent then
				movers[m] = nil
				pods[m] = nil
				continue
			end
			if tag == "SR_Flight" then
				local z, y = m:GetAttribute("RunwayZ"), m:GetAttribute("GroundY")
				if type(z) == "number" and type(y) == "number" then
					m:PivotTo(CFrame.new(0, y, z) * FlightPath.Plane(now))
				end
			else
				local cf = if tag == "SR_Spin" then spinAt(m, now) else boatAt(m, now)
				if cf then
					m:PivotTo(cf)
					local hanging = pods[m]
					if hanging then -- hang upright from the turning hinge
						for _, pod in hanging do
							pod.Part.CFrame = CFrame.new(cf * pod.Hinge) * pod.Rel
						end
					end
				end
			end
		end
	end)
end

return AmbientController
