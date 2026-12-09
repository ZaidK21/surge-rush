--!nonstrict
-- Minimap (ModuleScript) — StarterPlayerScripts/UI/Minimap
-- Round, heading-up minimap (bottom-left). Water, parks, buildings and roads are drawn once
-- (MapShapes + the road graph); each frame only the pan/rotation/zoom change, so it stays cheap.
-- ZoomMode: "Auto" zooms out with speed, "Close" / "Far" stay put (Settings: MinimapZoom).
--
-- Hierarchy:  Root > Clip (CanvasGroup, round) > World (rotates) > Zoom (UIScale) > Pan (moves) > shapes/roads/route

local Theme = require(script.Parent.Theme)

local Minimap = {}
Minimap.__index = Minimap

local SIZE = 230
local RADIUS = SIZE / 2
local BASE_PPS = 0.12 -- pixels per stud at zoom 1
local ROUTE_WIDTH = 22 -- studs
local ZOOM = { Close = 1.5, Far = 0.8 }
local SHAPE_COLOR = { Building = Theme.MapBuilding, Park = Theme.MapPark, Water = Theme.MapWater }

local function frame(parent, props)
	local f = Instance.new("Frame")
	f.BorderSizePixel = 0
	for k, v in props do
		f[k] = v
	end
	f.Parent = parent
	return f
end

local function corner(parent, scale)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(scale or 1, 0)
	c.Parent = parent
end

-- Rotated bar between two world points, in Pan space.
local function bar(parent, a: Vector3, b: Vector3, width: number, color: Color3, z: number)
	local ax, az, bx, bz = a.X * BASE_PPS, a.Z * BASE_PPS, b.X * BASE_PPS, b.Z * BASE_PPS
	local dx, dz = bx - ax, bz - az
	local len = math.sqrt(dx * dx + dz * dz)
	return frame(parent, {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromOffset((ax + bx) / 2, (az + bz) / 2),
		Size = UDim2.fromOffset(len + width * BASE_PPS, width * BASE_PPS),
		Rotation = math.deg(math.atan2(dz, dx)),
		BackgroundColor3 = color,
		ZIndex = z,
	})
end

