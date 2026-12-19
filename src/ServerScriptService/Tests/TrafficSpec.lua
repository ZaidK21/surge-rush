--!nonstrict
-- TrafficSpec — Shared/Traffic: lanes keep right and join up, cars never turn back while there
-- is another way, crossing cars take turns at junctions, roundabouts run counter-clockwise, and a headless run on the real map keeps
-- every car on a road. Studio only (Tests/RunAll); needs the map (MapBuilder) for the last two.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Traffic = require(ReplicatedStorage.Shared.Traffic)
local RoadGraph = require(ReplicatedStorage.Shared.RoadGraph)
local Signals = require(ReplicatedStorage.Shared.Signals)
local TrafficConfig = require(ReplicatedStorage.Config.TrafficConfig)

local function node(id, x, z, width)
	return { Id = id, Position = Vector3.new(x, 0, z), Width = width or 28, Links = {} }
end

local function flat(v)
	return Vector3.new(v.X, 0, v.Z)
end

return function(t)
	t.test("traffic: never turns back while another road leads on; a dead end turns round", function()
		local a, b, c, d = node("a", 0, 0), node("b", 0, -200), node("c", 200, -200), node("d", 0, -400)
		b.Links = { a, c, d }
		local rng = Random.new(1)
		for _ = 1, 50 do
			t.ok(Traffic.NextNode(a, b, rng) ~= a, "no U-turn at a junction")
		end
		c.Links = { b }
		t.eq(Traffic.NextNode(b, c, rng), b, "dead end")
	end)

	t.test("traffic: legs join exactly and keep right", function()
		local a, b, c, d = node("a", 0, 0), node("b", 0, -200), node("c", 200, -200), node("d", 200, -400)
		local off = TrafficConfig.LaneOffset
		local l1, l2 = Traffic.Leg(a, b, c, off), Traffic.Leg(b, c, d, off)
		t.ok((l1[#l1] - l2[1]).Magnitude < 1e-4, "leg end = next leg start")
		-- driving north (-Z), right is +X
		t.ok(math.abs(l1[1].X - off) < 1e-4 and math.abs(l1[2].X - off) < 1e-4, "north-bound lane east of centre")
		local cum = Traffic.Measure(l1)
		local p0, dir0 = Traffic.At(l1, cum, 0)
		t.ok((p0 - l1[1]).Magnitude < 1e-4 and dir0.Z < -0.99)
		local pEnd = Traffic.At(l1, cum, 1e9)
		t.ok((pEnd - l1[#l1]).Magnitude < 1e-4, "clamped at the end")
	end)

	-- No two cars from different roads inside the same junction at once.
	local function checkJunctions(sim): boolean
		local inside = {}
		for _, car in sim.Cars do
			if car.Pos and sim.Junction[car.B] and car.D > car.Straight then
				local from = inside[car.B]
				if from and from ~= car.A then
					return false
				end
				inside[car.B] = car.A
			end
		end
		return true
	end

	t.test("traffic: crossing cars take turns at a junction, and both get through", function()
		local j = node("j", 0, 0)
		local n, s, e, w = node("n", 0, -200), node("s", 0, 200), node("e", 200, 0), node("w", -200, 0)
		for _, arm in { n, s, e, w } do
			table.insert(j.Links, arm)
			table.insert(arm.Links, j)
		end
		local sim = Traffic.Sim.new({ NodeList = { j, n, s, e, w } }, TrafficConfig, 2, Random.new(3))
		local north, east = sim.Cars[1], sim.Cars[2]
		sim:Put(north, s, j, n, 45)
		sim:Put(east, w, j, e, 45)
		local passed, ok = {}, true
		for _ = 1, 600 do
			sim:Step(1 / 30, j.Position, {})
			ok = ok and checkJunctions(sim)
			for _, car in sim.Cars do
				if car.A == j then
					passed[car] = true
				end
			end
		end
		t.ok(sim.Junction[j] and not sim.Junction[n], "a 4-way node is a junction, a road end is not")
		t.ok(ok, "never two roads inside the junction")
		t.ok(passed[north] and passed[east], "both cars got through")
	end)

	t.test("signals: the two axes take turns, never green together", function()
		t.eq(Signals.Color("NS", 0), "Green")
		t.eq(Signals.Color("EW", 0), "Red")
		t.eq(Signals.Color("NS", Signals.Green + 0.1), "Amber")
		t.eq(Signals.Color("EW", Signals.Cycle / 2), "Green")
		for k = 0, 239 do
			local x = k * Signals.Cycle / 240
			t.ok(not (Signals.Color("NS", x) ~= "Red" and Signals.Color("EW", x) ~= "Red"), "both lit at " .. x)
		end
		t.eq(Signals.Axis(Vector3.new(0, 0, 200), Vector3.zero), "NS")
		t.eq(Signals.Axis(Vector3.new(-200, 0, 0), Vector3.zero), "EW")
		t.ok(Signals.IsSignalNode("g_3_4") and not Signals.IsSignalNode("r_E") and not Signals.IsSignalNode("g_3_4_x"))
	end)

	t.test("signals: traffic waits at red and goes on green", function()
		local j = node("j", 0, 0)
		local n, s, e, w = node("n", 0, -200), node("s", 0, 200), node("e", 200, 0), node("w", -200, 0)
		for _, arm in { n, s, e, w } do
			table.insert(j.Links, arm)
			table.insert(arm.Links, j)
		end
		local sim = Traffic.Sim.new({ NodeList = { j, n, s, e, w } }, TrafficConfig, 1, Random.new(5))
		local clock = Signals.Cycle / 2 -- EW green, NS red
		sim.Signals, sim.Clock = { [j] = true }, function()
			return clock
		end
		local car = sim.Cars[1]
		sim:Put(car, s, j, n, 45) -- heading north: NS road
		for _ = 1, 300 do
			sim:Step(1 / 30, j.Position, {})
		end
		t.ok(car.A == s and car.Holding == nil, "stopped at red")
		t.ok(car.Speed < 1, "standing still at red")
		clock = 0 -- NS green
		local through = false
		for _ = 1, 300 do
			sim:Step(1 / 30, j.Position, {})
			through = through or car.A == j
		end
		t.ok(through, "went through on green")
	end)

	local folder = ReplicatedStorage:FindFirstChild("RoadGraph")
	if not folder then
		return -- no map in this run
	end
	local graph = RoadGraph.FromFolder(folder)

	t.test("traffic: roundabouts only lead counter-clockwise (seen from above, north up)", function()
		local rings = {}
		for _, n in graph.NodeList do
			local hub = string.match(n.Id, "^(.-)_rb%d+$")
			if hub then
				rings[hub] = rings[hub] or {}
				table.insert(rings[hub], n)
			end
		end
		local count = 0
		for hub, ring in rings do
			local c = Vector3.zero
			for _, n in ring do
				c += n.Position / #ring
			end
			for _, n in ring do
				for _, nb in n.Links do
					if string.match(nb.Id, "^" .. hub .. "_rb") then
						local r, v = n.Position - c, nb.Position - n.Position
						-- north = -Z, so the map's 2D (x, y) is (X, -Z)
						t.ok(r.X * -v.Z - -r.Z * v.X > 0, `{n.Id} -> {nb.Id} runs counter-clockwise`)
						count += 1
					end
				end
			end
		end
		t.ok(count > 0, "found roundabout links")
	end)

	t.test("traffic: a 40 s headless run keeps every car moving on a road", function()
		local sim = Traffic.Sim.new(graph, TrafficConfig, TrafficConfig.Count, Random.new(7))
		local focus = graph.NodeList[1].Position -- the camera: the node nearest the city centre (NodeList order is arbitrary)
		for _, n in graph.NodeList do
			if flat(n.Position).Magnitude < flat(focus).Magnitude then
				focus = n.Position
			end
		end
		local start = {}
		local fair = true
		for i = 1, 1200 do
			sim:Step(1 / 30, focus, {})
			fair = fair and checkJunctions(sim)
			if i == 1 then
				for _, car in sim.Cars do
					start[car] = car.Pos
				end
			end
		end
		local moved = 0
		for _, car in sim.Cars do
			t.ok(car.Pos and car.Pos == car.Pos, "a valid position")
			local best = math.huge
			for _, e in graph.Edges do
				local a, b = flat(e.A.Position), flat(e.B.Position)
				local ab, p = b - a, flat(car.Pos)
				local s = math.clamp((p - a):Dot(ab) / math.max(ab:Dot(ab), 1e-6), 0, 1)
				best = math.min(best, (p - (a + ab * s)).Magnitude - e.Width / 2)
			end
			t.ok(best < 2, `car {car.Index} is on a road ({best} studs off)`)
			if start[car] and (car.Pos - start[car]).Magnitude > 50 then
				moved += 1
			end
		end
		t.ok(moved >= #sim.Cars * 0.6, `most cars drove on ({moved} of {#sim.Cars})`)
		t.ok(fair, "junctions were never shared by two roads")
	end)
end
