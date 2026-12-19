--!nonstrict
-- CameraController (ModuleScript) — StarterPlayerScripts/Controllers
-- Modes: "OnFoot" (Roblox default camera), "Chase" (third person), "Cockpit" (first person).
-- V / gamepad Y toggles Chase <-> Cockpit while driving (only with GameConfig.Camera.FirstPerson on). Hold right mouse in Chase to look around.
-- Publishes the mode as LocalPlayer attribute "CameraMode" + ModeChanged signal.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ContextActionService = game:GetService("ContextActionService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local GameConfig = require(ReplicatedStorage.Config.GameConfig)
local MathUtil = require(ReplicatedStorage.Shared.MathUtil)
local Signal = require(ReplicatedStorage.Shared.Signal)
local VehicleInputController = require(script.Parent.VehicleInputController)
local SettingsController = require(script.Parent.SettingsController)

-- CockpitBase: the eye's frame in the car (body x eye point, no look-around), set every frame in Cockpit mode;
-- CockpitController hangs the cockpit shell on it.
local CameraController = { Mode = "OnFoot", ModeChanged = Signal.new(), CockpitBase = CFrame.identity }

local player = Players.LocalPlayer
local cfg = GameConfig.Camera
local drivingMode = "Chase" -- remembered between trips
local car, body
local heading, pivotY, lookYaw = nil, nil, 0
local eyeOffset
local lastVel, shake = nil, 0 -- impact shake: a sudden speed change kicks it, it decays fast
local rayParams = RaycastParams.new()
rayParams.FilterType = Enum.RaycastFilterType.Exclude

local function setMode(mode: string)
	if CameraController.Mode == mode then
		return
	end
	CameraController.Mode = mode
	player:SetAttribute("CameraMode", mode)
	CameraController.ModeChanged:Fire(mode)
end

-- Head, face decals and accessory handles, found once per character and car (the cockpit
-- re-applies the hide every frame because Roblox's camera scripts can reset it).
local hideChar, hideList = nil, {}

local function setHeadHidden(hidden: boolean)
	local char = player.Character
	if not char then
		return
	end
	if char ~= hideChar then
		hideChar, hideList = char, {}
		local head = char:FindFirstChild("Head")
		if head then
			table.insert(hideList, head)
			for _, d in head:GetDescendants() do
				if d:IsA("Decal") then
					table.insert(hideList, d)
				end
			end
		end
		for _, acc in char:GetChildren() do
			local handle = acc:IsA("Accessory") and acc:FindFirstChild("Handle")
			if handle then
				table.insert(hideList, handle)
			end
		end
	end
	local value = if hidden then 1 else 0
	for _, p in hideList do
		p.LocalTransparencyModifier = value
	end
end

local function computeEyeOffset()
	-- Imported cars carry a measured eye point; avatars sit tall, so their head can touch the headliner.
	local eye = car and car:GetAttribute("CockpitEye")
	if typeof(eye) == "Vector3" then
		eyeOffset = CFrame.new(eye)
		return
	end
	local head = player.Character and player.Character:FindFirstChild("Head")
	if head and body then
		local rel = body.CFrame:PointToObjectSpace(head.Position)
		eyeOffset = CFrame.new(rel.X, rel.Y + 0.2, rel.Z - 0.15)
	else
		eyeOffset = CFrame.new(-1.25, 2.1, 0.75)
	end
end

local function updateChase(camera: Camera, dt: number)
	local cf = body.CFrame
	local look = MathUtil.FlatUnit(cf.LookVector)
	local speed = body.AssemblyLinearVelocity.Magnitude
	local top = car:GetAttribute("TopSpeed") or 100
	local speed01 = math.clamp(speed / top, 0, 1)

	local target = math.atan2(-look.X, -look.Z)
	heading = heading or target
	heading += MathUtil.AngleDelta(heading, target) * (1 - math.exp(-cfg.FollowStiffness * 0.6 * dt))

	-- right mouse: free look, springs back when released
	if UserInputService:IsMouseButtonPressed(Enum.UserInputType.MouseButton2) then
		UserInputService.MouseBehavior = Enum.MouseBehavior.LockCurrentPosition
		lookYaw -= UserInputService:GetMouseDelta().X * 0.008
	else
		UserInputService.MouseBehavior = Enum.MouseBehavior.Default
		lookYaw = MathUtil.Damp(lookYaw, 0, 4, dt)
	end
	local yaw = heading + lookYaw
	local dir = Vector3.new(-math.sin(yaw), 0, -math.cos(yaw))

	pivotY = MathUtil.Damp(pivotY or cf.Position.Y, cf.Position.Y, 10, dt)
	local pivot = Vector3.new(cf.Position.X, pivotY + 1.5, cf.Position.Z)
	local distance = cfg.ChaseDistance + speed01 * 3
	local desired = pivot - dir * distance + Vector3.new(0, cfg.ChaseHeight, 0)
	local aim = pivot + dir * cfg.LookAhead + Vector3.new(0, cf.LookVector.Y * cfg.LookAhead, 0)

	rayParams.FilterDescendantsInstances = { car, player.Character }
	local hit = Workspace:Raycast(pivot, desired - pivot, rayParams)
	if hit then
		desired = hit.Position + (pivot - desired).Unit * 0.8
	end

	camera.CFrame = CFrame.lookAt(desired, aim)
	camera.FieldOfView = if SettingsController.Saver() then cfg.FovBase else cfg.FovBase + (cfg.FovMaxSpeed - cfg.FovBase) * speed01 ^ 1.5
end

local function updateCockpit(camera: Camera, dt: number)
	if not eyeOffset then
		computeEyeOffset()
	end
	local chassis = VehicleInputController.Chassis
	local steer = if chassis then chassis.Steer else 0
	local speed = body.AssemblyLinearVelocity.Magnitude
	local top = car:GetAttribute("TopSpeed") or 100
	CameraController.CockpitBase = body.CFrame * eyeOffset
	camera.CFrame = CameraController.CockpitBase * CFrame.Angles(math.rad(-4), -steer * math.rad(6), 0)
	camera.FieldOfView = if SettingsController.Saver() then 72 else 72 + 8 * math.clamp(speed / top, 0, 1) ^ 1.5
	setHeadHidden(true)
end

local function onRender(dt: number)
	local camera = Workspace.CurrentCamera
	if not (car and body and body.Parent) then
		return
	end
	camera.CameraType = Enum.CameraType.Scriptable
	if CameraController.Mode == "Cockpit" then
		updateCockpit(camera, dt)
	else
		updateChase(camera, dt)
	end
	local vel = body.AssemblyLinearVelocity
	if lastVel then
		local jolt = (vel - lastVel).Magnitude -- studs/s lost or gained this frame; driving never does 25+
		if jolt > 25 then
			shake = math.max(shake, math.min(jolt / 80, 1))
		end
	end
	lastVel = vel
	local amount = shake * (tonumber(SettingsController.Get("CamShake")) or 0)
	if amount > 0.01 then
		local t = os.clock() * 40
		camera.CFrame *= CFrame.Angles(math.noise(t, 1) * 0.05 * amount, math.noise(t, 2) * 0.05 * amount, math.noise(t, 3) * 0.03 * amount)
	end
	shake = MathUtil.Damp(shake, 0, 6, dt)
end

local function toggle(_, state)
	if state == Enum.UserInputState.Begin and car then
		drivingMode = if drivingMode == "Chase" then "Cockpit" else "Chase"
		if drivingMode == "Cockpit" then
			computeEyeOffset()
		else
			setHeadHidden(false)
		end
		setMode(drivingMode)
	end
	return Enum.ContextActionResult.Sink
end

local function onCarChanged(newCar: Model?)
	if newCar then
		car = newCar
		body = newCar.PrimaryPart
		heading, pivotY, lookYaw, eyeOffset = nil, nil, 0, nil
		lastVel, shake = nil, 0
		hideChar = nil -- accessories may have loaded since: collect the head parts again
		task.delay(0.4, computeEyeOffset) -- after the seat weld has placed the head
		RunService:BindToRenderStep("SR_Camera", Enum.RenderPriority.Camera.Value + 1, onRender)
		if cfg.FirstPerson then
			ContextActionService:BindAction("SR_ToggleCamera", toggle, not VehicleInputController.PadOn, cfg.ToggleKey, cfg.GamepadToggle)
			ContextActionService:SetTitle("SR_ToggleCamera", "View")
		else
			drivingMode = "Chase"
		end
		setMode(drivingMode)
	else
		car, body = nil, nil
		RunService:UnbindFromRenderStep("SR_Camera")
		ContextActionService:UnbindAction("SR_ToggleCamera")
		UserInputService.MouseBehavior = Enum.MouseBehavior.Default
		setHeadHidden(false)
		local camera = Workspace.CurrentCamera
		camera.CameraType = Enum.CameraType.Custom
		camera.FieldOfView = 70
		local hum = player.Character and player.Character:FindFirstChildOfClass("Humanoid")
		if hum then
			camera.CameraSubject = hum
		end
		setMode("OnFoot")
	end
end

function CameraController.Start()
	player:SetAttribute("CameraMode", "OnFoot")
	VehicleInputController.CarChanged:Connect(onCarChanged)
	VehicleInputController.ToggleCamera:Connect(function()
		toggle(nil, Enum.UserInputState.Begin)
	end)
end

return CameraController
