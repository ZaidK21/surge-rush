--!nonstrict
-- Traffic (ModuleScript) — ReplicatedStorage/Shared/Traffic
-- Lane geometry on the road graph (Shared/RoadGraph) and the traffic simulation.
-- Pure: no instances. The client (TrafficController) runs a Sim and moves car models to it;
-- the police (PoliceService) use Measure/At to drive along routes. Tests: Tests/TrafficSpec.
--
-- A car drives "legs": from node A to node B, then the corner at B toward node C. Legs join
-- exactly, so a car never jumps. Cars keep right: lanes sit `offset` studs right of the road
-- centre. Roundabout nodes only link forward (RoadGraph OneWay), so following Links is
-- enough to go round them counter-clockwise.

local Traffic = {}

local CORNER_STEPS = 6

local function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

local function flatUnit(v: Vector3): Vector3
	local f = flat(v)
	return if f.Magnitude > 1e-3 then f.Unit else Vector3.new(0, 0, -1)
end

-- Right of a flat direction (Roblox: looking down -Z, right is +X).
function Traffic.RightOf(dir: Vector3): Vector3
	return Vector3.new(-dir.Z, 0, dir.X)
end

-- How far before/after a node the straight part of a lane ends: the junction square.
local function cut(node, len: number): number
	return math.min(node.Width / 2, len * 0.4)
end

