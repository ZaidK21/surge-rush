--!nonstrict
-- Island (ModuleScript) — ServerScriptService/Services/Island
-- City round 3: the Surge Bay Bridge, a suspension bridge from the coast road out across the sea to
-- Lookout Isle, and a hill road on the island: from the bridge's landing a narrow road climbs each side
-- of the hill to the Lookout Point plaza on top (one scenic loop, two-way all round).
--   coast road node nearest x = -448 -> bay_1 (beach) -> bay_2 (north tower) -> bay_3 (mid span)
--   -> bay_4 (south tower) -> bay_5 (island beach) -> isle_J (junction) -> east arm isle_E1..E5 -> isle_V
--   (plaza) -> west arm isle_W5..W1 -> isle_J
-- The island's ground is written voxel by voxel from a height field: a flat island with a beach, a
-- plateau under the plaza, and an embankment under every hill road a little below its deck, so the
-- terrain never pokes through a road and the roads never float. MapBuilder hands its helpers over in
-- `ctx` (see MapBuilder.Build). Its own generator keeps everything else in the map where it was.

local Workspace = game:GetService("Workspace")

local Island = {}

local rng = Random.new(20261223)
local ROAD_Y = 0.3
local LANE = 14
local BRIDGE_X = -448 -- the bridge leaves the coast road at its node nearest this x
local CORAL = Color3.fromHex("D9542C")
local STEEL = Color3.fromHex("3A3F48")

-- The island, in studs from its centre O (x east, z south): junction, the east arm and the plaza.
-- The west arm mirrors the east one.
local J_REL = Vector3.new(0, 0, -260)
local ARM = { Vector3.new(150, 0, -260), Vector3.new(215, 0, -195), Vector3.new(235, 0, -105), Vector3.new(200, 0, -20), Vector3.new(130, 0, 30) }
local V_REL = Vector3.new(0, 0, 60)
local PLAZA_Y = 34.3
local PLAZA_R = 50

local function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

-- A box whose top centre line runs a -> b (w wide, h tall).
local function beam(ctx, parent, a: Vector3, b: Vector3, w: number, h: number, color: Color3, mat: Enum.Material?, ghost: boolean?)
	local len = (b - a).Magnitude
	local p = ctx.part(parent, {
		Size = Vector3.new(w, h, len),
		CFrame = CFrame.lookAt((a + b) / 2, b) * CFrame.new(0, -h / 2, 0),
		Color = color,
		Material = mat or Enum.Material.SmoothPlastic,
	})
	return if ghost then ctx.decor(p) else p
end

-- A round bar from a to b.
local function rod(ctx, parent, a: Vector3, b: Vector3, d: number, color: Color3)
	return ctx.decor(ctx.part(parent, {
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new((b - a).Magnitude, d, d),
		CFrame = CFrame.lookAt((a + b) / 2, b) * CFrame.Angles(0, math.pi / 2, 0),
		Color = color,
	}))
end

