--!nonstrict
-- CityDressing (ModuleScript) — ServerScriptService/Services/CityDressing
-- City round 2, laid over MapBuilder's city (MapBuilder holds near Luau's 200-local limit, so this lives
-- apart and gets MapBuilder's helpers through Init):
--   * two hangout blocks (OPEN_BLOCKS "eats" and "yard"): a food corner by the Hub (donut shop, a burger
--     joint with a giant burger on the roof, food trucks, picnic tables, string lights, an LED screen, a
--     mural) and Neon Market's yard (basketball court, skate park, a neon arcade, a drive-through car wash)
--   * beach life: lifeguard towers, umbrellas and sun loungers, a volleyball net, a marina with moored
--     boats, boats at anchor
--   * wall art (tools/make_art.py, loaded by ModelLibrary.Art): billboards for made-up brands, murals,
--     LED screens; neon tube signs on Neon Market shops and LED screens on Downtown towers
--   * ground: district pavements (Old Town cobbles, Neon Market slate, Downtown paving, Coast sandstone),
--     manhole covers and patches on the roads, stylised terrain colours with leafy grass and dirt patches
-- Everything uses its own generator, so nothing MapBuilder places moves. A missing model or picture is
-- left out (art falls back to text where it carries words).

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local CityParts = require(ReplicatedStorage.Shared.CityParts)
local StuntConfig = require(ReplicatedStorage.Config.StuntConfig)
local ModelLibrary = require(script.Parent.ModelLibrary)

local CityDressing = {}

local ctx -- MapBuilder's helpers and constants (Init)
local rng = Random.new(20261222)

local NEON = { Color3.fromHex("FF4FA3"), Color3.fromHex("3FD6E8"), Color3.fromHex("9B6BFF"), Color3.fromHex("FFB347"), Color3.fromHex("7CFF6B") }
local GRAPHITE = Color3.fromHex("1E2124")
local WOOD = Color3.fromHex("A0703F")

