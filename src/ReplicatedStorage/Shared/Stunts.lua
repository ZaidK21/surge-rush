--!strict
-- Stunts (ModuleScript) — ReplicatedStorage/Shared/Stunts
-- Pure stunt detection from a car's motion, sampled every ~0.1 s (StuntService on the server).
-- No instances: Tests/StuntSpec drives it with made-up samples.
--   Jump: off the ground for StuntConfig.JumpAir s and JumpDistance studs, from a running take-off.
--   Drift: sliding over DriftAngle at DriftSpeed+ for DriftTime s, counted when the slide ends.
-- A jump in the step the car lands, a drift in the step the slide ends: Step returns the stunt's kind
-- and its size (seconds), or nil.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local StuntConfig = require(ReplicatedStorage.Config.StuntConfig)

local Stunts = {}

export type State = {
	Air: number,
	From: Vector3?,
	TakeoffSpeed: number,
	Drift: number,
	Last: Vector3?,
}

function Stunts.New(): State
	return { Air = 0, From = nil, TakeoffSpeed = 0, Drift = 0, Last = nil }
end

local function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

-- One sample: dt since the last, whether the wheels are on the ground, the car's position,
-- velocity and look vector.
function Stunts.Step(s: State, dt: number, grounded: boolean, pos: Vector3, vel: Vector3, look: Vector3): (string?, number?)
	local last = s.Last
	s.Last = pos
	if last and flat(pos - last).Magnitude > StuntConfig.Teleport * math.max(dt / 0.1, 1) then
		s.Air, s.From, s.Drift = 0, nil, 0 -- respawned or reset: nothing carries over
		return nil, nil
	end
	local speed = flat(vel).Magnitude
	if not grounded then
		if s.Air == 0 then
			s.From, s.TakeoffSpeed = pos, speed
		end
		s.Air += dt
		s.Drift = 0
		return nil, nil
	end
	local air, from = s.Air, s.From
	s.Air, s.From = 0, nil
	if air >= StuntConfig.JumpAir and from and flat(pos - from).Magnitude >= StuntConfig.JumpDistance and s.TakeoffSpeed >= StuntConfig.JumpTakeoff then
		return "Jump", air
	end
	local fl, fv = flat(look), flat(vel)
	local angle = if fl.Magnitude > 1e-3 and fv.Magnitude > 1e-3 then math.deg(math.acos(math.clamp(fl.Unit:Dot(fv.Unit), -1, 1))) else 0
	if angle >= 90 then
		angle = 180 - angle -- sliding backwards out of a spin still counts as a slide, not more
	end
	if speed >= StuntConfig.DriftSpeed and angle >= StuntConfig.DriftAngle then
		s.Drift += dt
		return nil, nil
	end
	if s.Drift > 0 and (angle < StuntConfig.DriftEnd or speed < StuntConfig.DriftSpeed * 0.7) then
		local d = s.Drift
		s.Drift = 0
		if d >= StuntConfig.DriftTime then
			return "Drift", d
		end
	end
	return nil, nil
end

return Stunts
