--!strict
-- Pedestrians (ModuleScript) — ReplicatedStorage/Shared/Pedestrians
-- Pure helpers for the client's walking people (StarterPlayerScripts/Controllers/PedestrianController):
-- where a walker is on its block's pavement loop.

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

return Pedestrians
