--!nonstrict
-- ArcadeChassis (ModuleScript) — ReplicatedStorage/Shared/ArcadeChassis
-- Client-side raycast car. Runs ONLY on the driver's machine (the server gives the
-- driver network ownership of the car), so steering has zero network lag.
-- The server still checks speed/teleports (VehicleService).
--
-- Model contract (built by VehicleFactory):
--   Model attributes: TopSpeed, Acceleration, BrakeForce, Handling, RestLength, WheelRadius
--   Body (PrimaryPart, physics) with Attachments Susp_FL, Susp_FR, Susp_RL, Susp_RR
--   Wheel_FL.. visuals, each with a Weld "WheelWeld" (Part0 = Body)
--   SteeringWheel with a Weld "SteerWeld" (Part0 = Body)

local Workspace = game:GetService("Workspace")
local MathUtil = require(script.Parent.MathUtil)

local ArcadeChassis = {}
ArcadeChassis.__index = ArcadeChassis

local WHEEL_IDS = { "FL", "FR", "RL", "RR" }

-- Feel tuning shared by every car (per-car stats come from model attributes).
local TUNE = {
	SpringSag = 0.4, -- fraction of rest length compressed when parked
	DampingRatio = 0.45,
	BrakeDecel = 70, -- studs/s² at BrakeForce 1
	ReverseTopSpeed = 30,
	CoastDrag = 4, -- studs/s² rolling resistance
	AirDrag = 0.0015, -- * speed²
	HandbrakeDecel = 30,
	HandbrakeDecelOnGas = 10, -- drifting on the gas keeps most of the speed
	GripBase = 6, -- lateral grip per second at Handling 0
	GripPerHandling = 8,
	HandbrakeGrip = 1.3, -- low grip = drift
	-- Drift assist (handbrake above DriftAssistSpeed): the car holds a slip angle of steer * DriftAngle
	-- by itself (auto counter-steer), so steering only sets how wide the arc is.
	DriftAssistSpeed = 15,
	DriftAngle = math.rad(32),
	DriftHold = 4, -- how hard it pulls back to that angle (1/s)
	DriftKeep = 0.6, -- share of the sideways speed the low grip removes that comes back as forward speed
	DriftBoost = 0.08, -- after a drift of DriftBoostAfter s: +8% speed, given over DriftBoostTime s
	DriftBoostAfter = 0.8,
	DriftBoostTime = 1,
	YawBase = 1.4, -- max yaw rate (rad/s) at Handling 0
	YawPerHandling = 1.2,
	YawResponse = 6,
	HighSpeedSteerDamp = 0.5, -- steering gets calmer near top speed
	SteerSmoothing = 8,
	Downforce = 0.35, -- studs/s² per stud/s of speed, capped below
	DownforceCap = 40,
	SelfRightTime = 1.5, -- seconds upside-down before auto reset
	-- Landing: after LandAfter s in the air, for LandTime s the springs may not throw the car up faster than LandMaxUp
	LandAfter = 0.3,
	LandTime = 0.35,
	LandMaxUp = 4,
}

function ArcadeChassis.new(car: Model, ignore: { Instance })
	local body = car.PrimaryPart or car:FindFirstChild("Body")
	assert(body, "ArcadeChassis: car has no Body")
	local self = setmetatable({}, ArcadeChassis)
	self.Car = car
	self.Body = body
	self.RestLength = car:GetAttribute("RestLength") or 1.5
	self.WheelRadius = car:GetAttribute("WheelRadius") or 1.35
	self.TopSpeed = car:GetAttribute("TopSpeed") or 95
	self.Acceleration = car:GetAttribute("Acceleration") or 38
	self.BrakeForce = car:GetAttribute("BrakeForce") or 1
	self.Handling = car:GetAttribute("Handling") or 0.7

	self.Wheels = {}
	for _, id in WHEEL_IDS do
		local visual = car:FindFirstChild("Wheel_" .. id, true)
		local weld = visual and visual:FindFirstChild("WheelWeld")
		table.insert(self.Wheels, {
			Id = id,
			Attachment = body:FindFirstChild("Susp_" .. id),
			Weld = weld,
			BaseC0 = weld and weld.C0,
			Front = string.sub(id, 1, 1) == "F",
			Spin = 0,
			Grounded = false,
			HitDistance = 0,
		})
	end

	local wheelPart = car:FindFirstChild("SteeringWheel", true)
	self.SteerWeld = wheelPart and wheelPart:FindFirstChild("SteerWeld")
	self.SteerBaseC0 = self.SteerWeld and self.SteerWeld.C0
	-- column axis in Body space, pointing at the driver (set by VehicleFactory)
	local axis = wheelPart and wheelPart:GetAttribute("SteerAxis")
	self.SteerAxis = if typeof(axis) == "Vector3" and axis.Magnitude > 0 then axis.Unit else Vector3.zAxis

	self.Params = RaycastParams.new()
	self.Params.FilterType = Enum.RaycastFilterType.Exclude
	self.Params.FilterDescendantsInstances = ignore
	self.Params.IgnoreWater = true
	self.Params.CollisionGroup = body.CollisionGroup -- player cars ghost each other: never drive on one

	self.Steer = 0
	self.SteerFactor = 1 -- the player's "Steering response" setting
	self.Throttle = 0
	self.Handbrake = false
	self.ForwardSpeed = 0
	self.Speed = 0
	self.GroundedCount = 0
	self.FlippedTime = 0
	self.AirTime = 0 -- seconds with no wheel on the ground
	self.LandLeft = 0 -- seconds of landing damping left
	self.DriftTime = 0 -- seconds the current drift has lasted
	self.BoostLeft = 0 -- seconds of exit boost left
	return self
