--!nonstrict
-- MapBuilder (ModuleScript) — ServerScriptService/Services/MapBuilder
-- Phase 1 GREYBOX city built from code, for tuning driving, cameras and GPS.
-- Replaced district by district with Blender art later; the road graph format stays.
--
-- Layout (studs, +X east, -Z north):
--   6x6 block grid (Downtown/Old Town test) centred on 0,0 — 4-lane avenues (56 wide)
--   Surge Hub on block (3,2), NE of centre
--   6-lane ring road at ±1500, linked to the grid by 4 connectors
--   Elevated, hilly 6-lane expressway loop east of the ring (speed testing)
--   One-way roundabouts (counter-clockwise, right-hand traffic) at ring E, S and W
--   Curved 4-lane coast road south of the ring, beach and sea; bendy 2-lane outskirts road west
--   2 park blocks; Terrain grass + distant hills (Highlands mood)
-- Also publishes ReplicatedStorage.MapShapes (buildings, parks, water footprints) for the minimap.

local Workspace = game:GetService("Workspace")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CollectionService = game:GetService("CollectionService")

local MapBuilder = {}

local rng = Random.new(20261202)

local C = {
	asphalt = Color3.fromHex("2B2E35"),
	lane = Color3.fromHex("F2F3F7"),
	yellow = Color3.fromHex("F2C230"),
	sidewalk = Color3.fromHex("BCBCC2"),
	concrete = Color3.fromHex("A89F9D"),
	concreteDark = Color3.fromHex("8A8F94"),
	glass = Color3.fromHex("5B5E6B"),
	glassBlue = Color3.fromHex("3A4E68"),
	brick = Color3.fromHex("9A5B4A"),
	brickLight = Color3.fromHex("B5785F"),
	facade = { Color3.fromHex("BCBCC2"), Color3.fromHex("A89F9D"), Color3.fromHex("D3D0CB"), Color3.fromHex("8A8F94") },
	green = Color3.fromHex("5E9A4A"),
	autumn = Color3.fromHex("E3A93A"),
	trunk = Color3.fromHex("6B4F3A"),
	amber = Color3.fromHex("F2A33A"),
	graphite = Color3.fromHex("1E2124"),
	offwhite = Color3.fromHex("F2EFEA"),
	windowGlow = Color3.fromHex("FFE2A8"),
	lampGlow = Color3.fromHex("FFD9A0"),
}

local ROAD_Y = 0.3 -- road surface height
local WALK_Y = 0.9 -- sidewalk top (0.6 curb)
local LANE = 14
local GRID_N = 6
local BLOCK = 240
local GRID_ROAD = 56
local PITCH = BLOCK + GRID_ROAD
local HALF = GRID_N * PITCH / 2 -- 888
local RING = 1500
local RING_ROAD = 84
local RB = { r_E = true, r_S = true, r_W = true } -- these ring junctions are roundabouts
local RB_OUTER = 100 -- roundabout outer radius
local RB_ISLAND = 64 -- centre island radius
local RB_NODES = 16 -- 22.5° apart: the GPS reads that as "straight" (it calls turns over 30°)
local PARK_BLOCKS = { ["1_1"] = true, ["4_4"] = true }
local SEA_Z = 2140 -- sea from here south (sand strip just north of it)

local folders = {}
local graphNodes = {} -- id -> { Pos, Width, Links = {}, OneWay? }
local shapes = {} -- minimap footprints: { Kind, Pos, X, Z }

local function shape(kind: string, pos: Vector3, sx: number, sz: number)
	table.insert(shapes, { Kind = kind, Pos = pos, X = sx, Z = sz })
end

MapBuilder.HubPadCFrame = nil
MapBuilder.HubKiosk = nil
MapBuilder.Ready = false

local function part(parent: Instance, props): BasePart
	local p = Instance.new(props.ClassName or "Part")
	props.ClassName = nil
	p.Anchored = true
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Material = Enum.Material.SmoothPlastic
	for k, v in props do
		p[k] = v
	end
	p.Parent = parent
	return p
end

local function decor(p: BasePart)
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	return p
end