-- Height of the road profile `pts` (3D points in order along z) at z.
local function profileY(pts: { Vector3 }, z: number): number
	for i = 1, #pts - 1 do
		local a, b = pts[i], pts[i + 1]
		if z >= a.Z and z <= b.Z then
			return a.Y + (b.Y - a.Y) * (z - a.Z) / (b.Z - a.Z)
		end
	end
	return pts[#pts].Y
end

local function bridge(ctx, pts: { Vector3 })
	local f = ctx.folders.Props -- not Roads: the towers' beams over the deck are no road surface
	local BX = pts[1].X
	-- stiffening girders beside the deck (under the parapets' outside), piers under the approaches
	for i = 2, #pts - 2 do
		for _, s in { -1, 1 } do
			local o = Vector3.new(s * 32, -0.2, 0)
			beam(ctx, f, pts[i] + o, pts[i + 1] + o, 3, 3, STEEL)
		end
	end
	for _, z in { 2160, 2215, 2270, 2770, 2830, 2890 } do
		local top = profileY(pts, z) - 1.2
		for _, s in { -1, 1 } do
			ctx.part(f, { Size = Vector3.new(5, top + 12, 5), CFrame = CFrame.new(BX + s * 20, (top - 12) / 2, z), Color = ctx.C.concrete, Material = Enum.Material.Concrete })
		end
		ctx.part(f, { Size = Vector3.new(68, 3, 6), CFrame = CFrame.new(BX, top - 1.5, z), Color = ctx.C.concrete, Material = Enum.Material.Concrete })
	end
	-- the two towers: legs from the sea bed, a beam under the deck, two above, the bridge's name
	local TOP = 92
	local towers = { pts[3].Z, pts[5].Z }
	for k, z in towers do
		local deck = profileY(pts, z)
		for _, s in { -1, 1 } do
			ctx.part(f, { Size = Vector3.new(5, TOP + 12, 7), CFrame = CFrame.new(BX + s * 32, (TOP - 12) / 2, z), Color = CORAL })
			ctx.part(f, { Size = Vector3.new(7, 2, 9), CFrame = CFrame.new(BX + s * 32, TOP + 1, z), Color = STEEL }) -- saddle
		end
		ctx.part(f, { Size = Vector3.new(69, 4, 6), CFrame = CFrame.new(BX, deck - 4.5, z), Color = CORAL })
		for _, y in { 62, 86 } do
			ctx.part(f, { Size = Vector3.new(64, 4, 6), CFrame = CFrame.new(BX, y, z), Color = CORAL })
		end
		local face = if k == 1 then -1 else 1 -- the north tower's name faces the city, the south one the island
		local board = ctx.decor(ctx.part(f, { Size = Vector3.new(40, 3.6, 0.6), CFrame = CFrame.new(BX, 86, z + face * 3.3) * CFrame.Angles(0, if face < 0 then 0 else math.pi, 0), Color = ctx.C.graphite }))
		ctx.sign(board, Enum.NormalId.Front, "SURGE BAY BRIDGE", ctx.C.amber, ctx.C.graphite)
		ctx.nightGlow(ctx.decor(ctx.part(f, { Size = Vector3.new(64.2, 0.6, 6.2), CFrame = CFrame.new(BX, 88.3, z), Color = ctx.C.amber })), ctx.C.amber)
	end
	-- main cables: anchored at each end, over the saddles, sagging to just over the deck mid-span;
	-- hangers down to the girders every 12 studs, warm lights along the main span
	local zN, zS = pts[2].Z + 20, pts[6].Z - 20
	local t1, t2 = towers[1], towers[2]
	local mid, sag = (t1 + t2) / 2, profileY(pts, (t1 + t2) / 2) + 6
	local function cableY(z: number): number
		if z <= t1 then
			return 2 + (TOP + 2 - 2) * (z - zN) / (t1 - zN)
		elseif z >= t2 then
			return 2 + (TOP + 2 - 2) * (zS - z) / (zS - t2)
		end
		local u = (z - mid) / ((t2 - t1) / 2)
		return sag + (TOP + 2 - sag) * u * u
	end
	for _, s in { -1, 1 } do
		local x = BX + s * 32
		rod(ctx, f, Vector3.new(x, 2, zN), Vector3.new(x, TOP + 2, t1), 1.6, STEEL)
		rod(ctx, f, Vector3.new(x, TOP + 2, t2), Vector3.new(x, 2, zS), 1.6, STEEL)
		local n = 20
		for i = 0, n - 1 do
			local za, zb = t1 + (t2 - t1) * i / n, t1 + (t2 - t1) * (i + 1) / n
			rod(ctx, f, Vector3.new(x, cableY(za), za), Vector3.new(x, cableY(zb), zb), 1.6, STEEL)
			if i % 2 == 1 then
				local bulb = ctx.decor(ctx.part(f, { Shape = Enum.PartType.Ball, Size = Vector3.one * 1.4, CFrame = CFrame.new(x, cableY(za) + 0.9, za), Color = ctx.C.lampGlow }))
				ctx.nightGlow(bulb, ctx.C.amber)
			end
		end
		for _, anchorZ in { zN, zS } do
			ctx.part(f, { Size = Vector3.new(8, 6, 8), CFrame = CFrame.new(x, 1, anchorZ), Color = ctx.C.concrete, Material = Enum.Material.Concrete })
		end
		for z = zN + 12, zS - 12, 12 do
			local top, bottom = cableY(z), profileY(pts, z) - 0.2
			if top - bottom > 2 and math.abs(z - t1) > 5 and math.abs(z - t2) > 5 then
				rod(ctx, f, Vector3.new(x, bottom, z), Vector3.new(x, top, z), 0.35, STEEL)
			end
		end
	end
	-- lamps on the parapets
	for z = pts[2].Z + 40, pts[6].Z - 40, 60 do
		if math.abs(z - t1) > 12 and math.abs(z - t2) > 12 then
			for _, s in { -1, 1 } do
				local base = Vector3.new(BX + s * 28.6, profileY(pts, z) + 3.5, z)
				ctx.decor(ctx.part(f, { Size = Vector3.new(0.6, 9, 0.6), CFrame = CFrame.new(base + Vector3.new(0, 4.5, 0)), Color = STEEL }))
				local head = ctx.decor(ctx.part(f, { Size = Vector3.new(3.4, 0.6, 1.4), CFrame = CFrame.new(base + Vector3.new(-s * 1.4, 9.2, 0)), Color = ctx.C.lampGlow }))
				ctx.nightGlow(head, ctx.C.lampGlow)
			end
		end
	end
	ctx.clearBand(Vector3.new(BX, 0, pts[1].Z), Vector3.new(BX, 0, 2170), 48) -- palms on the mainland beach under it
end

-- Heights of the island's ground (studs, sea level 0) from the island's centre O.
local function heightField(O: Vector3, roads: { { Vector3 } })
	local H = O + V_REL
	return function(x: number, z: number): number
		local dO = Vector3.new(x - O.X, 0, z - O.Z).Magnitude
		local y
		if dO <= 300 then
			y = 0
		elseif dO <= 360 then
			y = -8 * (dO - 300) / 60
		else
			y = -12
		end
		local dH = Vector3.new(x - H.X, 0, z - H.Z).Magnitude
		y = math.max(y, if dH <= 110 then PLAZA_Y - 1 else PLAZA_Y - 1 - 0.4 * (dH - 110))
		-- embankments slope away from each road; right under a road the ground stays below its deck
		-- (a road's own height at the nearest point of every road within its shoulder caps it)
		local p = Vector3.new(x, 0, z)
		local cap = math.huge
		for _, seg in roads do
			local a, b = seg[1], seg[2]
			local ab = flat(b - a)
			local t = math.clamp(flat(p - a):Dot(ab) / ab:Dot(ab), 0, 1)
			local q = a:Lerp(b, t)
			local lateral = (p - flat(q)).Magnitude
			local under = math.max(q.Y - 1, math.min(q.Y - 0.3, 0)) -- a flat road sits on the ground like the mainland's
			y = math.max(y, under - 0.7 * math.max(0, lateral - seg[3]))
			if lateral <= seg[3] then
				cap = math.min(cap, under)
			end
		end
		return math.min(y, cap)
	end
end

local function writeGround(O: Vector3, F)
	local terrain = Workspace.Terrain
	local lo = Vector3.new(math.floor((O.X - 380) / 4) * 4, -12, math.floor((O.Z - 380) / 4) * 4)
	local nx, ny, nz = 192, 13, 192
	local region = Region3.new(lo, lo + Vector3.new(nx * 4, ny * 4, nz * 4))
	local hs = {} -- heights at the voxel columns' centres, one column of padding round the edge
	for ix = 0, nx + 1 do
		hs[ix] = {}
		for iz = 0, nz + 1 do
			hs[ix][iz] = F(lo.X + ix * 4 - 2, lo.Z + iz * 4 - 2)
		end
	end
	local mats, occ = {}, {}
	for ix = 1, nx do
		mats[ix], occ[ix] = {}, {}
		for iy = 1, ny do
			mats[ix][iy], occ[ix][iy] = {}, {}
		end
		local x = lo.X + ix * 4 - 2
		for iz = 1, nz do
			local z = lo.Z + iz * 4 - 2
			local h = hs[ix][iz]
			local slope = math.max(math.abs(hs[ix + 1][iz] - hs[ix - 1][iz]), math.abs(hs[ix][iz + 1] - hs[ix][iz - 1])) / 8
			local dO = Vector3.new(x - O.X, 0, z - O.Z).Magnitude
			local track = math.abs(x - O.X) < 8 and z < O.Z + V_REL.Z - PLAZA_R and z > O.Z + J_REL.Z + 34 -- the shortcut off the plaza
			local ground = if h < 1 and dO > 290 then Enum.Material.Sand
				elseif track then Enum.Material.Ground
				elseif slope > 0.75 then Enum.Material.Rock
				elseif math.noise(x / 60, z / 60, 7.3) > 0.2 then Enum.Material.LeafyGrass
				else Enum.Material.Grass
			for iy = 1, ny do
				local y0 = lo.Y + (iy - 1) * 4
				local o = math.clamp((h - y0) / 4, 0, 1)
				if o > 0 then
					mats[ix][iy][iz], occ[ix][iy][iz] = if y0 < 0 and h < 0 then Enum.Material.Sand else ground, o
				elseif y0 + 4 <= 0 then
					mats[ix][iy][iz], occ[ix][iy][iz] = Enum.Material.Water, 1
				else
					mats[ix][iy][iz], occ[ix][iy][iz] = Enum.Material.Air, 0
				end
			end
		end
	end
	terrain:WriteVoxels(region, 4, mats, occ)
end

local function lookout(ctx, V: Vector3)
	local f = ctx.folders.Props
	ctx.disc(V, PLAZA_R * 2)
	-- bollards round the edge, binoculars and benches facing the city (north), a flag, the sign
	for k = 0, 35 do
		local a = k / 36 * 2 * math.pi
		local p = V + Vector3.new(math.cos(a), 0, math.sin(a)) * (PLAZA_R - 2)
		if math.abs(math.cos(a)) < 0.93 then -- the two arms come in from the east and the west
			ctx.decor(ctx.part(f, { Size = Vector3.new(1, 2.4, 1), CFrame = CFrame.new(p + Vector3.new(0, 1.2, 0)), Color = ctx.C.offwhite }))
		end
	end
	for _, dx in { -16, 0, 16 } do
		local p = V + Vector3.new(dx, 0, -PLAZA_R + 7)
		ctx.part(f, { Size = Vector3.new(0.8, 3.6, 0.8), CFrame = CFrame.new(p + Vector3.new(0, 1.8, 0)), Color = STEEL })
		ctx.decor(ctx.part(f, { Size = Vector3.new(1.4, 1, 2.2), CFrame = CFrame.new(p + Vector3.new(0, 4, 0)) * CFrame.Angles(0.2, 0, 0), Color = CORAL }))
	end
	for _, dx in { -32, 32 } do
		local p = V + Vector3.new(dx, 0, -PLAZA_R + 14)
		ctx.part(f, { Size = Vector3.new(8, 0.5, 2.4), CFrame = CFrame.new(p + Vector3.new(0, 1.6, 0)), Color = Color3.fromHex("A0703F"), Material = Enum.Material.WoodPlanks })
		ctx.part(f, { Size = Vector3.new(8, 2, 0.4), CFrame = CFrame.new(p + Vector3.new(0, 2.8, 1.1)), Color = Color3.fromHex("A0703F"), Material = Enum.Material.WoodPlanks })
	end
	ctx.part(f, { Size = Vector3.new(0.6, 22, 0.6), CFrame = CFrame.new(V + Vector3.new(0, 11, PLAZA_R - 6)), Color = ctx.C.offwhite })
	ctx.decor(ctx.part(f, { Size = Vector3.new(0.2, 4, 7), CFrame = CFrame.new(V + Vector3.new(0, 19.6, PLAZA_R - 2.4)), Color = ctx.C.amber }))
	local board = ctx.decor(ctx.part(f, { Size = Vector3.new(22, 4, 0.5), CFrame = CFrame.new(V + Vector3.new(0, 6, -PLAZA_R + 3)) * CFrame.Angles(0, math.pi, 0), Color = ctx.C.graphite }))
	ctx.sign(board, Enum.NormalId.Front, "LOOKOUT POINT", ctx.C.amber, ctx.C.graphite)
	for _, s in { -1, 1 } do
		ctx.part(f, { Size = Vector3.new(0.6, 8, 0.6), CFrame = CFrame.new(V + Vector3.new(s * 10, 4, -PLAZA_R + 3)), Color = STEEL })
	end
end

local function lighthouse(ctx, p: Vector3)
	local f = ctx.folders.Props
	for k = 0, 5 do
		ctx.part(f, {
			Shape = Enum.PartType.Cylinder,
			Size = Vector3.new(6, 12 - k * 0.6, 12 - k * 0.6),
			CFrame = CFrame.new(p + Vector3.new(0, 3 + k * 6, 0)) * CFrame.Angles(0, 0, math.pi / 2),
			Color = if k % 2 == 0 then ctx.C.offwhite else CORAL,
		})
	end
	ctx.part(f, { Shape = Enum.PartType.Cylinder, Size = Vector3.new(1, 13, 13), CFrame = CFrame.new(p + Vector3.new(0, 36.5, 0)) * CFrame.Angles(0, 0, math.pi / 2), Color = ctx.C.graphite })
	ctx.part(f, { Size = Vector3.new(6, 5, 6), CFrame = CFrame.new(p + Vector3.new(0, 39.5, 0)), Color = ctx.C.glassBlue, Material = Enum.Material.Glass, Transparency = 0.3 })
	ctx.nightGlow(ctx.decor(ctx.part(f, { Size = Vector3.new(3.4, 3, 3.4), CFrame = CFrame.new(p + Vector3.new(0, 39.5, 0)), Color = ctx.C.offwhite })), ctx.C.amber)
	ctx.part(f, { Shape = Enum.PartType.Ball, Size = Vector3.new(7, 7, 7), CFrame = CFrame.new(p + Vector3.new(0, 42.5, 0)), Color = CORAL })
end

function Island.Build(ctx)
	local nodes = ctx.graphNodes
	local c9, best = nil, math.huge
	for id, n in nodes do
		if string.sub(id, 1, 2) == "c_" and math.abs(n.Pos.X - BRIDGE_X) < best then
			c9, best = id, math.abs(n.Pos.X - BRIDGE_X)
		end
	end
	if not c9 then
		warn("[Island] no coast road: the bridge and the island are left out")
		return
	end
	local start = nodes[c9].Pos
	local BX = start.X
	local O = Vector3.new(BX, 0, 3320) -- the junction 110 past the bridge's foot: room for traffic to stop before it
	-- the bridge: flat off the coast road, up to the north tower, a gentle crest, down to the island
	local pts = {
		start,
		Vector3.new(BX, ROAD_Y, 2080),
		Vector3.new(BX, 24, 2330),
		Vector3.new(BX, 30, 2520),
		Vector3.new(BX, 24, 2710),
		Vector3.new(BX, ROAD_Y, 2950),
		O + J_REL + Vector3.new(0, ROAD_Y, 0),
	}
	local ids = { c9, "bay_1", "bay_2", "bay_3", "bay_4", "bay_5", "isle_J" }
	for i = 2, #ids do
		ctx.addNode(ids[i], pts[i], 4 * LANE)
	end
	for i = 1, #ids - 1 do
		ctx.link(ids[i], ids[i + 1])
	end
	ctx.junction(pts[#pts], 4 * LANE)
	ctx.deckChain(pts, ctx.half(c9) - 2, ctx.half("isle_J"), 2, 3.5) -- 2 short: overlaps the coast road's slightly slanted edge
	bridge(ctx, pts)
	-- the hill road: each arm flat off the junction, then a steady climb (9%) to the plaza
	local V = O + V_REL + Vector3.new(0, PLAZA_Y, 0)
	ctx.addNode("isle_V", V, 2 * LANE)
	local roads = {}
	for _, s in { 1, -1 } do
		local arm = {}
		for _, r in ARM do
			table.insert(arm, O + Vector3.new(s * r.X, 0, r.Z))
		end
		local total = 0
		for i = 2, #arm do
			total += (arm[i] - arm[i - 1]).Magnitude
		end
		local run = 0
		local line = { pts[#pts] }
		local prefix = if s > 0 then "isle_E" else "isle_W"
		local prev = "isle_J"
		for i, p in arm do
			if i > 1 then
				run += (p - arm[i - 1]).Magnitude
			end
			local y = ROAD_Y + (PLAZA_Y - ROAD_Y) * run / total
			local q = Vector3.new(p.X, y, p.Z)
			ctx.addNode(prefix .. i, q, 2 * LANE)
			ctx.link(prev, prefix .. i)
			prev = prefix .. i
			table.insert(line, q)
		end
		ctx.link(prev, "isle_V")
		table.insert(line, V)
		ctx.deckChain(line, ctx.half("isle_J"), PLAZA_R - 6, 1, 3.5)
		for i = 1, #line - 1 do
			table.insert(roads, { line[i], line[i + 1], LANE + 6 })
		end
	end
	table.insert(roads, { pts[#pts - 1], pts[#pts], 2 * LANE + 6 }) -- a causeway from the bridge's foot to the junction
	local F = heightField(O, roads)
	writeGround(O, F)
	lookout(ctx, V)
	lighthouse(ctx, O + Vector3.new(0, 0, 300))
	-- trees on the island's slopes and plateau, palms round the beach; never near a road
	local function nearRoad(p: Vector3, margin: number): boolean
		for _, seg in roads do
			local a, b = flat(seg[1]), flat(seg[2])
			local ab = b - a
			local t = math.clamp((p - a):Dot(ab) / ab:Dot(ab), 0, 1)
			if (p - a:Lerp(b, t)).Magnitude < margin then
				return true
			end
		end
		return false
	end
	local H = O + V_REL
	for x = -280, 280, 26 do
		for z = -280, 280, 26 do
			local p = O + Vector3.new(x + rng:NextNumber(-8, 8), 0, z + rng:NextNumber(-8, 8))
			local dO, dH = flat(p - O).Magnitude, flat(p - H).Magnitude
			local view = p.Z < H.Z and (math.abs(p.X - H.X) < 45 or math.abs(p.X - H.X) < 130 and dH < 170) -- the lookout's view, the dirt track
			if rng:NextNumber() < 0.5 and not view and dO < 280 and dH > PLAZA_R + 12 and flat(p - (O + Vector3.new(0, 0, 300))).Magnitude > 26 and not nearRoad(p, 34) then
				ctx.tree(Vector3.new(p.X, math.max(0, F(p.X, p.Z)), p.Z), rng)
			end
		end
	end
	for k = 0, 23 do
		local a = k / 24 * 2 * math.pi
		local p = O + Vector3.new(math.sin(a), 0, -math.cos(a)) * 292
		if not nearRoad(p, 40) then
			ctx.palm(Vector3.new(p.X, 0, p.Z), rng)
		end
	end
	ctx.landmarkAnchor(O + Vector3.new(75, 0.9, -228), "Lookout Isle")
	-- Surge coins (CityDressing.Coins): the plaza, the dirt track down the north slope, the lighthouse,
	-- the west beach
	for _, q in { V_REL + Vector3.new(0, PLAZA_Y + 4, 0), Vector3.new(0, 0, -95), Vector3.new(26, 4, 300), Vector3.new(-262, 4, 120) } do
		local p = O + q
		table.insert(ctx.coinSpots, if q.Y == 0 then Vector3.new(p.X, F(p.X, p.Z) + 4, p.Z) else p)
	end
	-- the minimap: the island as three overlapping rounded rectangles
	for _, sz in { { 600, 340 }, { 340, 600 }, { 520, 520 } } do
		ctx.shape("Park", O, sz[1], sz[2])
	end
end

return Island
