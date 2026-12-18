--!nonstrict
-- MapBuilder (ModuleScript) — ServerScriptService/Services/MapBuilder
-- The city, built from code: roads and the road graph, plus the converted city models
-- (ServerStorage.CityModels, see ModelLibrary) placed per district. Any model that did not load
-- falls back to a greybox box, so the map always builds.
--
-- Layout (studs, +X east, -Z north):
--   6x6 block grid centred on 0,0 — 4-lane avenues (56 wide): Neon Market (north-west shops),
--   Old Town (south-west terraces), Downtown (east: towers in the core, offices outside)
--   Surge Hub on block (3,2), NE of centre
--   6-lane ring road at ±1500, linked to the grid by 4 connectors
--   Elevated, hilly 6-lane expressway loop east of the ring (speed testing)
--   One-way roundabouts (counter-clockwise, right-hand traffic) at ring E, S and W
--   Curved 4-lane coast road south of the ring: villas, palms, beach, pier and sea
--   Airport north of the ring: kerb loop, terminal, control tower, hangars, apron and runway
--   Bendy 2-lane outskirts road west
--   2 park blocks; Terrain grass, mountain ranges north, west and east (Highlands mood)
--   The belt between the grid and the ring: pavements, building rows facing each road, petrol
--   stations, car parks, a container yard, solar panels, pitches, trees
--   Outside the ring: farmland, a farm, wind turbines, verge trees, lamps and billboards, the
--   airport car park, and a teaser skyline where Skyline Heights will go
--   Zebra crossings at every grid junction arm; traffic lights at junctions with 3+ arms
-- Also publishes ReplicatedStorage.MapShapes (buildings, parks, water footprints) for the minimap.

local Workspace = game:GetService("Workspace")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")
local CollectionService = game:GetService("CollectionService")

local CityParts = require(ReplicatedStorage.Shared.CityParts)
local Districts = require(ReplicatedStorage.Shared.Districts)
local BoxCar = require(ReplicatedStorage.Shared.BoxCar)
local TrafficConfig = require(ReplicatedStorage.Config.TrafficConfig)

local MapBuilder = {}

local rng = Random.new(20261202)
-- everything added on 2026-12-18 (belt, countryside, courtyards) draws from its own generator, so the
-- older districts keep their exact buildings
local rng2 = Random.new(20261218)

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
local roadSegs = {} -- every road surface as { A, B, half width }: new scenery keeps off them
-- ground new scenery keeps off, as { x0, x1, z0, z1 }: buildings, water, pavements, lots, aprons;
-- filed by 256-stud cell so blocked() only looks nearby
local CELL = 256
local taken: { [number]: { { number } } } = {}
local function cellKey(i: number, j: number): number
	return (i + 512) * 1024 + (j + 512)
end
local function takeRect(x0: number, x1: number, z0: number, z1: number)
	local r = { x0, x1, z0, z1 }
	for i = math.floor(x0 / CELL), math.floor(x1 / CELL) do
		for j = math.floor(z0 / CELL), math.floor(z1 / CELL) do
			local k = cellKey(i, j)
			taken[k] = taken[k] or {}
			table.insert(taken[k], r)
		end
	end
end

local function shape(kind: string, pos: Vector3, sx: number, sz: number)
	table.insert(shapes, { Kind = kind, Pos = pos, X = sx, Z = sz })
	if kind ~= "Park" then
		takeRect(pos.X - sx / 2, pos.X + sx / 2, pos.Z - sz / 2, pos.Z + sz / 2)
	end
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
	table.insert(roadSegs, { a, b, width / 2 })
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
	table.insert(roadSegs, { pos, pos, size * 0.71 })
	part(folders.Roads, {
		Size = Vector3.new(size, 1, size),
		CFrame = CFrame.new(pos - Vector3.new(0, 0.5, 0)),
		Color = C.asphalt,
		Material = Enum.Material.Asphalt,
	})
end

local function disc(pos: Vector3, diameter: number)
	table.insert(roadSegs, { pos, pos, diameter / 2 })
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

-- City models (blender/scripts/city.json, loaded by ModelLibrary into ServerStorage.CityModels).
-- Each faces -Z with its pivot on its ground centre. A missing model falls back to the greybox.
local SETS = {
	tower = { "Tower_A", "Tower_B", "Tower_C", "Tower_D", "Tower_E" },
	office = { "Office_I", "Office_J", "Office_L", "Office_M", "Office_N" },
	shop = { "Shop_A", "Shop_B", "Shop_C", "Shop_D", "Shop_E", "Shop_F", "Shop_G", "Shop_H", "Shop_K" },
	row = { "Row_A", "Row_B", "Row_C", "Row_D", "Row_E", "Row_F", "Row_G", "Row_H" },
	villa = { "Villa_A", "Villa_B", "Villa_C", "Villa_D", "Villa_E", "Villa_F", "Villa_G", "Villa_H", "Villa_I", "Villa_J", "Villa_K",
		"Villa_L", "Villa_M", "Villa_N", "Villa_O", "Villa_P", "Villa_Q", "Villa_R", "Villa_S", "Villa_T", "Villa_U" },
	works = { "Works_A", "Works_B", "Works_C", "Works_E", "Works_F", "Works_H", "Works_K", "Works_L", "Works_M", "Works_N",
		"Works_O", "Works_P", "Works_Q", "Works_R", "Works_S", "Works_T" },
	far = { "Far_A", "Far_B", "Far_C", "Far_D", "Far_E", "Far_F", "Far_G", "Far_H", "Far_I", "Far_J", "Far_K", "Far_L", "Far_M", "FarWide_A", "FarWide_B" },
	container = { "Container_A", "Container_B" },
}
-- Roles that make a building's solid mass; awnings, canopies and roof overhangs (Trim, Accent,
-- Roof, Plant) stay outside its collider, so a car on the pavement drives under them.
local MASS = { Wall = true, Brick = true, Paint = true, Dark = true, Glass = true }

type Template = { Model: Model, Lo: Vector3, Hi: Vector3, MassLo: Vector3, MassHi: Vector3 }
local templates: { [string]: Template | false } = {}

-- A model and its extents in its own frame (pivot space): all parts, and the solid mass.
local function template(name: string): Template?
	local t = templates[name]
	if t == nil then
		local lib = ServerStorage:FindFirstChild("CityModels")
		local m = lib and lib:FindFirstChild(name)
		t = false
		if m and m:IsA("Model") then
			local big = Vector3.one * math.huge
			local lo, hi, mlo, mhi = big, -big, big, -big
			for _, p in m:GetDescendants() do
				if p:IsA("BasePart") then
					local mass = MASS[CityParts.Role(p.Name)]
					for _, s in { -1, 1 } do
						for _, u in { -1, 1 } do
							for _, v in { -1, 1 } do
								local c = m.WorldPivot:PointToObjectSpace(p.CFrame * (p.Size / 2 * Vector3.new(s, u, v)))
								lo, hi = lo:Min(c), hi:Max(c)
								if mass then
									mlo, mhi = mlo:Min(c), mhi:Max(c)
								end
							end
						end
					end
				end
			end
			if lo.X < hi.X then
				if mlo.X > mhi.X then -- no solid roles (a prop): the whole box
					mlo, mhi = lo, hi
				end
				t = { Model = m, Lo = lo, Hi = hi, MassLo = mlo, MassHi = mhi }
			end
		end
		templates[name] = t
	end
	return t or nil
end

-- Places model `name` so the middle of its front edge sits at `front`, facing `facing`
-- (flat, unit), coloured for `palette`. Adds one invisible box collider round its solid mass and
-- its minimap footprint. Returns the model and its width (along the street) and depth.
local function placeModel(name: string, palette: string, front: Vector3, facing: Vector3, parent: Instance?, r: Random?): (Model?, number, number)
	local t = template(name)
	if not t then
		return nil, 0, 0
	end
	local m = t.Model:Clone()
	local cf = CFrame.lookAt(front, front + facing) * CFrame.new(-(t.Lo.X + t.Hi.X) / 2, 0, -t.Lo.Z)
	m:PivotTo(cf)
	CityParts.Apply(m, palette, r or rng)
	m.ModelStreamingMode = Enum.ModelStreamingMode.Atomic -- streams in whole, never half a building
	local size = t.MassHi - t.MassLo
	local mid = (t.MassLo + t.MassHi) / 2
	local box = part(m, {
		Name = "Collider",
		Size = Vector3.new(size.X, t.Hi.Y, size.Z),
		CFrame = cf * CFrame.new(mid.X, t.Hi.Y / 2, mid.Z),
		Transparency = 1,
		CastShadow = false,
	})
	box.CanTouch = false
	m.Parent = parent or folders.Buildings
	local w, d = t.Hi.X - t.Lo.X, t.Hi.Z - t.Lo.Z
	local right = Vector3.new(-facing.Z, 0, facing.X)
	local centre = cf * Vector3.new((t.Lo.X + t.Hi.X) / 2, 0, (t.Lo.Z + t.Hi.Z) / 2)
	shape("Building", centre, math.abs(right.X) * w + math.abs(facing.X) * d, math.abs(right.Z) * w + math.abs(facing.Z) * d)
	return m, w, d
end

-- A prop model (no collider, no footprint): trees and palms, turned and sized at random.
local function placeProp(name: string, palette: string, pos: Vector3, scale: number, r: Random?): boolean
	local t = template(name)
	if not t then
		return false
	end
	local m = t.Model:Clone()
	local gen: Random = r or rng
	m:PivotTo(CFrame.new(pos) * CFrame.Angles(0, gen:NextNumber(0, 2 * math.pi), 0))
	m:ScaleTo(scale)
	CityParts.Apply(m, palette, gen)
	m.Parent = folders.Props
	return true
end