-- Slab whose TOP surface runs along the path a->b at height (lift) above it.
local function slab(parent, a: Vector3, b: Vector3, width: number, thickness: number, color: Color3, lift: number?, material: Enum.Material?)
	local len = (b - a).Magnitude
	local cf = CFrame.lookAt((a + b) / 2, b) * CFrame.new(0, -thickness / 2 + (lift or 0), 0)
	return part(parent, {
		Size = Vector3.new(width, thickness, len),
		CFrame = cf,
		Color = color,
		Material = material or Enum.Material.SmoothPlastic,
	})
end

local function flatRight(a: Vector3, b: Vector3): Vector3
	local d = Vector3.new(b.X - a.X, 0, b.Z - a.Z).Unit
	return Vector3.new(-d.Z, 0, d.X)
end

local function addNode(id: string, pos: Vector3, width: number)
	graphNodes[id] = graphNodes[id] or { Pos = pos, Width = width, Links = {} }
	return graphNodes[id]
end

local function link(a: string, b: string)
	table.insert(graphNodes[a].Links, b)
end

-- How far a road stops short of node `id` (the junction square or the roundabout edge).
local function half(id: string): number
	return if RB[id] then RB_OUTER - 2 else graphNodes[id].Width / 2
end

-- Road surface + markings between two points (lanesEachWay lanes per direction).
local function road(a: Vector3, b: Vector3, lanesEachWay: number, opts)
	opts = opts or {}
	local width = lanesEachWay * 2 * LANE
	slab(folders.Roads, a, b, width, 1, C.asphalt, 0, Enum.Material.Asphalt)
	local right = flatRight(a, b)
	local function line(offset, w, color)
		local o = right * offset
		decor(slab(folders.Markings, a + o, b + o, w, 0.06, color, 0.06))
	end
	line(-0.35, 0.3, C.yellow)
	line(0.35, 0.3, C.yellow)
	for k = 1, lanesEachWay - 1 do
		line(LANE * k, 0.35, C.lane)
		line(-LANE * k, 0.35, C.lane)
	end
	line(width / 2 - 1.2, 0.45, C.lane)
	line(-width / 2 + 1.2, 0.45, C.lane)
	if opts.walls then
		for _, side in { -1, 1 } do
			local o = right * side * (width / 2 + 0.6)
			slab(folders.Roads, a + o, b + o, 1.2, opts.walls, C.concrete, opts.walls)
		end
	end
end

local function junction(pos: Vector3, size: number)
	part(folders.Roads, {
		Size = Vector3.new(size, 1, size),
		CFrame = CFrame.new(pos - Vector3.new(0, 0.5, 0)),
		Color = C.asphalt,
		Material = Enum.Material.Asphalt,
	})
end

local function disc(pos: Vector3, diameter: number)
	part(folders.Roads, {
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(1, diameter, diameter),
		CFrame = CFrame.new(pos - Vector3.new(0, 0.5, 0)) * CFrame.Angles(0, 0, math.rad(90)),
		Color = C.asphalt,
		Material = Enum.Material.Asphalt,
	})
end

local function roundaboutDisc(pos: Vector3)
	disc(pos, RB_OUTER * 2)
	part(folders.Roads, { -- kerbed island
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(1.2, RB_ISLAND * 2, RB_ISLAND * 2),
		CFrame = CFrame.new(pos + Vector3.new(0, 0.6, 0)) * CFrame.Angles(0, 0, math.rad(90)),
		Color = C.concrete,
		Material = Enum.Material.Concrete,
	})
	decor(part(folders.Roads, {
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(0.2, RB_ISLAND * 2 - 4, RB_ISLAND * 2 - 4),
		CFrame = CFrame.new(pos + Vector3.new(0, 1.25, 0)) * CFrame.Angles(0, 0, math.rad(90)),
		Color = C.green,
		Material = Enum.Material.Grass,
	}))
end

local function nightGlow(p: BasePart, glowColor: Color3)
	p:SetAttribute("DayColor", p.Color)
	p:SetAttribute("GlowColor", glowColor)
	CollectionService:AddTag(p, "SR_NightGlow")
end

