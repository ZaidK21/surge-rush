--!strict
-- Pedestrians (ModuleScript) — ReplicatedStorage/Shared/Pedestrians
-- Pure helpers for the client's walking people (StarterPlayerScripts/Controllers/PedestrianController):
-- they walk the pavements beside the RoadGraph's streets (nodes with the Walk attribute).

local Pedestrians = {}

Pedestrians.PAVE = 6 -- kerb to the middle of the pavement (OrganicCity SIDEWALK 12 / 2)

-- The pavement leg beside road a->b, `side` +1 right of the travel direction. width: the street's
-- width there; wa/wb: the end nodes' widths (a junction is wider: the leg stops short of its disc).
function Pedestrians.Leg(a: Vector3, b: Vector3, width: number, wa: number, wb: number, side: number): (Vector3, Vector3)
	local d = Vector3.new(b.X - a.X, 0, b.Z - a.Z).Unit
	local r = Vector3.new(-d.Z, 0, d.X) * side * (width / 2 + Pedestrians.PAVE)
	local ta = if wa > width then wa / 2 + 4 else 0
	local tb = if wb > width then wb / 2 + 4 else 0
	return a + d * ta + r, b - d * tb + r
end

-- The next node to walk to from a node with `links`, not straight back unless it is a dead end.
-- roll in [0, 1).
function Pedestrians.NextNode(links: { string }, prev: string?, roll: number): string?
	local options = {}
	for _, l in links do
		if l ~= prev then
			table.insert(options, l)
		end
	end
	if #options == 0 then
		return prev
	end
	return options[math.floor(roll * #options) + 1]
end

return Pedestrians
