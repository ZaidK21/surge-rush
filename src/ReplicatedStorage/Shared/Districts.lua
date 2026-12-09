--!strict
-- Districts (ModuleScript) — ReplicatedStorage/Shared/Districts
-- Which district a position is in, from the map's DistrictAnchor parts (tag "DistrictAnchor",
-- attribute DistrictId, optional attribute Radius in studs).
-- Rule: the smallest anchor whose Radius contains the point wins (a hub inside a city);
-- otherwise the nearest anchor without a Radius (Voronoi regions). One anchor per district is
-- enough; the surge ring on the minimap is drawn at that anchor.

export type Anchor = { Id: string, Position: Vector3, Radius: number? }

local Districts = {}

Districts.Fallback = "downtown" -- used only if the map has no anchors at all

local function flat(a: Vector3, b: Vector3): number
	return Vector3.new(a.X - b.X, 0, a.Z - b.Z).Magnitude
end

function Districts.At(pos: Vector3, anchors: { Anchor }): string
	local bestRadius, bestRadiusId = math.huge, nil
	local nearest, nearestId = math.huge, nil
	for _, a in anchors do
		local d = flat(pos, a.Position)
		if a.Radius then
			if d <= a.Radius and a.Radius < bestRadius then
				bestRadius, bestRadiusId = a.Radius, a.Id
			end
		elseif d < nearest then
			nearest, nearestId = d, a.Id
		end
	end
	return bestRadiusId or nearestId or Districts.Fallback
end

-- Reads the tagged anchors (server or client). Parts without a DistrictId are ignored.
function Districts.Collect(tagged: { Instance }): { Anchor }
	local out = {}
	for _, inst in tagged do
		local id = inst:GetAttribute("DistrictId")
		if inst:IsA("BasePart") and type(id) == "string" and id ~= "" then
			local r = inst:GetAttribute("Radius")
			table.insert(out, { Id = id, Position = inst.Position, Radius = if type(r) == "number" and r > 0 then r else nil })
		end
	end
	return out
end

return Districts