end

-- Physics step. Call from RunService.PreSimulation with the seat's input.
function ArcadeChassis:Step(dt: number, throttle: number, steerInput: number)
	local body = self.Body
	if not body.Parent or dt <= 0 then
		return
	end
	dt = math.min(dt, 1 / 20) -- avoid explosions after a hitch

	local cf = body.CFrame
	local up, fwd, right = cf.UpVector, cf.LookVector, cf.RightVector
	local mass = body.AssemblyMass
	local rest, radius = self.RestLength, self.WheelRadius
	local rayLength = rest + radius

	-- Springs sized from the current mass so every car (and a seated avatar) rides the same height.
	local k = (mass * Workspace.Gravity / 4) / (TUNE.SpringSag * rest)
	local c = 2 * math.sqrt(k * mass / 4) * TUNE.DampingRatio

	-- 1. Suspension
	local grounded = 0
	for _, w in self.Wheels do
		local att = w.Attachment
		if att then
			local origin = att.WorldPosition
			local hit = Workspace:Raycast(origin, -up * rayLength, self.Params)
			if hit then
				grounded += 1
				w.Grounded = true
				w.HitDistance = hit.Distance
				local compression = rayLength - hit.Distance
				local vUp = body:GetVelocityAtPosition(origin):Dot(up)
				local force = math.max(0, k * compression - c * vUp)
				body:ApplyImpulseAtPosition(up * force * dt, origin)
			else
				w.Grounded = false
			end
		end
	end
	self.GroundedCount = grounded
	if grounded == 0 then
		self.AirTime += dt
	else
		if self.AirTime > TUNE.LandAfter then
			self.LandLeft = TUNE.LandTime
		end
		self.AirTime = 0
	end
	if self.LandLeft > 0 then
		self.LandLeft -= dt
		local v = body.AssemblyLinearVelocity
		local vUp = v:Dot(up)
		if vUp > TUNE.LandMaxUp then -- no bounce back off a big landing
			body.AssemblyLinearVelocity = v - up * (vUp - TUNE.LandMaxUp)
		end
	end

	local vel = body.AssemblyLinearVelocity
	local fs = vel:Dot(fwd)
	local lat = vel:Dot(right)
	local speedAbs = math.abs(fs)
	self.ForwardSpeed = fs
	self.Speed = vel.Magnitude
	self.Throttle = throttle
	self.Steer += (steerInput - self.Steer) * math.clamp(dt * TUNE.SteerSmoothing * self.SteerFactor, 0, 1)

	local groundFrac = grounded / 4
	if grounded > 0 then
		-- 2. Drive / brake (change in forward speed this step)
		local dv = 0
		if throttle > 0.05 then
			if fs < -2 then
				dv = math.min(-fs, TUNE.BrakeDecel * self.BrakeForce * dt)
			else
				local ratio = math.clamp(fs / self.TopSpeed, 0, 1)
				dv = self.Acceleration * (1 - ratio * ratio) * throttle * dt
			end
		elseif throttle < -0.05 then
			if fs > 2 then
				dv = -math.min(fs, TUNE.BrakeDecel * self.BrakeForce * -throttle * dt)
			else
				local ratio = math.clamp(-fs / TUNE.ReverseTopSpeed, 0, 1)
				dv = self.Acceleration * 0.6 * (1 - ratio * ratio) * throttle * dt
			end
		else
			local drag = (TUNE.CoastDrag + TUNE.AirDrag * fs * fs) * dt
			dv = -math.sign(fs) * math.min(speedAbs, drag)
		end
		local drifting = self.Handbrake and fs > TUNE.DriftAssistSpeed
		if self.Handbrake then
			local decel = if drifting and throttle > 0.05 then TUNE.HandbrakeDecelOnGas else TUNE.HandbrakeDecel
			dv += -math.sign(fs) * math.min(speedAbs, decel * dt)
		end
		if drifting then
			self.DriftTime += dt
		elseif self.DriftTime > 0 then
			if self.DriftTime >= TUNE.DriftBoostAfter and throttle > 0.05 then
				self.BoostLeft = TUNE.DriftBoostTime
			end
			self.DriftTime = 0
		end
		if self.BoostLeft > 0 then
			self.BoostLeft -= dt
			if fs > 0 and fs < self.TopSpeed and throttle > 0.05 then
				dv += math.min(fs * TUNE.DriftBoost / TUNE.DriftBoostTime * dt, self.TopSpeed - fs)
			end
		end

		-- 3. Lateral grip (kills sideways slide; low grip on handbrake = drift)
		local grip = if self.Handbrake then TUNE.HandbrakeGrip else TUNE.GripBase + TUNE.GripPerHandling * self.Handling
		local dLat = -lat * math.clamp(grip * dt, 0, 1)
		if drifting and throttle > 0.05 and self.Speed < self.TopSpeed then
			dv += math.min(math.abs(dLat) * TUNE.DriftKeep, self.TopSpeed - self.Speed)
		end

		-- 4. Downforce keeps the car planted over bumps at speed
		local down = math.min(speedAbs * TUNE.Downforce, TUNE.DownforceCap) * dt

		body:ApplyImpulse((fwd * dv + right * dLat - up * down) * mass * groundFrac)

		-- 5. Steering: arcade yaw-rate control
		local lowSpeed = math.clamp(speedAbs / 20, 0, 1)
		local calm = 1 - TUNE.HighSpeedSteerDamp * math.clamp(speedAbs / self.TopSpeed, 0, 1)
		local maxYaw = TUNE.YawBase + TUNE.YawPerHandling * self.Handling
		if self.Handbrake then
			maxYaw *= 1.35
		end
		local dir = if fs >= 0 then 1 else -1
		local targetYaw = -self.Steer * maxYaw * lowSpeed * calm * dir
		if drifting then
			-- turn with the velocity (which the low grip is bending) plus a pull toward the target slip
			local slip = math.atan2(lat, fs) -- negative = nose right of where the car is going
			local want = -self.Steer * TUNE.DriftAngle
			local velTurn = lat * grip / math.max(self.Speed, 1)
			targetYaw = velTurn + (want - slip) * TUNE.DriftHold
		end
		local w = body.AssemblyAngularVelocity
		local wUp = w:Dot(up)
		local newUp = wUp + (targetYaw - wUp) * math.clamp(dt * TUNE.YawResponse * groundFrac, 0, 1)
		w += up * (newUp - wUp)
		-- gentle anti-roll when badly tilted
		if up.Y < 0.85 then
			w += up:Cross(Vector3.yAxis) * 3 * dt
		end
		body.AssemblyAngularVelocity = w
	else
		-- Airborne: damp spin and slowly level out so jumps land wheels-down
		local w = body.AssemblyAngularVelocity * (1 - math.clamp(dt * 1.5, 0, 1))
		w += up:Cross(Vector3.yAxis) * 2 * dt
		body.AssemblyAngularVelocity = w
	end

	-- 6. Auto-reset when stuck upside down
	if up.Y < 0.3 and self.Speed < 8 then
		self.FlippedTime += dt
		if self.FlippedTime > TUNE.SelfRightTime then
			self:ResetUpright()
		end
	else
		self.FlippedTime = 0
	end