-- Fills the line a->b with models from `set`, fronts on the line, facing `facing`, `gap0..gap1`
-- apart, the row centred on the line. Returns the deepest model placed (0 if none fits).
-- keep(centre, width, depth) may veto a model (its ground centre, flat); r: the generator to use.
local function fillRow(a: Vector3, b: Vector3, facing: Vector3, set: { string }, palette: string, gap0: number, gap1: number,
	keep: ((Vector3, number, number) -> boolean)?, r: Random?): number
	local gen: Random = r or rng
	local len, dir = (b - a).Magnitude, (b - a).Unit
	local picks, used, misses, last = {}, 0, 0, nil
	while misses < 12 do
		local name = set[gen:NextInteger(1, #set)]
		local t = template(name)
		local gap = if #picks > 0 then gen:NextNumber(gap0, gap1) else 0
		if not t or name == last or used + gap + (t.Hi.X - t.Lo.X) > len then
			misses += 1
			continue
		end
		local w = t.Hi.X - t.Lo.X
		table.insert(picks, { name, used + gap + w / 2 })
		used += gap + w
		last, misses = name, 0
	end
	local depth, start = 0, (len - used) / 2
	for _, pick in picks do
		local front = a + dir * (start + pick[2])
		local t = template(pick[1]) :: Template
		local w, d = t.Hi.X - t.Lo.X, t.Hi.Z - t.Lo.Z
		if not keep or keep(front - facing * (d / 2), w, d) then
			placeModel(pick[1], palette, front, facing, nil, gen)
			depth = math.max(depth, d)
		end
	end
	return depth
end

local function tree(pos: Vector3, r: Random?)
	if placeProp("Tree", "nature", pos, (r or rng):NextNumber(0.85, 1.2), r) then
		return
	end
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

-- One anchor per district (Shared/Districts): the grid splits into Neon Market (north-west),
-- Old Town (south-west) and Downtown (east); the Hub block and the expressway loop override by
-- radius; Airport (north) and Coast (south) take everything past the ring on their side.
local ANCHORS: { Districts.Anchor } = {
	{ Id = "surge_hub", Position = blockCenter(HUB_BLOCK[1], HUB_BLOCK[2]), Radius = 150 },
	{ Id = "downtown", Position = Vector3.new(450, ROAD_Y, 0) },
	{ Id = "neon_market", Position = Vector3.new(-450, ROAD_Y, -350) },
	{ Id = "old_town", Position = Vector3.new(-450, ROAD_Y, 350) },
	{ Id = "expressway", Position = Vector3.new(2300, ROAD_Y, -700), Radius = 850 },
	{ Id = "airport", Position = Vector3.new(0, ROAD_Y, -2200) },
	{ Id = "coast", Position = Vector3.new(0, ROAD_Y, 2000) },
}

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
	-- a mast on the pavilion roof, tall enough to find the Hub from across the city
	local mast = c + Vector3.new(55, 32, -80)
	part(folders.Buildings, { Size = Vector3.new(4, 110, 4), CFrame = CFrame.new(mast + Vector3.new(0, 55, 0)), Color = C.graphite })
	local banner = part(folders.Buildings, { Size = Vector3.new(30, 10, 1), CFrame = CFrame.new(mast + Vector3.new(0, 92, 0)), Color = C.graphite })
	sign(banner, Enum.NormalId.Front, "SURGE RUSH", C.amber, C.graphite)
	sign(banner, Enum.NormalId.Back, "SURGE RUSH", C.amber, C.graphite)
	decor(part(folders.Buildings, { Size = Vector3.new(7, 5, 7), CFrame = CFrame.new(mast + Vector3.new(0, 110, 0)), Color = C.amber, Material = Enum.Material.Neon }))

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

-- A city block's buildings: rows facing all four streets, set back from the kerb; the north and
-- south rows run the full width, the east and west rows fit between them. The district (the same
-- rule as Shared/Districts) picks the models and their colours.
-- kerb to building front: clears street trees (5 in), lamp arms and riders walking off (TripService
-- KERB_OUT 4.5 + Riders.Leave 10)
local SETBACK = 16
-- Landmarks: the Bank on the north row of block 3_3 (across the avenue from the Hub); the Mall and
-- its plaza fill block 4_2. Old Town's canal runs east-west through the middle of row 4.
local BANK_BLOCK, MALL_BLOCK = "3_3", "4_2"
local CANAL_Z, CANAL_W, CANAL_X0, CANAL_X1 = -HALF + 4 * PITCH + PITCH / 2, 40, -1000, -40
local function inCanal(p: Vector3): boolean
	return math.abs(p.Z - CANAL_Z) < CANAL_W / 2 + 4 and p.X > CANAL_X0 - 4 and p.X < CANAL_X1 + 4
end

-- A row with an optional landmark centred on it, the rest filled from `set` on both sides.
local function fillSide(a: Vector3, b: Vector3, facing: Vector3, set: { string }, palette: string, gap0: number, gap1: number, landmark: string?): number
	local mid, dir = (a + b) / 2, (b - a).Unit
	local m, w, d = nil, 0, 0
	if landmark then
		m, w, d = placeModel(landmark, palette, mid, facing)
	end
	if not m then
		return fillRow(a, b, facing, set, palette, gap0, gap1)
	end
	local gap = (gap0 + gap1) / 2
	return math.max(d, fillRow(a, mid - dir * (w / 2 + gap), facing, set, palette, gap0, gap1),
		fillRow(mid + dir * (w / 2 + gap), b, facing, set, palette, gap0, gap1))
end

-- The Mall on the block's north half facing its plaza (south): paving, a fountain, benches, trees.
local function buildMallPlaza(c: Vector3)
	local h = BLOCK / 2 - SETBACK
	local t = template("Mall")
	local depth = if t then t.Hi.Z - t.Lo.Z else 0
	local mall = placeModel("Mall", "downtown", Vector3.new(c.X, WALK_Y, c.Z - h + depth), Vector3.new(0, 0, 1))
	if not mall then
		return false
	end
	local band = mall:FindFirstChild("Accent")
	if band and band:IsA("BasePart") then
		sign(band, Enum.NormalId.Front, "CENTRAL MALL", C.graphite, C.offwhite)
	end
	local z0, z1 = c.Z - h + depth + 2, c.Z + BLOCK / 2 - 12
	local pz = (z0 + z1) / 2
	decor(part(folders.Blocks, { Size = Vector3.new(BLOCK - 24, 0.2, z1 - z0), CFrame = CFrame.new(c.X, WALK_Y + 0.1, pz), Color = C.offwhite, Material = Enum.Material.Slate }))
	part(folders.Props, { Shape = Enum.PartType.Cylinder, Size = Vector3.new(2.4, 34, 34), CFrame = CFrame.new(c.X, WALK_Y + 1.2, pz) * CFrame.Angles(0, 0, math.pi / 2), Color = C.concrete, Material = Enum.Material.Concrete })
	decor(part(folders.Props, { Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.4, 30, 30), CFrame = CFrame.new(c.X, WALK_Y + 2.3, pz) * CFrame.Angles(0, 0, math.pi / 2), Color = Color3.fromHex("3F7FA8"), Material = Enum.Material.Glass, Transparency = 0.15 }))
	part(folders.Props, { Shape = Enum.PartType.Cylinder, Size = Vector3.new(7, 6, 6), CFrame = CFrame.new(c.X, WALK_Y + 3.5, pz) * CFrame.Angles(0, 0, math.pi / 2), Color = C.concrete, Material = Enum.Material.Concrete })
	for _, x in { -60, -30, 30, 60 } do
		part(folders.Props, { Size = Vector3.new(8, 1.4, 2.4), CFrame = CFrame.new(c.X + x, WALK_Y + 0.7, pz + 26), Color = C.trunk })
		tree(Vector3.new(c.X + x, WALK_Y, pz - 26))
	end
	return true
end

-- ── Clear ground, pavements, parking (used by the courtyards, the belt and the countryside) ──
-- Is the flat box (centre cx, cz, half sizes hx, hz, plus margin) on a road, a building, water or
-- ground kept clear?
local function blocked(cx: number, cz: number, hx: number, hz: number, margin: number): boolean
	hx, hz = hx + margin, hz + margin
	for i = math.floor((cx - hx) / CELL), math.floor((cx + hx) / CELL) do
		for j = math.floor((cz - hz) / CELL), math.floor((cz + hz) / CELL) do
			local list = taken[cellKey(i, j)]
			if list then
				for _, r in list do
					if cx + hx > r[1] and cx - hx < r[2] and cz + hz > r[3] and cz - hz < r[4] then
						return true
					end
				end
			end
		end
	end
	for _, seg in roadSegs do
		local a, b, w = seg[1], seg[2], seg[3]
		if math.max(a.X, b.X) + w < cx - hx or math.min(a.X, b.X) - w > cx + hx or math.max(a.Z, b.Z) + w < cz - hz or math.min(a.Z, b.Z) - w > cz + hz then
			continue
		end
		local n = math.max(1, math.ceil((b - a).Magnitude / 4))
		for k = 0, n do
			local p = a:Lerp(b, k / n)
			local dx, dz = math.max(math.abs(p.X - cx) - hx, 0), math.max(math.abs(p.Z - cz) - hz, 0)
			if dx * dx + dz * dz < w * w then
				return true
			end
		end
	end
	return false
end

local function keepClear(x0: number, x1: number, z0: number, z1: number)
	takeRect(math.min(x0, x1), math.max(x0, x1), math.min(z0, z1), math.max(z0, z1))
end

-- Flat slab along the line a->b reaching `width` studs towards `out`, top at `top`. Axis-aligned
-- lines only (the belt): it also keeps its ground clear.
local function strip(a: Vector3, b: Vector3, out: Vector3, width: number, top: number, color: Color3, material: Enum.Material): BasePart
	local mid = (a + b) / 2 + out * (width / 2)
	local len = (b - a).Magnitude
	local p = part(folders.Blocks, {
		Size = Vector3.new(width, 1.2, len),
		CFrame = CFrame.lookAt(Vector3.new(mid.X, top - 0.6, mid.Z), Vector3.new(mid.X + (b - a).Unit.X, top - 0.6, mid.Z + (b - a).Unit.Z)),
		Color = color,
		Material = material,
	})
	local far = (a + b) / 2 + out * width
	keepClear(math.min(a.X, b.X, far.X), math.max(a.X, b.X, far.X), math.min(a.Z, b.Z, far.Z), math.max(a.Z, b.Z, far.Z))
	return p
end

local PAVE = 14 -- pavement width along the belt's roads

local function pavement(a: Vector3, b: Vector3, out: Vector3)
	strip(a, b, out, PAVE, WALK_Y, C.sidewalk, Enum.Material.Concrete)
end

-- A parked traffic body (ReplicatedStorage.Bodies, the box car if they did not load), anchored.
local function parkedCar(pos: Vector3, facing: Vector3, r: Random)
	local bodies = TrafficConfig.Bodies
	local m = BoxCar.Build("Parked", TrafficConfig.Colors[r:NextInteger(1, #TrafficConfig.Colors)], false, bodies[r:NextInteger(1, #bodies)])
	for _, d in m:GetDescendants() do
		if d:IsA("BasePart") then
			d.Anchored = true
		end
	end
	m:PivotTo(CFrame.lookAt(pos, pos + facing))
	m.ModelStreamingMode = Enum.ModelStreamingMode.Atomic
	m.Parent = folders.Props
end

-- A double row of parking bays across the line centre +- along * length/2 (bays 10 wide, 18 deep,
-- an aisle of 24 between the rows), top at `top`, with `cars` parked cars.
local function parkingStrip(centre: Vector3, along: Vector3, length: number, top: number, cars: number, r: Random)
	local across = Vector3.new(-along.Z, 0, along.X)
	local base = Vector3.new(centre.X, top, centre.Z)
	local ends, sides = along * (length / 2 + 3), across * 33
	keepClear(centre.X - math.abs(ends.X) - math.abs(sides.X), centre.X + math.abs(ends.X) + math.abs(sides.X),
		centre.Z - math.abs(ends.Z) - math.abs(sides.Z), centre.Z + math.abs(ends.Z) + math.abs(sides.Z))
	part(folders.Blocks, {
		Size = Vector3.new(length + 6, 0.4, 66),
		CFrame = CFrame.lookAt(base - Vector3.new(0, 0.2, 0), base - Vector3.new(0, 0.2, 0) + across),
		Color = C.asphalt,
		Material = Enum.Material.Asphalt,
	})
	local bays = math.floor(length / 10)
	local first = -bays * 5
	for k = 0, bays do
		for _, side in { -1, 1 } do
			local p = base + along * (first + k * 10) + across * side * 21
			decor(part(folders.Markings, { Size = Vector3.new(0.35, 0.06, 18), CFrame = CFrame.lookAt(p + Vector3.new(0, 0.03, 0), p + Vector3.new(0, 0.03, 0) + across), Color = C.lane }))
		end
	end
	local taken = {}
	for _ = 1, cars do
		local k, side = r:NextInteger(0, bays - 1), if r:NextNumber() < 0.5 then -1 else 1
		if not taken[k * side] then
			taken[k * side] = true
			parkedCar(base + along * (first + k * 10 + 5) + across * side * 21, -across * side, r)
		end
	end
end

-- Inside of a city block between its building rows: a garden in Old Town, a car park elsewhere.
local function courtyard(c: Vector3, x0: number, x1: number, z0: number, z1: number, district: string)
	local w, d = x1 - x0, z1 - z0
	if w < 50 or d < 50 then
		return
	end
	local mid = Vector3.new(c.X + (x0 + x1) / 2, WALK_Y, c.Z + (z0 + z1) / 2)
	decor(part(folders.Blocks, { Size = Vector3.new(w, 0.2, d), CFrame = CFrame.new(mid + Vector3.new(0, 0.1, 0)), Color = C.green, Material = Enum.Material.Grass }))
	if district ~= "old_town" and d >= 76 then
		local along = if w >= d then Vector3.new(1, 0, 0) else Vector3.new(0, 0, 1)
		parkingStrip(mid + Vector3.new(0, 0.2, 0), along, math.min(math.max(w, d) - 20, 150), WALK_Y + 0.25, rng2:NextInteger(1, 2), rng2)
		return
	end
	for _ = 1, math.clamp(math.floor(w * d / 2600), 2, 9) do
		tree(mid + Vector3.new(rng2:NextNumber(-w / 2 + 8, w / 2 - 8), 0.2, rng2:NextNumber(-d / 2 + 8, d / 2 - 8)), rng2)
	end
end

local function fillBlock(c: Vector3, key: string)
	if key == MALL_BLOCK and buildMallPlaza(c) then
		return
	end
	local district = Districts.At(c, ANCHORS)
	local set, gap0, gap1
	if district == "neon_market" then
		set, gap0, gap1 = SETS.shop, 0.5, 3
	elseif district == "old_town" then
		set, gap0, gap1 = SETS.row, 0.3, 0.3 -- terraces: wall to wall
	elseif math.max(math.abs(c.X), math.abs(c.Z)) < PITCH * 2 then
		set, gap0, gap1 = SETS.tower, 8, 16 -- the downtown core
	else
		set, gap0, gap1 = SETS.office, 4, 10
	end
	local h = BLOCK / 2 - SETBACK
	local function at(x: number, z: number): Vector3
		return Vector3.new(c.X + x, WALK_Y, c.Z + z)
	end
	local dN = fillSide(at(-h, -h), at(h, -h), Vector3.new(0, 0, -1), set, district, gap0, gap1, if key == BANK_BLOCK then "Bank" else nil)
	if key == BANK_BLOCK then
		for _, m in folders.Buildings:GetChildren() do
			local band = m.Name == "Bank" and m:FindFirstChild("Accent")
			if band and band:IsA("BasePart") and not band:FindFirstChildWhichIsA("SurfaceGui") then
				sign(band, Enum.NormalId.Front, "SURGE CITY BANK", C.graphite, C.offwhite)
			end
		end
	end
	local dS = fillRow(at(-h, h), at(h, h), Vector3.new(0, 0, 1), set, district, gap0, gap1)
	local z0, z1 = -h + dN + 4, h - dS - 4
	local spans = { { z0, z1 } }
	if inCanal(c) then -- the canal cuts the east and west rows in two
		local cz = CANAL_Z - c.Z
		spans = { { z0, cz - CANAL_W / 2 - 4 }, { cz + CANAL_W / 2 + 4, z1 } }
	end
	local dE, dW = 0, 0
	for _, sp in spans do
		if sp[2] - sp[1] > 20 then
			dE = math.max(dE, fillRow(at(h, sp[1]), at(h, sp[2]), Vector3.new(1, 0, 0), set, district, gap0, gap1))
			dW = math.max(dW, fillRow(at(-h, sp[1]), at(-h, sp[2]), Vector3.new(-1, 0, 0), set, district, gap0, gap1))
		end
	end
	if not inCanal(c) then
		courtyard(c, -h + dW + 6, h - dE - 6, -h + dN + 6, h - dS - 6, district)
	end
end

-- Zebra crossing across a grid road at `pos`; `d` runs along the road.
local function zebra(pos: Vector3, d: Vector3)
	local across = Vector3.new(-d.Z, 0, d.X)
	for k = -4, 4 do
		local p = pos + across * (k * 5.6) + Vector3.new(0, 0.07, 0)
		decor(part(folders.Markings, { Size = Vector3.new(2.6, 0.06, 6), CFrame = CFrame.lookAt(p, p + d), Color = C.lane, CastShadow = false }))
	end
end

-- Traffic light for cars arriving at junction `c` along the arm `d` (pointing away from `c`):
-- a post on the near-right corner, its head hanging over the lanes, facing the oncoming cars.
local function signalHead(c: Vector3, d: Vector3)
	local heading = -d
	local right = Vector3.new(-heading.Z, 0, heading.X)
	local base = c + d * (GRID_ROAD / 2 + 3) + right * (GRID_ROAD / 2 + 3)
	base = Vector3.new(base.X, 0, base.Z)
	local head = Instance.new("Model")
	head.Name = "Signal"
	head:SetAttribute("Axis", if math.abs(d.Z) > 0.5 then "NS" else "EW")
	local face = CFrame.lookAt(base, base + d) -- looks back along the arm, at the cars coming in
	-- face's RightVector points from the corner back over the road
	part(head, { Size = Vector3.new(0.8, 16, 0.8), CFrame = face * CFrame.new(0, 8, 0), Color = C.graphite })
	part(head, { Size = Vector3.new(11, 0.5, 0.5), CFrame = face * CFrame.new(5.5, 15.6, 0), Color = C.graphite })
	local box = face * CFrame.new(9, 13.4, 0)
	part(head, { Size = Vector3.new(1.8, 5, 1.4), CFrame = box, Color = C.graphite })
	for k, name in { "Red", "Amber", "Green" } do
		decor(part(head, { Name = name, Size = Vector3.new(1.1, 1.1, 0.3), CFrame = box * CFrame.new(0, 3 - k * 1.5, -0.75), Color = Color3.fromRGB(34, 36, 40), CastShadow = false }))
	end
	head.ModelStreamingMode = Enum.ModelStreamingMode.Atomic
	CollectionService:AddTag(head, "SR_Signal")
	head.Parent = folders.Props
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
	-- crossings and traffic lights (SignalController lights them; Shared/Signals times them)
	local connectorArm = { ["3_0"] = Vector3.new(0, 0, -1), [GRID_N .. "_3"] = Vector3.new(1, 0, 0), ["3_" .. GRID_N] = Vector3.new(0, 0, 1), ["0_3"] = Vector3.new(-1, 0, 0) }
	for i = 0, GRID_N do
		for j = 0, GRID_N do
			local arms = {}
			if j > 0 then table.insert(arms, Vector3.new(0, 0, -1)) end
			if j < GRID_N then table.insert(arms, Vector3.new(0, 0, 1)) end
			if i > 0 then table.insert(arms, Vector3.new(-1, 0, 0)) end
			if i < GRID_N then table.insert(arms, Vector3.new(1, 0, 0)) end
			table.insert(arms, connectorArm[i .. "_" .. j])
			local c = gridPos(i, j)
			for _, d in arms do
				zebra(c + d * (GRID_ROAD / 2 + 5), d)
				if #arms >= 3 then
					signalHead(c, d)
				end
			end
		end
	end
	-- blocks: sidewalk slabs, buildings, trees
	for bi = 0, GRID_N - 1 do
		for bj = 0, GRID_N - 1 do
			local c = blockCenter(bi, bj)
			-- the canal splits its blocks' pavement in two
			local cuts = if inCanal(c) then { { -BLOCK / 2, CANAL_Z - c.Z - CANAL_W / 2 }, { CANAL_Z - c.Z + CANAL_W / 2, BLOCK / 2 } } else { { -BLOCK / 2, BLOCK / 2 } }
			for _, cut in cuts do
				part(folders.Blocks, {
					Size = Vector3.new(BLOCK, 1.2, cut[2] - cut[1]),
					CFrame = CFrame.new(c + Vector3.new(0, -0.6, (cut[1] + cut[2]) / 2)),
					Color = C.sidewalk,
					Material = Enum.Material.Concrete,
				})
			end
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
			elseif template(SETS.row[1]) then
				fillBlock(c, bi .. "_" .. bj)
			else -- greybox: the city models did not load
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
			end
			if not (bi == HUB_BLOCK[1] and bj == HUB_BLOCK[2]) and not PARK_BLOCKS[bi .. "_" .. bj] then
				for k = -2, 2 do -- street trees
					local o = k * 48
					for _, p in { Vector3.new(o, 0, -BLOCK / 2 + 5), Vector3.new(o, 0, BLOCK / 2 - 5), Vector3.new(-BLOCK / 2 + 5, 0, o), Vector3.new(BLOCK / 2 - 5, 0, o) } do
						if not inCanal(c + p) then
							tree(c + p)
						end
					end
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
-- Along the coast road (node ids west to east): villas on the land side facing the road, palms
-- on the beach side, and the pier with a ramp up from the road.
local PIER_X = 420
local function buildCoastside(ids: { string })
	local roadHalf = 2 * LANE -- the coast road is 2 lanes each way
	local pierRoadZ
	for i = 1, #ids - 1 do
		local a, b = graphNodes[ids[i]].Pos, graphNodes[ids[i + 1]].Pos
		local dir = Vector3.new(b.X - a.X, 0, b.Z - a.Z).Unit
		if (a.X - PIER_X) * (b.X - PIER_X) <= 0 and a.X ~= b.X then
			pierRoadZ = a.Z + (b.Z - a.Z) * (PIER_X - a.X) / (b.X - a.X)
		end
		if math.abs(dir.X) < 0.8 then
			continue -- the bends down from the ring: no room between them and the ring road
		end
		local land = Vector3.new(dir.Z, 0, -dir.X)
		if land.Z > 0 then
			land = -land
		end
		local mid = Vector3.new((a.X + b.X) / 2, 0, (a.Z + b.Z) / 2)
		if math.abs(mid.X) > 90 then -- clear of the link road up to the ring at x = 0
			-- inset 15 at each end: on the inside of a bend the next segment's row turns towards this one
			local off = land * (roadHalf + 18)
			local from, to = Vector3.new(a.X, 0, a.Z) + off + dir * 15, Vector3.new(b.X, 0, b.Z) + off - dir * 15
			fillRow(from, to, -land, SETS.villa, "coast", 14, 30)
			local lampAt = a:Lerp(b, 0.5) + land * (roadHalf + 3)
			streetLamp(Vector3.new(lampAt.X, 0, lampAt.Z), -land)
		end
		for _, t in { 0.2, 0.6 } do
			local p = a:Lerp(b, t) - land * (roadHalf + 12)
			if math.abs(p.X - PIER_X) > 30 then
				placeProp("Palm", "nature", Vector3.new(p.X, 0, p.Z), rng:NextNumber(0.9, 1.15))
			end
		end
	end
	local pier = template("Pier")
	if not (pier and pierRoadZ) then
		return
	end
	-- the pier's land end on the beach, deck (top 6) running out to sea (+Z)
	local landEnd = Vector3.new(PIER_X, 0, SEA_Z - 60)
	local m = pier.Model:Clone()
	local seaward = if pier.Lo.Z + pier.Hi.Z > 0 then 0 else math.pi -- deck must run to +Z
	m:PivotTo(CFrame.new(landEnd) * CFrame.Angles(0, seaward, 0))
	CityParts.Apply(m, "coast", rng)
	m.ModelStreamingMode = Enum.ModelStreamingMode.Atomic
	m.Parent = folders.Props
	local box, size = m:GetBoundingBox()
	local deckTop, width, length = 6, size.X, size.Z
	local centre = Vector3.new(box.Position.X, 0, box.Position.Z)
	-- the mesh has no collision: an invisible deck and two railings to drive on and stay on
	part(m, { Name = "Deck", Size = Vector3.new(width, 1.2, length), CFrame = CFrame.new(centre + Vector3.new(0, deckTop - 0.6, 0)), Transparency = 1 })
	for _, s in { -1, 1 } do
		part(m, {
			Name = "Rail",
			Size = Vector3.new(1, 4, length),
			CFrame = CFrame.new(centre + Vector3.new(s * (width / 2 - 0.5), deckTop + 2, 0)),
			Transparency = 1,
		})
	end
	slab(folders.Roads, Vector3.new(PIER_X, ROAD_Y, pierRoadZ + roadHalf - 1), Vector3.new(PIER_X, deckTop, landEnd.Z), width, 1.2, C.concrete, 0, Enum.Material.Concrete)
	shape("Building", centre, width, length)
end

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
	buildCoastside(ids)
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

-- Airport north of the ring: a road up from r_N to a kerb loop in front of the terminal, the
-- control tower, hangars and works on the apron, and the runway beyond.
local function buildAirport()
	local nodes = {
		a_1 = Vector3.new(0, ROAD_Y, -1880),
		a_SW = Vector3.new(-260, ROAD_Y, -1880),
		a_SE = Vector3.new(260, ROAD_Y, -1880),
		a_NW = Vector3.new(-260, ROAD_Y, -2120),
		a_NE = Vector3.new(260, ROAD_Y, -2120),
	}
	for id, pos in nodes do
		addNode(id, pos, GRID_ROAD)
		junction(pos, GRID_ROAD)
	end
	for _, pair in { { "r_N", "a_1" }, { "a_1", "a_SW" }, { "a_1", "a_SE" }, { "a_SW", "a_NW" }, { "a_SE", "a_NE" }, { "a_NW", "a_NE" } } do
		local a, b = graphNodes[pair[1]].Pos, graphNodes[pair[2]].Pos
		local dir = (b - a).Unit
		road(a + dir * half(pair[1]), b - dir * half(pair[2]), 2)
		link(pair[1], pair[2])
	end
	local kerb = -2120 - GRID_ROAD / 2 -- north edge of the kerb road
	keepClear(-210, 210, kerb - 150, kerb)
	keepClear(-850, 850, -2590, -2290)
	keepClear(-400, 1800, -2720, -2600)
	-- forecourt pavement and the airside apron (top at road height: drivable)
	part(folders.Blocks, { Size = Vector3.new(420, 1.2, 150), CFrame = CFrame.new(0, WALK_Y - 0.6, kerb - 75), Color = C.sidewalk, Material = Enum.Material.Concrete })
	part(folders.Blocks, { Size = Vector3.new(1700, 1, 300), CFrame = CFrame.new(0, ROAD_Y - 0.5, -2440), Color = C.concreteDark, Material = Enum.Material.Concrete })
	-- runway with centreline dashes and threshold bars
	part(folders.Roads, { Size = Vector3.new(2200, 1, 120), CFrame = CFrame.new(700, ROAD_Y - 0.5, -2660), Color = C.asphalt, Material = Enum.Material.Asphalt })
	for x = -300, 1700, 80 do
		decor(part(folders.Markings, { Size = Vector3.new(40, 0.06, 2), CFrame = CFrame.new(x, ROAD_Y + 0.03, -2660), Color = C.lane }))
	end
	for _, x in { -380, 1780 } do
		for z = -2710, -2610, 10 do
			decor(part(folders.Markings, { Size = Vector3.new(30, 0.06, 4), CFrame = CFrame.new(x, ROAD_Y + 0.03, z), Color = C.lane }))
		end
	end
	local terminal = placeModel("Terminal", "airport", Vector3.new(0, WALK_Y, kerb - 2), Vector3.new(0, 0, 1))
	if terminal then
		local band = terminal:FindFirstChild("Accent")
		if band and band:IsA("BasePart") then
			sign(band, Enum.NormalId.Front, "SURGE CITY AIRPORT", C.graphite, C.yellow)
		end
	end
	-- on the grass (y 0): the tower by the kerb; hangars and works backing onto the apron's south
	-- edge, doors to the runway
	placeModel("ControlTower", "airport", Vector3.new(330, 0, kerb - 10), Vector3.new(0, 0, 1))
	local apronSouth = -2290
	placeModel("Hangar_I", "airport", Vector3.new(-480, 0, apronSouth), Vector3.new(0, 0, -1))
	placeModel("Hangar_J", "airport", Vector3.new(-595, 0, apronSouth), Vector3.new(0, 0, -1))
	fillRow(Vector3.new(420, 0, apronSouth), Vector3.new(840, 0, apronSouth), Vector3.new(0, 0, -1), SETS.works, "airport", 10, 16)
	-- airliners at their stands behind the terminal, noses to it
	for _, x in { -110, 110 } do
		placeModel("Airliner", "airport", Vector3.new(x, ROAD_Y, apronSouth - 12), Vector3.new(0, 0, 1))
	end
end

-- Old Town's canal (CANAL_*): water in a channel with quay walls and railings, bridges where the
-- avenues cross it (the road slabs already span it; this adds a deck, pavements and parapets).
local function buildCanal()
	local len, mid = CANAL_X1 - CANAL_X0, (CANAL_X0 + CANAL_X1) / 2
	local terrain = Workspace.Terrain
	terrain:FillBlock(CFrame.new(mid, -6, CANAL_Z), Vector3.new(len, 12, CANAL_W), Enum.Material.Air)
	terrain:FillBlock(CFrame.new(mid, -7.5, CANAL_Z), Vector3.new(len, 9, CANAL_W), Enum.Material.Water)
	shape("Water", Vector3.new(mid, 0, CANAL_Z), len, CANAL_W)
	local function wall(x0: number, x1: number, z: number, sz: number, top: number)
		part(folders.Blocks, { Size = Vector3.new(x1 - x0, 12 + top, sz), CFrame = CFrame.new((x0 + x1) / 2, (top - 12) / 2, z), Color = C.concrete, Material = Enum.Material.Concrete })
	end
	local function rail(x0: number, x1: number, z: number, sz: number)
		part(folders.Props, { Size = Vector3.new(x1 - x0, 2.6, sz), CFrame = CFrame.new((x0 + x1) / 2, WALK_Y + 1.3, z), Color = C.graphite })
	end
	-- the block pavement east of the canal's closed end (blocks are cut for the canal's full width)
	local eastEdge = -HALF + (math.floor((CANAL_X1 + HALF) / PITCH) * PITCH) + PITCH / 2 + BLOCK / 2
	part(folders.Blocks, { Size = Vector3.new(eastEdge - CANAL_X1, 1.2, CANAL_W), CFrame = CFrame.new((CANAL_X1 + eastEdge) / 2, WALK_Y - 0.6, CANAL_Z), Color = C.sidewalk, Material = Enum.Material.Concrete })
	for _, x in { CANAL_X0 - 1, CANAL_X1 + 1 } do -- end walls and their railings
		wall(x - 1, x + 1, CANAL_Z, CANAL_W + 4, WALK_Y)
		rail(x - 0.25, x + 0.25, CANAL_Z, CANAL_W + 4)
	end
	local avenues = {}
	for i = 0, GRID_N do
		local x = gridPos(i, 0).X
		if x > CANAL_X0 and x < CANAL_X1 then
			table.insert(avenues, x)
		end
	end
	-- quay walls stop at the road (it runs over the bridge deck), railings stop at the bridge parapets
	local wallCuts, railCuts = { CANAL_X0 }, { CANAL_X0 }
	for _, x in avenues do
		table.insert(wallCuts, x - GRID_ROAD / 2)
		table.insert(wallCuts, x + GRID_ROAD / 2)
		table.insert(railCuts, x - GRID_ROAD / 2 - 9)
		table.insert(railCuts, x + GRID_ROAD / 2 + 9)
	end
	table.insert(wallCuts, CANAL_X1)
	table.insert(railCuts, CANAL_X1)
	for _, s in { -1, 1 } do
		local z = CANAL_Z + s * (CANAL_W / 2 + 1)
		for k = 1, #wallCuts - 1, 2 do
			wall(wallCuts[k], wallCuts[k + 1], z, 2, WALK_Y)
		end
		for k = 1, #railCuts - 1, 2 do
			rail(railCuts[k], railCuts[k + 1], CANAL_Z + s * (CANAL_W / 2 + 0.5), 0.5)
		end
	end
	for _, x in avenues do -- bridges: a deck under the road, pavement and a parapet each side
		part(folders.Blocks, { Size = Vector3.new(GRID_ROAD + 20, 2, CANAL_W + 4), CFrame = CFrame.new(x, -1.2, CANAL_Z), Color = C.concreteDark, Material = Enum.Material.Concrete })
		for _, s in { -1, 1 } do
			part(folders.Blocks, { Size = Vector3.new(9, 1.2, CANAL_W), CFrame = CFrame.new(x + s * (GRID_ROAD / 2 + 4.5), WALK_Y - 0.6, CANAL_Z), Color = C.sidewalk, Material = Enum.Material.Concrete })
			part(folders.Props, { Size = Vector3.new(1, 3, CANAL_W + 4), CFrame = CFrame.new(x + s * (GRID_ROAD / 2 + 9.5), WALK_Y + 1.5, CANAL_Z), Color = C.concrete, Material = Enum.Material.Concrete })
		end
	end
end

-- Downtown skytrain: a viaduct over the avenue at x = SKY_X on portal frames (columns on the
-- pavements, clear of the lamps), one station with platforms and a canopy, a parked train.
local SKY_X, DECK_TOP = -HALF + 5 * PITCH, 37
local function buildSkytrain()
	local z0, z1 = -HALF + 40, HALF - 40
	local len, zm = z1 - z0, (z0 + z1) / 2
	local reach = GRID_ROAD / 2 + 9
	for j = 0, GRID_N - 1 do
		local zc = -HALF + j * PITCH + PITCH / 2
		for _, o in { -72, -24, 24, 72 } do
			for _, s in { -1, 1 } do
				part(folders.Props, { Size = Vector3.new(3, DECK_TOP - 3 - WALK_Y, 3), CFrame = CFrame.new(SKY_X + s * reach, (WALK_Y + DECK_TOP - 3) / 2, zc + o), Color = C.concreteDark, Material = Enum.Material.Concrete })
			end
			part(folders.Props, { Size = Vector3.new(reach * 2 + 3, 3, 4), CFrame = CFrame.new(SKY_X, DECK_TOP - 4.5, zc + o), Color = C.concreteDark, Material = Enum.Material.Concrete })
		end
	end
	part(folders.Props, { Size = Vector3.new(26, 3, len), CFrame = CFrame.new(SKY_X, DECK_TOP - 1.5, zm), Color = C.concrete, Material = Enum.Material.Concrete })
	-- the station over block row 2; the deck's parapets break for its platforms
	local sz0, sz1 = -HALF + 2 * PITCH + 40, -HALF + 3 * PITCH - 40
	local sm, sl = (sz0 + sz1) / 2, sz1 - sz0
	for _, s in { -1, 1 } do
		for _, span in { { z0, sz0 }, { sz1, z1 } } do
			part(folders.Props, { Size = Vector3.new(1, 2.5, span[2] - span[1]), CFrame = CFrame.new(SKY_X + s * 12.5, DECK_TOP + 1.25, (span[1] + span[2]) / 2), Color = C.concrete, Material = Enum.Material.Concrete })
		end
		for _, r in { -2.4, 2.4 } do
			decor(part(folders.Props, { Size = Vector3.new(0.4, 0.4, len), CFrame = CFrame.new(SKY_X + s * 5.5 + r, DECK_TOP + 0.2, zm), Color = C.graphite, Material = Enum.Material.Metal }))
		end
		part(folders.Props, { Size = Vector3.new(12, 1.5, sl), CFrame = CFrame.new(SKY_X + s * 19, DECK_TOP + 0.75, sm), Color = C.sidewalk, Material = Enum.Material.Concrete })
		part(folders.Props, { Size = Vector3.new(12, 3, sl), CFrame = CFrame.new(SKY_X + s * 19, DECK_TOP - 1.5, sm), Color = C.concreteDark, Material = Enum.Material.Concrete })
		decor(part(folders.Props, { Size = Vector3.new(0.6, 0.06, sl), CFrame = CFrame.new(SKY_X + s * 13.4, DECK_TOP + 1.53, sm), Color = C.yellow }))
		part(folders.Props, { Size = Vector3.new(1, 3.5, sl), CFrame = CFrame.new(SKY_X + s * 25.5, DECK_TOP + 3.25, sm), Color = C.graphite }) -- back railing
		for z = sz0 + 10, sz1 - 9, 30 do
			part(folders.Props, { Size = Vector3.new(0.8, 11, 0.8), CFrame = CFrame.new(SKY_X + s * 24, DECK_TOP + 7, z), Color = C.graphite })
		end
	end
	for _, z in { z0, z1 } do -- buffer stops
		part(folders.Props, { Size = Vector3.new(24, 3, 2), CFrame = CFrame.new(SKY_X, DECK_TOP + 1.5, z), Color = C.yellow })
	end
	part(folders.Props, { Size = Vector3.new(54, 1, sl + 4), CFrame = CFrame.new(SKY_X, DECK_TOP + 13, sm), Color = C.graphite })
	local fascia = part(folders.Props, { Size = Vector3.new(30, 3, 0.6), CFrame = CFrame.new(SKY_X, DECK_TOP + 11, sz0 - 2.3), Color = C.graphite })
	sign(fascia, Enum.NormalId.Front, "SKYTRAIN · HUB", C.offwhite, C.graphite)
	nightGlow(decor(part(folders.Props, { Size = Vector3.new(50, 0.2, sl), CFrame = CFrame.new(SKY_X, DECK_TOP + 12.4, sm), Color = C.graphite })), C.lampGlow)
	local t = template("Skytrain")
	if t then
		local m = t.Model:Clone()
		m:PivotTo(CFrame.new(SKY_X + 5.5, DECK_TOP + 0.4, sm))
		CityParts.Apply(m, "airport", rng)
		m.ModelStreamingMode = Enum.ModelStreamingMode.Atomic
		m.Parent = folders.Props
	end
end

-- ── The belt: the band between the grid's perimeter avenue and the ring road ──
-- Each side in its own frame: P(u, v) = along * u + out * v, v the distance from the centre, the
-- connector at u = 0; halves h = -1 / +1 either side of it. The N and S sides also take the corners.
local GRID_EDGE = HALF + GRID_ROAD / 2 -- 916: the perimeter avenue's outer kerb
local RING_IN = RING - RING_ROAD / 2 -- 1458: the ring road's inner kerb
local CONN = GRID_ROAD / 2 -- the connectors' half width
local SIDES = {
	N = { out = Vector3.new(0, 0, -1), along = Vector3.new(1, 0, 0), rb = false },
	S = { out = Vector3.new(0, 0, 1), along = Vector3.new(1, 0, 0), rb = true },
	E = { out = Vector3.new(1, 0, 0), along = Vector3.new(0, 0, 1), rb = true },
	W = { out = Vector3.new(-1, 0, 0), along = Vector3.new(0, 0, 1), rb = true },
}
local BELT_ROWS = {
	shop = { set = SETS.shop, palette = "neon_market", gap0 = 0.5, gap1 = 3, urban = true },
	office = { set = SETS.office, palette = "downtown", gap0 = 4, gap1 = 10, urban = true },
	row = { set = SETS.row, palette = "old_town", gap0 = 0.3, gap1 = 0.3, urban = true },
	works = { set = SETS.works, palette = "industry", gap0 = 10, gap1 = 18, urban = true },
	villa = { set = SETS.villa, palette = "suburbs", gap0 = 10, gap1 = 22, urban = false },
}
-- What each half holds: the rows facing the grid, the ring and the connector, and its middle.
-- Next to the grid each half carries on the district beside it; works face the ring road.
local BELT = {
	N_m = { grid = "shop", ring = "works", conn = "works", mid = "yard", trees = -0.15 },
	N_p = { grid = "office", ring = "works", conn = "office", mid = "solar", trees = -0.15 },
	E_m = { grid = "office", ring = "works", conn = "office", mid = "lot", trees = -0.1 },
	E_p = { grid = "office", ring = "villa", conn = "villa", mid = "park", trees = 0.15 },
	S_p = { grid = "villa", ring = "villa", conn = "villa", mid = "pitch", trees = 0.1 },
	S_m = { grid = "row", ring = "villa", conn = "villa", mid = "forest", trees = 0.3 },
	W_p = { grid = "row", ring = "villa", conn = "villa", mid = "tower", trees = 0.25 },
	W_m = { grid = "shop", ring = "works", conn = "shop", mid = "lot", trees = -0.1 },
}

-- A row of `style` buildings along the kerb line a->b (flat), fronts set back from it, facing
-- the road (`facing`); a model that would hit anything already there is left out. Urban rows
-- stand on a paved forecourt (top WALK_Y) from the pavement back past their deepest model.
-- Returns that depth.
local function beltRow(a: Vector3, b: Vector3, facing: Vector3, style: string): number
	local s = BELT_ROWS[style]
	local setback = if s.urban then 18 else 26
	local land, lift = -facing, Vector3.new(0, if s.urban then WALK_Y else 0, 0)
	local acrossX = math.abs(facing.Z) > 0.5 -- the row runs along X
	local depth = fillRow(a + land * setback + lift, b + land * setback + lift, facing, s.set, s.palette, s.gap0, s.gap1, function(c, w, d)
		return not blocked(c.X, c.Z, if acrossX then w / 2 else d / 2, if acrossX then d / 2 else w / 2, -0.5)
	end, rng2)
	if s.urban and depth > 0 then
		strip(a + land * PAVE, b + land * PAVE, land, setback - PAVE + depth + 4, WALK_Y, C.sidewalk, Enum.Material.Concrete)
	end
	return depth
end

-- Street trees along a pavement (kerb line a->b, land side `out`), with a lamp every third
-- place if `lamps`.
local dressGaps: { { number } } = {} -- { x0, x1, z0, z1 }: driveways and forecourt entries, no trees or lamps
local function dressPavement(a: Vector3, b: Vector3, out: Vector3, lamps: boolean)
	local len, dir = (b - a).Magnitude, (b - a).Unit
	for k = 0, math.floor((len - 20) / 48) do
		local p = a + dir * (10 + k * 48) + Vector3.new(0, WALK_Y, 0)
		local inGap = false
		for _, g in dressGaps do
			inGap = inGap or (p.X > g[1] and p.X < g[2] and p.Z > g[3] and p.Z < g[4])
		end
		if inGap then
			continue
		elseif lamps and k % 3 == 1 then
			streetLamp(p + out * 3, -out)
		else
			tree(p + out * 5, rng2)
		end
	end
end

-- Trees on open ground in [x0, x1] x [z0, z1], `spacing` apart and jittered, where the noise
-- clears -bias: clumps and clearings rather than an even carpet.
local function scatter(x0: number, x1: number, z0: number, z1: number, spacing: number, bias: number)
	for x = x0, x1, spacing do
		for z = z0, z1, spacing do
			local px, pz = x + rng2:NextNumber(-0.5, 0.5) * spacing, z + rng2:NextNumber(-0.5, 0.5) * spacing
			if math.noise(px / 240, pz / 240, 0.37) + bias > 0 and not blocked(px, pz, 3, 3, 4) then
				tree(Vector3.new(px, 0, pz), rng2)
			end
		end
	end
end

-- A petrol station behind the pavement at `kerb` (the middle of its frontage), `land` pointing
-- away from the road: forecourt, a canopy over two pump islands, the shop, a price sign.
local function fuelStation(kerb: Vector3, land: Vector3)
	local along = Vector3.new(-land.Z, 0, land.X)
	local base = Vector3.new(kerb.X, 0, kerb.Z) + land * PAVE
	strip(base - along * 52, base + along * 52, land, 70, WALK_Y, C.concreteDark, Enum.Material.Concrete)
	local e0, e1 = kerb - along * 58 - land * 4, kerb + along * 58 + land * (PAVE + 2)
	table.insert(dressGaps, { math.min(e0.X, e1.X), math.max(e0.X, e1.X), math.min(e0.Z, e1.Z), math.max(e0.Z, e1.Z) })
	local function at(a: number, l: number, y: number): CFrame -- local X = along, local -Z = land
		local p = base + along * a + land * l + Vector3.new(0, y, 0)
		return CFrame.lookAt(p, p + land)
	end
	part(folders.Props, { Size = Vector3.new(62, 1.6, 32), CFrame = at(-14, 26, WALK_Y + 15.8), Color = C.offwhite })
	nightGlow(decor(part(folders.Props, { Size = Vector3.new(58, 0.2, 28), CFrame = at(-14, 26, WALK_Y + 14.9), Color = C.offwhite })), C.lampGlow)
	local fascia = part(folders.Props, { Size = Vector3.new(62, 3, 0.6), CFrame = at(-14, 9.7, WALK_Y + 15.6), Color = C.yellow })
	sign(fascia, Enum.NormalId.Back, "SURGE FUEL", C.graphite, C.yellow)
	for _, a in { -40, 12 } do
		for _, l in { 14, 38 } do
			part(folders.Props, { Size = Vector3.new(1.2, 15, 1.2), CFrame = at(a, l, WALK_Y + 7.5), Color = C.offwhite })
		end
	end
	for _, a in { -28, 0 } do
		part(folders.Props, { Size = Vector3.new(4, 0.5, 20), CFrame = at(a, 26, WALK_Y + 0.25), Color = C.concrete, Material = Enum.Material.Concrete })
		for _, l in { 20, 32 } do
			part(folders.Props, { Size = Vector3.new(2.4, 5, 1.6), CFrame = at(a, l, WALK_Y + 3), Color = Color3.fromHex("C8402F") })
		end
	end
	part(folders.Buildings, { Size = Vector3.new(34, 11, 22), CFrame = at(32, 50, WALK_Y + 5.5), Color = C.offwhite })
	nightGlow(decor(part(folders.Buildings, { Size = Vector3.new(34.4, 4, 22.4), CFrame = at(32, 50, WALK_Y + 4.5), Color = C.glassBlue })), C.windowGlow)
	local shopSign = decor(part(folders.Buildings, { Size = Vector3.new(18, 2.4, 0.4), CFrame = at(32, 38.8, WALK_Y + 8.6), Color = C.graphite }))
	sign(shopSign, Enum.NormalId.Back, "SHOP · OPEN 24H", C.offwhite, C.graphite)
	local shop = base + along * 32 + land * 50
	shape("Building", shop, math.abs(along.X) * 34 + math.abs(land.X) * 22, math.abs(along.Z) * 34 + math.abs(land.Z) * 22)
	-- price sign by the road, its board edge-on to the road so both directions read it
	local pole = base + along * -47 + land * 6
	part(folders.Props, { Size = Vector3.new(0.8, 22, 0.8), CFrame = CFrame.new(pole + Vector3.new(0, WALK_Y + 11, 0)), Color = C.graphite })
	local board = part(folders.Props, { Size = Vector3.new(12, 7, 0.8), CFrame = CFrame.lookAt(pole + Vector3.new(0, WALK_Y + 23, 0), pole + Vector3.new(0, WALK_Y + 23, 0) + along), Color = C.yellow })
	sign(board, Enum.NormalId.Front, "SURGE FUEL", C.graphite, C.yellow)
	sign(board, Enum.NormalId.Back, "SURGE FUEL", C.graphite, C.yellow)
end

-- A five-a-side pitch centred on c, its length along `along`.
local function pitch(c: Vector3, along: Vector3)
	local across = Vector3.new(-along.Z, 0, along.X)
	local function cf(a: number, b: number, y: number): CFrame -- local X = across, local Z = along
		local p = Vector3.new(c.X, y, c.Z) + along * a + across * b
		return CFrame.lookAt(p, p + along)
	end
	decor(part(folders.Blocks, { Size = Vector3.new(70, 0.2, 110), CFrame = cf(0, 0, 0.1), Color = Color3.fromHex("4F9A3E"), Material = Enum.Material.Grass }))
	for _, l in { { 0.6, 110, 0, 34.7 }, { 0.6, 110, 0, -34.7 }, { 70, 0.6, 54.7, 0 }, { 70, 0.6, -54.7, 0 }, { 70, 0.6, 0, 0 } } do
		decor(part(folders.Markings, { Size = Vector3.new(l[1], 0.06, l[2]), CFrame = cf(l[3], l[4], 0.23), Color = C.offwhite }))
	end
	for _, s in { -1, 1 } do
		for _, b in { -7, 7 } do
			part(folders.Props, { Size = Vector3.new(0.6, 7, 0.6), CFrame = cf(s * 54.7, b, 3.5), Color = C.offwhite })
		end
		part(folders.Props, { Size = Vector3.new(14.6, 0.6, 0.6), CFrame = cf(s * 54.7, 0, 7.2), Color = C.offwhite })
	end
	local e = along * 58 + across * 38
	keepClear(c.X - math.abs(e.X), c.X + math.abs(e.X), c.Z - math.abs(e.Z), c.Z + math.abs(e.Z))
end

-- World half sizes of a box `a` long along `along` and `c` across it.
local function halfs(along: Vector3, a: number, c: number): (number, number)
	if math.abs(along.X) > 0.5 then
		return a, c
	end
	return c, a
end

-- Free ground for a box of half sizes hx, hz near `c`: c itself or a step either way along `dir`.
local function freeSpot(c: Vector3, dir: Vector3, hx: number, hz: number): Vector3?
	for _, k in { 0, 1, -1, 2, -2 } do
		local p = c + dir * (k * 45)
		if not blocked(p.X, p.Z, hx, hz, 6) then
			return p
		end
	end
	return nil
end

-- Industrial props with a collider (placeModel), in a line from `start` along `dir`, each `step` on.
local function propLine(names: { string }, start: Vector3, dir: Vector3, facing: Vector3, count: number, step: number, stack: boolean)
	for k = 0, count - 1 do
		local p = start + dir * (k * step)
		placeModel(names[rng2:NextInteger(1, #names)], "industry", p, facing, nil, rng2)
		if stack and rng2:NextNumber() < 0.45 then
			placeModel(names[rng2:NextInteger(1, #names)], "industry", p + Vector3.new(0, 11.3, 0), facing, nil, rng2)
		end
	end
end

-- Each roundabout's island gets its own centrepiece, so players tell them apart from afar, and
-- chevron boards round its edge facing the roads coming in.
local function dressRoundabouts()
	local top = 1.35 -- the island's grass
	for _, rb in { { "r_E", Vector3.new(RING, 0, 0) }, { "r_S", Vector3.new(0, 0, RING) }, { "r_W", Vector3.new(-RING, 0, 0) } } do
		local c = rb[2]
		for k = 0, 7 do
			local a = (k + 0.5) * math.pi / 4
			local out = Vector3.new(math.cos(a), 0, math.sin(a))
			local p = c + out * (RB_ISLAND - 3) + Vector3.new(0, top, 0)
			part(folders.Props, { Size = Vector3.new(0.5, 3, 0.5), CFrame = CFrame.new(p + Vector3.new(0, 1.5, 0)), Color = C.graphite })
			local board = part(folders.Props, { Size = Vector3.new(7, 3, 0.4), CFrame = CFrame.lookAt(p + Vector3.new(0, 4.2, 0), p + Vector3.new(0, 4.2, 0) + out), Color = C.graphite })
			sign(board, Enum.NormalId.Front, "›››", C.amber, C.graphite) -- traffic goes round to the right
		end
		local base = c + Vector3.new(0, top, 0)
		if rb[1] == "r_S" then -- the coast: a fountain and palms
			part(folders.Props, { Shape = Enum.PartType.Cylinder, Size = Vector3.new(2.4, 30, 30), CFrame = CFrame.new(base + Vector3.new(0, 1.2, 0)) * CFrame.Angles(0, 0, math.pi / 2), Color = C.concrete, Material = Enum.Material.Concrete })
			decor(part(folders.Props, { Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.4, 26, 26), CFrame = CFrame.new(base + Vector3.new(0, 2.3, 0)) * CFrame.Angles(0, 0, math.pi / 2), Color = Color3.fromHex("3F9FC0"), Material = Enum.Material.Glass, Transparency = 0.15 }))
			part(folders.Props, { Shape = Enum.PartType.Cylinder, Size = Vector3.new(9, 5, 5), CFrame = CFrame.new(base + Vector3.new(0, 4.5, 0)) * CFrame.Angles(0, 0, math.pi / 2), Color = C.offwhite })
			for k = 0, 2 do
				local a = k * 2 * math.pi / 3
				placeProp("Palm", "nature", base + Vector3.new(math.cos(a), 0, math.sin(a)) * 34, 1, rng2)
			end
		elseif rb[1] == "r_W" then -- the countryside: a wind turbine and trees
			local t = template("Turbine")
			if t then
				local m = t.Model:Clone()
				m:PivotTo(CFrame.new(base) * CFrame.Angles(0, math.rad(200), 0))
				m:ScaleTo(1.2)
				CityParts.Apply(m, "industry", rng2)
				m.ModelStreamingMode = Enum.ModelStreamingMode.Atomic
				m.Parent = folders.Props
			end
			for k = 0, 3 do
				local a = (k + 0.25) * math.pi / 2
				tree(base + Vector3.new(math.cos(a), 0, math.sin(a)) * 38, rng2)
			end
		else -- the expressway: an amber-capped obelisk
			part(folders.Props, { Shape = Enum.PartType.Cylinder, Size = Vector3.new(3, 24, 24), CFrame = CFrame.new(base + Vector3.new(0, 1.5, 0)) * CFrame.Angles(0, 0, math.pi / 2), Color = C.concrete, Material = Enum.Material.Concrete })
			part(folders.Props, { Size = Vector3.new(8, 44, 8), CFrame = CFrame.new(base + Vector3.new(0, 25, 0)), Color = C.graphite })
			decor(part(folders.Props, { Size = Vector3.new(8.6, 4, 8.6), CFrame = CFrame.new(base + Vector3.new(0, 44, 0)), Color = C.amber, Material = Enum.Material.Neon }))
		end
	end
end

local function buildBelt()
	dressRoundabouts()
	-- pavements first: they keep their ground clear for everything after
	for _, key in { "N", "E", "S", "W" } do
		local sd = SIDES[key]
		local function P(u: number, v: number): Vector3
			return sd.along * u + sd.out * v
		end
		local corners = key == "N" or key == "S"
		for _, h in { -1, 1 } do
			local u0 = if sd.rb then 95 else CONN
			pavement(P(h * u0, RING_IN), P(h * (if corners then RING_IN else RING_IN - PAVE), RING_IN), -sd.out)
			local gridEnd = if corners then GRID_EDGE + PAVE else GRID_EDGE
			if key == "W" and h == 1 then -- Old Town's canal runs out under the west side
				pavement(P(CONN, GRID_EDGE), P(CANAL_Z - CANAL_W / 2 - 4, GRID_EDGE), sd.out)
				pavement(P(CANAL_Z + CANAL_W / 2 + 4, GRID_EDGE), P(gridEnd, GRID_EDGE), sd.out)
			else
				pavement(P(h * CONN, GRID_EDGE), P(h * gridEnd, GRID_EDGE), sd.out)
			end
			pavement(P(h * CONN, GRID_EDGE + PAVE), P(h * CONN, if sd.rb then RING - 100 else RING_IN - PAVE), sd.along * h)
		end
	end
	fuelStation(Vector3.new(-1398, 0, -RING_IN), Vector3.new(0, 0, 1))
	fuelStation(Vector3.new(1398, 0, RING_IN), Vector3.new(0, 0, -1))
	for _, key in { "N", "E", "S", "W" } do
		local sd = SIDES[key]
		local function P(u: number, v: number): Vector3
			return sd.along * u + sd.out * v
		end
		for _, h in { -1, 1 } do
			local theme = BELT[key .. (if h < 0 then "_m" else "_p")]
			local dir = sd.along * h
			if theme.mid == "lot" or theme.mid == "yard" or theme.mid == "solar" then
				-- a car park mid-band, reached by a driveway from the connector (kept clear of the rows)
				local v, lotU = (GRID_EDGE + RING_IN) / 2, CONN + 330
				parkingStrip(P(h * lotU, v), sd.along, 220, 0.25, 5, rng2)
				local k0, k1 = P(h * CONN, v - 11), P(h * CONN, v + 11)
				strip(k0, k1, dir, lotU - 113 - CONN, WALK_Y + 0.05, C.asphalt, Enum.Material.Asphalt)
				local e = k1 + dir * (lotU - 113 - CONN)
				table.insert(dressGaps, { math.min(k0.X, e.X) - 2, math.max(k0.X, e.X) + 2, math.min(k0.Z, e.Z) - 2, math.max(k0.Z, e.Z) + 2 })
			end
			local dGrid
			if key == "W" and h == 1 then -- the canal
				dGrid = math.max(beltRow(P(44, GRID_EDGE), P(CANAL_Z - CANAL_W / 2 - 8, GRID_EDGE), -sd.out, theme.grid),
					beltRow(P(CANAL_Z + CANAL_W / 2 + 8, GRID_EDGE), P(900, GRID_EDGE), -sd.out, theme.grid))
			else
				dGrid = beltRow(P(h * 44, GRID_EDGE), P(h * 900, GRID_EDGE), -sd.out, theme.grid)
			end
			local dRing = beltRow(P(h * (if sd.rb then 130 else 44), RING_IN), P(h * 1340, RING_IN), sd.out, theme.ring)
			local v0 = GRID_EDGE + (if BELT_ROWS[theme.grid].urban then 18 else 26) + dGrid + 8
			local v1 = RING_IN - (if BELT_ROWS[theme.ring].urban then 18 else 26) - dRing - 8
			local dConn = beltRow(P(h * CONN, v0), P(h * CONN, math.min(v1, if sd.rb then RING - 110 else v1)), -sd.along * h, theme.conn)
			-- the middle of the half
			local mid = P(h * (CONN + dConn + 40 + (900 - CONN - dConn - 40) / 2), (v0 + v1) / 2)
			if theme.mid == "yard" or theme.mid == "solar" then
				if theme.mid == "yard" then
					local yard = freeSpot(mid + dir * 150, sd.out, halfs(sd.along, 50, 62))
					if yard then
						local pad = yard - sd.out * 13
						local hx, hz = halfs(sd.along, 54, 50)
						decor(part(folders.Blocks, { Size = Vector3.new(hx * 2, 0.2, hz * 2), CFrame = CFrame.new(pad.X, 0.1, pad.Z), Color = C.concreteDark, Material = Enum.Material.Concrete }))
						for row = 0, 2 do
							propLine(SETS.container, yard + sd.out * (row * 34 - 34) - dir * 42, dir, sd.out, 7, 14, true)
						end
					end
				elseif theme.mid == "solar" then
					local farm = freeSpot(mid + dir * 150, sd.out, halfs(sd.along, 78, 64))
					if farm then
						local pad = farm - sd.out * 14
						local hx, hz = halfs(sd.along, 80, 50)
						decor(part(folders.Blocks, { Size = Vector3.new(hx * 2, 0.2, hz * 2), CFrame = CFrame.new(pad.X, 0.1, pad.Z), Color = C.concrete, Material = Enum.Material.Concrete }))
						for row = 0, 2 do
							propLine({ "Solar" }, farm + sd.out * (row * 34 - 34) - dir * 52, dir, sd.out, 3, 52, false)
						end
					end
				end
			elseif theme.mid == "pitch" or theme.mid == "park" then
				local spot = freeSpot(mid, sd.out, halfs(sd.along, 58, 38))
				if spot then
					pitch(spot, sd.along)
				end
			elseif theme.mid == "tower" then
				local spot = freeSpot(mid, sd.out, 16, 16)
				if spot then
					placeModel("WaterTower", "industry", spot, sd.out, nil, rng2)
				end
			end
			-- street trees and lamps on the pavements
			dressPavement(P(h * (if sd.rb then 95 else CONN), RING_IN), P(h * (RING_IN - 30), RING_IN), -sd.out, true)
			dressPavement(P(h * CONN, GRID_EDGE + PAVE), P(h * CONN, if sd.rb then RING - 100 else RING_IN - PAVE), sd.along * h, true)
		end
		-- trees on the grid's outer pavement, matching the blocks' street trees (clear of the grid's lamps)
		for bi = 0, GRID_N - 1 do
			for k = -2, 2 do
				local p = P(-HALF + bi * PITCH + PITCH / 2 + k * 48, GRID_EDGE + 5) + Vector3.new(0, WALK_Y, 0)
				if not inCanal(p) then
					tree(p, rng2)
				end
			end
		end
		-- open ground: the side's own stretch (N and S take the corners)
		local reach = if key == "N" or key == "S" then RING_IN - 6 else GRID_EDGE
		for _, h in { -1, 1 } do
			local bias = BELT[key .. (if h < 0 then "_m" else "_p")].trees
			local a, b = P(h * CONN, GRID_EDGE), P(h * reach, RING_IN)
			scatter(math.min(a.X, b.X), math.max(a.X, b.X), math.min(a.Z, b.Z), math.max(a.Z, b.Z), 34, bias)
		end
	end
	local tower = freeSpot(Vector3.new(1190, 0, -1190), Vector3.new(1, 0, 0), 20, 20)
	if tower then
		placeModel("WaterTower", "industry", tower, Vector3.new(0, 0, 1), nil, rng2)
	end
end

-- ── Outside the ring: verges, lamps, billboards, farmland, wind turbines, the airport's car park
-- and a teaser skyline where Skyline Heights will go ──
local BILLBOARDS = {
	"SURGE RUSH · DRIVE. EARN. REPEAT.",
	"SKYLINE HEIGHTS · COMING SOON",
	"NEON MARKET · OPEN ALL NIGHT",
	"FLY SURGE CITY AIRPORT",
	"CENTRAL MALL · NEXT EXIT",
	"OLD TOWN CANAL TOURS",
}
local FIELDS = { Color3.fromHex("D9B44A"), Color3.fromHex("7FA44A"), Color3.fromHex("8A6A4A"), Color3.fromHex("B7C46A"), Color3.fromHex("A7894E") }

local function billboard(pos: Vector3, facing: Vector3, height: number, text: string)
	for _, s in { -1, 1 } do
		local p = pos + Vector3.new(-facing.Z, 0, facing.X) * (s * 12)
		part(folders.Props, { Size = Vector3.new(1.2, height, 1.2), CFrame = CFrame.new(p + Vector3.new(0, height / 2, 0)), Color = C.graphite })
	end
	local top = pos + Vector3.new(0, height + 6, 0)
	local board = part(folders.Props, { Size = Vector3.new(40, 12, 1), CFrame = CFrame.lookAt(top, top + facing), Color = C.graphite })
	sign(board, Enum.NormalId.Front, text, C.offwhite, C.graphite)
	nightGlow(decor(part(folders.Props, { Size = Vector3.new(40, 0.4, 2), CFrame = CFrame.lookAt(top + Vector3.new(0, 6.4, 0), top + Vector3.new(0, 6.4, 0) + facing), Color = C.graphite })), C.lampGlow)
end

-- Ploughed and planted fields in cells over [x0, x1] x [z0, z1], skipping any cell that would
-- touch a road or a building.
local function fields(x0: number, x1: number, z0: number, z1: number)
	local cw, ch = 170, 150
	for x = x0, x1 - cw, cw + 12 do
		for z = z0, z1 - ch, ch + 12 do
			local cx, cz = x + cw / 2, z + ch / 2
			if blocked(cx, cz, cw / 2, ch / 2, 10) then
				continue
			end
			local col = FIELDS[rng2:NextInteger(1, #FIELDS)]
			decor(part(folders.Blocks, { Size = Vector3.new(cw, 0.2, ch), CFrame = CFrame.new(cx, 0.1, cz), Color = col, Material = Enum.Material.Grass }))
			local alongX = rng2:NextNumber() < 0.5
			local furrow = col:Lerp(Color3.new(0, 0, 0), 0.18)
			for k = 6, (if alongX then ch else cw) - 6, 10 do
				decor(part(folders.Blocks, {
					Size = if alongX then Vector3.new(cw - 8, 0.08, 2.5) else Vector3.new(2.5, 0.08, ch - 8),
					CFrame = CFrame.new(if alongX then cx else x + k, 0.24, if alongX then z + k else cz),
					Color = furrow,
					Material = Enum.Material.Grass,
				}))
			end
			keepClear(x, x + cw, z, z + ch)
		end
	end
end

-- A farmyard round c: the farmhouse, a red barn, a silo.
local function farm(c: Vector3)
	placeModel(SETS.villa[rng2:NextInteger(1, #SETS.villa)], "suburbs", c, Vector3.new(0, 0, 1), nil, rng2)
	local barn = c + Vector3.new(70, 0, -10)
	part(folders.Buildings, { Size = Vector3.new(30, 16, 44), CFrame = CFrame.new(barn + Vector3.new(0, 8, 0)), Color = Color3.fromHex("9A3B2E") })
	for _, s in { -1, 1 } do
		part(folders.Buildings, { Size = Vector3.new(18.5, 1.2, 46), CFrame = CFrame.new(barn + Vector3.new(s * 7.6, 20.4, 0)) * CFrame.Angles(0, 0, -s * math.rad(30)), Color = C.graphite })
	end
	part(folders.Buildings, { Size = Vector3.new(12, 0.2, 14), CFrame = CFrame.new(barn + Vector3.new(0, 7, 22.1)) * CFrame.Angles(math.pi / 2, 0, 0), Color = C.offwhite })
	shape("Building", barn, 30, 44)
	local silo = c + Vector3.new(105, 0, -20)
	part(folders.Buildings, { Shape = Enum.PartType.Cylinder, Size = Vector3.new(42, 13, 13), CFrame = CFrame.new(silo + Vector3.new(0, 21, 0)) * CFrame.Angles(0, 0, math.pi / 2), Color = C.concrete })
	part(folders.Buildings, { Shape = Enum.PartType.Ball, Size = Vector3.new(13, 13, 13), CFrame = CFrame.new(silo + Vector3.new(0, 42, 0)), Color = C.concreteDark })
	shape("Building", silo, 13, 13)
	keepClear(c.X - 30, c.X + 120, c.Z - 40, c.Z + 30)
end

-- A model scaled up (the teaser skyline), with a box collider and its minimap footprint; left out
-- if it would touch anything already there.
local function bigModel(name: string, pos: Vector3, scale: number)
	local t = template(name)
	if not t then
		return
	end
	local m = t.Model:Clone()
	m:PivotTo(CFrame.new(pos) * CFrame.Angles(0, rng2:NextInteger(0, 1) * math.pi, 0)) -- turned 0 or 180: size stays world-aligned
	m:ScaleTo(scale)
	local box, size = m:GetBoundingBox()
	if blocked(box.Position.X, box.Position.Z, size.X / 2, size.Z / 2, 8) then
		m:Destroy()
		return
	end
	CityParts.Apply(m, "downtown", rng2)
	part(m, { Name = "Collider", Size = size, CFrame = box, Transparency = 1, CastShadow = false, CanTouch = false })
	m.ModelStreamingMode = Enum.ModelStreamingMode.Atomic
	m.Parent = folders.Buildings
	shape("Building", Vector3.new(box.Position.X, 0, box.Position.Z), size.X, size.Z)
end

local function buildCountry()
	-- the airport's car park inside the kerb loop, and a pickup sign facing the terminal
	parkingStrip(Vector3.new(0, 0, -1958), Vector3.new(1, 0, 0), 400, 0.25, 7, rng2)
	parkingStrip(Vector3.new(0, 0, -2040), Vector3.new(1, 0, 0), 400, 0.25, 7, rng2)
	local pickup = Vector3.new(-150, 0, -2084)
	part(folders.Props, { Size = Vector3.new(0.8, 12, 0.8), CFrame = CFrame.new(pickup + Vector3.new(0, 6, 0)), Color = C.graphite })
	local pickupSign = part(folders.Props, { Size = Vector3.new(22, 5, 0.6), CFrame = CFrame.new(pickup + Vector3.new(0, 13.5, 0)), Color = C.yellow })
	sign(pickupSign, Enum.NormalId.Front, "RIDESHARE PICKUP", C.graphite, C.yellow)
	sign(pickupSign, Enum.NormalId.Back, "RIDESHARE PICKUP", C.graphite, C.yellow)
	-- the airport road: pavements, works both sides, lamps
	for _, s in { -1, 1 } do
		local a, b = Vector3.new(s * CONN, 0, -RING - RING_ROAD / 2), Vector3.new(s * CONN, 0, -1880 + CONN)
		pavement(a, b, Vector3.new(s, 0, 0))
		beltRow(a + Vector3.new(0, 0, -10), b + Vector3.new(0, 0, 10), Vector3.new(-s, 0, 0), "works")
		dressPavement(a, b, Vector3.new(s, 0, 0), true)
	end
	-- the beach is no place for trees
	keepClear(-3200, 3200, SEA_Z - 60, 3200)
	-- farmland inside the expressway loop and the outskirts loop, a farm on the outskirts
	farm(Vector3.new(-1830, 0, -560))
	fields(1600, 2250, -1300, -130)
	fields(-2250, -1620, -1050, -120)
	-- wind turbines on the far sides, all facing the same wind
	for _, x in { -2800, 2790 } do
		for k = 0, 4 do
			local p = Vector3.new(x + rng2:NextNumber(-40, 40), 0, -1500 + k * 330)
			local t = template("Turbine")
			if t and not blocked(p.X, p.Z, 20, 20, 20) then
				local m = t.Model:Clone()
				m:PivotTo(CFrame.new(p) * CFrame.Angles(0, math.rad(200), 0))
				m:ScaleTo(2)
				CityParts.Apply(m, "industry", rng2)
				m.ModelStreamingMode = Enum.ModelStreamingMode.Atomic
				m.Parent = folders.Props
				-- shortcut: no collider on the tall pole (far from any road); add one if players reach them
			end
		end
	end
	-- teaser skyline: tall low-detail towers where Skyline Heights will be built
	for x = 2380, 2780, 100 do
		for z = -2620, -1980, 110 do
			bigModel(SETS.far[rng2:NextInteger(1, #SETS.far)], Vector3.new(x + rng2:NextNumber(-20, 20), 0, z + rng2:NextNumber(-20, 20)), rng2:NextNumber(2.5, 4))
		end
	end
	-- trees along the ring road's outer verge
	for _, key in { "N", "E", "S", "W" } do
		local sd = SIDES[key]
		for u = -RING - 50, RING + 50, 60 do
			local p = sd.along * u + sd.out * (RING + RING_ROAD / 2 + 14)
			if not blocked(p.X, p.Z, 4, 4, 4) then
				tree(p, rng2)
			end
		end
	end
	-- expressway: lamps on its outer side (on the parapet where it is raised), billboards
	local ex = { Vector3.new(RING, ROAD_Y, 0), Vector3.new(2000, ROAD_Y, 0), Vector3.new(2400, 30, -200), Vector3.new(2650, 45, -700), Vector3.new(2500, 20, -1300), Vector3.new(2000, ROAD_Y, -1500), Vector3.new(RING, ROAD_Y, -RING) }
	local loopMid, board = Vector3.new(2150, 0, -750), 0
	for i = 1, #ex - 1 do
		local a, b = ex[i], ex[i + 1]
		local right = flatRight(a, b)
		local outward = if (((a + b) / 2 + right * 10) - loopMid).Magnitude > (((a + b) / 2) - loopMid).Magnitude then right else -right
		local raised = math.max(a.Y, b.Y) > 4
		local len = (b - a).Magnitude
		for d = 80, len - 80, 160 do
			local p = a:Lerp(b, d / len)
			if raised then
				streetLamp(p + outward * (RING_ROAD / 2 + 0.6) + Vector3.new(0, 3.5, 0), -outward) -- on the parapet
			else
				local g = p + outward * (RING_ROAD / 2 + 4)
				if not blocked(g.X, g.Z, 1, 1, 2) then -- not on the roundabout or a junction
					streetLamp(Vector3.new(g.X, 0, g.Z), -outward)
				end
			end
		end
		board += 1
		local m = a:Lerp(b, 0.5) + outward * (RING_ROAD / 2 + 30)
		if not blocked(m.X, m.Z, 14, 4, 4) then
			billboard(Vector3.new(m.X, 0, m.Z), -outward, math.max(a.Y, b.Y) + 10, BILLBOARDS[(board - 1) % #BILLBOARDS + 1])
		end
	end
	-- the beach: a line of surf at the water's edge, umbrellas on the sand
	for k = 0, 3 do
		decor(part(folders.Props, { Size = Vector3.new(1600, 0.2, 6), CFrame = CFrame.new(-2400 + k * 1600, 0.15, SEA_Z + 1), Color = C.offwhite, Transparency = 0.25, CastShadow = false }))
	end
	local shades = { C.amber, Color3.fromHex("3F7FA8"), Color3.fromHex("C8402F"), C.offwhite }
	for _ = 1, 14 do
		local x = rng2:NextNumber(-1300, 1300)
		if math.abs(x - PIER_X) > 40 then
			local p = Vector3.new(x, 0, SEA_Z - rng2:NextNumber(15, 45))
			decor(part(folders.Props, { Size = Vector3.new(0.5, 9, 0.5), CFrame = CFrame.new(p + Vector3.new(0, 4.5, 0)), Color = C.offwhite }))
			decor(part(folders.Props, { Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.6, 11, 11), CFrame = CFrame.new(p + Vector3.new(0, 9, 0)) * CFrame.Angles(0, 0, math.pi / 2), Color = shades[rng2:NextInteger(1, #shades)] }))
		end
	end
	-- forest between the ring and the coast road, then the open country everywhere else
	scatter(-1500, 1500, RING + RING_ROAD / 2 + 30, 1900, 38, 0.25)
	scatter(-3000, 3000, -2950, -RING - RING_ROAD / 2 - 20, 64, -0.08)
	scatter(-3000, 3000, 1900, SEA_Z - 60, 64, -0.08)
	scatter(-3000, -RING - RING_ROAD / 2 - 20, -RING - RING_ROAD / 2 - 20, 1900, 64, -0.02)
	scatter(RING + RING_ROAD / 2 + 20, 3000, -RING - RING_ROAD / 2 - 20, 1900, 64, -0.02)
end

local function buildTerrain()
	local terrain = Workspace.Terrain
	-- 3D grass blades poke through cars on lawns. Terrain.Decoration can't be set by scripts:
	-- turn it off in Studio (Explorer > Workspace > Terrain > Properties > Decoration) and save the place.
	-- 4 quadrants instead of one huge fill (keeps each terrain write a sane size)
	for _, q in { Vector3.new(-1600, -6, -1600), Vector3.new(1600, -6, -1600), Vector3.new(-1600, -6, 1600), Vector3.new(1600, -6, 1600) } do
		terrain:FillBlock(CFrame.new(q), Vector3.new(3200, 12, 3200), Enum.Material.Grass)
	end
	-- mountain ranges round the north, west and east edges (the sea is south): grassy shoulders,
	-- rocky peaks, snow on the tops. Each ball sits mostly underground; ~40 of them keep the fill
	-- near 2 s at server start.
	local function range(from: Vector3, to: Vector3)
		local n = math.round((to - from).Magnitude / 420)
		for k = 0, n do
			local p = from:Lerp(to, k / n) + Vector3.new(rng2:NextNumber(-80, 80), 0, rng2:NextNumber(-80, 80))
			local r = rng2:NextNumber(260, 340)
			terrain:FillBall(Vector3.new(p.X, -r * rng2:NextNumber(0.3, 0.45), p.Z), r, Enum.Material.Grass)
			if rng2:NextNumber() < 0.55 then
				local pr = rng2:NextNumber(140, 180)
				terrain:FillBall(Vector3.new(p.X + rng2:NextNumber(-60, 60), rng2:NextNumber(50, 100), p.Z + rng2:NextNumber(-60, 60)), pr, Enum.Material.Rock)
			end
		end
	end
	range(Vector3.new(-3300, 0, -3350), Vector3.new(3300, 0, -3350))
	range(Vector3.new(-3400, 0, -2900), Vector3.new(-3400, 0, 1700))
	range(Vector3.new(3400, 0, -2900), Vector3.new(3400, 0, 1700))
	for _, box in {
		{ Vector3.new(-3800, 0, -3800), Vector3.new(3800, 0, -2900) },
		{ Vector3.new(-3800, 0, -2900), Vector3.new(-2950, 0, 2100) },
		{ Vector3.new(2950, 0, -2900), Vector3.new(3800, 0, 2100) },
	} do
		local lo, hi = box[1], box[2]
		terrain:ReplaceMaterial(Region3.new(Vector3.new(lo.X, 140, lo.Z), Vector3.new(hi.X, 600, hi.Z)):ExpandToGrid(4), 4, Enum.Material.Grass, Enum.Material.Rock)
		terrain:ReplaceMaterial(Region3.new(Vector3.new(lo.X, 225, lo.Z), Vector3.new(hi.X, 600, hi.Z)):ExpandToGrid(4), 4, Enum.Material.Rock, Enum.Material.Snow)
	end
	-- sea to the south (water 12 deep, surface at 0) with a sand strip
	local seaDepth = 3200 - SEA_Z
	terrain:FillBlock(CFrame.new(0, -6, SEA_Z + seaDepth / 2), Vector3.new(6400, 12, seaDepth), Enum.Material.Water)
	terrain:FillBlock(CFrame.new(0, -6, SEA_Z - 30), Vector3.new(6400, 12, 60), Enum.Material.Sand)
	shape("Water", Vector3.new(0, 0, SEA_Z + seaDepth / 2), 6400, seaDepth)
end

-- District anchors (Shared/Districts): one invisible part per entry of ANCHORS.
local function buildDistrictAnchors(parent: Instance)
	local folder = Instance.new("Folder")
	folder.Name = "Districts"
	folder.Parent = parent
	for _, a in ANCHORS do
		local p = decor(part(folder, {
			Name = "Anchor_" .. a.Id,
			Size = Vector3.new(4, 4, 4),
			CFrame = CFrame.new(a.Position),
			Transparency = 1,
		}))
		p:SetAttribute("DistrictId", a.Id)
		if a.Radius then
			p:SetAttribute("Radius", a.Radius)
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
	buildAirport()
	buildCanal()
	buildSkytrain()
	buildBelt()
	buildCountry()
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
