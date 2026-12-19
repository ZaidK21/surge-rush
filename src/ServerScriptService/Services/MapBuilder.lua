--!nonstrict
-- MapBuilder (ModuleScript) — ServerScriptService/Services/MapBuilder
-- The city, built from code: roads and the road graph, plus the converted city models
-- (ServerStorage.CityModels, see ModelLibrary) placed per district. Any model that did not load
-- falls back to a greybox box, so the map always builds.
--
-- Layout (studs, +X east, -Z north):
--   Inside the ring: OrganicCity, a warped lattice of curving streets (avenues 4 lanes, local
--   streets 2), buildings along both sides of every street, 1-2 of each landmark, City Park with a
--   pond (north-west), the stadium lot (east) and the Surge Hub north-east of centre
--   6-lane ring road at ±1500, linked to the city's edge junctions
--   Elevated, hilly 6-lane expressway loop east of the ring (speed testing)
--   One-way roundabouts (counter-clockwise, right-hand traffic) at ring E, S and W
--   Curved 4-lane coast road south of the ring: villas, palms, beach, pier and sea
--   Airport north of the ring: kerb loop, terminal, control tower, hangars, apron and runway
--   Bendy 2-lane outskirts road west; Terrain grass and mountain ranges outside the ring
-- Also publishes ReplicatedStorage.MapShapes (buildings, parks, water footprints) for the minimap.

local Workspace = game:GetService("Workspace")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")
local CollectionService = game:GetService("CollectionService")

local CityParts = require(ReplicatedStorage.Shared.CityParts)
local Districts = require(ReplicatedStorage.Shared.Districts)
local BoxCar = require(ReplicatedStorage.Shared.BoxCar)
local TrafficConfig = require(ReplicatedStorage.Config.TrafficConfig)
local CityRoofs = require(ReplicatedStorage.Config.CityRoofs)
local CityDressing = require(script.Parent.CityDressing) -- round 2: hangouts, beach life, wall art, ground detail
local OrganicCity = require(script.Parent.OrganicCity) -- the city inside the ring road (curving streets)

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
local GRID_ROAD = 56
local RING = 1500
local RING_ROAD = 84
local RB = { r_E = true, r_S = true, r_W = true } -- these ring junctions are roundabouts
local RB_OUTER = 100 -- roundabout outer radius
local RB_ISLAND = 64 -- centre island radius
local RB_NODES = 16 -- 22.5° apart: the GPS reads that as "straight" (it calls turns over 30°)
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
	if p.Size.Magnitude < 7 then
		p.CastShadow = false -- small trim: a shadow nobody sees still costs phones
	end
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

-- A triangle face a, b, c (any slope) as two wedges, `thick` thick under the face.
local function triangle(parent: Instance, a: Vector3, b: Vector3, c: Vector3, thick: number, color: Color3, material: Enum.Material)
	local ab, ac, bc = b - a, c - a, c - b
	local abd, acd, bcd = ab:Dot(ab), ac:Dot(ac), bc:Dot(bc)
	if abd > acd and abd > bcd then
		c, a = a, c
	elseif acd > bcd and acd > abd then
		a, b = b, a
	end
	ab, ac, bc = b - a, c - a, c - b
	local right = ac:Cross(ab).Unit
	local up = bc:Cross(right).Unit
	local back = bc.Unit
	local height = math.abs(ab:Dot(up))
	local down = if right.Y > 0 then -right else right
	for _, w in { { (a + b) / 2, right, math.abs(ab:Dot(back)), back }, { (a + c) / 2, -right, math.abs(ac:Dot(back)), -back } } do
		if w[3] > 0.05 and height > 0.05 then
			part(parent, { ClassName = "WedgePart", Size = Vector3.new(thick, height, w[3]), CFrame = CFrame.fromMatrix(w[1] + down * (thick / 2), w[2], up, w[4]), Color = color, Material = material })
		end
	end
end