local function streetLamp(pos: Vector3, facing: Vector3)
	local base = CFrame.lookAt(pos, pos + facing)
	part(folders.Props, { Size = Vector3.new(0.6, 16, 0.6), CFrame = base * CFrame.new(0, 8, 0), Color = C.graphite })
	part(folders.Props, { Size = Vector3.new(0.4, 0.4, 5), CFrame = base * CFrame.new(0, 15.8, -2.5), Color = C.graphite })
	local head = part(folders.Props, { Size = Vector3.new(1.6, 0.4, 2.4), CFrame = base * CFrame.new(0, 15.6, -5), Color = C.concreteDark })
	nightGlow(head, C.lampGlow)
	local light = Instance.new("PointLight")
	light.Range = 45
	light.Brightness = 1.5
	light.Color = C.lampGlow
	light.Shadows = false
	light.Enabled = false
	CollectionService:AddTag(light, "SR_NightLight")
	light.Parent = head
end

local function tree(pos: Vector3)
	local h = rng:NextNumber(7, 10)
	decor(part(folders.Props, { Size = Vector3.new(1.2, h, 1.2), CFrame = CFrame.new(pos + Vector3.new(0, h / 2, 0)), Color = C.trunk }))
	local d = rng:NextNumber(9, 13)
	decor(part(folders.Props, {
		Shape = Enum.PartType.Ball,
		Size = Vector3.new(d, d, d),
		CFrame = CFrame.new(pos + Vector3.new(0, h + d * 0.3, 0)),
		Color = if rng:NextNumber() < 0.3 then C.autumn else C.green,
		Material = Enum.Material.Grass,
	}))
end

