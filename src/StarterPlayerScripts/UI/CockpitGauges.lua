--!nonstrict
-- CockpitGauges (ModuleScript) — StarterPlayerScripts/UI
-- The live instruments of a first-person cockpit: one SurfaceGui per panel of CockpitData.<Class>.gauges, its
-- static face (blender/scripts/cockpit_gauge_art.py, uploaded as Gauge images) under live needles, arcs, rev bars,
-- shift lights, speed and gear. LAYOUT positions are the face images' own pixels, so they line up with the art.
-- Dials sweep 270 degrees, zero at lower left (cockpit_gauge_art.SWEEP).

local CockpitGauges = {}
CockpitGauges.__index = CockpitGauges

local SWEEP0, SWEEP1 = -135, 135
local FONT = Font.new("rbxasset://fonts/families/BuilderSans.json", Enum.FontWeight.Bold)
local WHITE = Color3.fromRGB(240, 244, 248)
local ORANGE = Color3.fromRGB(255, 110, 30)
local BLUE = Color3.fromRGB(70, 170, 255)
local AMBER = Color3.fromRGB(255, 150, 30)
local GOLD = Color3.fromRGB(226, 184, 120)
local IVORY = Color3.fromRGB(244, 236, 222)
local INK = Color3.fromRGB(24, 20, 16)

-- kind: "rev" (0..1 of the dial) or "speed" (km/h up to top). Screens glow (LightInfluence 0); paper dials do not.
local LAYOUT = {
	analog2 = {
		px = Vector2.new(1024, 328),
		needles = { { "rev", Vector2.new(262, 164), 150, ORANGE }, { "speed", Vector2.new(762, 164), 150, ORANGE, 240 } },
		texts = { { "gear", Vector2.new(512, 120), 64, WHITE } },
	},
	virtual = {
		px = Vector2.new(1024, 410),
		arcs = { { "rev", Vector2.new(230, 205), 170, 14, BLUE }, { "speed", Vector2.new(794, 205), 170, 14, BLUE, 240 } },
		texts = { { "speed", Vector2.new(512, 190), 96, WHITE }, { "gear", Vector2.new(230, 205), 92, WHITE } },
	},
	digital_wide = {
		px = Vector2.new(1024, 356),
		bars = true,
		texts = { { "speed", Vector2.new(512, 175), 132, IVORY }, { "gear", Vector2.new(830, 175), 84, GOLD } },
	},
	infotainment = { px = Vector2.new(1024, 570) },
	race = {
		px = Vector2.new(512, 512),
		arcs = { { "rev", Vector2.new(256, 256), 236, 14, AMBER } },
		lights = true,
		texts = { { "gear", Vector2.new(256, 246), 170, WHITE }, { "speed", Vector2.new(256, 374), 54, WHITE } },
	},
	vintage_speedo = { px = Vector2.new(512, 512), paper = true, needles = { { "speed", Vector2.new(256, 256), 214, INK, 140 } } },
	vintage_rev = { px = Vector2.new(512, 512), paper = true, needles = { { "rev", Vector2.new(256, 256), 214, INK } } },
}
CockpitGauges.LAYOUT = LAYOUT

local function dialAngle(frac: number): number
	return SWEEP0 + (SWEEP1 - SWEEP0) * math.clamp(frac, 0, 1)
end
CockpitGauges.DialAngle = dialAngle

local function frame(parent: Instance, props): Frame
	local f = Instance.new("Frame")
	f.BorderSizePixel = 0
	f.AnchorPoint = Vector2.new(0.5, 0.5)
	for k, v in props do
		f[k] = v
	end
	f.Parent = parent
	return f
end

