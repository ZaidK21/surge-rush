--!nonstrict
-- Speedometer (ModuleScript) — StarterPlayerScripts/UI/Speedometer
-- Bottom-right (spec: docs/ui/preview_v3_minimal/01_driving_pc.png): a big italic number, the
-- unit under it (km/h or mph, from Settings), a small gear number, and one thin arc that fills
-- with revs and turns red near the top. The arc is drawn from short segments so it reads as a
-- line; segments are only repainted when the fill moves.

local Theme = require(script.Parent.Theme)

local Speedometer = {}
Speedometer.__index = Speedometer

local SIZE = 210
local SEGMENTS = 56
local SWEEP = 270 -- degrees, open at the bottom
local RED_FROM = 0.84 -- fraction of the arc that is red when lit
local GEARS = 6
local MPH = 0.621371
local DIM = 0.84

function Speedometer.new(parent: Instance)
	local self = setmetatable({}, Speedometer)
	local root = Instance.new("Frame")
	root.Name = "Speedometer"
	root.AnchorPoint = Vector2.new(1, 1)
	root.Position = UDim2.new(1, -40, 1, -30)
	root.Size = UDim2.fromOffset(SIZE, SIZE)
	root.BackgroundTransparency = 1
	root.Parent = parent
	self.Root = root

	-- the arc
	self.Segs = {}
	local r = SIZE / 2 - 8
	local segLen = 2 * math.pi * r * (SWEEP / 360) / SEGMENTS + 1.5 -- a hair of overlap: no gaps
	for i = 0, SEGMENTS - 1 do
		local a = math.rad(135 + SWEEP * (i + 0.5) / SEGMENTS)
		local seg = Instance.new("Frame")
		seg.AnchorPoint = Vector2.new(0.5, 0.5)
		seg.Position = UDim2.new(0.5, math.cos(a) * r, 0.5, math.sin(a) * r)
		seg.Size = UDim2.fromOffset(segLen, 4)
		seg.Rotation = math.deg(a) + 90
		seg.BorderSizePixel = 0
		seg.BackgroundColor3 = if (i + 1) / SEGMENTS > RED_FROM then Theme.Red else Theme.OffWhite
		seg.BackgroundTransparency = DIM
		seg.Parent = root
		self.Segs[i + 1] = seg
	end

	local function text(name: string, size: number, font: Font, color: Color3, y: number, h: number): TextLabel
		local t = Instance.new("TextLabel")
		t.Name = name
		t.AnchorPoint = Vector2.new(0.5, 0.5)
		t.Position = UDim2.new(0.5, 0, 0, y)
		t.Size = UDim2.fromOffset(SIZE - 40, h)
		t.BackgroundTransparency = 1
		t.FontFace = font
		t.TextSize = size
		t.TextColor3 = color
		t.TextStrokeTransparency = 0.8
		t.TextXAlignment = Enum.TextXAlignment.Center
		t.Text = ""
		t.Parent = root
		return t
	end
	self.Speed = text("Speed", 72, Theme.Display, Theme.OffWhite, 96, 76)
	self.Unit = text("Unit", 14, Theme.SemiBold, Theme.Sub, 140, 18)
	self.Gear = text("Gear", 18, Theme.SemiBold, Theme.Mute, 172, 22)
	self.Speed.Text = "0"
	self.Unit.Text = "km/h"
	self.Gear.Text = "N"
	self.Lit = -1
	self.Units = "kmh"
	return self
end

function Speedometer:SetUnits(units: string)
	self.Units = if units == "mph" then "mph" else "kmh"
	self.Unit.Text = if self.Units == "mph" then "mph" else "km/h"
end

-- forwardSpeed in studs/s (negative = reverse), topSpeed studs/s
function Speedometer:Update(forwardSpeed: number, topSpeed: number, kmhFactor: number, throttle: number)
	local v = math.abs(forwardSpeed) * kmhFactor
	if self.Units == "mph" then
		v *= MPH
	end
	self.Speed.Text = tostring(math.floor(v + 0.5))

	-- cosmetic gearbox: gears spaced so higher gears are longer
	local s01 = math.clamp(math.abs(forwardSpeed) / math.max(topSpeed, 1), 0, 1)
	local gearText, rpm
	if forwardSpeed < -1 then
		gearText, rpm = "R", 0.3 + 0.6 * math.clamp(-forwardSpeed / 30, 0, 1)
	elseif math.abs(forwardSpeed) < 1 and math.abs(throttle) < 0.05 then
		gearText, rpm = "N", 0.08
	else
		local g = 1
		for i = 1, GEARS do
			if s01 <= (i / GEARS) ^ 1.25 then
				g = i
				break
			end
		end
		local lo = ((g - 1) / GEARS) ^ 1.25
		local hi = (g / GEARS) ^ 1.25
		gearText = tostring(g)
		rpm = 0.3 + 0.7 * math.clamp((s01 - lo) / math.max(hi - lo, 1e-3), 0, 1)
	end
	self.Gear.Text = gearText
	local lit = math.floor(rpm * SEGMENTS + 0.5)
	if lit ~= self.Lit then -- only repaint when the fill moves a segment
		self.Lit = lit
		for i, seg in self.Segs do
			seg.BackgroundTransparency = if i <= lit then 0 else DIM
		end
		self.Gear.TextColor3 = if lit / SEGMENTS > RED_FROM then Theme.Red else Theme.Mute
	end
end

return Speedometer
