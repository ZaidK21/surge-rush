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
--   2 park blocks; Terrain grass + distant hills (Highlands mood)
-- Also publishes ReplicatedStorage.MapShapes (buildings, parks, water footprints) for the minimap.

local Workspace = game:GetService("Workspace")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")
local CollectionService = game:GetService("CollectionService")

local CityParts = require(ReplicatedStorage.Shared.CityParts)
local Districts = require(ReplicatedStorage.Shared.Districts)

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

-- City models (blender/scripts/city.json, loaded by ModelLibrary into ServerStorage.CityModels).
-- Each faces -Z with its pivot on its ground centre. A missing model falls back to the greybox.
local SETS = {
	tower = { "Tower_A", "Tower_B", "Tower_C", "Tower_D", "Tower_E" },
	office = { "Office_I", "Office_J", "Office_L", "Office_M", "Office_N" },
	shop = { "Shop_A", "Shop_B", "Shop_C", "Shop_D", "Shop_E", "Shop_F", "Shop_G", "Shop_H", "Shop_K" },
	row = { "Row_A", "Row_B", "Row_C", "Row_D", "Row_E", "Row_F", "Row_G", "Row_H" },
	villa = { "Villa_B", "Villa_D", "Villa_F", "Villa_K", "Villa_N", "Villa_P", "Villa_Q", "Villa_T" },
	works = { "Works_A", "Works_H", "Works_L", "Works_O", "Works_S" },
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
local function placeModel(name: string, palette: string, front: Vector3, facing: Vector3, parent: Instance?): (Model?, number, number)
	local t = template(name)
	if not t then
		return nil, 0, 0
	end
	local m = t.Model:Clone()
	local cf = CFrame.lookAt(front, front + facing) * CFrame.new(-(t.Lo.X + t.Hi.X) / 2, 0, -t.Lo.Z)
	m:PivotTo(cf)
	CityParts.Apply(m, palette, rng)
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
local function placeProp(name: string, palette: string, pos: Vector3, scale: number): boolean
	local t = template(name)
	if not t then
		return false
	end
	local m = t.Model:Clone()
	m:PivotTo(CFrame.new(pos) * CFrame.Angles(0, rng:NextNumber(0, 2 * math.pi), 0))
	m:ScaleTo(scale)
	CityParts.Apply(m, palette, rng)
	m.Parent = folders.Props
	return true
end

-- Fills the line a->b with models from `set`, fronts on the line, facing `facing`, `gap0..gap1`
-- apart, the row centred on the line. Returns the deepest model placed (0 if none fits).
local function fillRow(a: Vector3, b: Vector3, facing: Vector3, set: { string }, palette: string, gap0: number, gap1: number): number
	local len, dir = (b - a).Magnitude, (b - a).Unit
	local picks, used, misses, last = {}, 0, 0, nil
	while misses < 12 do
		local name = set[rng:NextInteger(1, #set)]
		local t = template(name)
		local gap = if #picks > 0 then rng:NextNumber(gap0, gap1) else 0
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
		local _, _, d = placeModel(pick[1], palette, a + dir * (start + pick[2]), facing)
		depth = math.max(depth, d)
	end
	return depth
end

local function tree(pos: Vector3)
	if placeProp("Tree", "nature", pos, rng:NextNumber(0.85, 1.2)) then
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
	for _, sp in spans do
		if sp[2] - sp[1] > 20 then
			fillRow(at(h, sp[1]), at(h, sp[2]), Vector3.new(1, 0, 0), set, district, gap0, gap1)
			fillRow(at(-h, sp[1]), at(-h, sp[2]), Vector3.new(-1, 0, 0), set, district, gap0, gap1)
		end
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
