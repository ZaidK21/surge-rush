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
--
-- Right of way: a junction (a node that meets 3+ roads) is held by one incoming road at a
-- time. Cars from other roads stop at its edge. When it frees up, the car that has waited
-- longest goes, except that cars already on a roundabout go before cars entering it. A road
-- keeps a junction at most MaxGreen seconds while others wait.
-- Traffic lights: at a node in sim.Signals only cars whose road has green (Shared/Signals,
-- timed by sim.Clock) may take it; the rules above still pick among those.

local Signals = require(script.Parent.Signals)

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
	local self = setmetatable({ Graph = graph, Cfg = cfg, Rng = rng, Cars = {}, Time = 0, Holds = {}, Junction = {} }, Sim)
	for i = 1, count do
		self.Cars[i] = { Index = i }
	end
	local near = {}
	for _, n in graph.NodeList do
		near[n] = near[n] or {}
		for _, m in n.Links do
			near[m] = near[m] or {}
			near[n][m], near[m][n] = true, true
		end
	end
	for n, set in near do
		local roads = 0
		for _ in set do
			roads += 1
		end
		self.Junction[n] = roads >= 3
	end
	return self
end

-- The car no longer needs the junction it held.
local function release(self, car)
	local node = car.Holding
	if node then
		local hold = self.Holds[node]
		if hold then
			hold.Cars -= 1
			if hold.Cars <= 0 then
				self.Holds[node] = nil
			end
		end
	end
	car.Holding, car.WaitSince = nil, nil
end

-- Is this car close enough to its next junction that it must have it before going on?
local function needsJunction(self, car): boolean
	return self.Junction[car.B] and car.Holding ~= car.B and car.D >= car.Straight - self.Cfg.Gap - car.Speed * 0.8
end

-- Hands out the junctions cars are waiting at (see the header for the rules).
local function grant(self)
	local cfg, requests = self.Cfg, {}
	for _, car in self.Cars do
		if car.Pos and needsJunction(self, car) then
			car.WaitSince = car.WaitSince or self.Time
			requests[car.B] = requests[car.B] or {}
			table.insert(requests[car.B], car)
		end
	end
	for node, list in requests do
		if self.Signals and self.Signals[node] and self.Clock then
			local t, green = self.Clock(), {}
			for _, car in list do
				if Signals.Color(Signals.Axis(car.A.Position, node.Position), t) == "Green" then
					table.insert(green, car)
				end
			end
			list = green
			if #list == 0 then
				continue -- red both ways (or amber): nobody new enters
			end
		end
		local hold = self.Holds[node]
		if not hold then
			local best = nil
			for _, car in list do
				local ring, bestRing = car.A.OneWay and node.OneWay, best and best.A.OneWay and node.OneWay
				if not best or (ring and not bestRing) or (ring == bestRing and car.WaitSince < best.WaitSince) then
					best = car
				end
			end
			hold = { From = best.A, Cars = 0, Since = self.Time }
			self.Holds[node] = hold
		end
		if self.Time - hold.Since < cfg.MaxGreen or hold.Cars == 0 then
			for _, car in list do
				if car.A == hold.From then
					hold.Cars += 1
					car.Holding, car.WaitSince = node, nil
				end
			end
		end
	end
end

local function setLeg(self, car, a, b, c)
	car.A, car.B, car.C = a, b, c
	car.Pts = Traffic.Leg(a, b, c, self.Cfg.LaneOffset)
	car.Cum = Traffic.Measure(car.Pts)
	car.Straight = car.Cum[2] -- where the corner starts
	local dot = flatUnit(b.Position - a.Position):Dot(flatUnit(c.Position - b.Position))
	car.CornerSpeed = car.MaxSpeed * (self.Cfg.CornerSlow + (1 - self.Cfg.CornerSlow) * (dot + 1) / 2)
end

-- Puts a car at the start of leg a -> b -> c with this top speed.
function Sim:Put(car, a, b, c, maxSpeed: number)
	release(self, car)
	car.MaxSpeed = maxSpeed
	car.Speed = maxSpeed * 0.6
	car.D = 0
	setLeg(self, car, a, b, c)
	car.Pos, car.Dir = Traffic.At(car.Pts, car.Cum, 0)
	car.Respawned = true -- the controller re-colours it, then clears this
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
				self:Put(car, a, b, c, rng:NextNumber(cfg.SpeedMin, cfg.SpeedMax))
				return true
			end
		end
	end
	return false
end

-- How fast this car may go given what is ahead of it in its lane. Other traffic only counts
-- when it heads roughly the same way (crossing traffic is kept apart by junction holds).
-- shortcut: players and police take no part in right of way; traffic only stops when they are
-- in its lane. Upgrade if traffic visibly cuts in front of players at junctions.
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
	self.Time += dt
	for _, car in self.Cars do
		if not car.Pos or flat(car.Pos - focus).Magnitude > cfg.Despawn then
			self:Place(car, focus)
		end
	end
	grant(self)
	for _, car in self.Cars do
		if not car.Pos then
			continue
		end
		local want = if car.D >= car.Straight - cfg.Gap then car.CornerSpeed else car.MaxSpeed
		want = math.min(want, limitFor(self, car, obstacles))
		if needsJunction(self, car) then
			want = math.min(want, math.max(0, (car.Straight - 1 - car.D) * 2)) -- wait at the junction's edge
		end
		local dv = want - car.Speed
		car.Speed = math.max(0, car.Speed + math.clamp(dv, -cfg.Brake * dt, cfg.Accel * dt))
		car.D += car.Speed * dt
		local total = car.Cum[#car.Cum]
		while car.D >= total do
			car.D -= total
			if car.Holding == car.B then
				release(self, car) -- through the junction
			end
			local nxt = Traffic.NextNode(car.B, car.C, self.Rng)
			if not nxt then
				car.Pos = nil -- a node with no way out: respawn next step
				release(self, car)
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
