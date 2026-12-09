--!nonstrict
-- DashboardScreen (ModuleScript) — StarterPlayerScripts/UI/DashboardScreen
-- In-car GPS screen (SurfaceGui on the car's DashScreen part): turn arrow,
-- distance to turn, instruction, destination and ETA. Idle: Surge Rush logo.

local Theme = require(script.Parent.Theme)

local DashboardScreen = {}
DashboardScreen.__index = DashboardScreen

local function label(parent, props)
	local t = Instance.new("TextLabel")
	t.BackgroundTransparency = 1
	t.TextColor3 = Theme.OffWhite
	t.FontFace = Theme.Bold
	t.TextScaled = true
	for k, v in props do
		t[k] = v
	end
	t.Parent = parent
	return t
end

function DashboardScreen.new(playerGui: Instance, screenPart: BasePart)
	local self = setmetatable({}, DashboardScreen)
	local gui = Instance.new("SurfaceGui")
	gui.Name = "SR_DashScreen"
	gui.Adornee = screenPart
	gui.Face = Enum.NormalId.Back -- the face that looks at the driver
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = 160
	gui.LightInfluence = 0
	gui.Brightness = 1.6
	gui.ResetOnSpawn = false
	self.Gui = gui

	local bg = Instance.new("Frame")
	bg.Size = UDim2.fromScale(1, 1)
	bg.BackgroundColor3 = Color3.fromHex("0E1013")
	bg.BorderSizePixel = 0
	bg.Parent = gui

	-- arrow built from frames so no image assets are needed
	local arrow = Instance.new("Frame")
	arrow.Name = "Arrow"
	arrow.AnchorPoint = Vector2.new(0.5, 0.5)
	arrow.Position = UDim2.fromScale(0.2, 0.45)
	arrow.Size = UDim2.fromScale(0.26, 0.6)
	arrow.BackgroundTransparency = 1
	arrow.Parent = bg
	local shaft = Instance.new("Frame")
	shaft.AnchorPoint = Vector2.new(0.5, 0)
	shaft.Position = UDim2.fromScale(0.5, 0.3)
	shaft.Size = UDim2.fromScale(0.22, 0.7)
	shaft.BackgroundColor3 = Theme.Amber
	shaft.BorderSizePixel = 0
	shaft.Parent = arrow
	for _, side in { -1, 1 } do
		local wing = Instance.new("Frame")
		wing.AnchorPoint = Vector2.new(0.5, 0.5)
		wing.Position = UDim2.fromScale(0.5 + side * 0.17, 0.22)
		wing.Size = UDim2.fromScale(0.22, 0.5)
		wing.Rotation = side * 45
		wing.BackgroundColor3 = Theme.Amber
		wing.BorderSizePixel = 0
		wing.Parent = arrow
	end
	self.Arrow = arrow

	self.Distance = label(bg, {
		Position = UDim2.fromScale(0.38, 0.12),
		Size = UDim2.fromScale(0.58, 0.32),
		FontFace = Theme.Display,
		TextXAlignment = Enum.TextXAlignment.Left,
	})
	self.Instruction = label(bg, {
		Position = UDim2.fromScale(0.38, 0.46),
		Size = UDim2.fromScale(0.58, 0.16),
		TextColor3 = Theme.Sub,
		TextXAlignment = Enum.TextXAlignment.Left,
	})
	self.Footer = label(bg, {
		Position = UDim2.fromScale(0.05, 0.78),
		Size = UDim2.fromScale(0.9, 0.14),
		FontFace = Theme.Medium,
		TextColor3 = Theme.Sub,
		TextXAlignment = Enum.TextXAlignment.Left,
	})
	self.Idle = label(bg, {
		Position = UDim2.fromScale(0.1, 0.3),
		Size = UDim2.fromScale(0.8, 0.4),
		FontFace = Theme.Display,
		Text = "SURGE RUSH",
	})
	gui.Parent = playerGui
	return self
end

-- state = GPSController.State; fmtDist/fmtEta from MathUtil
function DashboardScreen:Update(state, fmtDist, fmtEta)
	local active = state.Active
	self.Idle.Visible = not active
	self.Arrow.Visible = active
	self.Distance.Visible = active
	self.Instruction.Visible = active
	self.Footer.Visible = active
	if not active then
		return
	end
	if state.Arrived then
		self.Arrow.Rotation = 0
		self.Distance.Text = "Arrived"
		self.Instruction.Text = state.Label
	else
		local dir = state.TurnDirection
		self.Arrow.Rotation = if dir == 1 then 90 elseif dir == -1 then -90 elseif dir == 2 then 180 else 0
		self.Distance.Text = fmtDist(state.TurnDistance)
		self.Instruction.Text = if dir == 1 then "Turn right"
			elseif dir == -1 then "Turn left"
			elseif dir == 2 then "Make a U-turn"
			else "Continue to destination"
	end
	self.Footer.Text = string.format("%s  ·  %s  ·  %s", state.Label, fmtDist(state.Remaining), fmtEta(state.EtaSeconds))
end

function DashboardScreen:Destroy()
	self.Gui:Destroy()
end

return DashboardScreen
