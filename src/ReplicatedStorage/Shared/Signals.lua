--!strict
-- Signals (ModuleScript) — ReplicatedStorage/Shared/Signals
-- Traffic light timing at the grid's junctions. Pure: the phase comes from a clock the caller
-- passes (Workspace:GetServerTimeNow() on clients), so every player sees the same lights and
-- their AI traffic (Shared/Traffic) obeys them. North-south and east-west take turns:
-- green, amber, then a moment of all red. Players' own cars are not stopped (arcade driving).

local Signals = {}

Signals.Green = 9
Signals.Amber = 2.5
Signals.AllRed = 1
local HALF = Signals.Green + Signals.Amber + Signals.AllRed
Signals.Cycle = 2 * HALF

export type Axis = "NS" | "EW"
export type Color = "Green" | "Amber" | "Red"

-- The light an axis shows at time t (seconds). EW runs half a cycle behind NS.
function Signals.Color(axis: Axis, t: number): Color
	local p = (t + (if axis == "EW" then HALF else 0)) % Signals.Cycle
	if p < Signals.Green then
		return "Green"
	elseif p < Signals.Green + Signals.Amber then
		return "Amber"
	end
	return "Red"
end

-- The axis of a road arriving at `at` from `from` (flat).
function Signals.Axis(from: Vector3, at: Vector3): Axis
	return if math.abs(at.Z - from.Z) >= math.abs(at.X - from.X) then "NS" else "EW"
end

-- Grid junction node ids (MapBuilder: "g_<i>_<j>") carry lights; ring and roundabout nodes don't.
function Signals.IsSignalNode(id: string): boolean
	return string.match(id, "^g_%d+_%d+$") ~= nil
end

return Signals
