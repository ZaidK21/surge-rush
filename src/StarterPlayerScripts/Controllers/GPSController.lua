--!nonstrict
-- GPSController (ModuleScript) — StarterPlayerScripts/Controllers
-- Routes along the road graph to a destination; feeds the minimap, the dashboard
-- screen, the turn card and the on-road marks: amber chevrons along the route ahead, a kerb
-- ring at the destination and a small pin over it in the last 60 m. TripController sets pickups/drop-offs (owner "trip");
-- G sets a random test destination (owner "test") when no trip is running.
-- A route belongs to its owner: Clear(owner) only clears that owner's route, so a test
-- helper can never wipe a trip route.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local RoadGraph = require(ReplicatedStorage.Shared.RoadGraph)
local MathUtil = require(ReplicatedStorage.Shared.MathUtil)
local Signal = require(ReplicatedStorage.Shared.Signal)
local GameConfig = require(ReplicatedStorage.Config.GameConfig)
local Theme = require(script.Parent.Parent.UI.Theme)
local Sound = require(script.Parent.Parent.UI.Sound)
local VehicleInputController = require(script.Parent.VehicleInputController)

local GPSController = {
	Graph = nil,
	State = {
		Active = false,
		Owner = "", -- "trip" | "test"
		Destination = nil, -- Vector3
		Label = "",
		Points = {}, -- { playerPos, node, node, ..., destination }
		TurnDirection = 0, -- -1 left, 1 right, 2 u-turn, 0 straight/arrive
		TurnDistance = 0,
		Remaining = 0,
		EtaSeconds = 0,
		Arrived = false,
	},
	RouteChanged = Signal.new(), -- (points)
	Rerouted = Signal.new(), -- left the route and a new one was found
	Arrived = Signal.new(),
}

local player = Players.LocalPlayer
local OFF_ROUTE = 45 -- studs from the current road leg
local WRONG_WAY = 60 -- studs further from the next waypoint than the closest we got
local NODE_REACHED = 30
local ARRIVE_RADIUS = 25
local TICK = 0.2
local METRE = GameConfig.STUDS_PER_KM / 1000
local PIN_RANGE = 60 * METRE -- the pin only shows close by: far away the chevrons lead
local CHIME_RANGE = 80 * METRE
local CHEVRONS = 12
local CHEVRON_GAP = 22 -- studs between chevrons
local CHEVRON_START = 18 -- first chevron this far ahead of the car
local RING_R = 14

local prevPoint = nil -- last waypoint passed (or where the route started)
local bestToNext = math.huge -- closest we have been to the next waypoint
local lastRecalc = 0
local needsRoute = false -- a destination was set before the graph or our position existed
local marker -- kerb ring + pin at the destination
local chevrons -- pool of on-road marks, made on first use
local chimedFor = nil -- the turn point we already chimed for

function GPSController.GetPosition(): (Vector3?, number)
	local car = VehicleInputController.Car
	if car and car.PrimaryPart then
		return car.PrimaryPart.Position, car.PrimaryPart.AssemblyLinearVelocity.Magnitude
	end
	local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart")
	if root then
		return root.Position, root.AssemblyLinearVelocity.Magnitude
	end
	return nil, 0
end

local function mark(size: Vector3, parent: Instance): Part
	local p = Instance.new("Part")
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.Material = Enum.Material.Neon
	p.Color = Theme.Amber
	p.Size = size
	p.Parent = parent
	return p
end

local function round(frame: Frame)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(1, 0)
	c.Parent = frame
end

-- Kerb ring (always) + pin (tick() shows it in the last PIN_RANGE).
local function makeMarker(pos: Vector3)
	if marker then
		marker:Destroy()
	end
	local model = Instance.new("Model")
	model.Name = "SR_GPSMarker"
	local seg = 2 * math.pi * RING_R / 20
	for i = 1, 20 do
		local a = i / 20 * 2 * math.pi
		local p = mark(Vector3.new(0.6, 0.15, seg * 0.7), model)
		p.Transparency = 0.25
		p.CFrame = CFrame.new(pos + Vector3.new(math.cos(a) * RING_R, 0.1, math.sin(a) * RING_R)) * CFrame.Angles(0, -a, 0)
	end
	local center = mark(Vector3.one * 0.2, model)
	center.Transparency = 1
	center.CFrame = CFrame.new(pos)
	local gui = Instance.new("BillboardGui")
	gui.Name = "Pin"
	gui.Size = UDim2.fromOffset(28, 40)
	gui.StudsOffset = Vector3.new(0, 7, 0)
	gui.AlwaysOnTop = true
	gui.Enabled = false
	gui.Adornee = center
	local head = Instance.new("Frame")
	head.Size = UDim2.fromOffset(28, 28)
	head.BackgroundColor3 = Theme.Amber
	head.BorderSizePixel = 0
	round(head)
	head.Parent = gui
	local dot = Instance.new("Frame")
	dot.AnchorPoint = Vector2.new(0.5, 0.5)
	dot.Position = UDim2.fromScale(0.5, 0.5)
	dot.Size = UDim2.fromOffset(10, 10)
	dot.BackgroundColor3 = Theme.Ink
	dot.BorderSizePixel = 0
	round(dot)
	dot.Parent = head
	local stem = Instance.new("Frame")
	stem.AnchorPoint = Vector2.new(0.5, 0)
	stem.Position = UDim2.new(0.5, 0, 0, 26)
	stem.Size = UDim2.fromOffset(4, 14)
	stem.BackgroundColor3 = Theme.Amber
	stem.BorderSizePixel = 0
	stem.Parent = gui
	gui.Parent = center
	model.Parent = Workspace
	marker = model
