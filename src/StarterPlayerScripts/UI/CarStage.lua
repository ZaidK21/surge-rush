--!nonstrict
-- CarStage (ModuleScript) — StarterPlayerScripts/UI/CarStage
-- A live 3D car in the UI (ViewportFrame): the Dealership turntable, its tiles, the Garage.
-- Cars come from ReplicatedStorage.CarPreviews (ShowroomService). A car without a preview
-- shows an outline and "3D model not imported yet".
--
--   local stage = CarStage.new(parent, { Interactive = true, AutoSpin = true })
--   stage:SetCar("lux_ostra", look?)   -- look = a car record's Look (Shared/CarLook)
--   stage:Destroy()
-- Interactive: drag to rotate, mouse wheel / pinch to zoom. AutoSpin: turns slowly when idle.
-- The camera only moves while the stage is on screen.

local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local CarLook = require(ReplicatedStorage.Shared.CarLook)
local Theme = require(script.Parent.Theme)
local Kit = require(script.Parent.Kit)

local CarStage = {}
CarStage.__index = CarStage

local FOV = 30
local PITCH = math.rad(11)
local DEFAULT_YAW = math.rad(40) -- front three-quarter, nose to the right
local SPIN_SPEED = math.rad(9) -- per second
local IDLE_BEFORE_SPIN = 3

local function previews(): Folder?
	return ReplicatedStorage:FindFirstChild("CarPreviews") :: Folder?
end

-- True while every ancestor is visible (so hidden pages cost nothing).
local function shown(g: GuiObject): boolean
	local node: Instance? = g
	while node do
		if node:IsA("GuiObject") and not node.Visible then
			return false
		elseif node:IsA("LayerCollector") then
			return (node :: any).Enabled ~= false
		end
		node = node.Parent
	end
	return false
end

-- Outline of a car drawn from frames (body, cabin, two wheels).
local function outline(parent: Instance, note: string): Frame
	local holder = Kit.make("Frame", { Parent = parent, Name = "Pending", BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1) }) :: Frame
	local w = Kit.make("Frame", { Parent = holder, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.44),
		Size = UDim2.fromOffset(150, 56), BackgroundTransparency = 1 }) :: Frame
	local function shape(pos: UDim2, size: UDim2, radius: number)
		Kit.make("Frame", { Parent = w, Position = pos, Size = size, BackgroundTransparency = 1 }, {
			Kit.corner(radius),
			Kit.make("UIStroke", { Color = Theme.Mute, Transparency = 0.35, Thickness = 2 }),
		})
	end
	shape(UDim2.fromOffset(0, 22), UDim2.fromOffset(150, 22), 9) -- body
	shape(UDim2.fromOffset(34, 4), UDim2.fromOffset(74, 22), 10) -- cabin
	for _, x in { 22, 104 } do
		Kit.make("Frame", { Parent = w, Position = UDim2.fromOffset(x, 34), Size = UDim2.fromOffset(24, 24),
			BackgroundColor3 = Theme.Card2, BorderSizePixel = 0 }, {
			Kit.make("UICorner", { CornerRadius = UDim.new(1, 0) }),
			Kit.make("UIStroke", { Color = Theme.Mute, Transparency = 0.35, Thickness = 2 }),
		})
	end
	Kit.label(note, 12, { Parent = holder, AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0.44, 40),
		Size = UDim2.new(1, -16, 0, 18), FontFace = Theme.Medium, TextColor3 = Theme.Mute, TextXAlignment = Enum.TextXAlignment.Center })
	return holder
end