function Minimap.new(parent: Instance)
	local self = setmetatable({}, Minimap)
	self.Zoom = 1.4
	self.ZoomMode = "Auto"

	local root = frame(parent, {
		Name = "Minimap",
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 32, 1, -32),
		Size = UDim2.fromOffset(SIZE, SIZE),
		BackgroundTransparency = 1,
	})
	self.Root = root

	local clip = Instance.new("CanvasGroup")
	clip.Name = "Clip"
	clip.Size = UDim2.fromScale(1, 1)
	clip.BackgroundColor3 = Theme.MapBackground
	clip.BackgroundTransparency = 0.12
	clip.BorderSizePixel = 0
	corner(clip)
	clip.Parent = root

	local ring = frame(root, { Name = "Ring", Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, ZIndex = 5 })
	corner(ring)
	local stroke = Instance.new("UIStroke")
	stroke.Thickness = 3
	stroke.Color = Theme.OffWhite
	stroke.Transparency = 0.35
	stroke.Parent = ring

	self.World = frame(clip, { Name = "World", Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.fromOffset(0, 0), BackgroundTransparency = 1 })
	local zoom = frame(self.World, { Name = "Zoom", Size = UDim2.fromOffset(0, 0), BackgroundTransparency = 1 })
	self.Scale = Instance.new("UIScale")
	self.Scale.Scale = self.Zoom
	self.Scale.Parent = zoom
	self.Pan = frame(zoom, { Name = "Pan", Size = UDim2.fromOffset(0, 0), BackgroundTransparency = 1 })
	self.Shapes = frame(self.Pan, { Name = "Shapes", Size = UDim2.fromOffset(0, 0), BackgroundTransparency = 1, ZIndex = 0 }) -- under the roads
	self.Roads = frame(self.Pan, { Name = "Roads", Size = UDim2.fromOffset(0, 0), BackgroundTransparency = 1 })
	self.Route = frame(self.Pan, { Name = "Route", Size = UDim2.fromOffset(0, 0), BackgroundTransparency = 1 })

	-- player arrow (always centre, pointing up)
	local arrow = Instance.new("TextLabel")
	arrow.Name = "Player"
	arrow.AnchorPoint = Vector2.new(0.5, 0.5)
	arrow.Position = UDim2.fromScale(0.5, 0.5)
	arrow.Size = UDim2.fromOffset(22, 22)
	arrow.BackgroundTransparency = 1
	arrow.Text = "▲"
	arrow.TextColor3 = Theme.OffWhite
	arrow.TextSize = 20
	arrow.FontFace = Theme.Bold
	arrow.ZIndex = 6
	arrow.Parent = root

	local north = arrow:Clone()
	north.Name = "North"
	north.Text = "N"
	north.TextSize = 14
	north.TextColor3 = Theme.OffWhite
	north.Parent = root
	self.North = north

	local dest = Instance.new("Frame")
	dest.Name = "Destination"
	dest.AnchorPoint = Vector2.new(0.5, 0.5)
	dest.Size = UDim2.fromOffset(14, 14)
	dest.BackgroundColor3 = Theme.Amber
	dest.BorderSizePixel = 0
	dest.ZIndex = 6
	dest.Visible = false
	corner(dest)
	local dStroke = Instance.new("UIStroke")
	dStroke.Color = Theme.Graphite
	dStroke.Thickness = 2
	dStroke.Parent = dest
	dest.Parent = root
	self.Dest = dest

	-- surge district: a soft amber glow (wide faint disc + small core), clamped to the rim when off-map
	local surge = frame(root, { Name = "Surge", AnchorPoint = Vector2.new(0.5, 0.5), Size = UDim2.fromOffset(56, 56),
		BackgroundColor3 = Theme.Amber, BackgroundTransparency = 0.8, ZIndex = 4, Visible = false })
	corner(surge)
	local core = frame(surge, { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.fromScale(0.45, 0.45),
		BackgroundColor3 = Theme.Amber, BackgroundTransparency = 0.55, ZIndex = 4 })
	corner(core)
	self.Surge = surge
	return self
end

-- Screen offset of a world point from the centre, clamped to the rim.
local function project(self, world: Vector3, pos: Vector3, s: number, c: number): (number, number)
	local rx = (world.X - pos.X) * BASE_PPS * self.Zoom
	local rz = (world.Z - pos.Z) * BASE_PPS * self.Zoom
	local sx, sy = rx * c - rz * s, rx * s + rz * c
	local len = math.sqrt(sx * sx + sy * sy)
	local maxLen = RADIUS - 12
	if len > maxLen then
		sx, sy = sx / len * maxLen, sy / len * maxLen
	end
	return sx, sy
end

function Minimap:DrawRoads(graph)
	self.Roads:ClearAllChildren()
	for _, e in graph.Edges do
		bar(self.Roads, e.A.Position, e.B.Position, e.Width, Theme.RoadOnMap, 1)
	end
	for _, n in graph.NodeList do
		local d = n.Width * BASE_PPS
		local dot = frame(self.Roads, {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromOffset(n.Position.X * BASE_PPS, n.Position.Z * BASE_PPS),
			Size = UDim2.fromOffset(d, d),
			BackgroundColor3 = Theme.RoadOnMap,
			ZIndex = 1,
		})
		corner(dot, 0.2)
	end
end