-- Advert texts (MapBuilder's billboards) that have a picture.
local POSTERS = {
	["VOLT ENERGY"] = "Billboard_Volt",
	["NOODLE KING"] = "Billboard_Noodle",
	["SURGE RUSH"] = "Billboard_Surge",
	["SURGE RUSH · DRIVE. EARN. REPEAT."] = "Billboard_Surge",
	["FRESHMART"] = "Billboard_Fresh",
	["SKYLINE FM 101.3"] = "Billboard_Radio",
	["PIXEL PHONES"] = "Billboard_Pixel",
}

function CityDressing.Init(helpers)
	ctx = helpers
end

local function part(parent, props)
	return ctx.part(parent, props)
end
local function decor(p)
	return ctx.decor(p)
end

-- A picture on `face` of `p`; `led` screens shine by themselves (no shading, a little over-bright).
local function picture(p: BasePart, face: Enum.NormalId, art: string, led: boolean?): boolean
	local image = ModelLibrary.Art[art]
	if not image then
		return false
	end
	local gui = Instance.new("SurfaceGui")
	gui.Face = face
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = 16
	gui.LightInfluence = if led then 0 else 0.4
	gui.Brightness = if led then 1.6 else 1
	local img = Instance.new("ImageLabel")
	img.Size = UDim2.fromScale(1, 1)
	img.BackgroundColor3 = GRAPHITE
	img.BorderSizePixel = 0
	img.ScaleType = Enum.ScaleType.Crop
	img.Image = image
	img.Parent = gui
	gui.Parent = p
	return true
end

-- MapBuilder's advert boards: the brand's poster if it has one (true), else the caller writes the text.
function CityDressing.Poster(p: BasePart, face: Enum.NormalId, text: string): boolean
	local art = POSTERS[text]
	return art ~= nil and picture(p, face, art)
end

-- A copy of model `name` centred on cf (its ground centre), `scale` times its size; no collider.
local function prop(name: string, cf: CFrame, scale: number?): Model?
	local t = ctx.template(name)
	if not t then
		return nil
	end
	local s = scale or 1
	local m = t.Model:Clone()
	if s ~= 1 then
		m:ScaleTo(s)
	end
	m:PivotTo(cf * CFrame.new(-(t.Lo.X + t.Hi.X) / 2 * s, 0, -(t.Lo.Z + t.Hi.Z) / 2 * s))
	CityParts.Apply(m, "nature", rng)
	m.Parent = ctx.folders.Props
	return m
end

-- A flat panel standing at `pos` (its centre), its front to `facing`, with a picture (or `fallback` text).
local function panel(pos: Vector3, facing: Vector3, w: number, h: number, art: string, led: boolean?, fallback: string?, colour: Color3?)
	local p = decor(part(ctx.folders.Props, { Size = Vector3.new(w, h, 0.6), CFrame = CFrame.lookAt(pos, pos + facing), Color = GRAPHITE }))
	if not picture(p, Enum.NormalId.Front, art, led) then
		if fallback then
			ctx.sign(p, Enum.NormalId.Front, fallback, colour or NEON[1], GRAPHITE)
		else
			p:Destroy()
			return nil
		end
	end
	return p
end

-- A tube of neon light from a to b (lit at night, its colour by day).
local function tube(a: Vector3, b: Vector3, colour: Color3, thick: number?)
	local len = (b - a).Magnitude
	local p = decor(part(ctx.folders.Props, { Size = Vector3.new(thick or 0.35, thick or 0.35, len), CFrame = CFrame.lookAt((a + b) / 2, b), Color = colour, CastShadow = false }))
	ctx.nightGlow(p, colour)
	return p
end

local function floor(c: Vector3, h: number, colour: string, material: Enum.Material)
	decor(part(ctx.folders.Blocks, { Size = Vector3.new(h * 2, 0.2, h * 2), CFrame = CFrame.new(c.X, ctx.WALK_Y + 0.1, c.Z), Color = Color3.fromHex(colour), Material = material }))
end

local function picnicTable(cf: CFrame)
	part(ctx.folders.Props, { Size = Vector3.new(8, 0.5, 4), CFrame = cf * CFrame.new(0, 3, 0), Color = WOOD, Material = Enum.Material.WoodPlanks })
	for _, z in { -3.4, 3.4 } do
		part(ctx.folders.Props, { Size = Vector3.new(8, 0.4, 1.4), CFrame = cf * CFrame.new(0, 1.7, z), Color = WOOD, Material = Enum.Material.WoodPlanks })
	end
	for _, x in { -3.2, 3.2 } do
		decor(part(ctx.folders.Props, { Size = Vector3.new(0.4, 3, 6), CFrame = cf * CFrame.new(x, 1.5, 0), Color = GRAPHITE }))
	end
end

-- ── the food corner (block next to the Hub) ──
local function eats(c: Vector3)
	local Y = ctx.WALK_Y + 0.2
	local h = 112
	floor(c, h, "EADBC4", Enum.Material.Slate)
	for k = -4, 4 do -- a lattice of darker bands
		decor(part(ctx.folders.Blocks, { Size = Vector3.new(h * 2, 0.06, 2.4), CFrame = CFrame.new(c.X, Y + 0.03, c.Z + k * 24), Color = Color3.fromHex("D2B996"), Material = Enum.Material.Slate }))
		decor(part(ctx.folders.Blocks, { Size = Vector3.new(2.4, 0.14, h * 2), CFrame = CFrame.new(c.X + k * 24, Y + 0.07, c.Z), Color = Color3.fromHex("D2B996"), Material = Enum.Material.Slate }))
	end
	local north = Vector3.new(0, 0, -1)
	ctx.placeModel("Hangout_Donut", "nature", Vector3.new(c.X - 60, Y, c.Z - 104), north)

	-- the burger joint: white diner, red band, a giant burger on the roof
	local front = Vector3.new(c.X + 44, Y, c.Z - 104)
	local cf = CFrame.lookAt(front, front + north) -- local -Z: out to the street; +Z: into the block
	part(ctx.folders.Buildings, { Size = Vector3.new(52, 15, 34), CFrame = cf * CFrame.new(0, 7.5, 17), Color = Color3.fromHex("F4EEE4") })
	decor(part(ctx.folders.Buildings, { Size = Vector3.new(52.6, 3.2, 34.6), CFrame = cf * CFrame.new(0, 13.4, 17), Color = Color3.fromHex("D6453A") }))
	local glass = decor(part(ctx.folders.Buildings, { Size = Vector3.new(34, 7, 0.3), CFrame = cf * CFrame.new(-6, 4.6, -0.1), Color = ctx.C.glassBlue, Material = Enum.Material.Glass, Transparency = 0.2 }))
	ctx.nightGlow(glass, ctx.C.windowGlow)
	decor(part(ctx.folders.Buildings, { Size = Vector3.new(7, 8.5, 0.4), CFrame = cf * CFrame.new(17, 4.25, -0.15), Color = Color3.fromHex("8E2B23") }))
	for k = 0, 5 do -- a red and white striped awning over the windows
		decor(part(ctx.folders.Buildings, { Size = Vector3.new(6, 0.4, 5), CFrame = cf * CFrame.new(-21 + k * 6, 8.9, -2.5) * CFrame.Angles(-0.25, 0, 0),
			Color = if k % 2 == 0 then Color3.fromHex("D6453A") else ctx.C.offwhite }))
	end
	local board = decor(part(ctx.folders.Buildings, { Size = Vector3.new(36, 2.6, 0.5), CFrame = cf * CFrame.new(0, 10.4, -0.3), Color = GRAPHITE }))
	ctx.sign(board, Enum.NormalId.Front, "BIG BITE BURGERS", Color3.fromHex("FFD24A"), GRAPHITE)
	decor(part(ctx.folders.Buildings, { Size = Vector3.new(14, 1.6, 14), CFrame = cf * CFrame.new(0, 15.8, 17), Color = Color3.fromHex("D6453A") }))
	prop("Giant_Burger", cf * CFrame.new(0, 16.6, 17) * CFrame.Angles(0, 0.5, 0), 1.35)
	ctx.shape("Building", (cf * CFrame.new(0, 0, 17)).Position, 52, 34)

	-- food trucks and carts facing the tables
	for _, s in { { "Food_Truck", -44 }, { "Street_HotDog", -14 }, { "Food_Truck", 16 }, { "Street_HotDog", 46 } } do
		ctx.placeModel(s[1], "nature", Vector3.new(c.X + s[2], Y, c.Z + 66), north)
	end
	for _, x in { -44, 0, 44 } do
		for _, z in { -12, 28 } do
			picnicTable(CFrame.new(c.X + x, Y, c.Z + z))
			prop(if (x + z) % 3 == 0 then "Beach_UmbrellaA" else "Beach_UmbrellaB", CFrame.new(c.X + x, Y, c.Z + z) * CFrame.Angles(0, rng:NextNumber(0, 6.28), 0))
		end
	end
	-- string lights on posts across the seating
	for _, z in { -30, 8, 46 } do
		local a, b = Vector3.new(c.X - 76, Y, c.Z + z), Vector3.new(c.X + 76, Y, c.Z + z)
		for _, p in { a, b } do
			decor(part(ctx.folders.Props, { Size = Vector3.new(0.6, 14, 0.6), CFrame = CFrame.new(p + Vector3.new(0, 7, 0)), Color = GRAPHITE }))
		end
		local sag = (a + b) / 2 + Vector3.new(0, 10.5, 0)
		tube(a + Vector3.new(0, 13.6, 0), sag, Color3.fromHex("FFE2A8"), 0.25)
		tube(sag, b + Vector3.new(0, 13.6, 0), Color3.fromHex("FFE2A8"), 0.25)
	end
	-- an LED screen on legs (east side) and a mural wall (west side), both facing the tables
	local sx = Vector3.new(c.X + 96, Y, c.Z + 8)
	for _, z in { -10, 10 } do
		decor(part(ctx.folders.Props, { Size = Vector3.new(1, 16, 1), CFrame = CFrame.new(sx + Vector3.new(0, 8, z)), Color = GRAPHITE }))
	end
	panel(sx + Vector3.new(0, 21, 0), Vector3.new(-1, 0, 0), 26, 13, "Screen_Ride", true, "NEED A RIDE? · TAP · RIDE · ARRIVE", ctx.C.amber)
	local wx = Vector3.new(c.X - 98, Y, c.Z + 8)
	part(ctx.folders.Props, { Size = Vector3.new(2, 26, 34), CFrame = CFrame.new(wx + Vector3.new(0, 13, 0)), Color = Color3.fromHex("FF7E6B") })
	panel(wx + Vector3.new(1.35, 13, 0), Vector3.new(1, 0, 0), 32, 24, "Mural_Sunset")
	for _, q in { { -100, -40 }, { 100, -40 }, { -100, 44 }, { 100, 44 }, { -90, 100 }, { -30, 100 }, { 30, 100 }, { 90, 100 } } do -- shade trees in planters
		local p = Vector3.new(c.X + q[1], Y, c.Z + q[2])
		part(ctx.folders.Props, { Size = Vector3.new(10, 1.2, 10), CFrame = CFrame.new(p + Vector3.new(0, 0.6, 0)), Color = ctx.C.concrete, Material = Enum.Material.Concrete })
		ctx.tree(p + Vector3.new(0, 1.2, 0), rng)
	end
	ctx.landmarkAnchor(Vector3.new(c.X, ctx.WALK_Y, c.Z + 120 - 12), "Food Corner")
end

-- ── Neon Market's yard: court, skate park, arcade, car wash ──
local function wedge(cf: CFrame, size: Vector3, colour: Color3)
	return part(ctx.folders.Props, { ClassName = "WedgePart", Size = size, CFrame = cf, Color = colour, Material = Enum.Material.WoodPlanks })
end

local function yard(c: Vector3)
	local Y = ctx.WALK_Y + 0.2
	local h = 112
	floor(c, h, "2B2F36", Enum.Material.Slate)
	for k, col in { NEON[1], NEON[2], NEON[4] } do -- painted stripes across the yard
		decor(part(ctx.folders.Blocks, { Size = Vector3.new(h * 2, 0.06, 1.6), CFrame = CFrame.new(c.X, Y + 0.03, c.Z - 8 + k * 3), Color = col }))
	end
	local north, south = Vector3.new(0, 0, -1), Vector3.new(0, 0, 1)

	-- basketball court (north-west): its fence keeps cars out, not one box over the whole court
	local court = ctx.placeModel("Hangout_Court", "nature", Vector3.new(c.X - 52, Y, c.Z - 104), north)
	local t = ctx.template("Hangout_Court")
	if court and t then
		local collider = court:FindFirstChild("Collider")
		if collider then
			collider:Destroy()
		end
		local w, d = t.Hi.X - t.Lo.X, t.Hi.Z - t.Lo.Z
		local mid = Vector3.new(c.X - 52, Y + 5, c.Z - 104 + d / 2)
		for _, f in { { Vector3.new(0, 0, -d / 2), Vector3.new(w, 10, 1) }, { Vector3.new(0, 0, d / 2), Vector3.new(w, 10, 1) },
			{ Vector3.new(-w / 2, 0, 0), Vector3.new(1, 10, d) }, { Vector3.new(w / 2, 0, 0), Vector3.new(1, 10, d) } } do
			part(court, { Name = "Fence", Size = f[2], CFrame = CFrame.new(mid + f[1]), Transparency = 1, CastShadow = false })
		end
	end

	-- skate park (north-east): concrete pad, the halfpipe, a funbox with kickers, a rail, a graffiti wall
	decor(part(ctx.folders.Blocks, { Size = Vector3.new(92, 0.1, 82), CFrame = CFrame.new(c.X + 56, Y + 0.08, c.Z - 62), Color = Color3.fromHex("B8BCC4"), Material = Enum.Material.Concrete }))
	ctx.placeModel("Skate_Halfpipe", "nature", Vector3.new(c.X + 56, Y + 0.13, c.Z - 102), north)
	local fb = CFrame.new(c.X + 50, Y + 0.13, c.Z - 46)
	part(ctx.folders.Props, { Size = Vector3.new(12, 3, 12), CFrame = fb * CFrame.new(0, 1.5, 0), Color = Color3.fromHex("8E95A0"), Material = Enum.Material.Concrete })
	for _, s in { -1, 1 } do -- kickers up onto the box from east and west
		local at = fb * CFrame.new(s * 11, 1.5, 0)
		wedge(CFrame.lookAt(at.Position, at.Position + Vector3.new(s, 0, 0)), Vector3.new(12, 3, 10), Color3.fromHex("C9A36B"))
	end
	for _, x in { 0, 22 } do
		decor(part(ctx.folders.Props, { Size = Vector3.new(0.4, 2.2, 0.4), CFrame = CFrame.new(c.X + 84, Y + 1.2, c.Z - 58 + x), Color = GRAPHITE }))
	end
	decor(part(ctx.folders.Props, { Size = Vector3.new(0.4, 0.4, 24), CFrame = CFrame.new(c.X + 84, Y + 2.4, c.Z - 47), Color = Color3.fromHex("D8D8D8"), Material = Enum.Material.Metal }))
	local gw = Vector3.new(c.X + 103, Y, c.Z - 62)
	part(ctx.folders.Props, { Size = Vector3.new(2, 24, 40), CFrame = CFrame.new(gw + Vector3.new(0, 12, 0)), Color = Color3.fromHex("20243A") })
	panel(gw + Vector3.new(-1.35, 12, 0), Vector3.new(-1, 0, 0), 38, 22, "Mural_Geo")

	-- the arcade (south-west): dark purple box, neon edges, an LED screen over the door, a mural on its side
	local af = Vector3.new(c.X - 52, Y, c.Z + 104)
	local acf = CFrame.lookAt(af, af + south)
	part(ctx.folders.Buildings, { Size = Vector3.new(72, 24, 44), CFrame = acf * CFrame.new(0, 12, 22), Color = Color3.fromHex("2A1F3D") })
	local edge = function(x0, y0, x1, y1, col)
		tube((acf * CFrame.new(x0, y0, -0.4)).Position, (acf * CFrame.new(x1, y1, -0.4)).Position, col, 0.6)
	end
	edge(-36, 23.6, 36, 23.6, NEON[1])
	edge(-36, 0.4, -36, 23.6, NEON[2])
	edge(36, 0.4, 36, 23.6, NEON[2])
	local door = decor(part(ctx.folders.Buildings, { Size = Vector3.new(24, 9, 0.3), CFrame = acf * CFrame.new(0, 4.5, -0.15), Color = Color3.fromHex("3A2A5A"), Material = Enum.Material.Glass, Transparency = 0.15 }))
	ctx.nightGlow(door, Color3.fromHex("B58CFF"))
	panel((acf * CFrame.new(0, 16, -0.5)).Position, south, 32, 13, "Screen_Arcade", true, "ARCADE", NEON[2])
	panel((acf * CFrame.new(36.5, 12, 22)).Position, Vector3.new(-1, 0, 0), 34, 20, "Mural_Neon")
	ctx.shape("Building", (acf * CFrame.new(0, 0, 22)).Position, 72, 44)

	-- drive-through car wash (south-east): open both ends, brushes the car drives through
	local wz0, wz1, wxc = c.Z + 46, c.Z + 104, c.X + 56
	local len = wz1 - wz0
	for _, s in { -1, 1 } do
		part(ctx.folders.Buildings, { Size = Vector3.new(1.5, 13, len), CFrame = CFrame.new(wxc + s * 10.75, Y + 6.5, (wz0 + wz1) / 2), Color = Color3.fromHex("3FA9D6") })
	end
	part(ctx.folders.Buildings, { Size = Vector3.new(23, 1.2, len), CFrame = CFrame.new(wxc, Y + 13.6, (wz0 + wz1) / 2), Color = ctx.C.offwhite })
	decor(part(ctx.folders.Blocks, { Size = Vector3.new(20, 0.06, len), CFrame = CFrame.new(wxc, Y + 0.12, (wz0 + wz1) / 2), Color = Color3.fromHex("4A5A6B"), Reflectance = 0.15 }))
	for k, z in { wz0 + 22, wz0 + 34 } do
		local col = if k == 1 then Color3.fromHex("2E6BD6") else Color3.fromHex("E8436A")
		for _, s in { -1, 1 } do
			decor(part(ctx.folders.Props, { Shape = Enum.PartType.Cylinder, Size = Vector3.new(10, 3, 3), CFrame = CFrame.new(wxc + s * 7.6, Y + 5.5, z) * CFrame.Angles(0, 0, math.pi / 2), Color = col, Material = Enum.Material.Fabric }))
		end
		decor(part(ctx.folders.Props, { Shape = Enum.PartType.Cylinder, Size = Vector3.new(17, 3, 3), CFrame = CFrame.new(wxc, Y + 10.8, z + 6), Color = col, Material = Enum.Material.Fabric }))
	end
	local washSign = decor(part(ctx.folders.Buildings, { Size = Vector3.new(22, 4, 0.8), CFrame = CFrame.lookAt(Vector3.new(wxc, Y + 16.4, wz1 - 1), Vector3.new(wxc, Y + 16.4, wz1 + 1)), Color = GRAPHITE }))
	ctx.sign(washSign, Enum.NormalId.Front, "SPARKLE WASH", NEON[2], GRAPHITE)
	tube(Vector3.new(wxc - 11, Y + 14.2, wz1 - 0.4), Vector3.new(wxc + 11, Y + 14.2, wz1 - 0.4), NEON[2])
	ctx.shape("Building", Vector3.new(wxc, Y, (wz0 + wz1) / 2), 23, len)
	ctx.clearRect(wxc - 16, wxc + 16, wz1, c.Z + 122) -- no kerb planter across the entrance
	for _, q in { { -100, 20 }, { -60, 34 }, { -20, 20 }, { 22, 34 }, { 92, 20 } } do -- trees in planters along the middle
		local p = Vector3.new(c.X + q[1], Y, c.Z + q[2])
		part(ctx.folders.Props, { Size = Vector3.new(10, 1.2, 10), CFrame = CFrame.new(p + Vector3.new(0, 0.6, 0)), Color = Color3.fromHex("3A3F48"), Material = Enum.Material.Concrete })
		ctx.tree(p + Vector3.new(0, 1.2, 0), rng)
	end
	for k, x in { -80, -40, 0, 40, 84 } do -- lamp posts topped with a ring of neon
		local p = Vector3.new(c.X + x, Y, c.Z + 48)
		decor(part(ctx.folders.Props, { Size = Vector3.new(0.6, 12, 0.6), CFrame = CFrame.new(p + Vector3.new(0, 6, 0)), Color = GRAPHITE }))
		local ring = decor(part(ctx.folders.Props, { Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.5, 3, 3), CFrame = CFrame.new(p + Vector3.new(0, 12.2, 0)) * CFrame.Angles(0, 0, math.pi / 2), Color = NEON[(k - 1) % #NEON + 1] }))
		ctx.nightGlow(ring, NEON[(k - 1) % #NEON + 1])
	end
	ctx.landmarkAnchor(Vector3.new(c.X, ctx.WALK_Y, c.Z - 120 + 12), "Neon Yard")
end

-- MapBuilder's openBlock hands these kinds over.
function CityDressing.Block(kind: string, c: Vector3)
	if kind == "eats" then
		eats(c)
	elseif kind == "yard" then
		yard(c)
	end
end

-- ── beach life ──
function CityDressing.Beach()
	local SEA = ctx.SEA_Z
	ctx.clearRect(-1500, 1500, SEA - 60, SEA + 1) -- the old part umbrellas give way to these
	local busy = { { 250, 320 }, { 360, 790 }, { -670, -610 }, { 930, 990 }, { -880, -820 }, { -505, -390 } } -- marina, pier and fun park, surf shacks, volleyball, the bridge
	local towers = { -1150, -300, 180, 1180 }
	local function free(x: number, w: number): boolean
		for _, b in busy do
			if x + w > b[1] and x - w < b[2] then
				return false
			end
		end
		for _, tx in towers do
			if math.abs(x - tx) < w + 12 then
				return false
			end
		end
		return true
	end
	for _, x in towers do
		ctx.placeModel("Beach_Lifeguard", "nature", Vector3.new(x, 0, SEA - 24), Vector3.new(0, 0, 1), ctx.folders.Props)
	end
	local kinds = { "Beach_UmbrellaA", "Beach_UmbrellaB", "Beach_Lounge", "Beach_Lounge" }
	for x0 = -1380, 1380, 62 do
		local x = x0 + rng:NextNumber(-14, 14)
		if free(x, 10) then
			prop(kinds[rng:NextInteger(1, #kinds)], CFrame.new(x, 0, SEA - rng:NextNumber(14, 46)) * CFrame.Angles(0, rng:NextNumber(0, 2 * math.pi), 0))
		end
	end
	-- volleyball net
	local vx, vz = -850, SEA - 32
	for _, s in { -1, 1 } do
		decor(part(ctx.folders.Props, { Size = Vector3.new(0.5, 8, 0.5), CFrame = CFrame.new(vx + s * 14, 4, vz), Color = ctx.C.offwhite }))
	end
	decor(part(ctx.folders.Props, { Size = Vector3.new(28, 2.6, 0.1), CFrame = CFrame.new(vx, 6.4, vz), Color = ctx.C.offwhite, Transparency = 0.35 }))
	decor(part(ctx.folders.Props, { Shape = Enum.PartType.Ball, Size = Vector3.one * 1.4, CFrame = CFrame.new(vx + 5, 0.7, vz + 6), Color = Color3.fromHex("FFD24A") }))
	-- the marina west of the pier: a jetty, three finger docks, boats tied up
	local mx = 300
	part(ctx.folders.Props, { Size = Vector3.new(8, 1, 120), CFrame = CFrame.new(mx, 1.5, SEA + 54), Color = Color3.fromHex("9B7653"), Material = Enum.Material.WoodPlanks })
	for k = 0, 2 do
		local z = SEA + 30 + k * 30
		part(ctx.folders.Props, { Size = Vector3.new(30, 1, 5), CFrame = CFrame.new(mx - 19, 1.5, z), Color = Color3.fromHex("9B7653"), Material = Enum.Material.WoodPlanks })
		for _, px in { mx - 33, mx - 4 } do
			decor(part(ctx.folders.Props, { Shape = Enum.PartType.Cylinder, Size = Vector3.new(6, 1.2, 1.2), CFrame = CFrame.new(px, 0, z + 3) * CFrame.Angles(0, 0, math.pi / 2), Color = Color3.fromHex("6B4F3A") }))
		end
		prop("Beach_Boat", CFrame.new(mx - 18, -2.2, z + (if k == 1 then -13 else 13)) * CFrame.Angles(0, if k == 2 then math.pi else 0, 0))
	end
	for _, b in { { -700, SEA + 230 }, { 230, SEA + 200 }, { 760, SEA + 150 } } do
		prop("Beach_Boat", CFrame.new(b[1], -2.2, b[2]) * CFrame.Angles(0, rng:NextNumber(0, 2 * math.pi), 0))
	end
end

-- ── neon signs on Neon Market shops, LED screens on Downtown towers ──
local WORDS = { "OPEN", "NOODLES", "KARAOKE", "BOBA", "RAMEN", "GAMES", "24H", "DUMPLINGS", "VINYL", "MANGA", "SUSHI", "BAR" }
local SCREENS = { "Screen_City", "Screen_Ride", "Billboard_Volt", "Billboard_Pixel", "Billboard_Noodle", "Billboard_Radio" }

local function neonSign(m: Model, t)
	local w = math.min(16, (t.MassHi.X - t.MassLo.X) * 0.6)
	local y = math.clamp(t.Hi.Y * 0.62, 11, 22)
	local at = m:GetPivot() * CFrame.new((t.MassLo.X + t.MassHi.X) / 2, y, t.MassLo.Z - 0.35)
	local col = NEON[rng:NextInteger(1, #NEON)]
	local board = decor(part(ctx.folders.Props, { Size = Vector3.new(w, 3.4, 0.3), CFrame = at, Color = GRAPHITE }))
	ctx.sign(board, Enum.NormalId.Front, WORDS[rng:NextInteger(1, #WORDS)], col, GRAPHITE)
	local function p(x, yy)
		return (at * CFrame.new(x, yy, -0.25)).Position
	end
	tube(p(-w / 2 - 0.15, 1.85), p(w / 2 + 0.15, 1.85), col, 0.3)
	tube(p(-w / 2 - 0.15, -1.85), p(w / 2 + 0.15, -1.85), col, 0.3)
	tube(p(-w / 2 - 0.15, -1.85), p(-w / 2 - 0.15, 1.85), col, 0.3)
	tube(p(w / 2 + 0.15, -1.85), p(w / 2 + 0.15, 1.85), col, 0.3)
end

local function towerScreen(m: Model, t)
	local w = math.min(24, (t.MassHi.X - t.MassLo.X) * 0.55)
	local at = m:GetPivot() * CFrame.new((t.MassLo.X + t.MassHi.X) / 2, t.Hi.Y * 0.45, t.MassLo.Z - 0.35)
	local p = decor(part(ctx.folders.Props, { Size = Vector3.new(w, w / 2, 0.3), CFrame = at, Color = GRAPHITE }))
	if not picture(p, Enum.NormalId.Front, SCREENS[rng:NextInteger(1, #SCREENS)], true) then
		p:Destroy()
	end
end

function CityDressing.Facades()
	for _, m in ctx.folders.Buildings:GetChildren() do
		if not m:IsA("Model") then
			continue
		end
		local t = ctx.template(m.Name)
		if not t then
			continue
		end
		local district = ctx.district(m:GetPivot().Position)
		if string.sub(m.Name, 1, 5) == "Shop_" and district == "neon_market" and rng:NextNumber() < 0.45 then
			neonSign(m, t)
		elseif string.sub(m.Name, 1, 6) == "Tower_" and district == "downtown" and t.Hi.Y > 90 and rng:NextNumber() < 0.3 then
			towerScreen(m, t)
		end
	end
end

-- ── ground ──
local PAVEMENT = {
	old_town = { Color3.fromHex("C8B6A0"), Enum.Material.Cobblestone },
	neon_market = { Color3.fromHex("77727F"), Enum.Material.Slate },
	downtown = { Color3.fromHex("CBCDD3"), Enum.Material.Pavement },
	coast = { Color3.fromHex("E3D5B8"), Enum.Material.Sandstone },
}
CityDressing.Pavement = PAVEMENT

function CityDressing.Ground()
	for _, p in ctx.folders.Blocks:GetChildren() do
		if p:IsA("BasePart") and p.Color == ctx.C.sidewalk and p.Material == Enum.Material.Concrete then
			local style = PAVEMENT[ctx.district(p.Position)]
			if style then
				p.Color, p.Material = style[1], style[2]
			end
		end
	end
	-- road wear: a manhole cover every ~130 studs, a patch now and then (flat roads only)
	local wear = 0
	for _, seg in ctx.roadSegs do
		local a, b, w = seg[1], seg[2], seg[3]
		local len = (b - a).Magnitude
		if len < 60 or math.abs(a.Y - ctx.ROAD_Y) > 0.05 or math.abs(b.Y - ctx.ROAD_Y) > 0.05 then
			continue
		end
		local dir = Vector3.new(b.X - a.X, 0, b.Z - a.Z).Unit
		local right = Vector3.new(-dir.Z, 0, dir.X)
		local n = math.floor(len / 130)
		for k = 1, n do
			local p = a:Lerp(b, (k - 0.5) / n) + right * ((rng:NextInteger(0, 1) * 2 - 1) * w * rng:NextNumber(0.25, 0.55))
			decor(part(ctx.folders.Markings, { Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.06, 3.4, 3.4), CFrame = CFrame.new(p.X, ctx.ROAD_Y + 0.04, p.Z) * CFrame.Angles(0, 0, math.pi / 2),
				Color = Color3.fromHex("3B3E45"), Material = Enum.Material.DiamondPlate, CastShadow = false }))
			wear += 1
			if k % 2 == 0 then
				local q = a:Lerp(b, rng:NextNumber(0.1, 0.9)) + right * (rng:NextNumber(-0.6, 0.6) * w)
				decor(part(ctx.folders.Markings, { Size = Vector3.new(rng:NextNumber(5, 11), 0.03, rng:NextNumber(4, 9)), CFrame = CFrame.lookAt(Vector3.new(q.X, ctx.ROAD_Y + 0.02, q.Z), Vector3.new(q.X, ctx.ROAD_Y + 0.02, q.Z) + dir),
					Color = Color3.fromHex("33363E"), Material = Enum.Material.Asphalt, CastShadow = false }))
				wear += 1
			end
		end
	end
	-- terrain: stylised colours, leafy grass and dirt patches in the open country
	local terrain = Workspace.Terrain
	for mat, hex in { [Enum.Material.Grass] = "6BA04A", [Enum.Material.LeafyGrass] = "5A9241", [Enum.Material.Ground] = "8F6E4C",
		[Enum.Material.Sand] = "E9D7A6", [Enum.Material.Rock] = "8E8A84" } do
		terrain:SetMaterialColor(mat, Color3.fromHex(hex))
	end
	for k = 1, 90 do
		local x, z = rng:NextNumber(-2900, 2900), rng:NextNumber(-2900, ctx.SEA_Z - 120)
		if math.max(math.abs(x), math.abs(z)) > ctx.RING + 80 then
			local r = rng:NextNumber(30, 70)
			local region = Region3.new(Vector3.new(x - r, -4, z - r), Vector3.new(x + r, 4, z + r)):ExpandToGrid(4)
			terrain:ReplaceMaterial(region, 4, Enum.Material.Grass, if k % 6 == 0 then Enum.Material.Ground else Enum.Material.LeafyGrass)
		end
	end
	return wear
end

-- ── City round 4: the airport stunt yard and the Surge coins ──
-- On the open apron (top at road height): a big kicker west of the old west ramp (chain the two), a
-- gap jump east of the old east ramp, and a drift pad between the airliners and the runway.
function CityDressing.StuntYard()
	local f, Y, z = ctx.folders.Props, ctx.ROAD_Y, -2470
	local METAL, STRIPE = Color3.fromHex("3A3F48"), ctx.C.amber
	local function ramp(name: string, x: number, size: Vector3, go: Vector3, rising: boolean)
		local at = Vector3.new(x, Y + size.Y / 2, z)
		local cf = if rising then CFrame.lookAt(at, at - go) else CFrame.lookAt(at, at + go)
		part(f, { ClassName = "WedgePart", Name = name, Size = size, CFrame = cf, Color = METAL, Material = Enum.Material.Metal })
		for _, sgn in { -1, 1 } do
			decor(part(f, { ClassName = "WedgePart", Size = Vector3.new(0.3, size.Y + 0.2, size.Z + 0.2), CFrame = cf * CFrame.new(sgn * (size.X / 2 + 0.1), 0.05, 0), Color = STRIPE }))
		end
	end
	ramp("JumpRamp", -560, Vector3.new(20, 14, 36), Vector3.new(-1, 0, 0), true) -- lip at x -578, flies west
	ramp("JumpRamp", 560, Vector3.new(18, 8, 26), Vector3.new(1, 0, 0), true) -- lip at x 573
	ramp("LandingRamp", 600, Vector3.new(18, 6, 26), Vector3.new(1, 0, 0), false) -- 14 gap: clear it at 60+
	table.insert(ctx.coinSpots, Vector3.new(-594, 19, z)) -- over the kicker's flight: jump for it
	table.insert(ctx.coinSpots, Vector3.new(580, 17, z)) -- over the gap
	-- the drift pad: an outer ring of white dashes, an amber inner ring, cones and tyre stacks
	local c = Vector3.new(0, Y, z)
	for k = 0, 35 do
		local a = k / 36 * 2 * math.pi
		local p = c + Vector3.new(math.cos(a), 0, math.sin(a)) * 52
		decor(part(ctx.folders.Markings, { Size = Vector3.new(2, 0.06, 6), CFrame = CFrame.lookAt(p + Vector3.new(0, 0.03, 0), p + Vector3.new(0, 0.03, 0) + Vector3.new(-math.sin(a), 0, math.cos(a))), Color = ctx.C.offwhite }))
		if k % 2 == 0 then
			local q = c + Vector3.new(math.cos(a), 0, math.sin(a)) * 25
			decor(part(ctx.folders.Markings, { Size = Vector3.new(1.4, 0.06, 4), CFrame = CFrame.lookAt(q + Vector3.new(0, 0.03, 0), q + Vector3.new(0, 0.03, 0) + Vector3.new(-math.sin(a), 0, math.cos(a))), Color = STRIPE }))
		end
		if k % 3 == 0 then
			local q = c + Vector3.new(math.cos(a), 0, math.sin(a)) * 60
			decor(part(f, { Size = Vector3.new(1.6, 0.3, 1.6), CFrame = CFrame.new(q + Vector3.new(0, 0.15, 0)), Color = Color3.fromHex("F26B2A") }))
			decor(part(f, { Shape = Enum.PartType.Ball, Size = Vector3.new(1, 2.4, 1), CFrame = CFrame.new(q + Vector3.new(0, 1.2, 0)), Color = Color3.fromHex("F26B2A") }))
		end
	end
	for _, d in { Vector3.new(-70, 0, -40), Vector3.new(70, 0, -40), Vector3.new(-70, 0, 40), Vector3.new(70, 0, 40) } do
		for k = 0, 2 do
			decor(part(f, { Shape = Enum.PartType.Cylinder, Size = Vector3.new(1.4, 4, 4), CFrame = CFrame.new(c + d + Vector3.new(0, 0.7 + k * 1.4, 0)) * CFrame.Angles(0, 0, math.pi / 2), Color = GRAPHITE }))
		end
	end
	for _, sign in { { Vector3.new(0, 0, -68), "DRIFT PAD" }, { Vector3.new(-470, 0, -40), "STUNT YARD" } } do
		local p = c + sign[1]
		local board = decor(part(f, { Size = Vector3.new(18, 3.6, 0.5), CFrame = CFrame.new(p + Vector3.new(0, 7, 0)) * CFrame.Angles(0, math.pi, 0), Color = GRAPHITE }))
		ctx.sign(board, Enum.NormalId.Front, sign[2], ctx.C.amber, GRAPHITE)
		for _, sgn in { -1, 1 } do
			decor(part(f, { Size = Vector3.new(0.5, 9, 0.5), CFrame = CFrame.new(p + Vector3.new(sgn * 8, 4.5, 0)), Color = Color3.fromHex("3A3F48") }))
		end
	end
end

-- Ten Surge coins in each district of StuntConfig.CoinDistricts: the special spots registered in
-- ctx.coinSpots first (over the stunt yard's jumps, on Lookout Isle), then spots picked from a fixed
-- generator: open ground (terrain, plazas, parks, pavements, car parks), never a road, a roof or a
-- prop, at least 140 studs from every other coin. Needs the map in Workspace (raycasts).
function CityDressing.Coins()
	local gen = Random.new(20261224)
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = { ctx.folders.Roads.Parent }
	params.RespectCanCollide = true
	-- Terrain from its voxels, not a raycast: fresh terrain has no collision yet, so rays miss it
	-- and placement would depend on timing. Returns the top surface's material and height.
	local function terrainTop(x: number, z: number): (Enum.Material, number)
		local cx, cz = math.floor(x / 4) * 4, math.floor(z / 4) * 4
		local mats, occ = Workspace.Terrain:ReadVoxels(Region3.new(Vector3.new(cx, -12, cz), Vector3.new(cx + 4, 52, cz + 4)), 4)
		for y = mats.Size.Y, 1, -1 do
			if mats[1][y][1] ~= Enum.Material.Air then
				return mats[1][y][1], -12 + (y - 1) * 4 + occ[1][y][1] * 4
			end
		end
		return Enum.Material.Air, -12
	end
	local room = OverlapParams.new()
	room.FilterType = Enum.RaycastFilterType.Include
	room.FilterDescendantsInstances = { ctx.folders.Roads.Parent }
	room.RespectCanCollide = true
	local placed: { Vector3 } = {}
	local function far(p: Vector3): boolean
		for _, q in placed do
			if Vector3.new(p.X - q.X, 0, p.Z - q.Z).Magnitude < 140 then
				return false
			end
		end
		return true
	end
	local function coin(p: Vector3, district: string, k: number)
		local c = part(ctx.folders.Props, {
			Name = "SurgeCoin", Shape = Enum.PartType.Cylinder, Size = Vector3.new(0.8, 5, 5),
			CFrame = CFrame.new(p) * CFrame.Angles(0, 0, math.pi / 2), Color = Color3.fromHex("FFC93C"), Material = Enum.Material.Neon,
		})
		c.CanCollide, c.CanQuery = false, false
		c:SetAttribute("CoinId", `{district}_{k}`)
		c:SetAttribute("District", district)
		game:GetService("CollectionService"):AddTag(c, "SR_Coin")
		table.insert(placed, p)
	end
	for _, d in StuntConfig.CoinDistricts do
		local k = 0
		for _, p in ctx.coinSpots do
			if ctx.district(p) == d and k < StuntConfig.CoinsPerDistrict then
				k += 1
				coin(p, d, k)
			end
		end
		for _ = 1, 20000 do
			if k >= StuntConfig.CoinsPerDistrict then
				break
			end
			local x, z = gen:NextNumber(-2900, 2900), gen:NextNumber(-2900, 3700)
			if ctx.district(Vector3.new(x, 0, z)) ~= d then
				continue
			end
			local mat, top = terrainTop(x, z)
			local hit = Workspace:Raycast(Vector3.new(x, 400, z), Vector3.new(0, -500, 0), params)
			local open, at
			if hit and hit.Position.Y > top then -- a part above the ground: only a low pavement block
				open = hit.Normal.Y >= 0.9 and hit.Instance:IsDescendantOf(ctx.folders.Blocks) and hit.Position.Y < 3
				at = hit.Position
			else -- bare terrain: flat enough (neighbours within 2 studs) and not water
				local _, tx = terrainTop(x + 6, z)
				local _, tz = terrainTop(x, z + 6)
				open = mat ~= Enum.Material.Water and mat ~= Enum.Material.Air and math.abs(tx - top) <= 2 and math.abs(tz - top) <= 2
				at = Vector3.new(x, top, z)
			end
			if not open or at.Y < -0.5 or at.Y > 40 then
				continue
			end
			-- room for a car where you grab it (the ground it stands on is below the box)
			if #Workspace:GetPartBoundsInBox(CFrame.new(at + Vector3.new(0, 2.6, 0)), Vector3.new(9, 4, 9), room) > 0 then
				continue
			end
			local p = at + Vector3.new(0, 4, 0)
			if open and far(p) then
				k += 1
				coin(p, d, k)
			end
		end
		if k < StuntConfig.CoinsPerDistrict then
			warn(`[CityDressing] only {k} Surge coins found room in {d}`)
		end
	end
end

return CityDressing