-- Where to go after driving prev -> cur: any link but back where we came from (a dead end
-- turns round). nil only for a node with no links at all.
function Traffic.NextNode(prev, cur, rng: Random)
	local options = {}
	for _, n in cur.Links do
		if n ~= prev then
			table.insert(options, n)
		end
	end
	if #options == 0 then
		return cur.Links[1]
	end
	return options[rng:NextInteger(1, #options)]
end

-- The lane points of leg a -> b -> c, `offset` studs right of the road centre. The last
-- point of Leg(a, b, c) is the first point of Leg(b, c, d).
function Traffic.Leg(a, b, c, offset: number): { Vector3 }
	local dIn, dOut = flatUnit(b.Position - a.Position), flatUnit(c.Position - b.Position)
	local lenIn, lenOut = flat(b.Position - a.Position).Magnitude, flat(c.Position - b.Position).Magnitude
	local rIn, rOut = Traffic.RightOf(dIn) * offset, Traffic.RightOf(dOut) * offset
	local cutIn, cutOut = cut(b, lenIn), cut(b, lenOut)
	local p0 = b.Position - dIn * cutIn + rIn
	local p2 = b.Position + dOut * cutOut + rOut
	local ctrl = (p0 + dIn * cutIn + p2 - dOut * cutOut) / 2 -- the lane corner
	local pts = { a.Position + dIn * cut(a, lenIn) + rIn, p0 }
	for i = 1, CORNER_STEPS do
		local t = i / CORNER_STEPS
		table.insert(pts, p0 * (1 - t) ^ 2 + ctrl * 2 * (1 - t) * t + p2 * t ^ 2)
	end
	return pts
end

-- Cumulative lengths of a polyline (cum[1] = 0, cum[#pts] = total).
function Traffic.Measure(pts: { Vector3 }): { number }
	local cum = { 0 }
	for i = 2, #pts do
		cum[i] = cum[i - 1] + (pts[i] - pts[i - 1]).Magnitude
	end
	return cum
end

-- Position and flat heading `d` studs along a measured polyline (clamped to its ends).
function Traffic.At(pts: { Vector3 }, cum: { number }, d: number): (Vector3, Vector3)
	local n = #pts
	if n == 1 then
		return pts[1], Vector3.new(0, 0, -1)
	end
	d = math.clamp(d, 0, cum[n])
	local i = 2
	while i < n and cum[i] < d do
		i += 1
	end
	local seg = cum[i] - cum[i - 1]
	local t = if seg > 0 then (d - cum[i - 1]) / seg else 1
	return pts[i - 1]:Lerp(pts[i], t), flatUnit(pts[i] - pts[i - 1])
end

-- ── Simulation ───────────────────────────────────────────────────────────────
local Sim = {}
Sim.__index = Sim
Traffic.Sim = Sim

-- cfg: TrafficConfig (Count, LaneOffset, SpawnMin/Max, Despawn, Speed range, Accel, Brake,
-- Gap, CornerSlow). rng: Random.
function Sim.new(graph, cfg, count: number, rng: Random)
	local self = setmetatable({ Graph = graph, Cfg = cfg, Rng = rng, Cars = {} }, Sim)
	for i = 1, count do
		self.Cars[i] = { Index = i }
	end
	return self
end

local function setLeg(self, car, a, b, c)
	car.A, car.B, car.C = a, b, c
	car.Pts = Traffic.Leg(a, b, c, self.Cfg.LaneOffset)
	car.Cum = Traffic.Measure(car.Pts)
	car.Straight = car.Cum[2] -- where the corner starts
	local dot = flatUnit(b.Position - a.Position):Dot(flatUnit(c.Position - b.Position))
	car.CornerSpeed = car.MaxSpeed * (self.Cfg.CornerSlow + (1 - self.Cfg.CornerSlow) * (dot + 1) / 2)
end

-- Puts a car on a random lane SpawnMin..SpawnMax studs from focus. False if none was found.
function Sim:Place(car, focus: Vector3): boolean
	local cfg, rng, nodes = self.Cfg, self.Rng, self.Graph.NodeList
	for _ = 1, 30 do
		local a = nodes[rng:NextInteger(1, #nodes)]
		local d = flat(a.Position - focus).Magnitude
		if d >= cfg.SpawnMin and d <= cfg.SpawnMax and #a.Links > 0 then
			local b = a.Links[rng:NextInteger(1, #a.Links)]
			local c = Traffic.NextNode(a, b, rng)
			if c then
				car.MaxSpeed = rng:NextNumber(cfg.SpeedMin, cfg.SpeedMax)
				car.Speed = car.MaxSpeed * 0.6
				car.D = 0
				setLeg(self, car, a, b, c)
				car.Pos, car.Dir = Traffic.At(car.Pts, car.Cum, 0)
				car.Respawned = true -- the controller re-colours it, then clears this
				return true
			end
		end
	end
	return false
end

-- How fast this car may go given what is ahead of it in its lane. Other traffic only counts
-- when it heads roughly the same way.
-- shortcut: crossing traffic at junctions drives through each other (anchored, no physics);
-- add junction right-of-way if players notice.
local function limitFor(self, car, obstacles: { Vector3 }): number
	local cfg = self.Cfg
	local look = cfg.Gap + car.Speed * 0.8
	local limit = math.huge
	local function check(pos: Vector3)
		local rel = pos - car.Pos
		local along = rel.X * car.Dir.X + rel.Z * car.Dir.Z
		if along > 0 and along < look and math.abs(rel.Y) < 10 then
			local lateral = flat(rel - car.Dir * along).Magnitude
			if lateral < cfg.LaneHalfWidth then
				limit = math.min(limit, math.max(0, (along - cfg.Gap) * 2))
			end
		end
	end
	for _, other in self.Cars do
		if other ~= car and other.Pos and other.Dir:Dot(car.Dir) > 0.5 then
			check(other.Pos)
		end
	end
	for _, pos in obstacles do
		check(pos)
	end
	return limit
end

-- Advances every car by dt. focus = the camera (cars too far from it respawn near it);
-- obstacles = positions cars must not drive into (players' cars, police).
function Sim:Step(dt: number, focus: Vector3, obstacles: { Vector3 })
	local cfg = self.Cfg
	for _, car in self.Cars do
		if not car.Pos or flat(car.Pos - focus).Magnitude > cfg.Despawn then
			if not self:Place(car, focus) then
				continue
			end
		end
		local want = if car.D >= car.Straight - cfg.Gap then car.CornerSpeed else car.MaxSpeed
		want = math.min(want, limitFor(self, car, obstacles))
		local dv = want - car.Speed
		car.Speed = math.max(0, car.Speed + math.clamp(dv, -cfg.Brake * dt, cfg.Accel * dt))
		car.D += car.Speed * dt
		local total = car.Cum[#car.Cum]
		while car.D >= total do
			car.D -= total
			local nxt = Traffic.NextNode(car.B, car.C, self.Rng)
			if not nxt then
				car.Pos = nil -- a node with no way out: respawn next step
				break
			end
			setLeg(self, car, car.B, car.C, nxt)
			total = car.Cum[#car.Cum]
		end
		if car.Pos then
			car.Pos, car.Dir = Traffic.At(car.Pts, car.Cum, car.D)
		end
	end
end

return Traffic