end

-- A pool of flat V marks; each is two thin neon bars meeting at the tip.
local function chevronPool(): { { Part } }
	local folder = Instance.new("Folder")
	folder.Name = "SR_GPSChevrons"
	local pool = {}
	for i = 1, CHEVRONS do
		local l = mark(Vector3.new(0.7, 0.1, 5), folder)
		local r = mark(Vector3.new(0.7, 0.1, 5), folder)
		l.Transparency, r.Transparency = 1, 1
		pool[i] = { l, r }
	end
	folder.Parent = Workspace
	return pool
end

-- Chevrons sit at fixed spots along the route, counted from the last waypoint passed, so
-- they stay still on the road as you drive over them instead of sliding with the car.
local function placeChevrons(pos: Vector3, pts: { Vector3 })
	chevrons = chevrons or chevronPool()
	local st = GPSController.State
	local used = 0
	local start = prevPoint or pts[1]
	if st.Active and not st.Arrived and #pts >= 2 and start then
		local carAlong = (pos - start):Dot(MathUtil.FlatUnit(pts[2] - start)) -- progress on the first leg
		local first, last = carAlong + CHEVRON_START, carAlong + CHEVRON_START + CHEVRON_GAP * CHEVRONS
		local from, s0 = start, 0
		local nextMark = CHEVRON_GAP
		for i = 2, #pts do
			if used >= CHEVRONS or nextMark > last then
				break
			end
			local to = pts[i]
			local len = MathUtil.FlatDistance(from, to)
			while nextMark <= s0 + len and nextMark <= last and used < CHEVRONS do
				if nextMark >= first then
					used += 1
					-- on the straight road slab between the two points, so ramps are followed too
					local at = from:Lerp(to, (nextMark - s0) / len) + Vector3.new(0, 0.12, 0)
					local base = CFrame.lookAt(at, at + (to - from).Unit)
					local pair = chevrons[used]
					pair[1].CFrame = base * CFrame.Angles(0, math.rad(35), 0) * CFrame.new(0, 0, 2.5)
					pair[2].CFrame = base * CFrame.Angles(0, math.rad(-35), 0) * CFrame.new(0, 0, 2.5)
					pair[1].Transparency, pair[2].Transparency = 0.2, 0.2
				end
				nextMark += CHEVRON_GAP
			end
			s0 += len
			from = to
		end
	end
	for i = used + 1, CHEVRONS do
		chevrons[i][1].Transparency, chevrons[i][2].Transparency = 1, 1
	end
end

local function heading(): Vector3?
	local car = VehicleInputController.Car
	local part = if car and car.PrimaryPart then car.PrimaryPart else (player.Character and player.Character:FindFirstChild("HumanoidRootPart"))
	if not part then
		return nil
	end
	local v = part.AssemblyLinearVelocity
	local flat = Vector3.new(v.X, 0, v.Z)
	if flat.Magnitude > 8 then
		return flat.Unit
	end
	local look = part.CFrame.LookVector
	return MathUtil.FlatUnit(look)
end

local function recompute(pos: Vector3)
	local st = GPSController.State
	local nodes = GPSController.Graph:FindBestPath(pos, st.Destination, heading())
	local pts = { pos }
	if nodes then
		for _, n in nodes do
			table.insert(pts, n.Position)
		end
	end
	table.insert(pts, st.Destination)
	st.Points = pts
	-- the first leg is measured from where we are now, at road height so chevrons sit on the road
	prevPoint = Vector3.new(pos.X, pts[2].Y, pos.Z)
	bestToNext = math.huge
	lastRecalc = os.clock()
	needsRoute = false
	GPSController.RouteChanged:Fire(pts)
end

-- owner: "trip" (TripController) or "test" (default, the G key).
function GPSController.SetDestination(pos: Vector3, label: string?, owner: string?)
	local st = GPSController.State
	st.Active = true
	st.Owner = owner or "test"
	st.Destination = pos
	st.Label = label or "Destination"
	st.Arrived = false
	st.Points = {}
	st.Remaining = 0
	st.TurnDirection = 0
	st.TurnDistance = 0
	st.EtaSeconds = 0
	chimedFor = nil
	makeMarker(pos)
	local here = GPSController.GetPosition()
	if here and GPSController.Graph then
		recompute(here)
	else
		needsRoute = true -- tick() routes as soon as the graph and our position exist
	end
end