local function building(center: Vector3, sx: number, sz: number, h: number, style: string)
	local color = if style == "tower"
		then (if rng:NextNumber() < 0.5 then C.glass else C.glassBlue)
		elseif style == "brick" then (if rng:NextNumber() < 0.5 then C.brick else C.brickLight)
		else C.facade[rng:NextInteger(1, #C.facade)]
	part(folders.Buildings, {
		Size = Vector3.new(sx, h, sz),
		CFrame = CFrame.new(center + Vector3.new(0, h / 2, 0)),
		Color = color,
		Reflectance = if style == "tower" then 0.06 else 0,
	})
	shape("Building", center, sx, sz)
	-- window bands (glow at night)
	local step = if style == "brick" then 12 else 24
	for y = 10, h - 6, step do
		local band = part(folders.Buildings, {
			Size = Vector3.new(sx + 0.4, 3, sz + 0.4),
			CFrame = CFrame.new(center + Vector3.new(0, y, 0)),
			Color = if style == "tower" then C.glassBlue else Color3.fromHex("4E5560"),
		})
		decor(band)
		if rng:NextNumber() < 0.55 then
			nightGlow(band, C.windowGlow)
		end
	end
	part(folders.Buildings, {
		Size = Vector3.new(sx + 1, 1.5, sz + 1),
		CFrame = CFrame.new(center + Vector3.new(0, h + 0.75, 0)),
		Color = C.concrete,
	})
end

local function sign(parentPart: BasePart, face: Enum.NormalId, text: string, textColor: Color3, bg: Color3)
	local gui = Instance.new("SurfaceGui")
	gui.Face = face
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = 20
	gui.LightInfluence = 0.3
	local label = Instance.new("TextLabel")
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundColor3 = bg
	label.TextColor3 = textColor
	label.Text = text
	label.TextScaled = true
	label.FontFace = Font.new("rbxasset://fonts/families/GothamSSm.json", Enum.FontWeight.Heavy, Enum.FontStyle.Italic)
	label.Parent = gui
	gui.Parent = parentPart
end

local function gridPos(i: number, j: number): Vector3
	return Vector3.new(-HALF + i * PITCH, ROAD_Y, -HALF + j * PITCH)
end

local function blockCenter(bi: number, bj: number): Vector3
	return Vector3.new(-HALF + bi * PITCH + PITCH / 2, WALK_Y, -HALF + bj * PITCH + PITCH / 2)
end

local HUB_BLOCK = { 3, 2 }

local function buildHub(c: Vector3)
	-- Pavilion with brand sign
	local pav = part(folders.Buildings, {
		Size = Vector3.new(150, 30, 50),
		CFrame = CFrame.new(c + Vector3.new(0, 15, -80)),
		Color = C.offwhite,
	})
	part(folders.Buildings, { Size = Vector3.new(152, 2, 52), CFrame = CFrame.new(c + Vector3.new(0, 31, -80)), Color = C.graphite })
	local stripe = part(folders.Buildings, { Size = Vector3.new(152, 1.2, 52), CFrame = CFrame.new(c + Vector3.new(0, 27, -80)), Color = C.amber, Material = Enum.Material.Neon })
	decor(stripe)
	local signPart = part(folders.Buildings, { Size = Vector3.new(70, 9, 1), CFrame = CFrame.new(c + Vector3.new(0, 19, -54.4)), Color = C.graphite })
	sign(signPart, Enum.NormalId.Back, "SURGE RUSH", C.offwhite, C.graphite)
	shape("Building", c + Vector3.new(0, 0, -80), 150, 50)

	-- Spawn point
	local spawn = part(folders.Hub, {
		ClassName = "SpawnLocation",
		Size = Vector3.new(12, 1, 12),
		CFrame = CFrame.new(c + Vector3.new(0, 0, -30)),
		Color = C.offwhite,
	})
	spawn.Neutral = true
	spawn.Duration = 0

	-- Garage pad + kiosk (car spawns here, facing east along the plaza)
	local padCF = CFrame.lookAt(c + Vector3.new(-20, 0.1, 60), c + Vector3.new(80, 0.1, 60))
	local pad = part(folders.Hub, { Size = Vector3.new(10, 0.2, 22), CFrame = padCF, Color = C.graphite })
	decor(pad)
	for _, x in { -5.3, 5.3 } do
		decor(part(folders.Hub, { Size = Vector3.new(0.6, 0.25, 22), CFrame = padCF * CFrame.new(x, 0, 0), Color = C.amber, Material = Enum.Material.Neon }))
	end
	MapBuilder.HubPadCFrame = padCF

	local kiosk = part(folders.Hub, { Size = Vector3.new(4, 7, 2), CFrame = padCF * CFrame.new(-9, 3.5, 6), Color = C.graphite })
	decor(part(folders.Hub, { Size = Vector3.new(4.1, 0.5, 2.1), CFrame = padCF * CFrame.new(-9, 5.8, 6), Color = C.amber, Material = Enum.Material.Neon }))
	local prompt = Instance.new("ProximityPrompt")
	prompt.ActionText = "Get your car"
	prompt.ObjectText = "Surge Garage"
	prompt.HoldDuration = 0.3
	prompt.MaxActivationDistance = 14
	prompt.RequiresLineOfSight = false
	prompt.Parent = kiosk
	MapBuilder.HubKiosk = kiosk

	for x = -60, 60, 30 do
		tree(c + Vector3.new(x, 0, 100))
	end
end

local function buildGrid()
	-- nodes + intersections
	for i = 0, GRID_N do
		for j = 0, GRID_N do
			local id = string.format("g_%d_%d", i, j)
			addNode(id, gridPos(i, j), GRID_ROAD)
			junction(gridPos(i, j), GRID_ROAD)
		end
	end
	-- avenue segments (edge of junction to edge of junction)
	for i = 0, GRID_N do
		for j = 0, GRID_N do
			local here = gridPos(i, j)
			local id = string.format("g_%d_%d", i, j)
			for _, step in { { 1, 0 }, { 0, 1 } } do
				local ni, nj = i + step[1], j + step[2]
				if ni <= GRID_N and nj <= GRID_N then
					local there = gridPos(ni, nj)
					local dir = (there - here).Unit
					local a, b = here + dir * GRID_ROAD / 2, there - dir * GRID_ROAD / 2
					road(a, b, 2)
					link(id, string.format("g_%d_%d", ni, nj))
					-- two lamps per segment, alternating sides
					local right = flatRight(a, b)
					for t, side in { [0.25] = 1, [0.75] = -1 } do
						local p = a:Lerp(b, t) + right * side * (GRID_ROAD / 2 + 3) + Vector3.new(0, WALK_Y - ROAD_Y, 0)
						streetLamp(p, -right * side)
					end
				end
			end
		end
	end
	-- blocks: sidewalk slabs, buildings, trees
	for bi = 0, GRID_N - 1 do
		for bj = 0, GRID_N - 1 do
			local c = blockCenter(bi, bj)
			part(folders.Blocks, {
				Size = Vector3.new(BLOCK, 1.2, BLOCK),
				CFrame = CFrame.new(c - Vector3.new(0, 0.6, 0)),
				Color = C.sidewalk,
				Material = Enum.Material.Concrete,
			})
			if bi == HUB_BLOCK[1] and bj == HUB_BLOCK[2] then
				buildHub(c)
			elseif PARK_BLOCKS[bi .. "_" .. bj] then
				decor(part(folders.Blocks, {
					Size = Vector3.new(BLOCK - 16, 0.2, BLOCK - 16),
					CFrame = CFrame.new(c + Vector3.new(0, 0.1, 0)),
					Color = C.green,
					Material = Enum.Material.Grass,
				}))
				for _ = 1, 16 do
					tree(c + Vector3.new(rng:NextNumber(-100, 100), 0, rng:NextNumber(-100, 100)))
				end
				shape("Park", c, BLOCK - 16, BLOCK - 16)
			else
				local dist = math.max(math.abs(c.X), math.abs(c.Z)) / HALF
				local style, hMin, hMax
				if dist < 0.45 then
					style, hMin, hMax = "tower", 120, 280
				elseif dist < 0.75 then
					style, hMin, hMax = "office", 48, 140
				else
					style, hMin, hMax = "brick", 24, 48
				end
				for lx = -1, 1, 2 do
					for lz = -1, 1, 2 do
						if rng:NextNumber() < 0.85 then
							local sx, sz = rng:NextNumber(70, 100), rng:NextNumber(70, 100)
							building(c + Vector3.new(lx * 58, 0, lz * 58), sx, sz, rng:NextNumber(hMin, hMax), style)
						end
					end
				end
				for k = -2, 2 do
					local o = k * 48
					tree(c + Vector3.new(o, 0, -BLOCK / 2 + 5))
					tree(c + Vector3.new(o, 0, BLOCK / 2 - 5))
					tree(c + Vector3.new(-BLOCK / 2 + 5, 0, o))
					tree(c + Vector3.new(BLOCK / 2 - 5, 0, o))
				end
			end
		end
	end
end

local function buildRing()
	local pts = {
		r_N = Vector3.new(0, ROAD_Y, -RING),
		r_NE = Vector3.new(RING, ROAD_Y, -RING),
		r_E = Vector3.new(RING, ROAD_Y, 0),
		r_SE = Vector3.new(RING, ROAD_Y, RING),
		r_S = Vector3.new(0, ROAD_Y, RING),
		r_SW = Vector3.new(-RING, ROAD_Y, RING),
		r_W = Vector3.new(-RING, ROAD_Y, 0),
		r_NW = Vector3.new(-RING, ROAD_Y, -RING),
	}
	local order = { "r_N", "r_NE", "r_E", "r_SE", "r_S", "r_SW", "r_W", "r_NW" }
	for _, id in order do
		addNode(id, pts[id], RING_ROAD)
		if RB[id] then
			roundaboutDisc(pts[id])
		else
			junction(pts[id], RING_ROAD)
		end
	end
	for i, id in order do
		local nextId = order[i % #order + 1]
		local a, b = pts[id], pts[nextId]
		local dir = (b - a).Unit
		road(a + dir * half(id), b - dir * half(nextId), 3)
		link(id, nextId)
	end
	-- connectors grid edge -> ring
	local connectors = {
		{ "g_3_0", "r_N" },
		{ string.format("g_%d_3", GRID_N), "r_E" },
		{ string.format("g_3_%d", GRID_N), "r_S" },
		{ "g_0_3", "r_W" },
	}
	for _, pair in connectors do
		local a, b = graphNodes[pair[1]].Pos, graphNodes[pair[2]].Pos
		local dir = (b - a).Unit
		road(a + dir * GRID_ROAD / 2, b - dir * half(pair[2]), 2)
		link(pair[1], pair[2])
	end
end

local function buildExpressway()
	local pts = {
		{ "r_E", Vector3.new(RING, ROAD_Y, 0) },
		{ "h_1", Vector3.new(2000, ROAD_Y, 0) },
		{ "h_2", Vector3.new(2400, 30, -200) },
		{ "h_3", Vector3.new(2650, 45, -700) },
		{ "h_4", Vector3.new(2500, 20, -1300) },
		{ "h_5", Vector3.new(2000, ROAD_Y, -1500) },
		{ "r_NE", Vector3.new(RING, ROAD_Y, -RING) },
	}
	for i = 2, #pts - 1 do
		addNode(pts[i][1], pts[i][2], RING_ROAD)
		disc(pts[i][2], RING_ROAD)
		local y = pts[i][2].Y
		if y > 4 then
			local pillarH = y + 4
			part(folders.Roads, {
				Size = Vector3.new(10, pillarH, 10),
				CFrame = CFrame.new(pts[i][2].X, y - 1 - pillarH / 2, pts[i][2].Z),
				Color = C.concrete,
			})
		end
	end
	for i = 1, #pts - 1 do
		local a, b = pts[i][2], pts[i + 1][2]
		local dir = (b - a).Unit
		local trimA = if i == 1 then half(pts[i][1]) else 0
		local trimB = if i == #pts - 1 then half(pts[i + 1][1]) else 0
		local elevated = math.max(a.Y, b.Y) > 4
		road(a + dir * trimA, b - dir * trimB, 3, { walls = if elevated then 3.5 else nil })
		link(pts[i][1], pts[i + 1][1])
	end
end

local function catmull(p0: Vector3, p1: Vector3, p2: Vector3, p3: Vector3, t: number): Vector3
	local t2, t3 = t * t, t * t * t
	return 0.5 * ((2 * p1) + (p2 - p0) * t + (2 * p0 - 5 * p1 + 4 * p2 - p3) * t2 + (3 * p1 - p0 - 3 * p2 + p3) * t3)
end

-- Curved road from node `fromId` through `controls` to node `toId`: a Catmull-Rom spline cut
-- into straight pieces about `step` long (kerb stops need pieces of 140+; the GPS calls a turn
-- only over 30°, so keep each joint's bend under that). Returns the node ids, ends included.
local function curvedRoad(prefix: string, fromId: string, controls: { Vector3 }, toId: string, lanesEachWay: number, step: number): { string }
	local pts = { graphNodes[fromId].Pos }
	for _, p in controls do
		table.insert(pts, p)
	end
	table.insert(pts, graphNodes[toId].Pos)
	local dense = {}
	for i = 1, #pts - 1 do
		local p0, p1, p2, p3 = pts[math.max(i - 1, 1)], pts[i], pts[i + 1], pts[math.min(i + 2, #pts)]
		for k = 0, 19 do
			table.insert(dense, catmull(p0, p1, p2, p3, k / 20))
		end
	end
	table.insert(dense, pts[#pts])
	local total = 0
	for i = 2, #dense do
		total += (dense[i] - dense[i - 1]).Magnitude
	end
	local pieces = math.max(1, math.round(total / step))
	local each = total / pieces
	local width = lanesEachWay * 2 * LANE
	local ids = { fromId }
	local acc, nextAt = 0, each
	for i = 2, #dense do
		local len = (dense[i] - dense[i - 1]).Magnitude
		while len > 0 and acc + len >= nextAt and #ids < pieces do
			local p = dense[i - 1]:Lerp(dense[i], (nextAt - acc) / len)
			local id = prefix .. #ids
			addNode(id, Vector3.new(p.X, ROAD_Y, p.Z), width)
			table.insert(ids, id)
			nextAt += each
		end
		acc += len
	end
	table.insert(ids, toId)
	for i = 1, #ids - 1 do
		local a, b = graphNodes[ids[i]].Pos, graphNodes[ids[i + 1]].Pos
		local dir = (b - a).Unit
		local trimA = if i == 1 then half(ids[i]) else 0
		local trimB = if i == #ids - 1 then half(ids[i + 1]) else 0
		road(a + dir * trimA, b - dir * trimB, lanesEachWay)
		link(ids[i], ids[i + 1])
		if i > 1 then
			disc(a, width) -- fills the wedge on the outside of each joint
		end
	end
	return ids
end

-- Turns junction node `id` into a one-way ring of RB_NODES nodes. Each road that met the
-- junction now ends at its own entry node on the roundabout edge (same width as the road, so
-- kerb stops on it stay in the kerb lane), linked both ways to the ring node facing it.
local function roundaboutGraph(id: string)
	local hub = graphNodes[id]
	local c = hub.Pos
	local mid = (RB_OUTER + RB_ISLAND) / 2
	local ring = {}
	for k = 0, RB_NODES - 1 do
		local a = k / RB_NODES * 2 * math.pi
		ring[k] = id .. "_rb" .. k
		addNode(ring[k], c + Vector3.new(math.cos(a), 0, -math.sin(a)) * mid, RB_OUTER - RB_ISLAND).OneWay = true
	end
	for k = 0, RB_NODES - 1 do
		link(ring[k], ring[(k + 1) % RB_NODES]) -- angle up = counter-clockwise seen from above, north up
	end
	local neighbours = table.clone(hub.Links)
	for oid, node in graphNodes do
		local i = table.find(node.Links, id)
		if i then
			table.remove(node.Links, i)
			if not table.find(neighbours, oid) then
				table.insert(neighbours, oid)
			end
		end
	end
	for _, oid in neighbours do
		local other = graphNodes[oid]
		local v = other.Pos - c
		local dir = Vector3.new(v.X, 0, v.Z).Unit
		local k = math.round(math.atan2(-dir.Z, dir.X) / (2 * math.pi) * RB_NODES) % RB_NODES
		local entry = id .. "_in_" .. oid
		addNode(entry, c + dir * RB_OUTER, math.min(other.Width, hub.Width))
		link(oid, entry)
		link(entry, ring[k])
	end
	graphNodes[id] = nil
end

-- 4-lane coast road: leaves the ring at SW, follows the shore, rejoins at SE; a link road
-- runs from the south roundabout to its middle.
local function buildCoast()
	local ids = curvedRoad("c_", "r_SW", {
		Vector3.new(-1460, ROAD_Y, 1760),
		Vector3.new(-1260, ROAD_Y, 1930),
		Vector3.new(-800, ROAD_Y, 1995),
		Vector3.new(0, ROAD_Y, 1950),
		Vector3.new(800, ROAD_Y, 2010),
		Vector3.new(1260, ROAD_Y, 1930),
		Vector3.new(1460, ROAD_Y, 1760),
	}, "r_SE", 2, 150)
	local best, bestD = nil, math.huge
	for _, nid in ids do
		local d = (graphNodes[nid].Pos - Vector3.new(0, ROAD_Y, 1950)).Magnitude
		if d < bestD then
			best, bestD = nid, d
		end
	end
	local a, b = graphNodes.r_S.Pos, graphNodes[best].Pos
	local dir = (b - a).Unit
	road(a + dir * half("r_S"), b - dir * half(best), 2)
	link("r_S", best)
end

-- 2-lane country road with S-bends: west roundabout out to the hills and back to the ring at NW.
local function buildOutskirts()
	curvedRoad("o_", "r_W", {
		Vector3.new(-1900, ROAD_Y, -30),
		Vector3.new(-2200, ROAD_Y, 40),
		Vector3.new(-2470, ROAD_Y, -150),
		Vector3.new(-2590, ROAD_Y, -580),
		Vector3.new(-2380, ROAD_Y, -1010),
		Vector3.new(-1950, ROAD_Y, -1330),
	}, "r_NW", 1, 150)
end

local function buildTerrain()
	local terrain = Workspace.Terrain
	-- 3D grass blades poke through cars on lawns. Terrain.Decoration can't be set by scripts:
	-- turn it off in Studio (Explorer > Workspace > Terrain > Properties > Decoration) and save the place.
	-- 4 quadrants instead of one huge fill (keeps each terrain write a sane size)
	for _, q in { Vector3.new(-1600, -6, -1600), Vector3.new(1600, -6, -1600), Vector3.new(-1600, -6, 1600), Vector3.new(1600, -6, 1600) } do
		terrain:FillBlock(CFrame.new(q), Vector3.new(3200, 12, 3200), Enum.Material.Grass)
	end
	for _, hill in {
		{ Vector3.new(2950, -150, 400), 260 },
		{ Vector3.new(-1000, -160, -2750), 320 },
		{ Vector3.new(-2750, -130, 800), 290 },
		{ Vector3.new(-2600, -150, -2500), 300 },
	} do
		terrain:FillBall(hill[1], hill[2], Enum.Material.Grass)
	end
	-- sea to the south (water 12 deep, surface at 0) with a sand strip
	local seaDepth = 3200 - SEA_Z
	terrain:FillBlock(CFrame.new(0, -6, SEA_Z + seaDepth / 2), Vector3.new(6400, 12, seaDepth), Enum.Material.Water)
	terrain:FillBlock(CFrame.new(0, -6, SEA_Z - 30), Vector3.new(6400, 12, 60), Enum.Material.Sand)
	shape("Water", Vector3.new(0, 0, SEA_Z + seaDepth / 2), 6400, seaDepth)
end

-- Greybox districts (Shared/Districts): one invisible anchor per district. The grid splits
-- along its diagonal into Downtown (north-east, towers) and Old Town (south-west, brick);
-- the Hub block and the expressway loop override by radius. The real map replaces these.
local function buildDistrictAnchors(parent: Instance)
	local folder = Instance.new("Folder")
	folder.Name = "Districts"
	folder.Parent = parent
	for _, a in {
		{ "surge_hub", blockCenter(HUB_BLOCK[1], HUB_BLOCK[2]), 150 },
		{ "downtown", Vector3.new(0, ROAD_Y, 0) },
		{ "old_town", Vector3.new(-PITCH * 1.5, ROAD_Y, PITCH * 1.5) },
		{ "expressway", Vector3.new(2300, ROAD_Y, -700), 850 },
	} do
		local p = decor(part(folder, {
			Name = "Anchor_" .. a[1],
			Size = Vector3.new(4, 4, 4),
			CFrame = CFrame.new(a[2]),
			Transparency = 1,
		}))
		p:SetAttribute("DistrictId", a[1])
		if a[3] then
			p:SetAttribute("Radius", a[3])
		end
		CollectionService:AddTag(p, "DistrictAnchor")
	end
end

local function publishGraph()
	local folder = Instance.new("Folder")
	folder.Name = "RoadGraph"
	for id, node in graphNodes do
		local v = Instance.new("Vector3Value")
		v.Name = id
		v.Value = node.Pos
		v:SetAttribute("Width", node.Width)
		v:SetAttribute("Links", table.concat(node.Links, ","))
		if node.OneWay then
			v:SetAttribute("OneWay", true)
		end
		v.Parent = folder
	end
	folder:SetAttribute("Ready", true)
	folder.Parent = ReplicatedStorage -- parent last: clients receive the whole graph at once
end

-- Self-check: with one-way roundabouts, every node must still reach, and be reached from, every
-- other node (same link rules as Shared/RoadGraph). A miss means a map edit left a dead end.
local function checkGraph()
	local out, back, count, first = {}, {}, 0, nil
	for id in graphNodes do
		out[id], back[id], count, first = {}, {}, count + 1, first or id
	end
	for id, node in graphNodes do
		for _, l in node.Links do
			if not graphNodes[l] then
				warn(`[MapBuilder] road graph: {id} links to missing node {l} (ignored)`) -- RoadGraph skips it too
				continue
			end
			table.insert(out[id], l)
			table.insert(back[l], id)
			if not node.OneWay then
				table.insert(out[l], id)
				table.insert(back[id], l)
			end
		end
	end
	for _, adj in { out, back } do
		local seen, stack, n = { [first] = true }, { first }, 1
		while #stack > 0 do
			for _, l in adj[table.remove(stack)] do
				if not seen[l] then
					seen[l], n = true, n + 1
					table.insert(stack, l)
				end
			end
		end
		if n ~= count then
			warn(`[MapBuilder] road graph: only {n} of {count} nodes connect both ways from {first}`)
		end
	end
end

local function publishShapes()
	local folder = Instance.new("Folder")
	folder.Name = "MapShapes"
	for i, sh in shapes do
		local v = Instance.new("Vector3Value")
		v.Name = sh.Kind .. i
		v.Value = sh.Pos
		v:SetAttribute("Kind", sh.Kind)
		v:SetAttribute("Size", Vector2.new(sh.X, sh.Z))
		v.Parent = folder
	end
	folder.Parent = ReplicatedStorage -- before the graph: clients wait for the graph, then read this
end

function MapBuilder.Build()
	if MapBuilder.Ready then
		return
	end
	local existing = Workspace:FindFirstChild("Map")
	if existing then
		existing:Destroy()
	end
	local map = Instance.new("Folder")
	map.Name = "Map"
	for _, name in { "Roads", "Markings", "Blocks", "Buildings", "Props", "Hub" } do
		local f = Instance.new("Folder")
		f.Name = name
		f.Parent = map
		folders[name] = f
	end
	buildTerrain()
	buildGrid()
	buildRing()
	buildExpressway()
	buildCoast()
	buildOutskirts()
	for id in RB do
		roundaboutGraph(id)
	end
	buildDistrictAnchors(map)
	map.Parent = Workspace
	checkGraph()
	publishShapes()
	publishGraph()
	MapBuilder.Ready = true
end

return MapBuilder
