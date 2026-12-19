--!nonstrict
-- CarSoundController (ModuleScript) — StarterPlayerScripts/Controllers
-- Engine, tyre squeal and crash sounds (Config/CarSoundConfig), all made on this client:
--   your car: engine pitch through fake gears from the chassis speed, louder on the gas; squeal
--     from the sideways slide; a crash thump when speed drops sharply
--   other players' cars: engine only, 3D, while someone sits in the driver's seat and they are
--     within OtherMaxDistance
-- The "Car sounds" setting scales everything.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local C = require(ReplicatedStorage.Config.CarSoundConfig)
local MathUtil = require(ReplicatedStorage.Shared.MathUtil)
local SettingsController = require(script.Parent.SettingsController)
local VehicleInputController = require(script.Parent.VehicleInputController)

local CarSoundController = {}

local player = Players.LocalPlayer

local function sound(def, parent: Instance, looped: boolean, maxDist: number?): Sound
	local s = Instance.new("Sound")
	s.Name = "SR_CarSound"
	s.SoundId = def.Id
	s.Looped = looped
	s.Volume = 0
	s.RollOffMode = Enum.RollOffMode.InverseTapered
	s.RollOffMinDistance = 15
	s.RollOffMaxDistance = maxDist or 300
	s.Parent = parent
	return s
end

local function pitch(speed: number, top: number): number
	return MathUtil.EnginePitch(speed, top, C.Gears, C.IdlePitch, C.LowPitch, C.TopPitch)
end

-- body -> engine Sound, for other players' cars
local others: { [BasePart]: Sound } = {}

local function driven(car: Model): boolean
	local seat = car:FindFirstChildWhichIsA("VehicleSeat", true)
	return seat ~= nil and seat.Occupant ~= nil
end

local function updateOthers(vol: number)
	local cam = Workspace.CurrentCamera
	local folder = Workspace:FindFirstChild("Vehicles")
	local seen = {}
	if folder and cam then
		for _, car in folder:GetChildren() do
			local body = car:IsA("Model") and car.PrimaryPart
			if body and car:GetAttribute("OwnerUserId") ~= player.UserId then
				local near = (body.Position - cam.CFrame.Position).Magnitude < C.OtherMaxDistance
				if near and driven(car) then
					seen[body] = true
					local s = others[body]
					if not s then
						s = sound(C.Engine, body, true, C.OtherMaxDistance)
						others[body] = s
						s:Play()
					end
					local v = body.AssemblyLinearVelocity.Magnitude
					s.PlaybackSpeed = pitch(v, car:GetAttribute("TopSpeed") or 100)
					s.Volume = C.Engine.Volume * 0.8 * vol
				end
			end
		end
	end
	for body, s in others do
		if not seen[body] then
			s:Destroy()
			others[body] = nil
		end
	end
end

function CarSoundController.Start()
	local engine: Sound?, squeal: Sound?, crash: Sound? = nil, nil, nil
	local history = {} -- recent { time, speed } of your car, for the crash check
	local crashCooldown = 0

	local function drop()
		for _, s in { engine, squeal, crash } do
			if s then
				s:Destroy()
			end
		end
		engine, squeal, crash = nil, nil, nil
		table.clear(history)
	end

	VehicleInputController.CarChanged:Connect(function(car)
		drop()
		local body = car and car.PrimaryPart
		if body then
			local e, sq = sound(C.Engine, body, true), sound(C.Squeal, body, true)
			engine, squeal, crash = e, sq, sound(C.Crash, body, false)
			e:Play()
			sq:Play()
		end
	end)

	local othersAt = 0
	RunService.Heartbeat:Connect(function(dt)
		local vol = SettingsController.CarVolume()
		othersAt -= dt
		if othersAt <= 0 then
			othersAt = 0.1
			updateOthers(vol)
		end

		local chassis = VehicleInputController.Chassis
		if not (chassis and engine and squeal and crash) then
			return
		end
		local body = chassis.Body
		local speed = math.abs(chassis.ForwardSpeed)
		local gas = math.abs(chassis.Throttle)
		engine.PlaybackSpeed = pitch(speed, chassis.TopSpeed)
		engine.Volume = C.Engine.Volume * (0.55 + 0.45 * gas) * vol

		local onGround = chassis.GroundedCount > 0
		local slide = math.abs(body.AssemblyLinearVelocity:Dot(body.CFrame.RightVector))
		local s = math.clamp((slide - C.SlideStart) / (C.SlideFull - C.SlideStart), 0, 1)
		if chassis.Handbrake and speed > 10 then
			s = math.max(s, 0.5)
		end
		squeal.Volume = if onGround then C.Squeal.Volume * s * vol else 0
		squeal.PlaybackSpeed = 0.9 + 0.2 * s

		-- crash: the fastest flat speed in the last CrashWindow seconds vs now (flat, so landing a jump is no crash)
		local now = os.clock()
		local vel = body.AssemblyLinearVelocity
		local v = Vector3.new(vel.X, 0, vel.Z).Magnitude
		if now - (chassis.ResetAt or -1) < 0.5 then
			table.clear(history) -- a reset stops the car dead on purpose
		end
		table.insert(history, { now, v })
		while #history > 1 and now - history[1][1] > C.CrashWindow do
			table.remove(history, 1)
		end
		local peak = 0
		for _, h in history do
			peak = math.max(peak, h[2])
		end
		crashCooldown -= dt
		local lost = peak - v
		if lost >= C.CrashDrop and crashCooldown <= 0 and not chassis.Car:GetAttribute("Frozen") then
			crashCooldown = 0.6
			crash.Volume = C.Crash.Volume * math.clamp(lost / 80, 0.4, 1) * vol
			crash.PlaybackSpeed = 0.9 + math.random() * 0.2
			crash:Play()
			table.clear(history)
		end
	end)
end

return CarSoundController
