--!nonstrict
-- CarFxController (ModuleScript) — StarterPlayerScripts/Controllers
-- Driving effects on your own car, made on this client:
--   brake lights: the tail lights (Light_Tail_L/R, or BoxCar's Taillight) glow brighter while braking
--   tyre smoke and skid marks: at the rear wheels while the car slides (drift, hard cornering)
-- "Saver" graphics turns smoke and skid marks off.
-- shortcut: other players don't see your brake lights or smoke (client-made), add a replicated
-- attribute from the server if that matters after playtests.

local RunService = game:GetService("RunService")

local SettingsController = require(script.Parent.SettingsController)
local VehicleInputController = require(script.Parent.VehicleInputController)

local CarFxController = {}

local SLIDE = 12 -- studs/s sideways before smoke and marks start
local BRAKE_GLOW = Color3.fromRGB(255, 40, 28)

local function rearWheels(chassis)
	local out = {}
	for _, w in chassis.Wheels do
		if not w.Front and w.Attachment then
			table.insert(out, w)
		end
	end
	return out
end

local function build(chassis)
	local body = chassis.Body
	local fx = { Tails = {}, Lights = {}, Rears = {}, Made = {} }
	for _, d in chassis.Car:GetDescendants() do
		if d:IsA("BasePart") and (string.sub(d.Name, 1, 10) == "Light_Tail" or d.Name == "Taillight") then
			table.insert(fx.Tails, { Part = d, Color = d.Color })
			local glow = Instance.new("PointLight")
			glow.Color, glow.Range, glow.Brightness, glow.Enabled = BRAKE_GLOW, 8, 2, false
			glow.Parent = d
			table.insert(fx.Lights, glow)
			table.insert(fx.Made, glow)
		end
	end
	for _, w in rearWheels(chassis) do
		local ground = Instance.new("Attachment")
		ground.Name = "SR_Fx"
		ground.Parent = body
		local a0, a1 = Instance.new("Attachment"), Instance.new("Attachment")
		a0.Parent, a1.Parent = body, body
		local smoke = Instance.new("ParticleEmitter")
		smoke.Texture = "rbxasset://textures/particles/smoke_main.dds"
		smoke.Color = ColorSequence.new(Color3.fromRGB(225, 225, 225))
		smoke.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.55), NumberSequenceKeypoint.new(1, 1) })
		smoke.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1.2), NumberSequenceKeypoint.new(1, 5) })
		smoke.Lifetime = NumberRange.new(0.8, 1.4)
		smoke.Speed = NumberRange.new(2, 5)
		smoke.SpreadAngle = Vector2.new(35, 35)
		smoke.Rate = 28
		smoke.Enabled = false
		smoke.Parent = ground
		local mark = Instance.new("Trail")
		mark.Attachment0, mark.Attachment1 = a0, a1
		mark.Color = ColorSequence.new(Color3.fromRGB(18, 18, 20))
		mark.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.35), NumberSequenceKeypoint.new(1, 1) })
		mark.Lifetime = 3
		mark.MinLength = 0.5
		mark.FaceCamera = false
		mark.Enabled = false
		mark.Parent = body
		table.insert(fx.Rears, { Wheel = w, Ground = ground, A0 = a0, A1 = a1, Smoke = smoke, Mark = mark })
		table.insert(fx.Made, ground)
		table.insert(fx.Made, a0)
		table.insert(fx.Made, a1)
		table.insert(fx.Made, mark)
	end
	return fx
end

function CarFxController.Start()
	local fx = nil
	local function clear()
		if fx then
			for _, t in fx.Tails do
				if t.Part.Parent then
					t.Part.Color = t.Color
				end
			end
			for _, i in fx.Made do
				i:Destroy()
			end
		end
		fx = nil
	end
	VehicleInputController.CarChanged:Connect(function()
		clear()
		local chassis = VehicleInputController.Chassis
		if chassis then
			fx = build(chassis)
		end
	end)

	RunService.RenderStepped:Connect(function()
		local chassis = VehicleInputController.Chassis
		if not fx or not chassis then
			return
		end
		local body = chassis.Body
		local fs = chassis.ForwardSpeed
		local braking = (chassis.Throttle < -0.05 and fs > 2) or (chassis.Handbrake and math.abs(fs) > 2)
		for _, t in fx.Tails do
			t.Part.Color = if braking then BRAKE_GLOW else t.Color
		end
		for _, l in fx.Lights do
			l.Enabled = braking
		end

		local slide = math.abs(body.AssemblyLinearVelocity:Dot(body.CFrame.RightVector))
		local on = slide > SLIDE and not SettingsController.Saver()
		for _, r in fx.Rears do
			local w = r.Wheel
			local live = on and w.Grounded
			if live then
				-- the tyre's contact patch, in Body space (the wheel ray points down the body's up axis)
				local p = w.Attachment.Position - Vector3.new(0, w.HitDistance - 0.08, 0)
				r.Ground.Position = p
				r.A0.Position = p - Vector3.new(0.45, 0, 0)
				r.A1.Position = p + Vector3.new(0.45, 0, 0)
			end
			r.Smoke.Enabled = live
			r.Mark.Enabled = live
		end
	end)
end

return CarFxController
