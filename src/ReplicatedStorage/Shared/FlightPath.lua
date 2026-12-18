--!strict
-- FlightPath (ModuleScript) — ReplicatedStorage/Shared/FlightPath
-- Where the airport's moving airliner is at time t: in from the west over the mountains, touch
-- down, roll out, turn round, wait, take off back west and climb away, then a short gap out of
-- sight before the next arrival. Pure, so every client works out the same place from the server
-- clock. The CFrame is relative to the runway centreline at ground height (x along the runway),
-- for a model whose nose is its -Z (the converted models' front).

local FlightPath = {}

local APPROACH, ROLL, TURN, WAIT, TAKEOFF, CLIMB, AWAY = 45, 24, 10, 12, 22, 40, 15
local START_X, START_H = -4300, 600 -- approach start: high enough to clear the west range (~300)
local TOUCH_X = -200 -- touchdown, just past the west threshold (-380)
local STOP_X = TOUCH_X + (START_X - TOUCH_X) * -0.5 * ROLL / APPROACH -- rollout keeps the approach speed at touchdown
local LIFT_X = -250 -- lift-off, back at the west end
local CLIMB_H = 800

FlightPath.PERIOD = APPROACH + ROLL + TURN + WAIT + TAKEOFF + CLIMB + AWAY

local EAST, WEST = -math.pi / 2, math.pi / 2 -- yaw that points the nose (-Z) along +X / -X

local function pose(x: number, h: number, yaw: number, pitch: number): CFrame
	return CFrame.new(x, h, 0) * CFrame.Angles(0, yaw, 0) * CFrame.Angles(pitch, 0, 0)
end

function FlightPath.Plane(t: number): CFrame
	t %= FlightPath.PERIOD
	if t < APPROACH then
		local u = t / APPROACH
		return pose(START_X + (TOUCH_X - START_X) * u, START_H * (1 - u), EAST, 0.05)
	end
	t -= APPROACH
	if t < ROLL then -- braking: speed falls linearly to 0
		local u = t / ROLL
		return pose(TOUCH_X + (STOP_X - TOUCH_X) * (1 - (1 - u) ^ 2), 0, EAST, 0.05 * math.max(0, 1 - 4 * u))
	end
	t -= ROLL
	if t < TURN then
		local u = t / TURN
		return pose(STOP_X, 0, EAST + (WEST - EAST) * u * u * (3 - 2 * u), 0)
	end
	t -= TURN
	if t < WAIT then
		return pose(STOP_X, 0, WEST, 0)
	end
	t -= WAIT
	if t < TAKEOFF then -- accelerating from rest
		local u = t / TAKEOFF
		return pose(STOP_X + (LIFT_X - STOP_X) * u * u, 0, WEST, 0)
	end
	t -= TAKEOFF
	local speed = 2 * (STOP_X - LIFT_X) / TAKEOFF -- at lift-off
	if t < CLIMB then
		local u = t / CLIMB
		local climbRate = CLIMB_H * 1.6 * u ^ 0.6 / CLIMB
		return pose(LIFT_X - speed * t, CLIMB_H * u ^ 1.6, WEST, math.atan(climbRate / speed))
	end
	return pose(START_X, -2000, EAST, 0) -- out of sight under the map until the next arrival
end

return FlightPath