function CarStage.new(parent: Instance, opts: { [string]: any }?)
	local o = opts or {}
	local self = setmetatable({}, CarStage)
	self.Interactive = o.Interactive == true
	self.AutoSpin = o.AutoSpin == true
	self.Yaw = o.Yaw or DEFAULT_YAW
	self.Zoom = o.Zoom or 1
	self.TargetZoom = self.Zoom
	self.LastTouch = -math.huge
	self.Connections = {}

	local root = Kit.make("Frame", {
		Parent = parent,
		Name = "CarStage",
		BackgroundTransparency = 1,
		Size = o.Size or UDim2.fromScale(1, 1),
		Position = o.Position or UDim2.new(),
		AnchorPoint = o.AnchorPoint or Vector2.zero,
		LayoutOrder = o.LayoutOrder or 0,
		ZIndex = o.ZIndex or 1,
	}) :: Frame
	self.Root = root
	-- Destroyed with its screen (modal closed, tiles rebuilt): drop the per-frame connection too.
	table.insert(self.Connections, root.Destroying:Connect(function()
		self:Destroy()
	end))

	local vp = Kit.make("ViewportFrame", {
		Parent = root,
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		Ambient = Color3.fromRGB(150, 150, 158),
		LightColor = Color3.fromRGB(255, 248, 236),
		LightDirection = Vector3.new(-0.6, -1, -0.45),
		Active = self.Interactive,
		Selectable = false,
	}) :: ViewportFrame
	local cam = Instance.new("Camera")
	cam.FieldOfView = FOV
	cam.Parent = vp
	vp.CurrentCamera = cam
	self.Viewport, self.Camera = vp, cam

	if self.Interactive then
		local dragging, lastX = false, 0
		table.insert(self.Connections, vp.InputBegan:Connect(function(input)
			local t = input.UserInputType
			if t == Enum.UserInputType.MouseButton1 or t == Enum.UserInputType.Touch then
				dragging, lastX = true, input.Position.X
				self.LastTouch = os.clock()
			end
		end))
		table.insert(self.Connections, UserInputService.InputChanged:Connect(function(input)
			local t = input.UserInputType
			if dragging and (t == Enum.UserInputType.MouseMovement or t == Enum.UserInputType.Touch) then
				local dx = input.Position.X - lastX
				lastX = input.Position.X
				self.Yaw -= dx * 0.008 / math.max(Kit.totalScale(vp), 0.3)
				self.LastTouch = os.clock()
			end
		end))
		table.insert(self.Connections, UserInputService.InputEnded:Connect(function(input)
			local t = input.UserInputType
			if t == Enum.UserInputType.MouseButton1 or t == Enum.UserInputType.Touch then
				dragging = false
			end
		end))
		table.insert(self.Connections, vp.InputChanged:Connect(function(input)
			if input.UserInputType == Enum.UserInputType.MouseWheel then
				self.TargetZoom = math.clamp(self.TargetZoom - input.Position.Z * 0.08, 0.7, 1.35)
				self.LastTouch = os.clock()
			end
		end))
		table.insert(self.Connections, UserInputService.TouchPinch:Connect(function(_, scale, _, state)
			if state == Enum.UserInputState.Change and shown(vp) then
				self.TargetZoom = math.clamp(self.TargetZoom / math.clamp(scale, 0.9, 1.1), 0.7, 1.35)
			end
		end))
	end

	if self.Interactive or self.AutoSpin then
		table.insert(self.Connections, RunService.RenderStepped:Connect(function(dt)
			if not self.Model or not shown(vp) then
				return
			end
			if self.AutoSpin and os.clock() - self.LastTouch > IDLE_BEFORE_SPIN then
				self.Yaw += SPIN_SPEED * dt
			end
			self.Zoom += (self.TargetZoom - self.Zoom) * (1 - math.exp(-10 * dt))
			self:_frame()
		end))
	end
	return self
end

function CarStage:_frame()
	local m = self.Model
	if not m then
		return
	end
	local center, radius = self.Center, self.Radius
	local dist = radius / math.sin(math.rad(FOV / 2)) * 0.92 * self.Zoom
	local dir = Vector3.new(math.sin(self.Yaw) * math.cos(PITCH), math.sin(PITCH), -math.cos(self.Yaw) * math.cos(PITCH))
	self.Camera.CFrame = CFrame.lookAt(center + dir * dist, center)
end

function CarStage:_clear()
	if self.Model then
		self.Model:Destroy()
		self.Model = nil
	end
	local pending = self.Root:FindFirstChild("Pending")
	if pending then
		pending:Destroy()
	end
end

-- Shows a car (nil = nothing). `look` paints the preview like the player's car.
function CarStage:SetCar(vehicleId: string?, look: any?)
	self.VehicleId, self.Look = vehicleId, look
	self:_clear()
	if not vehicleId then
		return
	end
	local folder = previews()
	local src = folder and folder:FindFirstChild(vehicleId)
	if not src then
		outline(self.Root, if folder then "3D model not imported yet" else "Loading…")
		if not folder and not self.WaitingForFolder then
			-- previews replicate a moment after join: try again once they arrive
			self.WaitingForFolder = true
			task.spawn(function()
				ReplicatedStorage:WaitForChild("CarPreviews", 30)
				self.WaitingForFolder = false
				if not self.Destroyed and self.Root.Parent and self.VehicleId == vehicleId then
					self:SetCar(vehicleId, self.Look)
				end
			end)
		end
		return
	end
	local m = src:Clone()
	pcall(CarLook.Apply, m, vehicleId, look)
	local cf, size = m:GetBoundingBox()
	self.Center = cf.Position - Vector3.new(0, size.Y * 0.08, 0)
	self.Radius = math.max(size.Magnitude / 2, 1)
	m.Parent = self.Viewport
	self.Model = m
	self:_frame()
end

-- Repaints the car on show without rebuilding the stage (Garage paint preview).
function CarStage:SetLook(look: any?)
	self.Look = look
	if self.Model and self.VehicleId then
		pcall(CarLook.Apply, self.Model, self.VehicleId, look)
	end
end

function CarStage:Destroy()
	if self.Destroyed then
		return
	end
	self.Destroyed = true
	for _, c in self.Connections do
		c:Disconnect()
	end
	table.clear(self.Connections)
	self.Model = nil
	self.Root:Destroy()
end

return CarStage
