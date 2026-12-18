--!strict
-- Pedestrians (ModuleScript) — ReplicatedStorage/Shared/Pedestrians
-- Pure helpers for the client's walking people (StarterPlayerScripts/Controllers/PedestrianController):
-- where a walker is on its block's pavement loop, and the pose of a blocky figure.

local Pedestrians = {}

Pedestrians.HALF = 107.5 -- loop half-size: a grid block (240) less 12.5, between the street trees and the shop fronts
Pedestrians.LENGTH = 8 * Pedestrians.HALF

-- Point s (studs, wraps) round the loop, counter-clockwise from the north-west corner seen from
-- above; returns the offset from the block centre and the walking direction.
function Pedestrians.LoopPoint(s: number): (Vector3, Vector3)
	local h = Pedestrians.HALF
	local side = 2 * h
	s %= Pedestrians.LENGTH
	local k = math.floor(s / side)
	local t = s - k * side
	if k == 0 then
		return Vector3.new(-h, 0, -h + t), Vector3.new(0, 0, 1)
	elseif k == 1 then
		return Vector3.new(-h + t, 0, h), Vector3.new(1, 0, 0)
	elseif k == 2 then
		return Vector3.new(h, 0, h - t), Vector3.new(0, 0, -1)
	end
	return Vector3.new(h - t, 0, -h), Vector3.new(-1, 0, 0)
end

-- Figure parts, in this order: torso, head, left leg, right leg, left arm, right arm.
Pedestrians.SIZES = {
	Vector3.new(2, 2.2, 1),
	Vector3.new(1.3, 1.3, 1.3),
	Vector3.new(0.9, 2.2, 0.9),
	Vector3.new(0.9, 2.2, 0.9),
	Vector3.new(0.7, 2, 0.7),
	Vector3.new(0.7, 2, 0.7),
}

-- CFrames of the six parts for a figure standing at `root` (feet on the ground, facing -Z):
-- `swing` the legs' angle (arms swing the other way), `legs` an extra forward angle for both legs
-- (pi/2 to sit), `bob` a lift of the body.
function Pedestrians.Pose(root: CFrame, swing: number, legs: number, bob: number): { CFrame }
	local function limb(x: number, y: number, a: number, len: number): CFrame
		return root * CFrame.new(x, y, 0) * CFrame.Angles(a, 0, 0) * CFrame.new(0, -len / 2, 0)
	end
	return {
		root * CFrame.new(0, 3.3 + bob, 0),
		root * CFrame.new(0, 5.1 + bob, 0),
		limb(-0.5, 2.2, legs + swing, 2.2),
		limb(0.5, 2.2, legs - swing, 2.2),
		limb(-1.35, 4.3 + bob, -swing * 0.8, 2),
		limb(1.35, 4.3 + bob, swing * 0.8, 2),
	}
end

return Pedestrians