-- folder: ReplicatedStorage.MapShapes (Vector3Value per footprint; attributes Kind, Size).
-- Axis-aligned rectangles only. shortcut: no rotation, add a Rotation attribute once the real map has turned buildings.
function Minimap:DrawShapes(folder: Instance)
	self.Shapes:ClearAllChildren()
	for _, v in folder:GetChildren() do
		local size, kind = v:GetAttribute("Size"), v:GetAttribute("Kind")
		if typeof(size) == "Vector2" and SHAPE_COLOR[kind] then
			local f = frame(self.Shapes, {
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.fromOffset(v.Value.X * BASE_PPS, v.Value.Z * BASE_PPS),
				Size = UDim2.fromOffset(size.X * BASE_PPS, size.Y * BASE_PPS),
				BackgroundColor3 = SHAPE_COLOR[kind],
				ZIndex = 0,
			})
			if kind == "Park" then
				corner(f, 0.08)
			end
		end
	end
end

function Minimap:SetRoute(points)
	self.Route:ClearAllChildren()
	for i = 2, #points - 1 do -- from first node onward; player->node lead drawn in Update
		bar(self.Route, points[i], points[i + 1], ROUTE_WIDTH, Theme.Amber, 3)
	end
	self.Lead = if #points >= 2 then bar(self.Route, points[1], points[2], ROUTE_WIDTH, Theme.Amber, 3) else nil
	self.RoutePoints = points
end

-- pos: player position, look: facing vector, speed01: 0..1, destination: Vector3?
local FRAME = 1 / 30

function Minimap:Update(dt: number, pos: Vector3, look: Vector3, speed01: number, destination: Vector3?, surgeCenter: Vector3?)
	-- Any change inside the CanvasGroup redraws all its roads and shapes, so move it 30 times a second.
	-- shortcut: fixed 30 Hz, measure in the MicroProfiler on a phone and raise it if there is room.
	self.Acc = (self.Acc or 0) + dt
	if self.Acc < FRAME then
		return
	end
	dt, self.Acc = self.Acc, 0
	self.Pan.Position = UDim2.fromOffset(-pos.X * BASE_PPS, -pos.Z * BASE_PPS)
	local rotation = -90 - math.deg(math.atan2(look.Z, look.X))
	self.World.Rotation = rotation

	-- zoom out as you go faster (Forza-style)
	local targetZoom = ZOOM[self.ZoomMode] or 1.5 - 0.65 * speed01
	self.Zoom += (targetZoom - self.Zoom) * (1 - math.exp(-2 * dt))
	self.Scale.Scale = self.Zoom

	-- keep the player->first-node lead line attached to the player
	if self.Lead and self.RoutePoints and #self.RoutePoints >= 2 then
		local a, b = pos, self.RoutePoints[2]
		local ax, az, bx, bz = a.X * BASE_PPS, a.Z * BASE_PPS, b.X * BASE_PPS, b.Z * BASE_PPS
		local dx, dz = bx - ax, bz - az
		self.Lead.Position = UDim2.fromOffset((ax + bx) / 2, (az + bz) / 2)
		self.Lead.Size = UDim2.fromOffset(math.sqrt(dx * dx + dz * dz) + ROUTE_WIDTH * BASE_PPS, ROUTE_WIDTH * BASE_PPS)
		self.Lead.Rotation = math.deg(math.atan2(dz, dx))
	end

	local theta = math.rad(rotation)
	local s, c = math.sin(theta), math.cos(theta)
	self.North.Position = UDim2.new(0.5, s * (RADIUS - 12), 0.5, -c * (RADIUS - 12))

	if destination then
		local sx, sy = project(self, destination, pos, s, c)
		self.Dest.Position = UDim2.new(0.5, sx, 0.5, sy)
		self.Dest.Visible = true
	else
		self.Dest.Visible = false
	end

	if surgeCenter then
		local sx, sy = project(self, surgeCenter, pos, s, c)
		self.Surge.Position = UDim2.new(0.5, sx, 0.5, sy)
		self.Surge.BackgroundTransparency = 0.82 + 0.08 * math.sin(os.clock() * 3) -- slow breathe
		self.Surge.Visible = true
	else
		self.Surge.Visible = false
	end
end

return Minimap