-- A road along the 3D polyline pts (graph nodes the caller adds and links), trimmed `trimStart`
-- and `trimEnd` at its ends. Each bend is rounded into a short arc of mitred pieces, so a deck
-- that climbs while it turns stays one surface: no joint plates standing proud of a slope, no
-- gaps at the outside of a bend, parapets (pieces over 4 high, `walls` tall) unbroken. The arcs
-- keep within ~3 studs of the straight links the GPS and the AI traffic follow.
local function deckChain(pts: { Vector3 }, trimStart: number, trimEnd: number, lanesEachWay: number, walls: number)
	local function flat(v: Vector3): Vector3
		return Vector3.new(v.X, 0, v.Z)
	end
	local h = lanesEachWay * LANE
	local line, extra = {}, {} -- extra: { left, right } width added on the outside of a bend
	local firstLen = flat(pts[2] - pts[1]).Magnitude
	table.insert(line, pts[1] + flat(pts[2] - pts[1]).Unit * trimStart + Vector3.new(0, (pts[2].Y - pts[1].Y) * trimStart / firstLen, 0))
	table.insert(extra, { 0, 0 })
	for i = 2, #pts - 1 do
		local a, n, b = pts[i - 1], pts[i], pts[i + 1]
		local la, lb = flat(n - a).Magnitude, flat(b - n).Magnitude
		local da, db = flat(n - a).Unit, flat(b - n).Unit
		local theta = math.acos(math.clamp(da:Dot(db), -1, 1))
		if theta < math.rad(1) then
			table.insert(line, n)
			table.insert(extra, { 0, 0 })
			continue
		end
		-- the arc's inner edge must not fold over (radius over the half width); it passes inside the
		-- node by `dev`, so the outside of the bend is widened by that much for the lanes on the link
		local D = math.min(math.max(16, (h + 2) * math.tan(theta / 2)), 0.45 * la, 0.45 * lb)
		local t1 = n - da * D - Vector3.new(0, (n.Y - a.Y) * D / la, 0)
		local R = D / math.tan(theta / 2)
		local turn = if da.X * db.Z - da.Z * db.X > 0 then 1 else -1 -- > 0: a right turn
		local inward = Vector3.new(-da.Z, 0, da.X) * turn
		local centre = flat(t1) + inward * R
		local u = -inward
		local K = math.max(2, math.ceil(theta / math.rad(4)))
		local dev = R * (1 / math.cos(theta / 2) - 1) + 0.5
		for k = 0, K do
			local al = theta * k / K
			local p = centre + (u * math.cos(al) + da * math.sin(al)) * R
			-- height follows the links' own profile (blended across the arc), so a crest or a dip keeps
			-- its height where the GPS line and the traffic expect it
			local w = k / K
			local yIn = n.Y + (n.Y - a.Y) / la * math.min((p - flat(n)):Dot(da), 0)
			local yOut = n.Y + (b.Y - n.Y) / lb * math.max((p - flat(n)):Dot(db), 0)
			table.insert(line, Vector3.new(p.X, yIn * (1 - w) + yOut * w, p.Z))
			local e = dev * math.sin(math.pi * k / K)
			table.insert(extra, if turn > 0 then { e, 0 } else { 0, e }) -- a right turn's outside is its left
		end
	end
	local na, nb = pts[#pts - 1], pts[#pts]
	local lastLen = flat(nb - na).Magnitude
	table.insert(line, nb - flat(nb - na).Unit * trimEnd - Vector3.new(0, (nb.Y - na.Y) * trimEnd / lastLen, 0))
	table.insert(extra, { 0, 0 })
	-- mitre at every point: the bisector's right and the stretch for a lateral offset
	local mitre = {}
	for j, J in line do
		local din = if j > 1 then flat(J - line[j - 1]).Unit else flat(line[2] - J).Unit
		local dout = if j < #line then flat(line[j + 1] - J).Unit else din
		local bis = (din + dout).Unit
		mitre[j] = { Vector3.new(-bis.Z, 0, bis.X), 1 / math.max(din:Dot(bis), 0.5) }
	end
	local lines = { { -0.35, 0.3, C.yellow }, { 0.35, 0.3, C.yellow } }
	for k = 1, lanesEachWay - 1 do
		table.insert(lines, { LANE * k, 0.35, C.lane })
		table.insert(lines, { -LANE * k, 0.35, C.lane })
	end
	for j = 1, #line - 1 do
		local J0, J1 = line[j], line[j + 1]
		local L = flat(J1 - J0).Magnitude
		if L < 0.05 then
			continue
		end
		local function at(J: Vector3, m, o: number): Vector3 -- lateral offset o at point J, level crosswise
			local p = flat(J) + m[1] * (o * m[2])
			return Vector3.new(p.X, J.Y, p.Z) -- neighbouring pieces share these corners: one seamless surface
		end
		local m0, m1 = mitre[j], mitre[j + 1]
		local x0, x1 = extra[j], extra[j + 1]
		local sl, sr, el, er = at(J0, m0, -h - x0[1]), at(J0, m0, h + x0[2]), at(J1, m1, -h - x1[1]), at(J1, m1, h + x1[2])
		triangle(folders.Roads, sl, sr, er, 1, C.asphalt, Enum.Material.Asphalt)
		triangle(folders.Roads, sl, er, el, 1, C.asphalt, Enum.Material.Asphalt)
		table.insert(roadSegs, { J0, J1, h })
		for _, ln in lines do
			decor(slab(folders.Markings, at(J0, m0, ln[1]), at(J1, m1, ln[1]), ln[2], 0.06, ln[3], 0.06))
		end
		for side = 1, 2 do -- edge lines and parapets follow the widened outside
			local sgn = if side == 1 then -1 else 1
			local o0, o1 = sgn * (h + x0[side]), sgn * (h + x1[side])
			decor(slab(folders.Markings, at(J0, m0, o0 - sgn * 1.2), at(J1, m1, o1 - sgn * 1.2), 0.45, 0.06, C.lane, 0.06))
			if math.max(J0.Y, J1.Y) > 4 then
				slab(folders.Roads, at(J0, m0, o0 + sgn * 0.6), at(J1, m1, o1 + sgn * 0.6), 1.2, walls, C.concrete, walls)
			end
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
	-- thin poles never stop a car dead (arcade driving): lamps, signals and sign posts are pass-through
	decor(part(folders.Props, { Size = Vector3.new(0.6, 16, 0.6), CFrame = base * CFrame.new(0, 8, 0), Color = C.graphite }))
	decor(part(folders.Props, { Size = Vector3.new(0.4, 0.4, 5), CFrame = base * CFrame.new(0, 15.8, -2.5), Color = C.graphite }))
	local head = decor(part(folders.Props, { Size = Vector3.new(1.6, 0.4, 2.4), CFrame = base * CFrame.new(0, 15.6, -5), Color = C.concreteDark }))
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
-- Carto_*: CartoCity Pack by DevPoly3D (CC BY; convert_textured.py), which keeps its own textures.
local SETS = {
	tower = { "Tower_A", "Tower_B", "Tower_C", "Tower_D", "Tower_E" },
	office = { "Office_I", "Office_J", "Office_L", "Office_M", "Office_N", "Carto_Hotel_A", "Carto_Hotel_B", "Carto_Hotel_C",
		"Carto_Hotel_D", "Carto_Hotel_E" },
	shop = { "Shop_A", "Shop_B", "Shop_C", "Shop_D", "Shop_E", "Shop_F", "Shop_G", "Shop_H", "Shop_K", "Carto_Bakery",
		"Carto_Market", "Carto_Gym", "Carto_Supermarket" },
	row = { "Row_A", "Row_B", "Row_C", "Row_D", "Row_E", "Row_F", "Row_G", "Row_H", "Carto_Apt_A", "Carto_Apt_B", "Carto_Apt_C",
		"Carto_Apt_D", "Carto_Apt_E", "Carto_Apt_F" },
	villa = { "Villa_A", "Villa_B", "Villa_C", "Villa_D", "Villa_E", "Villa_F", "Villa_G", "Villa_H", "Villa_I", "Villa_J", "Villa_K",
		"Villa_L", "Villa_M", "Villa_N", "Villa_O", "Villa_P", "Villa_Q", "Villa_R", "Villa_S", "Villa_T", "Villa_U", "Carto_House_A",
		"Carto_House_B", "Carto_House_C", "Carto_House_D", "Carto_House_E", "Carto_House_F", "Carto_House_G", "Carto_House_H",
		"Carto_House_I" },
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
local function placeProp(name: string, palette: string, pos: Vector3, scale: number, r: Random?): Model?
	local t = template(name)
	if not t then
		return nil
	end
	local m = t.Model:Clone()
	local gen: Random = r or rng
	m:PivotTo(CFrame.new(pos) * CFrame.Angles(0, gen:NextNumber(0, 2 * math.pi), 0))
	m:ScaleTo(scale)
	CityParts.Apply(m, palette, gen)
	m.Parent = folders.Props
	return m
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

-- Textured nature models (blender/scripts/convert_textured.py, Quaternius Stylized Nature MegaKit, CC0).
local LEAFY = { "Leafy_A", "Leafy_B", "Leafy_C", "Leafy_E" }
local CONIFER = { "Conifer_A", "Conifer_B", "Conifer_C", "Conifer_D" }
local SHRUB = { "Shrub_A", "Shrub_A", "Shrub_B" } -- the flowering one a third of the time
local BOULDER = { "Boulder_A", "Boulder_B", "Boulder_C" }
local PALM = { "Palm_A", "Palm_B", "Palm_C", "Palm_D" } -- "Palm Trees" by yadrogames (CC BY, CREDITS.md)

local function pick(set: { string }, gen: Random): string
	return set[gen:NextInteger(1, #set)]
end

-- Kinds by place: conifers take over past the city edge, broadleaf trees in the streets and parks.
local function tree(pos: Vector3, r: Random?): Model?
	local gen: Random = r or rng
	local far = math.max(math.abs(pos.X), math.abs(pos.Z)) > 940
	local set = if far and gen:NextNumber() < 0.55 then CONIFER else LEAFY
	local m = placeProp(pick(set, gen), "nature", pos, gen:NextNumber(0.8, 1.1), r)
	if m then
		return m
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
	return nil
end

local function bush(pos: Vector3, r: Random?, scale: number?)
	local gen: Random = r or rng
	placeProp(pick(SHRUB, gen), "nature", pos, scale or gen:NextNumber(1.2, 1.6), r)
end

local function boulder(pos: Vector3, r: Random?)
	local gen: Random = r or rng
	placeProp(pick(BOULDER, gen), "nature", pos, gen:NextNumber(0.6, 1.3), r)
end

-- Street furniture models (convert_textured.py, "Street_*"; CREDITS.md): placed by `cf`, footprint
-- centred on it, front (-Z) along its look vector. Ghost props like the trees; nil if not uploaded.
local function streetProp(name: string, cf: CFrame, r: Random?): Model?
	local t = template(name)
	if not t then
		return nil
	end
	local m = t.Model:Clone()
	m:PivotTo(cf * CFrame.new(-(t.Lo.X + t.Hi.X) / 2, 0, -(t.Lo.Z + t.Hi.Z) / 2))
	CityParts.Apply(m, "nature", r or rng)
	m.Parent = folders.Props
	return m
end

-- The bench model with an invisible seat on its slats (top 2.07) for PedestrianController's sitters.
local function benchModel(cf: CFrame, r: Random?): boolean
	if not streetProp("Street_Bench", cf, r) then
		return false
	end
	CollectionService:AddTag(decor(part(folders.Props, { Name = "Seat", Size = Vector3.new(6, 0.4, 2), CFrame = cf * CFrame.new(0, 1.87, 0), Transparency = 1, CastShadow = false })), "SR_Bench")
	return true
end

-- What stands at the kerb where street trees used to: a planter with a shrub, or (`extra`) a bike
-- rack, parked bikes, a mailbox, a newspaper stand or a hot dog cart. `road`: towards the road.
local KERB_EXTRAS = { "Street_BikeRack", "Street_Bikes", "Street_Mailbox", "Street_News", "Street_BikeRack", "Street_HotDog" }
local function kerbside(pos: Vector3, road: Vector3, extra: boolean, r: Random?)
	local gen: Random = r or rng
	local name = if extra then pick(KERB_EXTRAS, gen) else "Street_Planter"
	if not streetProp(name, CFrame.lookAt(pos, pos - road), gen) and not extra then -- fronts face the pavement
		bush(pos, gen)
	end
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


-- One anchor per district (Shared/Districts): the grid splits into Neon Market (north-west),
-- Old Town (south-west) and Downtown (east); the Hub block and the expressway loop override by
-- radius; Airport (north) and Coast (south) take everything past the ring on their side.
local ANCHORS: { Districts.Anchor } = {} -- filled in Build (OrganicCity's districts, the hub, the outside ones)
local function setAnchors(hub: Vector3)
	table.clear(ANCHORS)
	table.insert(ANCHORS, { Id = "surge_hub", Position = hub, Radius = 150 })
	for _, a in OrganicCity.Anchors() do
		table.insert(ANCHORS, a)
	end
	table.insert(ANCHORS, { Id = "expressway", Position = Vector3.new(2300, ROAD_Y, -700), Radius = 850 })
	table.insert(ANCHORS, { Id = "airport", Position = Vector3.new(0, ROAD_Y, -2200) })
	table.insert(ANCHORS, { Id = "coast", Position = Vector3.new(0, ROAD_Y, 2000) })
end

-- The lit brand sign on one face of a sign part: amber letters that glow (no light influence).
local function hubSign(p: BasePart, facing: Vector3, text: string)
	local best, face = -2, Enum.NormalId.Front
	for _, n in Enum.NormalId:GetEnumItems() do
		local d = p.CFrame:VectorToWorldSpace(Vector3.FromNormalId(n)):Dot(facing)
		if d > best then
			best, face = d, n
		end
	end
	local gui = Instance.new("SurfaceGui")
	gui.Face = face
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = 24
	gui.LightInfluence = 0
	gui.Brightness = 2.2
	local label = Instance.new("TextLabel")
	label.Size = UDim2.fromScale(0.86, 0.8)
	label.AnchorPoint = Vector2.new(0.5, 0.5)
	label.Position = UDim2.fromScale(0.5, 0.5)
	label.BackgroundTransparency = 1
	label.TextColor3 = C.amber
	label.Text = text
	label.TextScaled = true
	label.FontFace = Font.new("rbxasset://fonts/families/GothamSSm.json", Enum.FontWeight.Heavy, Enum.FontStyle.Italic)
	label.Parent = gui
	gui.Parent = p
end

-- The Surge Hub on its block: `kerb` stands on the kerb looking out over the street. The garage
-- sits back from the street, its forecourt holds the spawn and the car pad (parallel to the street).
local function buildHub(kerb: CFrame)
	local back = -kerb.LookVector -- from the street into the block
	local along = kerb.RightVector
	local at = function(x: number, z: number): Vector3 -- x along the street, z into the block from the kerb
		local p = kerb.Position + along * x + back * z
		return Vector3.new(p.X, WALK_Y, p.Z)
	end
	local hub = placeModel("SurgeHub", "hub", at(0, 58), -back, folders.Buildings)
	if hub then
		local band = hub:FindFirstChild("SignBand", true) :: BasePart?
		local pylon = hub:FindFirstChild("SignPylon", true) :: BasePart?
		if band then
			hubSign(band, -back, "SURGE RUSH")
		end
		if pylon then
			hubSign(pylon, -back, "S\nU\nR\nG\nE")
		end
	end
	-- forecourt paving
	part(folders.Blocks, { Size = Vector3.new(150, 1, 46), CFrame = CFrame.lookAt(at(0, 34) - Vector3.new(0, 0.5, 0), at(0, 34) - Vector3.new(0, 0.5, 0) - back),
		Color = C.sidewalk, Material = Enum.Material.Concrete })

	local spawn = part(folders.Hub, {
		ClassName = "SpawnLocation",
		Size = Vector3.new(12, 1, 12),
		CFrame = CFrame.new(at(-40, 40)),
		Color = C.offwhite,
	})
	spawn.Neutral = true
	spawn.Duration = 0

	-- Garage pad + kiosk (the car spawns here, parallel to the street)
	local padCF = CFrame.lookAt(at(20, 30) + Vector3.new(0, 0.1 - WALK_Y + ROAD_Y + 0.6, 0), at(60, 30) + Vector3.new(0, 0.1 - WALK_Y + ROAD_Y + 0.6, 0))
	local pad = part(folders.Hub, { Size = Vector3.new(10, 0.2, 22), CFrame = padCF, Color = C.graphite })
	decor(pad)
	for _, x in { -5.3, 5.3 } do
		decor(part(folders.Hub, { Size = Vector3.new(0.6, 0.25, 22), CFrame = padCF * CFrame.new(x, 0, 0), Color = C.amber, Material = Enum.Material.Neon }))
	end
	MapBuilder.HubPadCFrame = padCF
	workspace:SetAttribute("HubPad", padCF) -- the home screen parks your car here (HomeController)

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
	setAnchors(at(0, 40))
end


-- A trip destination (TripService): riders are dropped at the kerb of the road nearest `pos`.
local function landmarkAnchor(pos: Vector3, place: string)
	local a = decor(part(folders.Props, { Name = "LandmarkAnchor", Size = Vector3.one, CFrame = CFrame.new(pos), Transparency = 1, CastShadow = false }))
	a:SetAttribute("Place", place)
	CollectionService:AddTag(a, "SR_Landmark")
end

-- The model's sign band (its Accent part) gets `text` on its front.
local function signBand(m: Model, text: string)
	local band = m:FindFirstChild("Accent")
	if band and band:IsA("BasePart") then
		sign(band, Enum.NormalId.Front, text, C.graphite, C.offwhite)
	end
end

-- A name board on two posts standing at `pos`, text both sides (a downloaded landmark has no sign band).
local function postSign(pos: Vector3, facing: Vector3, text: string, fg: Color3, bg: Color3)
	local cf = CFrame.lookAt(pos, pos + facing)
	for _, x in { -11, 11 } do
		part(folders.Props, { Size = Vector3.new(1, 14, 1), CFrame = cf * CFrame.new(x, 7, 0), Color = C.graphite })
	end
	local board = part(folders.Props, { Size = Vector3.new(28, 6, 1), CFrame = cf * CFrame.new(0, 16, 0), Color = bg })
	sign(board, Enum.NormalId.Front, text, fg, bg)
	sign(board, Enum.NormalId.Back, text, fg, bg)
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
local function signalHead(c: Vector3, d: Vector3, size: number?)
	local heading = -d
	local right = Vector3.new(-heading.Z, 0, heading.X)
	local half = (size or GRID_ROAD) / 2
	local base = c + d * (half + 3) + right * (half + 3)
	base = Vector3.new(base.X, 0, base.Z)
	local head = Instance.new("Model")
	head.Name = "Signal"
	head:SetAttribute("Axis", if math.abs(d.Z) > 0.5 then "NS" else "EW")
	local face = CFrame.lookAt(base, base + d) -- looks back along the arm, at the cars coming in
	-- face's RightVector points from the corner back over the road
	decor(part(head, { Size = Vector3.new(0.8, 16, 0.8), CFrame = face * CFrame.new(0, 8, 0), Color = C.graphite }))
	decor(part(head, { Size = Vector3.new(11, 0.5, 0.5), CFrame = face * CFrame.new(5.5, 15.6, 0), Color = C.graphite }))
	local box = face * CFrame.new(9, 13.4, 0)
	decor(part(head, { Size = Vector3.new(1.8, 5, 1.4), CFrame = box, Color = C.graphite }))
	for k, name in { "Red", "Amber", "Green" } do
		decor(part(head, { Name = name, Size = Vector3.new(1.1, 1.1, 0.3), CFrame = box * CFrame.new(0, 3 - k * 1.5, -0.75), Color = Color3.fromRGB(34, 36, 40), CastShadow = false }))
	end
	head.ModelStreamingMode = Enum.ModelStreamingMode.Atomic
	CollectionService:AddTag(head, "SR_Signal")
	head.Parent = folders.Props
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
	-- OrganicCity links the city's streets to the ring nodes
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
	local line = {}
	for i = 1, #pts - 1 do
		link(pts[i][1], pts[i + 1][1])
	end
	for _, p in pts do
		table.insert(line, p[2])
	end
	deckChain(line, half("r_E"), half("r_NE"), 3, 3.5)
end

-- A road ending at a square junction (centre `node`, `size` across) at an angle leaves a sliver
-- between its square end and the junction's edge on one side: fill it with a flat triangle.
local function fillJunctionGap(node: Vector3, size: number, endCentre: Vector3, dir: Vector3, halfWidth: number)
	local function inside(p: Vector3): boolean
		return math.abs(p.X - node.X) <= size / 2 + 0.01 and math.abs(p.Z - node.Z) <= size / 2 + 0.01
	end
	local function edge(from: Vector3, to: Vector3): Vector3 -- from inside, to outside (or the reverse): the crossing
		local a, b = from, to
		for _ = 1, 30 do
			local m = (a + b) / 2
			if inside(m) == inside(from) then
				a = m
			else
				b = m
			end
		end
		return (a + b) / 2
	end
	local d = Vector3.new(dir.X, 0, dir.Z).Unit -- towards the node
	local right = Vector3.new(-d.Z, 0, d.X)
	for _, s in { -1, 1 } do
		local corner = endCentre + right * (s * halfWidth)
		if not inside(corner) then
			local f = edge(endCentre, corner)
			local g = edge(corner, corner + d * size)
			triangle(folders.Roads, corner, f, g, 1, C.asphalt, Enum.Material.Asphalt)
		end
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
		if i == 1 and not RB[ids[1]] then
			fillJunctionGap(a, graphNodes[ids[1]].Width, a + dir * trimA, -dir, width / 2)
		end
		if i == #ids - 1 and not RB[ids[#ids]] then
			fillJunctionGap(b, graphNodes[ids[#ids]].Width, b - dir * trimB, dir, width / 2)
		end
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
				placeProp(pick(PALM, rng), "nature", Vector3.new(p.X, 0, p.Z), rng:NextNumber(0.9, 1.15))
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
local function buildOutskirts(): { string }
	return curvedRoad("o_", "r_W", {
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
		else -- the downloaded terminal: its name on posts on the forecourt beside it
			postSign(Vector3.new(-120, WALK_Y, kerb - 14), Vector3.new(0, 0, 1), "SURGE CITY AIRPORT", C.graphite, C.yellow)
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

-- A row of `style` buildings along the kerb line a->b (flat), fronts set back from it, facing
-- the road (`facing`); a model that would hit anything already there is left out. Urban rows
-- stand on a paved forecourt (top WALK_Y) from the pavement back past their deepest model.
-- Returns that depth.
local function beltRow(a: Vector3, b: Vector3, facing: Vector3, style: string, maxStrip: number?): number
	local s = BELT_ROWS[style]
	local setback = if s.urban then 18 else 26
	local land, lift = -facing, Vector3.new(0, if s.urban then WALK_Y else 0, 0)
	local acrossX = math.abs(facing.Z) > 0.5 -- the row runs along X
	local depth = fillRow(a + land * setback + lift, b + land * setback + lift, facing, s.set, s.palette, s.gap0, s.gap1, function(c, w, d)
		return not blocked(c.X, c.Z, if acrossX then w / 2 else d / 2, if acrossX then d / 2 else w / 2, -0.5)
	end, rng2)
	if s.urban and depth > 0 then
		local w = math.min(setback - PAVE + depth + 4, maxStrip or math.huge) -- maxStrip: stop short of the row behind
		if w > 1 then
			strip(a + land * PAVE, b + land * PAVE, land, w, WALK_Y, C.sidewalk, Enum.Material.Concrete)
		end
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
			kerbside(p + out * 5, -out, k % 3 == 2, rng2)
		end
	end
end

-- Trees on open ground in [x0, x1] x [z0, z1]: woods where the noise (+ bias) is high, planted
-- closer than `spacing`; open meadow elsewhere with a lone tree now and then. Grouped like real
-- woods and fields, not an even carpet.
local function scatter(x0: number, x1: number, z0: number, z1: number, spacing: number, bias: number)
	local step = spacing * 0.7
	for x = x0, x1, step do
		for z = z0, z1, step do
			local px, pz = x + rng2:NextNumber(-0.5, 0.5) * step, z + rng2:NextNumber(-0.5, 0.5) * step
			local n = math.noise(px / 330, pz / 330, 0.37) + bias
			local lone = rng2:NextNumber() < 0.035
			if (n > 0.2 or (lone and n > -0.3)) and not blocked(px, pz, 3, 3, 4) then
				local m = tree(Vector3.new(px, 0, pz), rng2)
				if m then
					CollectionService:AddTag(m, "SR_Thin") -- phones show every other one (AmbientController)
				end
			elseif n > 0 and rng2:NextNumber() < 0.08 and not blocked(px, pz, 6, 6, 4) then -- boulders at the woods' edges
				boulder(Vector3.new(px, 0, pz), rng2)
			end
		end
	end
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

local yardAt: { Vector3 }? = nil -- { centre, out, dir } of the container yard


-- ── Outside the ring: verges, lamps, billboards, farmland, wind turbines, the airport's car park
-- and a teaser skyline where Skyline Heights will go ──
local BILLBOARDS = {
	"SURGE RUSH · DRIVE. EARN. REPEAT.",
	"SKYLINE HEIGHTS · COMING SOON",
	"NEON MARKET · OPEN ALL NIGHT",
	"FLY SURGE CITY AIRPORT",
	"CENTRAL MALL · NEXT EXIT",
	"OLD TOWN CANAL TOURS",
	"VOLT ENERGY",
	"NOODLE KING",
	"SKYLINE FM 101.3",
	"PIXEL PHONES",
	"FRESHMART",
}
local fieldCells: { Vector3 } = {} -- centres of the planted fields (170 x 150)
local FIELDS = { Color3.fromHex("D9B44A"), Color3.fromHex("7FA44A"), Color3.fromHex("8A6A4A"), Color3.fromHex("B7C46A"), Color3.fromHex("A7894E") }

local function billboard(pos: Vector3, facing: Vector3, height: number, text: string)
	for _, s in { -1, 1 } do
		local p = pos + Vector3.new(-facing.Z, 0, facing.X) * (s * 12)
		decor(part(folders.Props, { Size = Vector3.new(1.2, height, 1.2), CFrame = CFrame.new(p + Vector3.new(0, height / 2, 0)), Color = C.graphite }))
	end
	local top = pos + Vector3.new(0, height + 9, 0)
	local board = part(folders.Props, { Size = Vector3.new(36, 18, 1), CFrame = CFrame.lookAt(top, top + facing), Color = C.graphite })
	if not CityDressing.Poster(board, Enum.NormalId.Front, text) then
		sign(board, Enum.NormalId.Front, text, C.offwhite, C.graphite)
	end
	nightGlow(decor(part(folders.Props, { Size = Vector3.new(36, 0.4, 2), CFrame = CFrame.lookAt(top + Vector3.new(0, 9.4, 0), top + Vector3.new(0, 9.4, 0) + facing), Color = C.graphite })), C.lampGlow)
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
			table.insert(fieldCells, Vector3.new(cx, 0, cz))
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
	decor(part(folders.Props, { Size = Vector3.new(0.8, 12, 0.8), CFrame = CFrame.new(pickup + Vector3.new(0, 6, 0)), Color = C.graphite }))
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
	-- windbreaks: a line of trees along the fields' north and outer edges
	for _, f in { { 1600, 2250, -1300, 1 }, { -2250, -1620, -1050, -1 } } do
		for x = f[1], f[2], 15 do
			if not blocked(x, f[3] - 12, 3, 3, 2) then
				tree(Vector3.new(x, 0, f[3] - 12), rng2)
			end
		end
	end
	-- an orchard by the farm: trees in straight rows
	local orchard = freeSpot(Vector3.new(-1830, 0, -330), Vector3.new(0, 0, 1), 60, 50)
	if orchard then
		keepClear(orchard.X - 60, orchard.X + 60, orchard.Z - 50, orchard.Z + 50)
		for i = -3, 3 do
			for j = -2, 2 do
				placeProp("Leafy_E", "nature", orchard + Vector3.new(i * 17, 0, j * 19), 0.7, rng2)
			end
		end
	end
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
			decor(part(folders.Props, { Name = "Umbrella", Size = Vector3.new(0.5, 9, 0.5), CFrame = CFrame.new(p + Vector3.new(0, 4.5, 0)), Color = C.offwhite }))
			decor(part(folders.Props, { Name = "Umbrella", Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.6, 11, 11), CFrame = CFrame.new(p + Vector3.new(0, 9, 0)) * CFrame.Angles(0, 0, math.pi / 2), Color = shades[rng2:NextInteger(1, #shades)] }))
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
	local seaDepth = 4000 - SEA_Z -- out past Lookout Isle (Island)
	terrain:FillBlock(CFrame.new(0, -6, SEA_Z + seaDepth / 2), Vector3.new(6400, 12, seaDepth), Enum.Material.Water)
	terrain:FillBlock(CFrame.new(0, -6, SEA_Z - 30), Vector3.new(6400, 12, 60), Enum.Material.Sand)
	shape("Water", Vector3.new(0, 0, SEA_Z + seaDepth / 2), 6400, seaDepth)
end

-- ── Lively pass: landmarks, life and finished ends (second design review, 2026-12-19) ──
-- Everything here is added after the rest of the map, from its own generator, so nothing built
-- earlier moves. Ground it needs is checked with blocked(); a miss warns (the city check counts
-- warnings) and that piece is left out. Trees, palms and umbrellas on ground it takes are removed
-- at the end (clearProps).
local rng3 = Random.new(20261219)
local clearers: { (Vector3) -> boolean } = {}
local function clearRect(x0: number, x1: number, z0: number, z1: number)
	table.insert(clearers, function(p: Vector3): boolean
		return p.X > x0 and p.X < x1 and p.Z > z0 and p.Z < z1
	end)
end
local function clearBand(a: Vector3, b: Vector3, halfWidth: number) -- along a->b (flat)
	local ab = Vector3.new(b.X - a.X, 0, b.Z - a.Z)
	local len, dir = ab.Magnitude, ab.Unit
	table.insert(clearers, function(p: Vector3): boolean
		local ap = Vector3.new(p.X - a.X, 0, p.Z - a.Z)
		local t = ap:Dot(dir)
		return t > -halfWidth and t < len + halfWidth and (ap - dir * t).Magnitude < halfWidth
	end)
end
local function hill(centre: Vector3, radius: number, material: Enum.Material)
	Workspace.Terrain:FillBall(centre, radius, material)
	table.insert(clearers, function(p: Vector3): boolean -- a tree whose foot is under the hill
		return (p - centre).Magnitude < radius
	end)
end
local function free(what: string, cx: number, cz: number, hx: number, hz: number, margin: number): boolean
	if blocked(cx, cz, hx, hz, margin) then
		warn(`[MapBuilder] {what}: no room at {math.round(cx)}, {math.round(cz)} (left out)`)
		return false
	end
	return true
end
local CLEARABLE = { Umbrella = true, Street_Planter = true }
for _, set in { LEAFY, CONIFER, SHRUB, BOULDER, PALM, KERB_EXTRAS } do
	for _, name in set do
		CLEARABLE[name] = true
	end
end
local function clearProps()
	for _, m in folders.Props:GetChildren() do
		if CLEARABLE[m.Name] then
			local p = if m:IsA("Model") then m:GetPivot().Position elseif m:IsA("BasePart") then m.Position else nil
			if p then
				for _, hit in clearers do
					if hit(p) then
						m:Destroy()
						break
					end
				end
			end
		end
	end
end

-- Skyline Heights: a fenced building site round the teaser towers, with tower cranes over them.
local function skylineSite()
	local lo, hi, top = Vector3.one * math.huge, -Vector3.one * math.huge, 0
	for _, m in folders.Buildings:GetChildren() do
		if m:IsA("Model") then
			local p = m:GetPivot().Position
			if p.X > 2250 and p.Z < -1900 then
				local cf, size = m:GetBoundingBox()
				lo = lo:Min(cf.Position - size / 2)
				hi = hi:Max(cf.Position + size / 2)
				top = math.max(top, cf.Position.Y + size.Y / 2)
			end
		end
	end
	if lo.X > hi.X then
		return
	end
	local x0, x1, z0, z1 = lo.X - 30, hi.X + 30, lo.Z - 30, hi.Z + 30
	local cx, cz = (x0 + x1) / 2, (z0 + z1) / 2
	clearRect(x0 - 4, x1 + 4, z0 - 4, z1 + 4)
	decor(part(folders.Blocks, { Size = Vector3.new(x1 - x0, 0.2, z1 - z0), CFrame = CFrame.new(cx, 0.1, cz), Color = Color3.fromHex("9C9388"), Material = Enum.Material.Concrete }))
	-- hoarding round it, the gate in the south side facing the expressway
	local function hoard(a: Vector3, b: Vector3)
		local mid, len = (a + b) / 2, (b - a).Magnitude
		local cf = CFrame.lookAt(mid + Vector3.new(0, 4, 0), mid + Vector3.new(0, 4, 0) + (b - a).Unit)
		part(folders.Props, { Size = Vector3.new(1, 8, len), CFrame = cf, Color = C.graphite })
		decor(part(folders.Props, { Size = Vector3.new(1.2, 0.8, len), CFrame = cf * CFrame.new(0, 3.6, 0), Color = C.amber }))
		return cf, len
	end
	hoard(Vector3.new(x0, 0, z0), Vector3.new(x1, 0, z0))
	hoard(Vector3.new(x0, 0, z0), Vector3.new(x0, 0, z1))
	hoard(Vector3.new(x1, 0, z0), Vector3.new(x1, 0, z1))
	for _, s in { -1, 1 } do
		local cf, len = hoard(Vector3.new(cx + s * 20, 0, z1), Vector3.new(cx + s * (x1 - x0) / 2, 0, z1))
		local board = decor(part(folders.Props, { Size = Vector3.new(1.3, 6, math.min(60, len - 8)), CFrame = cf * CFrame.new(0, 0, 0), Color = C.graphite }))
		sign(board, Enum.NormalId.Right, "SKYLINE HEIGHTS · COMING SOON", C.amber, C.graphite)
		sign(board, Enum.NormalId.Left, "SKYLINE HEIGHTS · COMING SOON", C.amber, C.graphite)
		-- the closed gate: a striped barrier arm
		decor(part(folders.Props, { Size = Vector3.new(19, 1, 1), CFrame = CFrame.new(cx + s * 10, 3.5, z1), Color = if s < 0 then C.amber else C.offwhite }))
	end
	-- tower cranes: the first three free spots round the inside of the fence, jibs over the towers
	local h = top + 30
	local placed = 0
	for _, f in { { 0.15, 0.85 }, { 0.85, 0.2 }, { 0.5, 0.95 }, { 0.1, 0.1 }, { 0.9, 0.9 }, { 0.5, 0.05 } } do
		if placed >= 3 then
			break
		end
		local mx, mz = x0 + 14 + f[1] * (x1 - x0 - 28), z0 + 14 + f[2] * (z1 - z0 - 28)
		if blocked(mx, mz, 4, 4, 3) then
			continue
		end
		placed += 1
		local yellow = Color3.fromHex("E8B020")
		local toward = Vector3.new(cx - mx, 0, cz - mz).Unit
		part(folders.Props, { Size = Vector3.new(5, h, 5), CFrame = CFrame.new(mx, h / 2, mz), Color = yellow, Material = Enum.Material.Metal })
		local topAt = Vector3.new(mx, h + 2, mz)
		local frame = CFrame.lookAt(topAt, topAt + toward)
		decor(part(folders.Props, { Size = Vector3.new(3, 3, 110), CFrame = frame * CFrame.new(0, 0, -55), Color = yellow, Material = Enum.Material.Metal }))
		decor(part(folders.Props, { Size = Vector3.new(3, 3, 34), CFrame = frame * CFrame.new(0, 0, 17), Color = yellow, Material = Enum.Material.Metal }))
		decor(part(folders.Props, { Size = Vector3.new(6, 6, 8), CFrame = frame * CFrame.new(0, -1, 30), Color = C.concreteDark }))
		decor(part(folders.Props, { Size = Vector3.new(5, 5, 6), CFrame = frame * CFrame.new(0, -4.5, -3), Color = C.offwhite }))
		decor(part(folders.Props, { Size = Vector3.new(2, 9, 2), CFrame = frame * CFrame.new(0, 6, 0), Color = yellow, Material = Enum.Material.Metal }))
		local hookAt = frame * CFrame.new(0, 0, -60 - placed * 12)
		local drop = h - 45
		decor(part(folders.Props, { Size = Vector3.new(0.3, drop, 0.3), CFrame = hookAt * CFrame.new(0, -drop / 2, 0), Color = C.graphite }))
		decor(part(folders.Props, { Size = Vector3.new(2.4, 2, 2.4), CFrame = hookAt * CFrame.new(0, -drop - 1, 0), Color = C.amber }))
		nightGlow(decor(part(folders.Props, { Size = Vector3.new(1.4, 1.4, 1.4), CFrame = frame * CFrame.new(0, 2.2, -109), Color = C.graphite })), Color3.fromHex("FF4A3A"))
	end
end

-- Coast: a lighthouse at the pier's sea end, surf shacks on the sand, sailboats offshore and
-- rocky headlands where the beach meets the map's edges.
local function coastLife()
	local pier = folders.Props:FindFirstChild("Pier")
	local deck = pier and pier:FindFirstChild("Deck")
	if deck and deck:IsA("BasePart") then
		local base = Vector3.new(deck.Position.X, deck.Position.Y + deck.Size.Y / 2, deck.Position.Z + deck.Size.Z / 2 - 9)
		part(folders.Props, { Size = Vector3.new(9, 22, 9), CFrame = CFrame.new(base + Vector3.new(0, 11, 0)), Color = C.offwhite })
		for _, y in { 6, 15 } do
			decor(part(folders.Props, { Size = Vector3.new(9.4, 1.8, 9.4), CFrame = CFrame.new(base + Vector3.new(0, y, 0)), Color = C.amber }))
		end
		part(folders.Props, { Size = Vector3.new(11, 0.8, 11), CFrame = CFrame.new(base + Vector3.new(0, 22.4, 0)), Color = C.graphite })
		part(folders.Props, { Size = Vector3.new(6, 4, 6), CFrame = CFrame.new(base + Vector3.new(0, 24.8, 0)), Color = C.glassBlue, Material = Enum.Material.Glass, Transparency = 0.3 })
		nightGlow(decor(part(folders.Props, { Size = Vector3.new(3.4, 2.6, 3.4), CFrame = CFrame.new(base + Vector3.new(0, 24.8, 0)), Color = C.offwhite })), C.amber)
		part(folders.Props, { Size = Vector3.new(7, 1.6, 7), CFrame = CFrame.new(base + Vector3.new(0, 27.6, 0)), Color = C.graphite })
	end
	for i, x in { -640, 960 } do
		local p = Vector3.new(x, 0, SEA_Z - 38)
		clearRect(x - 14, x + 14, SEA_Z - 56, SEA_Z - 20)
		part(folders.Props, { Size = Vector3.new(14, 9, 10), CFrame = CFrame.new(p + Vector3.new(0, 4.5, 0)), Color = if i == 1 then Color3.fromHex("A8D8D0") else Color3.fromHex("F4C2A1") })
		part(folders.Props, { Size = Vector3.new(17, 0.6, 14), CFrame = CFrame.new(p + Vector3.new(0, 9.3, -1)), Color = C.offwhite })
		part(folders.Props, { Size = Vector3.new(12, 1, 2), CFrame = CFrame.new(p + Vector3.new(0, 3.5, -5.6)), Color = Color3.fromHex("8B6B4A") }) -- counter
		local board = decor(part(folders.Props, { Size = Vector3.new(10, 2, 0.3), CFrame = CFrame.new(p + Vector3.new(0, 7.6, -5.2)), Color = C.graphite }))
		sign(board, Enum.NormalId.Front, "SURF · SNACKS", C.amber, C.graphite)
	end
	-- sailboats: each client sails its copy round a circle about here (AmbientController)
	for i, b in { { -900, 2330 }, { -260, 2420 }, { 1100, 2360 } } do
		local frame = CFrame.new(b[1], 0, b[2]) * CFrame.Angles(0, rng3:NextNumber(0, 2 * math.pi), 0)
		local boat = Instance.new("Model")
		boat.Name = "Sailboat"
		decor(part(boat, { Size = Vector3.new(6, 2.2, 18), CFrame = frame * CFrame.new(0, 0.6, 0), Color = C.offwhite }))
		decor(part(boat, { Size = Vector3.new(4, 1.6, 6), CFrame = frame * CFrame.new(0, 2.4, 3), Color = Color3.fromHex("3F7FA8") }))
		decor(part(boat, { Size = Vector3.new(0.5, 16, 0.5), CFrame = frame * CFrame.new(0, 9.5, -2), Color = C.graphite }))
		decor(part(boat, { ClassName = "WedgePart", Size = Vector3.new(0.3, 13, 8), CFrame = frame * CFrame.new(0, 9, -6.4), Color = C.offwhite }))
		boat.WorldPivot = frame
		boat:SetAttribute("Centre", Vector3.new(b[1], 0, b[2]))
		boat:SetAttribute("Radius", 100 + 15 * i)
		boat:SetAttribute("Period", 150 + 30 * i)
		boat:SetAttribute("Phase", i / 3)
		boat.ModelStreamingMode = Enum.ModelStreamingMode.Persistent
		CollectionService:AddTag(boat, "SR_Boat")
		boat.Parent = folders.Props
	end
	-- the Ferris wheel on the sand east of the pier, facing the coast road; each client turns its
	-- copy of the wheel (AmbientController, tag SR_Spin)
	local FERRIS_AXLE = 54.45 -- the hub's height over FerrisBase's pivot (convert_textured.py: 1.21 source units x scale 45)
	local fx, fz = PIER_X + 140, SEA_Z - 35 -- the beach strip is kept clear for the sand's own things (no blocked() check)
	do
		clearRect(fx - 45, fx + 45, SEA_Z - 62, SEA_Z)
		local base = placeModel("FerrisBase", "nature", Vector3.new(fx, 0, fz - 12), Vector3.new(0, 0, -1), folders.Props)
		local t = template("FerrisWheel")
		if base and t then
			local wheel = t.Model:Clone()
			local axle = base:GetPivot() * CFrame.new(0, FERRIS_AXLE, 0)
			wheel:PivotTo(axle)
			CityParts.Apply(wheel, "nature", rng3)
			for _, d in wheel:GetDescendants() do
				if d:IsA("BasePart") then
					decor(d)
				end
			end
			wheel:SetAttribute("Axle", axle)
			wheel:SetAttribute("Period", 90)
			wheel.ModelStreamingMode = Enum.ModelStreamingMode.Persistent
			CollectionService:AddTag(wheel, "SR_Spin")
			wheel.Parent = folders.Props
			landmarkAnchor(Vector3.new(fx, 0, fz), "Ferris Wheel")
		end
		-- the fun park beside it: a carousel and a circus tent on the sand, entrances to the coast road
		for i, name in { "Carousel", "CircusTent" } do
			local x = fx + 40 + i * 50
			clearRect(x - 26, x + 26, SEA_Z - 62, SEA_Z)
			placeModel(name, "nature", Vector3.new(x, 0, SEA_Z - 56), Vector3.new(0, 0, -1), folders.Props)
		end
	end
	for _, s in { -1, 1 } do
		hill(Vector3.new(s * 3080, -50, SEA_Z + 10), 150, Enum.Material.Rock)
		hill(Vector3.new(s * 2900, -70, SEA_Z - 60), 110, Enum.Material.Rock)
	end
end

-- Airport: runway edge lights, a windsock, fuel tanks by the hangars and two jump ramps on the
-- open apron (the runway stays clear for chases).
local function airportLife()
	-- the airliner that lands and takes off: parked out of sight here; each client flies its own
	-- copy (AmbientController, Shared/FlightPath). Ghost parts: nothing on the runway to hit.
	local jet = template("Airliner")
	if jet then
		local m = jet.Model:Clone()
		m.Name = "FlyingAirliner"
		CityParts.Apply(m, "airport", rng3)
		for _, d in m:GetDescendants() do
			if d:IsA("BasePart") then
				decor(d)
			end
		end
		m:SetAttribute("RunwayZ", -2660)
		m:SetAttribute("GroundY", ROAD_Y)
		m:PivotTo(CFrame.new(0, -2000, -2660))
		m.ModelStreamingMode = Enum.ModelStreamingMode.Persistent -- seen from anywhere in the sky
		CollectionService:AddTag(m, "SR_Flight")
		m.Parent = folders.Props
	end
	for x = -380, 1780, 90 do
		for _, z in { -2603.5, -2716.5 } do
			nightGlow(decor(part(folders.Markings, { Size = Vector3.new(1.4, 0.4, 1.4), CFrame = CFrame.new(x, ROAD_Y + 0.2, z), Color = C.offwhite })), C.amber)
		end
	end
	local sock = Vector3.new(1000, 0, -2578)
	clearRect(sock.X - 8, sock.X + 8, sock.Z - 8, sock.Z + 8)
	part(folders.Props, { Size = Vector3.new(0.5, 14, 0.5), CFrame = CFrame.new(sock + Vector3.new(0, 7, 0)), Color = C.offwhite })
	local cone = CFrame.new(sock + Vector3.new(0, 13, 0)) * CFrame.Angles(0, math.rad(200), 0) * CFrame.Angles(math.rad(-8), 0, 0)
	decor(part(folders.Props, { Size = Vector3.new(2.4, 2.4, 4), CFrame = cone * CFrame.new(0, 0, -2), Color = Color3.fromHex("F26B2A") }))
	decor(part(folders.Props, { Size = Vector3.new(1.8, 1.8, 4), CFrame = cone * CFrame.new(0, -0.1, -6), Color = C.offwhite }))
	for i = 0, 1 do
		local spot = freeSpot(Vector3.new(-720, 0, -2235 + i * 30), Vector3.new(-1, 0, 0), 9, 9)
		if spot then
			part(folders.Buildings, { Shape = Enum.PartType.Cylinder, Size = Vector3.new(14, 16, 16), CFrame = CFrame.new(spot + Vector3.new(0, 7, 0)) * CFrame.Angles(0, 0, math.pi / 2), Color = C.offwhite })
			decor(part(folders.Buildings, { Shape = Enum.PartType.Cylinder, Size = Vector3.new(1.2, 16.4, 16.4), CFrame = CFrame.new(spot + Vector3.new(0, 11, 0)) * CFrame.Angles(0, 0, math.pi / 2), Color = C.amber }))
			shape("Building", spot, 16, 16)
		else
			warn("[MapBuilder] airport fuel tank: no room (left out)")
		end
	end
	-- ramps: WedgePart's slope rises towards its back (+Z), so its front faces the run-up
	for _, r in { { 360, 1 }, { -360, -1 } } do
		local at, go = Vector3.new(r[1], ROAD_Y + 2.5, -2470), Vector3.new(r[2], 0, 0)
		local cf = CFrame.lookAt(at, at - go)
		part(folders.Props, { ClassName = "WedgePart", Name = "JumpRamp", Size = Vector3.new(16, 5, 26), CFrame = cf, Color = C.concreteDark, Material = Enum.Material.Metal })
		for _, s in { -1, 1 } do
			decor(part(folders.Props, { ClassName = "WedgePart", Size = Vector3.new(0.3, 5.2, 26.2), CFrame = cf * CFrame.new(s * 8.1, 0.05, 0), Color = C.amber }))
		end
		decor(part(folders.Markings, { Size = Vector3.new(0.6, 0.06, 40), CFrame = CFrame.lookAt(at - go * 33 - Vector3.new(0, 2.47, 0), at - go * 34 - Vector3.new(0, 2.47, 0)), Color = C.amber }))
	end
end

-- Belt: a gantry crane over the container yard.
local function yardCrane()
	local yard = yardAt
	local t = template("Container_A")
	if not (yard and t) then
		return
	end
	local c, out, dir = yard[1], yard[2], yard[3]
	local depth = t.Hi.Z - t.Lo.Z
	local reachIn, reachOut = 34 + depth + 7, 34 + 6 -- rows sit at out -34, 0, +34, fronts towards +out
	local yellow = Color3.fromHex("E8B020")
	local feet = {}
	for _, o in { -reachIn, reachOut } do
		for _, a in { -7, 7 } do
			table.insert(feet, c + out * o + dir * a)
		end
	end
	for _, f in feet do
		if not free("yard crane", f.X, f.Z, 1.5, 1.5, 0.5) then
			return
		end
	end
	for _, f in feet do
		part(folders.Props, { Size = Vector3.new(2.4, 40, 2.4), CFrame = CFrame.new(f + Vector3.new(0, 20, 0)), Color = yellow, Material = Enum.Material.Metal })
	end
	for _, o in { -reachIn, reachOut } do
		local m = c + out * o
		part(folders.Props, { Size = Vector3.new(2.4, 2.4, 2.4) + (dir * 14):Abs(), CFrame = CFrame.new(m + Vector3.new(0, 1.2, 0)), Color = yellow, Material = Enum.Material.Metal })
	end
	local span = reachIn + reachOut + 8
	local mid = c + out * ((reachOut - reachIn) / 2)
	for _, a in { -7, 7 } do
		decor(part(folders.Props, { Size = Vector3.new(3, 3, 3) + (out * (span - 3)):Abs(), CFrame = CFrame.new(mid + dir * a + Vector3.new(0, 41.5, 0)), Color = yellow, Material = Enum.Material.Metal }))
	end
	decor(part(folders.Props, { Size = Vector3.new(16, 5, 16), CFrame = CFrame.new(mid + out * 10 + Vector3.new(0, 38, 0)), Color = C.graphite }))
	decor(part(folders.Props, { Size = Vector3.new(16.4, 0.8, 16.4), CFrame = CFrame.new(mid + out * 10 + Vector3.new(0, 40.6, 0)), Color = C.amber }))
	decor(part(folders.Props, { Size = Vector3.new(0.3, 12, 0.3), CFrame = CFrame.new(mid + out * 10 + Vector3.new(0, 29.5, 0)), Color = C.graphite }))
end

-- Expressway: sign gantries over its two level ends; a pond and two hillocks inside the loop.
local function expresswayLife()
	for _, g in { { Vector3.new(1820, 0, 0), "EXPRESSWAY", "CITY · RING ROAD" }, { Vector3.new(1840, 0, -1500), "EXPRESSWAY", "RING ROAD · AIRPORT" } } do
		local c = g[1]
		if not (free("gantry", c.X, c.Z - 50, 1.3, 1.3, 0) and free("gantry", c.X, c.Z + 50, 1.3, 1.3, 0)) then
			continue
		end
		for _, s in { -1, 1 } do
			part(folders.Props, { Size = Vector3.new(2.5, 26, 2.5), CFrame = CFrame.new(c + Vector3.new(0, 13, s * 50)), Color = C.graphite })
		end
		decor(part(folders.Props, { Size = Vector3.new(3, 3, 103), CFrame = CFrame.new(c + Vector3.new(0, 25, 0)), Color = C.graphite }))
		decor(part(folders.Props, { Size = Vector3.new(3.2, 0.5, 103), CFrame = CFrame.new(c + Vector3.new(0, 26.7, 0)), Color = C.amber }))
		-- right-hand traffic: eastbound in the south half reads the board facing west, westbound the north one
		for _, b in { { 21, Enum.NormalId.Left, g[2] }, { -21, Enum.NormalId.Right, g[3] } } do
			local board = decor(part(folders.Props, { Size = Vector3.new(0.6, 8, 34), CFrame = CFrame.new(c + Vector3.new(0, 19.5, b[1])), Color = C.graphite }))
			sign(board, b[2], b[3], C.offwhite, C.graphite)
			nightGlow(decor(part(folders.Props, { Size = Vector3.new(1.2, 0.3, 34), CFrame = CFrame.new(c + Vector3.new(0, 15.3, b[1])), Color = C.graphite })), C.lampGlow)
		end
	end
	local pond = Vector3.new(2300, 0, -760)
	if free("pond", pond.X, pond.Z, 75, 50, 6) then
		local terrain = Workspace.Terrain
		terrain:FillBlock(CFrame.new(pond + Vector3.new(0, -4, 0)), Vector3.new(152, 8, 100), Enum.Material.Air)
		terrain:FillBlock(CFrame.new(pond + Vector3.new(0, -5, 0)), Vector3.new(152, 6, 100), Enum.Material.Water)
		clearRect(pond.X - 90, pond.X + 90, pond.Z - 65, pond.Z + 65)
		shape("Water", pond, 152, 100)
		for k = 0, 5 do
			local a = k / 6 * 2 * math.pi + 0.4
			local p = pond + Vector3.new(math.cos(a) * 80, 0, math.sin(a) * 54)
			local s = rng3:NextNumber(5, 9)
			part(folders.Props, { Size = Vector3.new(s * 1.6, s, s * 1.2), CFrame = CFrame.new(p + Vector3.new(0, s * 0.3, 0)) * CFrame.Angles(rng3:NextNumber(-0.3, 0.3), rng3:NextNumber(0, 6.3), rng3:NextNumber(-0.3, 0.3)), Color = Color3.fromHex("8A8F94"), Material = Enum.Material.Slate })
		end
		part(folders.Props, { Size = Vector3.new(6, 0.6, 22), CFrame = CFrame.new(pond + Vector3.new(30, 0.4, 44)), Color = Color3.fromHex("8B6B4A"), Material = Enum.Material.WoodPlanks })
	end
	hill(Vector3.new(2420, -60, -1000), 75, Enum.Material.Grass)
	hill(Vector3.new(2230, -60, -480), 75, Enum.Material.Grass)
end

-- Country road: a covered wooden bridge over its straightest piece, chevrons on its bends, and the
-- farm's gravel yard and driveway out to the ring road, with hay bales on the nearest fields.
local function countryLife(ids: { string })
	local half = LANE -- 1 lane each way
	local best, bestBend = nil, math.huge
	local function heading(i: number): Vector3
		local a, b = graphNodes[ids[i]].Pos, graphNodes[ids[i + 1]].Pos
		return Vector3.new(b.X - a.X, 0, b.Z - a.Z).Unit
	end
	for i = 2, #ids - 2 do -- not the first or last piece (trimmed at the ring)
		local bend = math.max(math.acos(math.clamp(heading(i - 1):Dot(heading(i)), -1, 1)), math.acos(math.clamp(heading(i):Dot(heading(i + 1)), -1, 1)))
		if bend < bestBend then
			best, bestBend = i, bend
		end
	end
	for i = 2, #ids - 1 do
		-- chevrons on the outside of each sharper joint, one board per direction on every post
		local hin, hout = heading(i - 1), heading(i)
		local turn = hin.X * hout.Z - hin.Z * hout.X -- > 0: a right turn heading along the ids
		if math.acos(math.clamp(hin:Dot(hout), -1, 1)) > math.rad(15) then
			local node = graphNodes[ids[i]].Pos
			local bis = (hin + hout).Unit
			local outside = Vector3.new(bis.Z, 0, -bis.X) * (if turn > 0 then 1 else -1) -- left of travel on a right turn
			for _, a in { -16, 0, 16 } do
				local p = Vector3.new(node.X, 0, node.Z) + outside * (half + 7) + bis * a
				decor(part(folders.Props, { Size = Vector3.new(0.4, 4, 0.4), CFrame = CFrame.new(p + Vector3.new(0, 2, 0)), Color = C.graphite }))
				for _, v in { { -hin, if turn > 0 then "›››" else "‹‹‹" }, { hout, if turn > 0 then "‹‹‹" else "›››" } } do
					local look = (v[1] :: Vector3) - outside * 0.6 -- turned a little towards the road
					local at = p + Vector3.new(0, 4.6, 0) + Vector3.new(look.X, 0, look.Z).Unit * 0.25
					local board = decor(part(folders.Props, { Size = Vector3.new(4.5, 2.2, 0.3), CFrame = CFrame.lookAt(at, at + Vector3.new(look.X, 0, look.Z)), Color = C.graphite }))
					sign(board, Enum.NormalId.Front, v[2] :: string, C.amber, C.graphite)
				end
			end
		end
	end
	if best then
		local a, b = graphNodes[ids[best]].Pos, graphNodes[ids[best + 1]].Pos
		local mid = Vector3.new((a.X + b.X) / 2, 0, (a.Z + b.Z) / 2)
		local frame = CFrame.lookAt(mid, mid + heading(best)) -- local X across the road
		clearBand(mid - heading(best) * 27, mid + heading(best) * 27, 22)
		local red = Color3.fromHex("9A3B2E")
		for _, s in { -1, 1 } do
			part(folders.Props, { Size = Vector3.new(1.5, 13, 50), CFrame = frame * CFrame.new(s * (half + 2.75), 6.5, 0), Color = red, Material = Enum.Material.WoodPlanks })
			for _, z in { -14, 0, 14 } do -- window openings, painted
				decor(part(folders.Props, { Size = Vector3.new(1.7, 3, 6), CFrame = frame * CFrame.new(s * (half + 2.75), 8.5, z), Color = C.graphite }))
			end
			part(folders.Props, { Size = Vector3.new(20.5, 1, 54), CFrame = frame * CFrame.new(s * 8.4, 17.5, 0) * CFrame.Angles(0, 0, -s * math.rad(28.3)), Color = C.graphite })
		end
		for _, z in { -25.5, 25.5 } do
			decor(part(folders.Props, { Size = Vector3.new(2 * half + 7, 1.6, 1.2), CFrame = frame * CFrame.new(0, 13.6, z), Color = C.offwhite }))
		end
		nightGlow(decor(part(folders.Props, { Size = Vector3.new(1, 0.3, 46), CFrame = frame * CFrame.new(0, 20.6, 0), Color = Color3.fromHex("6B4F3A") })), C.lampGlow)
	end
	-- the farm (built at -1830, -560 facing south): yard, driveway east to the ring road's kerb
	local gravel = Color3.fromHex("B49A6E")
	decor(part(folders.Blocks, { Size = Vector3.new(170, 0.2, 58), CFrame = CFrame.new(-1785, 0.12, -529), Color = gravel, Material = Enum.Material.Ground }))
	local ringKerb = -RING - RING_ROAD / 2
	decor(part(folders.Blocks, { Size = Vector3.new(ringKerb + 1700 + 1, 0.2, 16), CFrame = CFrame.new((-1700 + ringKerb + 1) / 2, 0.12, -522), Color = gravel, Material = Enum.Material.Ground }))
	clearRect(-1872, ringKerb + 1, -560, -498)
	local bales = 0
	for _, f in fieldCells do
		if f.X < -1500 and (f - Vector3.new(-1830, 0, -560)).Magnitude < 420 and bales < 12 then
			for _ = 1, 4 do
				local p = f + Vector3.new(rng3:NextNumber(-70, 70), 0, rng3:NextNumber(-60, 60))
				part(folders.Props, { Shape = Enum.PartType.Cylinder, Size = Vector3.new(4.5, 5, 5), CFrame = CFrame.new(p + Vector3.new(0, 2.5, 0)) * CFrame.Angles(0, rng3:NextNumber(0, 3.1), 0), Color = Color3.fromHex("C9A44A") })
				bales += 1
			end
		end
	end
end

-- Roundabouts: a dashed lane line round each ring.
local function roundaboutLanes()
	for _, c in { Vector3.new(RING, ROAD_Y, 0), Vector3.new(0, ROAD_Y, RING), Vector3.new(-RING, ROAD_Y, 0) } do
		local r = (RB_OUTER + RB_ISLAND) / 2
		for k = 0, 31 do
			local a = k / 32 * 2 * math.pi
			local p = c + Vector3.new(math.cos(a) * r, 0.06, math.sin(a) * r)
			local tangent = Vector3.new(-math.sin(a), 0, math.cos(a))
			decor(part(folders.Markings, { Size = Vector3.new(0.35, 0.06, 7), CFrame = CFrame.lookAt(p, p + tangent), Color = C.lane, CastShadow = false }))
		end
	end
end

-- Terrain foothills: lower, wider hills in front of each mountain range, closing the gaps between
-- the peaks at ground level.
local function foothills()
	for z = -2900, 1500, 340 do
		for _, s in { -1, 1 } do
			hill(Vector3.new(s * 3080 + rng3:NextNumber(-40, 40), -150, z + rng3:NextNumber(-60, 60)), rng3:NextNumber(185, 215), Enum.Material.Grass)
		end
	end
	for x = -2900, 2900, 340 do
		hill(Vector3.new(x + rng3:NextNumber(-60, 60), -150, -3080 + rng3:NextNumber(-40, 40)), rng3:NextNumber(185, 215), Enum.Material.Grass)
	end
end


-- Building detail, from its own generator: rooftop kit on about a third of the shops, rows, offices
-- and towers (an AC unit, a water tank, an antenna mast or a roof garden on the level spots
-- Config/CityRoofs measured from the meshes), a billboard with a made-up advert on a few low
-- roofs, and a blade sign hanging off about a third of the shop and row fronts. All ghost parts.
local rng5 = Random.new(20261221)
local ADVERTS = { "VOLT ENERGY", "NOODLE KING", "SURGE RUSH", "FRESHMART", "SKYLINE FM 101.3", "PIXEL PHONES", "CITY BANK", "HARBOUR TOURS" }
local SHOPS = { "CAFE", "BAKERY", "BOOKS", "NOODLES", "FLOWERS", "PHARMACY", "BARBER", "PIZZA", "GROCER", "DINER", "SUSHI", "TOYS", "SHOES", "TEA" }
local SIGN_COLOURS = { Color3.fromHex("2F5D50"), Color3.fromHex("8E3B3B"), Color3.fromHex("2E4A6B"), Color3.fromHex("C8553D"), Color3.fromHex("5A3E8C"), C.graphite }
local function roofKit(cf: CFrame)
	local kind = rng5:NextInteger(1, 4)
	if kind == 1 then -- AC unit with a fan grille
		decor(part(folders.Props, { Size = Vector3.new(4, 2.2, 3), CFrame = cf * CFrame.new(0, 1.1, 0), Color = Color3.fromHex("C9CCD1") }))
		decor(part(folders.Props, { Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.1, 2.2, 2.2), CFrame = cf * CFrame.new(0, 2.25, 0) * CFrame.Angles(0, 0, math.pi / 2), Color = C.graphite }))
	elseif kind == 2 then -- water tank on a plinth
		decor(part(folders.Props, { Size = Vector3.new(4.4, 1, 4.4), CFrame = cf * CFrame.new(0, 0.5, 0), Color = C.graphite }))
		decor(part(folders.Props, { Shape = Enum.PartType.Cylinder, Size = Vector3.new(5, 4, 4), CFrame = cf * CFrame.new(0, 3.5, 0) * CFrame.Angles(0, 0, math.pi / 2), Color = Color3.fromHex("8B6B4A"), Material = Enum.Material.WoodPlanks }))
	elseif kind == 3 then -- antenna mast
		decor(part(folders.Props, { Size = Vector3.new(0.3, 10, 0.3), CFrame = cf * CFrame.new(0, 5, 0), Color = C.graphite }))
		decor(part(folders.Props, { Size = Vector3.new(4, 0.2, 0.2), CFrame = cf * CFrame.new(0, 8.5, 0), Color = C.graphite }))
	else -- roof garden: a lawn and a bush
		decor(part(folders.Props, { Size = Vector3.new(6.6, 0.4, 6.6), CFrame = cf * CFrame.new(0, 0.2, 0), Color = C.green, Material = Enum.Material.Grass }))
		bush((cf * CFrame.new(0, 0.4, 0)).Position, rng5, 0.9)
	end
end
local function buildingDetail()
	local billboards = 0
	for _, m in folders.Buildings:GetChildren() do
		local spec = m:IsA("Model") and CityRoofs[m.Name]
		if not spec then
			continue
		end
		local pivot = (m :: Model):GetPivot()
		local low = string.sub(m.Name, 1, 4) == "Row_" or string.sub(m.Name, 1, 5) == "Shop_"
		if spec.Wide and low and billboards < 14 and rng5:NextNumber() < 0.05 then
			billboards += 1
			local at = pivot * CFrame.new(spec.Wide)
			for _, x in { -5.5, 5.5 } do
				decor(part(folders.Props, { Size = Vector3.new(0.6, 6, 0.6), CFrame = at * CFrame.new(x, 3, 0), Color = C.graphite }))
			end
			local panel = decor(part(folders.Props, { Size = Vector3.new(15, 7.5, 0.4), CFrame = at * CFrame.new(0, 8.5, 0), Color = C.offwhite }))
			local ad = ADVERTS[rng5:NextInteger(1, #ADVERTS)]
			local bg = if rng5:NextNumber() < 0.5 then C.amber else C.offwhite
			if not CityDressing.Poster(panel, Enum.NormalId.Front, ad) then
				sign(panel, Enum.NormalId.Front, ad, C.graphite, bg)
			end
		elseif rng5:NextNumber() < 0.33 then
			for _, spot in spec.Spots do
				if rng5:NextNumber() < 0.6 then
					roofKit(pivot * CFrame.new(spot) * CFrame.Angles(0, rng5:NextInteger(0, 3) * math.pi / 2, 0))
				end
			end
		end
		if spec.Sign and rng5:NextNumber() < 0.33 then -- blade sign: a bracket out from the front, a board under it, text both sides
			local at = pivot * CFrame.new(spec.Sign)
			local col = SIGN_COLOURS[rng5:NextInteger(1, #SIGN_COLOURS)]
			decor(part(folders.Props, { Size = Vector3.new(0.3, 0.3, 3), CFrame = at * CFrame.new(0, 0.6, -1.5), Color = C.graphite }))
			local board = decor(part(folders.Props, { Size = Vector3.new(0.3, 2.4, 3.2), CFrame = at * CFrame.new(0, -0.8, -1.9), Color = col }))
			local name = SHOPS[rng5:NextInteger(1, #SHOPS)]
			sign(board, Enum.NormalId.Left, name, C.offwhite, col)
			sign(board, Enum.NormalId.Right, name, C.offwhite, col)
		end
	end
end

local function buildLively(countryIds: { string })
	foothills()
	skylineSite()
	coastLife()
	CityDressing.Beach()
	airportLife()
	yardCrane()
	expresswayLife()
	countryLife(countryIds)
	roundaboutLanes()
	buildingDetail()
	CityDressing.Facades()
	clearProps()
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
		if node.Walk then
			v:SetAttribute("Walk", true) -- a street with pavements (PedestrianController walks these)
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
		-- the ground (roads, their paint, pavements and lots) is sent whole and kept: loose tiles that a client
		-- had not streamed in left bare terrain grass where the streets are
		local ground = name == "Roads" or name == "Markings" or name == "Blocks"
		local f = Instance.new(if ground then "Model" else "Folder")
		if ground then
			(f :: Model).ModelStreamingMode = Enum.ModelStreamingMode.Persistent
		end
		f.Name = name
		f.Parent = map
		folders[name] = f
	end
	local ctx = {
		folders = folders, C = C, part = part, decor = decor, nightGlow = nightGlow, sign = sign, template = template,
		placeModel = placeModel, landmarkAnchor = landmarkAnchor, clearRect = clearRect, clearBand = clearBand, shape = shape,
		roadSegs = roadSegs, tree = tree, graphNodes = graphNodes, addNode = addNode, link = link, half = half,
		deckChain = deckChain, junction = junction, disc = disc, blocked = blocked, coinSpots = {},
		palm = function(p: Vector3, r: Random)
			placeProp(pick(PALM, r), "nature", p, r:NextNumber(0.9, 1.15), r)
		end,
		district = function(p: Vector3): string
			return Districts.At(p, ANCHORS)
		end,
		WALK_Y = WALK_Y, ROAD_Y = ROAD_Y, SEA_Z = SEA_Z, RING = RING,
	}
	ctx.slab = slab
	ctx.road = road
	ctx.zebra = zebra
	ctx.signalHead = signalHead
	ctx.signBand = signBand
	ctx.buildHub = buildHub
	ctx.bush = bush
	ctx.placeProp = placeProp
	ctx.streetLamp = streetLamp
	ctx.kerbside = kerbside
	ctx.benchModel = benchModel
	ctx.parkingStrip = parkingStrip
	setAnchors(Vector3.new(400, ROAD_Y, -560)) -- until the hub is placed
	CityDressing.Init(ctx)
	buildTerrain()
	buildRing()
	OrganicCity.Build(ctx)
	buildExpressway()
	buildCoast()
	require(script.Parent.Island).Build(ctx) -- the bridge out to Lookout Isle and its hill road (after the coast road it starts from)
	local countryIds = buildOutskirts()
	buildAirport()
	buildCountry()
	buildLively(countryIds)
	CityDressing.Ground()
	CityDressing.StuntYard()
	for id in RB do
		roundaboutGraph(id)
	end
	buildDistrictAnchors(map)
	-- shadows that cost phones and show nothing: paint on the road, and sheet-thin trim
	for _, p in map:GetDescendants() do
		if p:IsA("BasePart") and p.CastShadow and (p:IsDescendantOf(folders.Markings) or math.min(p.Size.X, p.Size.Y, p.Size.Z) < 0.3) then
			p.CastShadow = false
		end
	end
	map.Parent = Workspace
	CityDressing.Coins() -- raycasts: needs the map in Workspace
	checkGraph()
	publishShapes()
	publishGraph()
	MapBuilder.Ready = true
end

return MapBuilder