-- One panel. spec = CockpitData gauge entry; images = the folder whose attributes hold the uploaded image ids.
local function panel(self, model: Model, id: string, spec, images: Instance)
	local layout = LAYOUT[spec.ui]
	if not layout then
		warn("[CockpitGauges] no layout for " .. tostring(spec.ui))
		return
	end
	local part = Instance.new("Part")
	part.Name = "Gauge_" .. id
	part.Anchored = true
	part.CanCollide, part.CanQuery, part.CanTouch, part.CastShadow = false, false, false, false
	part.Transparency = 1
	part.Size = Vector3.new(spec.size.X, spec.size.Y, 0.02)
	-- front face towards the eye: x = -right makes the look vector right x up (towards the driver)
	part.CFrame = CFrame.fromMatrix(spec.centre, -spec.right, spec.up)
	part.Parent = model

	local gui = Instance.new("SurfaceGui")
	gui.Face = Enum.NormalId.Front
	gui.SizingMode = Enum.SurfaceGuiSizingMode.FixedSize
	gui.CanvasSize = layout.px
	gui.LightInfluence = if layout.paper then 0.6 else 0
	gui.Brightness = if layout.paper then 1 else 1.3
	gui.ClipsDescendants = true
	gui.Parent = part

	local face = Instance.new("ImageLabel")
	face.Name = "Face"
	face.BackgroundTransparency = 1
	face.Size = UDim2.fromScale(1, 1)
	face.Image = images:GetAttribute(spec.ui .. "_face") or ""
	face.Parent = gui
	table.insert(self.faces, { face, spec.ui .. "_face" })

	for _, n in layout.needles or {} do
		local img = Instance.new("ImageLabel")
		img.BackgroundTransparency = 1
		img.AnchorPoint = Vector2.new(0.5, 0.5)
		img.Position = UDim2.fromOffset(n[2].X, n[2].Y)
		local px = 512 * n[3] / 240 -- needle.png: 512 px, its tip at 0.94 of a 240 px radius, like the faces' dials
		img.Size = UDim2.fromOffset(px, px)
		img.ImageColor3 = n[4]
		img.Image = images:GetAttribute("needle") or ""
		img.ZIndex = 3
		img.Parent = gui
		table.insert(self.faces, { img, "needle" })
		table.insert(self.needles, { img = img, kind = n[1], top = n[5] })
	end
	for _, a in layout.arcs or {} do
		local segs, count = {}, 54
		local len = a[3] * math.rad(270 / count) + 2
		for i = 1, count do
			local ang = dialAngle((i - 0.5) / count)
			local r = math.rad(ang)
			table.insert(segs, frame(gui, {
				Position = UDim2.fromOffset(a[2].X + math.sin(r) * a[3], a[2].Y - math.cos(r) * a[3]),
				Size = UDim2.fromOffset(len, a[4]),
				Rotation = ang,
				BackgroundColor3 = a[5],
				Visible = false,
				ZIndex = 2,
			}))
		end
		table.insert(self.lit, { segs = segs, kind = a[1], top = a[6], shown = 0 })
	end
	if layout.bars then -- digital_wide's rev band: 48 bars rising left to right, red past 0.82
		local segs = {}
		for i = 0, 47 do
			local h = 10 + 16 * (i / 48) ^ 1.5
			table.insert(segs, frame(gui, {
				AnchorPoint = Vector2.new(0, 1),
				Position = UDim2.fromOffset(120 + i * 16, 70),
				Size = UDim2.fromOffset(11, h),
				BackgroundColor3 = if i / 48 > 0.82 then Color3.fromRGB(230, 70, 50) else GOLD,
				Visible = false,
				ZIndex = 2,
			}))
		end
		table.insert(self.lit, { segs = segs, kind = "rev", shown = 0 })
	end
	if layout.lights then -- race: 9 shift lights from 55% revs, green, amber, red
		local segs = {}
		for i = 0, 8 do
			local f = frame(gui, {
				Position = UDim2.fromOffset(256 + (i - 4) * 26, 140),
				Size = UDim2.fromOffset(20, 20),
				BackgroundColor3 = ({ Color3.fromRGB(40, 220, 80), Color3.fromRGB(255, 180, 20), Color3.fromRGB(240, 40, 40) })[i // 3 + 1],
				Visible = false,
				ZIndex = 2,
			})
			Instance.new("UICorner", f).CornerRadius = UDim.new(0.5, 0)
			table.insert(segs, f)
		end
		table.insert(self.lit, { segs = segs, kind = "shift", shown = 0 })
	end
	for _, t in layout.texts or {} do
		local label = Instance.new("TextLabel")
		label.BackgroundTransparency = 1
		label.AnchorPoint = Vector2.new(0.5, 0.5)
		label.Position = UDim2.fromOffset(t[2].X, t[2].Y)
		label.Size = UDim2.fromOffset(t[3] * 3, t[3] * 1.2)
		label.FontFace = FONT
		label.TextSize = t[3]
		label.TextColor3 = t[4]
		label.Text = ""
		label.ZIndex = 4
		label.Parent = gui
		table.insert(self.texts, { label = label, kind = t[1] })
	end
	return part
end

-- Builds every panel of `gauges` into `model` (cockpit frame). Returns the object and the panel parts.
function CockpitGauges.new(model: Model, gauges, images: Instance)
	local self = setmetatable({ faces = {}, needles = {}, lit = {}, texts = {}, images = images }, CockpitGauges)
	local parts = {}
	for id, spec in gauges do
		local p = panel(self, model, id, spec, images)
		if p then
			table.insert(parts, p)
		end
	end
	return self, parts
end

-- kmh: shown speed; rev: 0..1 of the rev dial; gear: "1".."5", "R" or "N".
function CockpitGauges:Update(kmh: number, rev: number, gear: string)
	for _, f in self.faces do -- images arrive a moment after the cockpit when the server is still loading them
		if f[1].Image == "" then
			f[1].Image = self.images:GetAttribute(f[2]) or ""
		end
	end
	for _, n in self.needles do
		n.img.Rotation = dialAngle(if n.kind == "speed" then kmh / n.top else rev)
	end
	for _, l in self.lit do
		local frac = if l.kind == "speed" then kmh / l.top elseif l.kind == "shift" then (rev - 0.55) / 0.4 else rev
		local on = math.clamp(math.floor(frac * #l.segs + 0.5), 0, #l.segs)
		if on ~= l.shown then -- only touch the segments that change
			for i = math.min(on, l.shown) + 1, math.max(on, l.shown) do
				l.segs[i].Visible = i <= on
			end
			l.shown = on
		end
	end
	local speedText = tostring(math.floor(kmh + 0.5))
	for _, t in self.texts do
		local s = if t.kind == "speed" then speedText else gear
		if t.label.Text ~= s then
			t.label.Text = s
		end
	end
end

return CockpitGauges