end

function ArcadeChassis:ResetUpright()
	local body = self.Body
	local pos = body.Position + Vector3.new(0, 4, 0)
	local look = MathUtil.FlatUnit(body.CFrame.LookVector)
	self.Car:PivotTo(CFrame.lookAt(pos, pos + look))
	body.AssemblyLinearVelocity = Vector3.zero
	body.AssemblyAngularVelocity = Vector3.zero
	self.FlippedTime = 0
	self.ResetAt = os.clock() -- CarSoundController: no crash sound for this stop
end

-- Visual-only: wheel suspension travel, spin, front steer angle, steering wheel.
-- Call from RenderStepped. (Other players see static wheels in Phase 1.)
function ArcadeChassis:UpdateVisuals(dt: number)
	for _, w in self.Wheels do
		if w.Weld and w.BaseC0 and w.Attachment then
			local originY = w.Attachment.Position.Y
			local y = if w.Grounded
				then originY - w.HitDistance + self.WheelRadius
				else originY - self.RestLength
			w.Spin = (w.Spin + self.ForwardSpeed * dt / self.WheelRadius) % (2 * math.pi)
			local steerAngle = if w.Front then -self.Steer * 0.5 else 0
			local p = w.BaseC0.Position
			w.Weld.C0 = CFrame.new(p.X, y, p.Z)
				* CFrame.Angles(0, steerAngle, 0)
				* CFrame.Angles(-w.Spin, 0, 0)
				* w.BaseC0.Rotation
		end
	end
	if self.SteerWeld and self.SteerBaseC0 then
		-- rotate about the column axis through the wheel centre; negative = clockwise seen by driver
		local base = self.SteerBaseC0
		local p = base.Position
		self.SteerWeld.C0 = CFrame.new(p) * CFrame.fromAxisAngle(self.SteerAxis, -self.Steer * 1.6) * CFrame.new(-p) * base
	end
end

return ArcadeChassis
