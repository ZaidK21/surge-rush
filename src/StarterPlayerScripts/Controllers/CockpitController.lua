--!nonstrict
-- CockpitController (ModuleScript) — StarterPlayerScripts/Controllers
-- First-person cockpit: while the camera is in Cockpit mode, a separate 3D cabin of the car's class
-- (ReplicatedStorage.Cockpits.<Class>, loaded by ModelLibrary; data in Config/CockpitData) is drawn around the
-- eye on this client only, and the real car and your avatar are hidden here. Others see the normal car.
--   * paint and accent parts take the car's colours; the glass lets the street through
--   * gloved hands hold the wheel at 9 and 3 and turn with it; sleeves (your shirt's colour) run from the
--     wrists to the elbows
--   * gears follow the engine sound's 5 fake gears (MathUtil.EngineGear), with a little hysteresis:
--     Vintage moves the right hand to the H-pattern stick for 0.4 s (and waits while you steer hard);
--     Super nudges a paddle (right hand up, left hand down); the others are automatic
--   * gauges (UI/CockpitGauges) replace the HUD speedometer
-- With no cockpit for the class (or not loaded yet), the camera falls back to the car's own interior.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local GameConfig = require(ReplicatedStorage.Config.GameConfig)
local CockpitData = require(ReplicatedStorage.Config.CockpitData)
local VehicleConfig = require(ReplicatedStorage.Config.VehicleConfig)
local CarSoundConfig = require(ReplicatedStorage.Config.CarSoundConfig)
local MathUtil = require(ReplicatedStorage.Shared.MathUtil)
local Signal = require(ReplicatedStorage.Shared.Signal)
local VehicleInputController = require(script.Parent.VehicleInputController)
local CameraController = require(script.Parent.CameraController)
local CockpitGauges = require(script.Parent.Parent.UI.CockpitGauges)

local CockpitController = { Active = false, Changed = Signal.new() }

local player = Players.LocalPlayer
local GEARS = CarSoundConfig.Gears
local KMH = GameConfig.Hud.SpeedoKmhPerStudPerSec
local WHEEL_TURN = 1.6 -- radians at full lock, as ArcadeChassis turns the car's own wheel
local HYSTERESIS = 0.08 -- of a gear's speed band: a downshift waits this far below the change point
local SHIFT_GO, SHIFT_HOLD = 0.14, 0.12 -- Vintage: hand to the stick, on the stick (then back: SHIFT_GO)
local SHIFT_WAIT = 1.2 -- s a Vintage shift may wait for the wheel to straighten before it is dropped
local HARD_TURN = 0.45 -- |steer| above this keeps both hands on the wheel
local PADDLE_TIME, PADDLE_PULL = 0.22, 0.035 -- Super: paddle nudge, studs towards the driver
local DEFAULT_ACCENT = Color3.fromHex("C8501E")
local SLEEVE_DEFAULT = Color3.fromHex("3A4A63")
-- glove, strap, pad; nil = the car's accent colour
local GLOVES = {
	Vintage = { "5A3A22", "3C2616", "6B4529" },
	Super = { "141414", nil, nil },
}
local GLOVE_DEFAULT = { "161616", "262626", "222222" }

local rig -- the cockpit being shown (see build)
local nextTry = 0

local function hex(h: string?, fallback: Color3): Color3
	return if h then Color3.fromHex(h) else fallback
end

-- rotation taking unit vector a onto unit vector b
local function between(a: Vector3, b: Vector3): CFrame
	local axis = a:Cross(b)
	if axis.Magnitude < 1e-6 then
		return CFrame.identity
	end
	return CFrame.fromAxisAngle(axis.Unit, math.acos(math.clamp(a:Dot(b), -1, 1)))
end

local function ease(t: number): number
	t = math.clamp(t, 0, 1)
	return t * t * (3 - 2 * t)
end

local function firstColour(car: Model, pattern: string): Color3?
	for _, p in car:GetDescendants() do
		if p:IsA("BasePart") and string.match(p.Name, pattern) then
			return p.Color
		end
	end
	return nil
end

-- The avatar's shirt colour: arms without a Shirt show the body colour; a Shirt's texture can't be read here.
-- shortcut: any Shirt gets one navy, upgrade when an avatar's clothing colour can be sampled.
local function sleeveColour(): Color3
	local char = player.Character
	if not char or char:FindFirstChildOfClass("Shirt") then
		return SLEEVE_DEFAULT
	end
	local arm = char:FindFirstChild("RightUpperArm") or char:FindFirstChild("Right Arm")
	return if arm and arm:IsA("BasePart") then arm.Color else SLEEVE_DEFAULT
end

local function setHidden(list, value: number)
	for _, d in list do
		if d.Parent then
			d.LocalTransparencyModifier = value
		end
	end
end

local function collectHidden(root: Instance?, into)
	if root then
		for _, d in root:GetDescendants() do
			if d:IsA("BasePart") or d:IsA("Decal") then
				table.insert(into, d)
			end
		end
	end
end

local function frameOf(w): CFrame
	return CFrame.lookAt(w.at, w.at + w.dir)
end

local function build(car: Model)
	local vehicle = VehicleConfig.Get(tostring(car:GetAttribute("VehicleId")))
	local class = vehicle and vehicle.Class
	local folder = ReplicatedStorage:FindFirstChild("Cockpits")
	local src = folder and class and folder:FindFirstChild(class)
	local data = class and CockpitData[class]
	if not (src and data) then
		return nil
	end
	local model = src:Clone()
	model.Name = "SR_Cockpit"
	local r = {
		car = car, class = class, data = data, model = model, rel = {},
		static = {}, wheel = {}, handR = {}, handL = {}, knob = {}, sleeve = {},
		hiddenCar = {}, hiddenChar = {}, moveParts = {}, moveCFrames = {},
		steer = 0, shown = 1, rev = 0.12,
		pending = nil, shiftT = nil, paddle = nil,
	}
	local paint = firstColour(car, "^Shell") or Color3.new(1, 1, 1)
	local accent = firstColour(car, "^InteriorAccent") or DEFAULT_ACCENT
	local glove = GLOVES[class] or GLOVE_DEFAULT
	local sleeve = sleeveColour()
	for _, p in model:GetChildren() do
		if not p:IsA("BasePart") then
			continue
		end
		r.rel[p] = p.CFrame
		local name = p.Name
		local side, piece = string.match(name, "^(%u+)_(%a+)$")
		if name == "Paint" or name == "Accent" then
			local sa = p:FindFirstChildOfClass("SurfaceAppearance")
			local c = if name == "Paint" then paint else accent
			if sa then
				sa.Color = c
			else
				p.Color = c
			end
		elseif name == "Glass" then
			local sa = p:FindFirstChildOfClass("SurfaceAppearance")
			if sa then
				sa:Destroy()
			end
			p.Color = Color3.fromHex("1A2127")
			p.Material = Enum.Material.SmoothPlastic
			p.Reflectance = 0.08
			p.Transparency = 0.9
		end
		if side and (piece == "Glove" or piece == "Pad" or piece == "Strap") then
			p.Material = Enum.Material.SmoothPlastic
			p.Color = if piece == "Glove" then hex(glove[1], accent) elseif piece == "Strap" then hex(glove[2], accent) else hex(glove[3], accent)
			table.insert(if side == "R" then r.handR elseif side == "L" then r.handL else r.knob, p)
			if side == "RK" then
				p.Transparency = 1
			end
		elseif string.match(name, "^Sleeve_") then
			p.Material = Enum.Material.Fabric
			p.Color = sleeve
			r.sleeve[string.sub(name, -1)] = p
		elseif name == "Wheel" then
			table.insert(r.wheel, p)
		else
			table.insert(r.static, p)
		end
	end
	local folderImages = folder :: Instance
	local gauges, gaugeParts = CockpitGauges.new(model, data.gauges, folderImages)
	r.gauges = gauges
	for _, p in gaugeParts do
		r.rel[p] = p.CFrame
		table.insert(r.static, p)
	end
	local h = data.hands
	r.frameR = frameOf(h.wrist_R)
	r.frameRInv = r.frameR:Inverse()
	r.frameRK = if h.wrist_RK then frameOf(h.wrist_RK) else nil
	model.Parent = Workspace.CurrentCamera

	collectHidden(car, r.hiddenCar)
	collectHidden(player.Character, r.hiddenChar)
	setHidden(r.hiddenCar, 1)
	return r
end

local function destroy()
	if not rig then
		return
	end
	setHidden(rig.hiddenCar, 0)
	setHidden(rig.hiddenChar, 0)
	rig.model:Destroy()
	rig = nil
	CockpitController.Active = false
	CockpitController.Changed:Fire(false)
end

-- Gear and revs from the chassis; starts a shift animation when the gear changes.
local function updateGear(r, dt: number, chassis)
	local fs = chassis.ForwardSpeed
	local top = r.car:GetAttribute("TopSpeed") or 100
	local band = math.max(top, 1) / GEARS
	local s = math.abs(fs)
	local before = r.shown
	if s >= r.shown * band and r.shown < GEARS then
		r.shown += 1
	elseif s < (r.shown - 1 - HYSTERESIS) * band and r.shown > 1 then
		r.shown -= 1
	end
	local frac = math.clamp((s - (r.shown - 1) * band) / band, 0, 1)
	local gearText, rev
	if fs < -1 then
		gearText, rev = "R", 0.3 + 0.5 * math.clamp(-fs / band, 0, 1)
	elseif s < 1 then
		gearText, rev = "N", 0.12 + 0.2 * math.clamp(math.abs(chassis.Throttle), 0, 1)
	else
		gearText = tostring(r.shown)
		rev = (if r.shown == 1 then 0.12 else 0.4) + (0.9 - (if r.shown == 1 then 0.12 else 0.4)) * frac
	end
	r.rev = MathUtil.Damp(r.rev, rev, 12, dt)
	r.gauges:Update(s * KMH, r.rev, gearText)
	if r.shown ~= before and fs > 1 then
		if r.class == "Vintage" and r.frameRK then
			r.pending = os.clock()
		elseif r.class == "Super" then
			r.paddle = { side = if r.shown > before then "R" else "L", t = 0 }
		end
	end
end

local function onRender(dt: number)
	local car = VehicleInputController.Car
	local chassis = VehicleInputController.Chassis
	if CameraController.Mode ~= "Cockpit" or not car or not chassis then
		destroy()
		return
	end
	if not rig then
		if os.clock() < nextTry then
			return
		end
		nextTry = os.clock() + 1 -- the cockpit may still be loading on the server
		rig = build(car)
		if not rig then
			return
		end
		CockpitController.Active = true
		CockpitController.Changed:Fire(true)
	end
	local r = rig
	setHidden(r.hiddenChar, 1) -- every frame: Roblox's character scripts can reset it
	updateGear(r, dt, chassis)

	local data = r.data
	local piv, ax = data.wheel.pivot, data.wheel.axis.Unit
	r.steer = MathUtil.Damp(r.steer, chassis.Steer, 18, dt)
	local tw = CFrame.new(piv) * CFrame.fromAxisAngle(ax, -r.steer * WHEEL_TURN) * CFrame.new(-piv)
	local base = CameraController.CockpitBase

	-- Vintage shift: wait for a straight-ish wheel, then hand to the stick and back
	local u, onKnob = 0, false
	if r.pending and not r.shiftT then
		if math.abs(r.steer) < HARD_TURN then
			r.shiftT, r.pending = 0, nil
		elseif os.clock() - r.pending > SHIFT_WAIT then
			r.pending = nil
		end
	end
	if r.shiftT then
		r.shiftT += dt
		local t = r.shiftT
		if t < SHIFT_GO then
			u = ease(t / SHIFT_GO)
		elseif t < SHIFT_GO + SHIFT_HOLD then
			u, onKnob = 1, true
		elseif t < 2 * SHIFT_GO + SHIFT_HOLD then
			u = ease(1 - (t - SHIFT_GO - SHIFT_HOLD) / SHIFT_GO)
		else
			r.shiftT = nil
		end
	end
	-- Super paddle: a short pull of one hand towards the driver
	local pullR, pullL = CFrame.identity, CFrame.identity
	if r.paddle then
		r.paddle.t += dt
		local k = math.sin(math.pi * math.clamp(r.paddle.t / PADDLE_TIME, 0, 1)) * PADDLE_PULL
		if r.paddle.side == "R" then
			pullR = CFrame.new(ax * k)
		else
			pullL = CFrame.new(ax * k)
		end
		if r.paddle.t >= PADDLE_TIME then
			r.paddle = nil
		end
	end

	local parts, cfs = r.moveParts, r.moveCFrames -- reused every frame
	table.clear(parts)
	table.clear(cfs)
	local function put(p: BasePart, cf: CFrame)
		table.insert(parts, p)
		table.insert(cfs, base * cf)
	end
	for _, p in r.static do
		put(p, r.rel[p])
	end
	for _, p in r.wheel do
		put(p, tw * r.rel[p])
	end
	for _, p in r.handL do
		put(p, pullL * tw * r.rel[p])
	end
	-- right hand: on the wheel, on its way (wrist frame blended towards the stick's, lifted over the console), or
	-- replaced by the gripping-the-knob pose
	local handR = pullR * tw
	if u > 0 and r.frameRK then
		local hcf = (handR * r.frameR):Lerp(r.frameRK, u) + Vector3.new(0, math.sin(math.pi * u) * 0.12, 0)
		handR = hcf * r.frameRInv
	end
	for _, p in r.handR do
		p.Transparency = if onKnob then 1 else 0
		put(p, handR * r.rel[p])
	end
	for _, p in r.knob do
		p.Transparency = if onKnob then 0 else 1
		put(p, r.rel[p])
	end
	-- sleeves: hinge at the wrist, turned from the forearm's rest direction towards the elbow
	local h = data.hands
	for side, p in r.sleeve do
		local w = if side == "R" then h.wrist_R else h.wrist_L
		local hinge = if side == "R"
			then (if onKnob then h.wrist_RK.at else handR * w.at)
			else (pullL * tw) * w.at
		local elbow = if side == "R" then h.elbow_R else h.elbow_L
		put(p, CFrame.new(hinge) * between(w.dir.Unit, (elbow - hinge).Unit) * CFrame.new(-w.at) * r.rel[p])
	end
	Workspace:BulkMoveTo(parts, cfs, Enum.BulkMoveMode.FireCFrameChanged)
end

function CockpitController.Start()
	if not GameConfig.Camera.FirstPerson then
		return -- launch: no cockpit view (CameraController never enters Cockpit mode)
	end
	-- after the camera (Camera + 1), so CockpitBase is this frame's
	RunService:BindToRenderStep("SR_Cockpit", Enum.RenderPriority.Camera.Value + 2, onRender)
	VehicleInputController.CarChanged:Connect(function()
		destroy()
		nextTry = 0
	end)
end

return CockpitController