-- Clears the route. With an owner, only that owner's route is cleared.
function GPSController.Clear(owner: string?)
	local st = GPSController.State
	if owner and st.Owner ~= owner then
		return
	end
	st.Active = false
	st.Owner = ""
	st.Destination = nil
	st.Points = {}
	st.Arrived = false
	needsRoute = false
	if marker then
		marker:Destroy()
		marker = nil
	end
	if chevrons then
		placeChevrons(Vector3.zero, {}) -- hides them all
	end
	GPSController.RouteChanged:Fire({})
end

function GPSController.SetRandomTestDestination()
	local graph = GPSController.Graph
	local here = GPSController.GetPosition()
	if not graph or not here then
		return
	end
	if GPSController.State.Active and GPSController.State.Owner == "trip" then
		return -- never replace a trip route with a test route
	end
	local candidates = {}
	for _, n in graph.NodeList do
		if MathUtil.FlatDistance(n.Position, here) > 600 then
			table.insert(candidates, n)
		end
	end
	if #candidates > 0 then
		local n = candidates[math.random(1, #candidates)]
		GPSController.SetDestination(n.Position, "Test destination")
	end
end

local function turnAt(a: Vector3, b: Vector3, c: Vector3): number
	local v1 = MathUtil.FlatUnit(b - a)
	local v2 = MathUtil.FlatUnit(c - b)
	local cross = v1.X * v2.Z - v1.Z * v2.X
	return math.atan2(cross, v1:Dot(v2)) -- > 0 = right turn
end

local function tick()
	local st = GPSController.State
	if not st.Active or not GPSController.Graph then
		return
	end
	local pos, speed = GPSController.GetPosition()
	if not pos then
		return
	end
	if needsRoute then
		recompute(pos)
	end
	local pts = st.Points
	local changed = false
	while #pts > 2 and MathUtil.FlatDistance(pos, pts[2]) < NODE_REACHED do
		prevPoint = pts[2]
		table.remove(pts, 1)
		bestToNext = math.huge
		changed = true
	end
	pts[1] = pos

	-- off route? Two checks, both from the very first metre of the route:
	--   left the road leg we should be on, or driving away from the next waypoint.
	if #pts >= 2 and os.clock() - lastRecalc > 1.5 then
		local toNext = MathUtil.FlatDistance(pos, pts[2])
		bestToNext = math.min(bestToNext, toNext)
		local offLeg = prevPoint ~= nil and MathUtil.DistanceToSegment(pos, prevPoint, pts[2]) > OFF_ROUTE
		local wrongWay = toNext - bestToNext > WRONG_WAY
		if offLeg or wrongWay then
			recompute(pos)
			pts = st.Points
			changed = false
			GPSController.Rerouted:Fire()
		end
	end

	-- arrival (re-armed if you overshoot, so the screens never say "Arrived" far away)
	local toDest = MathUtil.FlatDistance(pos, st.Destination)
	if not st.Arrived and toDest < ARRIVE_RADIUS then
		st.Arrived = true
		GPSController.Arrived:Fire(st.Destination, st.Owner)
	elseif st.Arrived and toDest > ARRIVE_RADIUS * 2 then
		st.Arrived = false
	end

	-- remaining distance + next turn
	local remaining, along = 0, 0
	local turnDir, turnDist, turnPoint = 0, nil, nil
	for i = 1, #pts - 1 do
		local seg = MathUtil.FlatDistance(pts[i], pts[i + 1])
		remaining += seg
		if not turnDist and i + 2 <= #pts then
			local from = if i == 1 then (prevPoint or pts[1]) else pts[i]
			local angle = turnAt(from, pts[i + 1], pts[i + 2])
			if math.abs(angle) > math.rad(30) then
				turnDist = along + seg
				turnPoint = pts[i + 1]
				turnDir = if math.abs(angle) > math.rad(150) then 2 elseif angle > 0 then 1 else -1
			end
		end
		along += seg
	end
	st.Remaining = remaining
	st.TurnDirection = turnDir
	st.TurnDistance = turnDist or remaining
	st.EtaSeconds = remaining / math.max(speed, 50)
	if changed then
		GPSController.RouteChanged:Fire(pts)
	end

	-- soft chime once per turn as it comes close
	if turnPoint and turnDist < math.max(CHIME_RANGE, speed * 2.2) and turnPoint ~= chimedFor then -- ~2.2 s of warning, even flat out
		chimedFor = turnPoint
		Sound.play("Chime") -- UI/Sound skips it when Settings > GPS chime is off
	end

	local pin = marker and marker:FindFirstChild("Pin", true)
	if pin then
		pin.Enabled = toDest < PIN_RANGE and not st.Arrived
	end
	placeChevrons(pos, pts)
end

function GPSController.Start()
	task.spawn(function()
		repeat
			GPSController.Graph = RoadGraph.Wait() -- nil after 60 s on a slow server: keep waiting
		until GPSController.Graph
		GPSController.RouteChanged:Fire(GPSController.State.Points)
	end)
	local acc = 0
	RunService.Heartbeat:Connect(function(dt)
		acc += dt
		if acc >= TICK then
			acc = 0
			tick()
		end
	end)
end

return GPSController
