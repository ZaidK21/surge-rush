--!nonstrict
-- VehicleFactory (ModuleScript) — ServerScriptService/Services/VehicleFactory
-- Builds a drivable car Model for a VehicleConfig id.
--   * If ServerStorage.Vehicles.<ModelName> exists (imported Blender model), it is rigged.
--   * Otherwise a clean placeholder car is built from parts (Phase 1 greybox).
-- Output always follows the ArcadeChassis model contract.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")
local CollectionService = game:GetService("CollectionService")
local Workspace = game:GetService("Workspace")

local VehicleConfig = require(ReplicatedStorage.Config.VehicleConfig)
local InteriorThemes = require(ReplicatedStorage.Config.InteriorThemes)

local VehicleFactory = {}

local REST_LENGTH = 1.5
local DEFAULT_PAINT = Color3.fromHex("ECE8E1")
local TRIM = Color3.fromHex("1E2124")
local TIRE = Color3.fromHex("23272E")
local RIM = Color3.fromHex("BCBCC2")
local GLASS = Color3.fromHex("9FB8C8")
local HEAD = Color3.fromHex("F2F3F7")
local TAIL = Color3.fromHex("D8443A")

local function newPart(parent: Instance, props: { [string]: any }): BasePart
	local className = props.ClassName or "Part"
	props.ClassName = nil
	local p = Instance.new(className)
	p.Anchored = false
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.Massless = true
	p.Material = Enum.Material.SmoothPlastic
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	for k, v in props do
		p[k] = v
	end
	p.Parent = parent
	return p
end

local function weldStatic(body: BasePart, part: BasePart)
	local w = Instance.new("WeldConstraint")
	w.Part0 = body
	w.Part1 = part
	w.Parent = part
end

local function weldDriven(body: BasePart, part: BasePart, name: string, c0: CFrame)
	local w = Instance.new("Weld")
	w.Name = name
	w.Part0 = body
	w.Part1 = part
	w.C0 = c0
	w.C1 = CFrame.identity
	w.Parent = part
end

-- Thin box from point a to point b (body space), used for pillars/glass.
local function beamCFrame(a: Vector3, b: Vector3): (CFrame, number)
	return CFrame.lookAt((a + b) / 2, b), (b - a).Magnitude
end

local function addSuspension(body: BasePart, id: string, wheelPos: Vector3)
	local att = Instance.new("Attachment")
	att.Name = "Susp_" .. id
	att.Position = wheelPos + Vector3.new(0, (1 - 0.4) * REST_LENGTH, 0) -- origin above parked wheel centre
	att.Parent = body
end

local function addHeadlight(part: BasePart)
	local light = Instance.new("SpotLight")
	light.Face = Enum.NormalId.Front
	light.Range = 60
	light.Angle = 70
	light.Brightness = 3
	light.Color = Color3.fromHex("FFF4DE")
	light.Shadows = false
	light.Enabled = Workspace:GetAttribute("LightsOn") == true
	CollectionService:AddTag(light, "SR_NightLight")
	light.Parent = part
end

-- Placeholder: ~14.5 L x 5.5 W studs sedan. Body centre sits 1.7 studs above the road.
local function buildPlaceholder(model: Model, stats): BasePart
	local paint = stats.DefaultPaint or DEFAULT_PAINT
	local at = CFrame.identity -- build at origin; caller pivots the model

	local body = newPart(model, {
		Name = "Body",
		Size = Vector3.new(5.2, 1.6, 13.5),
		CFrame = at,
		Transparency = 1,
		CanCollide = true,
		CanQuery = true,
		CanTouch = true,
		Massless = false,
		CustomPhysicalProperties = PhysicalProperties.new(1, 0.3, 0.2, 1, 1),
	})
	model.PrimaryPart = body

	local function visual(name, size, cf, color, extra)
		local props = { Name = name, Size = size, CFrame = at * cf, Color = color }
		if extra then
			for k, v in extra do
				props[k] = v
			end
		end
		local p = newPart(model, props)
		weldStatic(body, p)
		return p
	end

	-- Low ballast lowers the centre of mass = stable, planted handling.
	visual("Ballast", Vector3.new(4, 0.4, 10), CFrame.new(0, -0.6, 0), TRIM, {
		Transparency = 1,
		Massless = false,
		CustomPhysicalProperties = PhysicalProperties.new(6, 0.3, 0, 1, 1),
	})

	-- Exterior shell
	visual("Shell", Vector3.new(5.5, 1.5, 14.5), CFrame.new(0, -0.05, 0), paint)
	visual("Hood", Vector3.new(5.3, 0.35, 4.9), CFrame.new(0, 0.85, -4.8) * CFrame.Angles(math.rad(-3), 0, 0), paint)
	visual("Trunk", Vector3.new(5.3, 0.35, 2.8), CFrame.new(0, 0.95, 5.6), paint)
	visual("Roof", Vector3.new(4.7, 0.3, 5.0), CFrame.new(0, 3.0, 1.3), paint)
	visual("BumperFront", Vector3.new(5.6, 0.6, 0.5), CFrame.new(0, -0.5, -7.25), TRIM)
	visual("BumperRear", Vector3.new(5.6, 0.6, 0.5), CFrame.new(0, -0.5, 7.25), TRIM)
	visual("SkirtL", Vector3.new(0.2, 0.4, 8), CFrame.new(-2.8, -0.75, 0), TRIM)
	visual("SkirtR", Vector3.new(0.2, 0.4, 8), CFrame.new(2.8, -0.75, 0), TRIM)

	for _, side in { -1, 1 } do
		local cfA, lenA = beamCFrame(Vector3.new(2.35 * side, 0.9, -2.4), Vector3.new(2.2 * side, 3.0, -1.2))
		visual("PillarA", Vector3.new(0.25, 0.3, lenA), cfA, TRIM)
		visual("PillarB", Vector3.new(0.25, 2.1, 0.3), CFrame.new(2.3 * side, 1.95, 1.2), TRIM)
		local cfC, lenC = beamCFrame(Vector3.new(2.2 * side, 3.0, 3.7), Vector3.new(2.4 * side, 0.95, 4.6))
		visual("PillarC", Vector3.new(0.25, 0.3, lenC), cfC, TRIM)
		local head = visual("Headlight", Vector3.new(1.3, 0.32, 0.12), CFrame.new(1.85 * side, 0.45, -7.27), HEAD, { Material = Enum.Material.Neon })
		addHeadlight(head)
		visual("Taillight", Vector3.new(1.3, 0.32, 0.12), CFrame.new(1.85 * side, 0.55, 7.27), TAIL, { Material = Enum.Material.Neon })
		visual("Mirror", Vector3.new(0.6, 0.35, 0.3), CFrame.new(2.85 * side, 1.25, -1.9), paint)
	end

	local cfW, lenW = beamCFrame(Vector3.new(0, 0.95, -2.45), Vector3.new(0, 3.0, -1.2))
	visual("Windshield", Vector3.new(4.5, 0.08, lenW), cfW, GLASS, {
		Transparency = 0.88,
		CastShadow = false,
	})
	local cfR, lenR = beamCFrame(Vector3.new(0, 3.0, 3.7), Vector3.new(0, 1.0, 4.6))
	visual("RearGlass", Vector3.new(4.4, 0.08, lenR), cfR, GLASS, {
		Transparency = 0.35,
		Color = Color3.fromHex("3A4E68"),
	})

	-- Interior (what you see in first person)
	visual("Dashboard", Vector3.new(4.9, 0.7, 1.1), CFrame.new(0, 0.55, -2.0), TRIM)
	visual("DashScreen", Vector3.new(1.5, 0.85, 0.08), CFrame.new(0, 1.15, -1.5) * CFrame.Angles(math.rad(-15), 0, 0), Color3.fromHex("0E1013"))
	visual("SeatBackDriver", Vector3.new(1.7, 1.9, 0.4), CFrame.new(-1.25, 0.45, 1.75), TRIM)
	visual("SeatBackPassenger", Vector3.new(1.7, 1.9, 0.4), CFrame.new(1.25, 0.45, 1.75), TRIM)
	visual("RearBench", Vector3.new(4.4, 0.5, 1.5), CFrame.new(0, -0.45, 3.4), TRIM)

	-- Seats (VehicleSeat = driver input; Seats are for Phase 2 NPC passengers)
	local seat = newPart(model, {
		ClassName = "VehicleSeat",
		Name = "DriverSeat",
		Size = Vector3.new(1.6, 0.4, 1.6),
		CFrame = at * CFrame.new(-1.25, -0.7, 0.9),
		Color = TRIM,
		CanTouch = true,
	})
	seat.HeadsUpDisplay = false
	seat.MaxSpeed = 0
	seat.Torque = 0
	seat.TurnSpeed = 0
	weldStatic(body, seat)
	for i, pos in { Vector3.new(1.25, -0.7, 0.9), Vector3.new(-1.1, -0.45, 3.4), Vector3.new(1.1, -0.45, 3.4) } do
		local s = newPart(model, {
			ClassName = "Seat",
			Name = if i == 1 then "PassengerSeat" else "RearSeat" .. (i - 1),
			Size = Vector3.new(1.6, 0.4, 1.6),
			CFrame = at * CFrame.new(pos),
			Color = TRIM,
			Transparency = if i == 1 then 0 else 1,
		})
		s.Disabled = true -- enabled by TripService for NPC passengers (Phase 2)
		weldStatic(body, s)
	end

	-- Steering wheel (rotates with input; hands IK to Grip attachments)
	local steering = newPart(model, {
		Name = "SteeringWheel",
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(0.22, 1.5, 1.5),
		Color = TRIM,
	})
	local steerC0 = CFrame.new(-1.25, 1.0, -1.15) * CFrame.Angles(math.rad(-25), 0, 0) * CFrame.Angles(0, math.rad(90), 0)
	steering.CFrame = at * steerC0
	weldDriven(body, steering, "SteerWeld", steerC0)
	steering:SetAttribute("SteerAxis", -steerC0:VectorToWorldSpace(Vector3.xAxis)) -- toward the driver
	for name, pos in { GripL = Vector3.new(0, 0.4, -0.55), GripR = Vector3.new(0, 0.4, 0.55) } do
		local a = Instance.new("Attachment")
		a.Name = name
		a.Position = pos
		a.Parent = steering
	end

	-- Wheels
	local radius = 1.35
	local wheelSpots = {
		FL = Vector3.new(-2.45, -0.35, -4.6),
		FR = Vector3.new(2.45, -0.35, -4.6),
		RL = Vector3.new(-2.45, -0.35, 4.4),
		RR = Vector3.new(2.45, -0.35, 4.4),
	}
	for id, pos in wheelSpots do
		local wheel = newPart(model, {
			Name = "Wheel_" .. id,
			Shape = Enum.PartType.Cylinder,
			Size = Vector3.new(1.0, radius * 2, radius * 2),
			CFrame = at * CFrame.new(pos),
			Color = TIRE,
		})
		weldDriven(body, wheel, "WheelWeld", CFrame.new(pos))
		local rim = newPart(model, {
			Name = "Rim",
			Shape = Enum.PartType.Cylinder,
			Size = Vector3.new(1.04, 1.6, 1.6),
			CFrame = wheel.CFrame,
			Color = RIM,
		})
		weldStatic(wheel, rim)
		local spoke = newPart(model, { Name = "Spoke", Size = Vector3.new(1.06, 1.5, 0.3), CFrame = wheel.CFrame, Color = TRIM })
		weldStatic(wheel, spoke)
		addSuspension(body, id, pos)
	end

	model:SetAttribute("WheelRadius", radius)
	return body
end

-- Imported Blender model (see blender/README in Phase 1 notes for naming):
-- MeshParts Shell, Glass, Wheel_FL/FR/RL/RR, SteeringWheel, DashScreen,
-- Light_Head_L/R, Light_Tail_L/R, and small marker parts Marker_DriverSeat,
-- Marker_PassengerSeat, Marker_RearSeat1/2. Car faces -Z, wheels touch Y = 0.
local function rigImported(model: Model, template: Model, stats): BasePart
	for _, child in template:GetChildren() do
		child:Clone().Parent = model
	end
	local wheels = {}
	for _, id in { "FL", "FR", "RL", "RR" } do
		wheels[id] = model:FindFirstChild("Wheel_" .. id, true)
		assert(wheels[id], "Imported car missing Wheel_" .. id)
	end
	local radius = wheels.FL.Size.Y / 2
	local wheelY = wheels.FL.Position.Y
	local bbCF, bbSize = model:GetBoundingBox()
	local bodyCF = CFrame.new(bbCF.Position.X, wheelY + 0.35, bbCF.Position.Z)

	local body = newPart(model, {
		Name = "Body",
		Size = Vector3.new(bbSize.X * 0.9, 1.6, bbSize.Z * 0.92),
		CFrame = bodyCF,
		Transparency = 1,
		CanCollide = true,
		CanQuery = true,
		CanTouch = true,
		Massless = false,
		CustomPhysicalProperties = PhysicalProperties.new(1, 0.3, 0.2, 1, 1),
	})
	model.PrimaryPart = body
	local ballast = newPart(model, {
		Name = "Ballast",
		Size = Vector3.new(bbSize.X * 0.7, 0.4, bbSize.Z * 0.7),
		CFrame = bodyCF * CFrame.new(0, -0.6, 0),
		Transparency = 1,
		Massless = false,
		CustomPhysicalProperties = PhysicalProperties.new(6, 0.3, 0, 1, 1),
	})
	weldStatic(body, ballast)

	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") and d ~= body and d ~= ballast then
			d.Anchored = false
			d.CanCollide = false
			d.CanQuery = false
			d.Massless = true
		end
	end
	for id, wheel in wheels do
		local c0 = bodyCF:ToObjectSpace(wheel.CFrame)
		weldDriven(body, wheel, "WheelWeld", c0)
		addSuspension(body, id, c0.Position)
	end
	local steering = model:FindFirstChild("SteeringWheel", true)
	if steering then
		weldDriven(body, steering, "SteerWeld", bodyCF:ToObjectSpace(steering.CFrame))
		-- Blender wheel is tilted 25° (top toward the driver); column axis points at the driver
		local axis = Vector3.new(0, math.sin(math.rad(25)), math.cos(math.rad(25)))
		steering:SetAttribute("SteerAxis", axis)
		local up = axis:Cross(Vector3.xAxis).Unit
		for name, side in { GripL = -1, GripR = 1 } do
			local a = Instance.new("Attachment")
			a.Name = name
			a.Position = Vector3.xAxis * side * 0.62 + up * 0.25
			a.Parent = steering
		end
	end

	-- Colours come from code (so paint variants are a config change, not a re-import)
	local paint = stats.DefaultPaint or DEFAULT_PAINT
	local colours = {
		Shell = { paint, Enum.Material.SmoothPlastic },
		Trim = { TRIM, Enum.Material.SmoothPlastic },
		Interior = { Color3.fromHex("1E2023"), Enum.Material.SmoothPlastic },
		Glass = { Color3.fromHex("1B232C"), Enum.Material.Glass, 0.25 },
		DashScreen = { Color3.fromHex("0E1013"), Enum.Material.SmoothPlastic },
		SteeringWheel = { TRIM, Enum.Material.SmoothPlastic },
		Light_Head_L = { HEAD, Enum.Material.Neon },
		Light_Head_R = { HEAD, Enum.Material.Neon },
		Light_Tail_L = { TAIL, Enum.Material.Neon },
		Light_Tail_R = { TAIL, Enum.Material.Neon },
		Chrome = { Color3.fromHex("D9DCE1"), Enum.Material.Metal },
		Plate = { Color3.fromHex("F2EFEA"), Enum.Material.SmoothPlastic },
		GrilleBars = { Color3.fromHex("D3D6DB"), Enum.Material.Metal },
		InteriorAccent = { Color3.fromHex("5C3424"), Enum.Material.Leather },
		Headliner = { Color3.fromHex("3A3D42"), Enum.Material.Fabric },
		InteriorTrim = { Color3.fromHex("AEB3BA"), Enum.Material.Metal },
		GaugeNeedles = { Color3.fromHex("F2A33A"), Enum.Material.Neon },
		SteeringWheel_Badge = { Color3.fromHex("F2A33A"), Enum.Material.Neon },
		DomeLight = { Color3.fromHex("FFF4DE"), Enum.Material.Neon },
		PhoneScreen = { Color3.fromHex("0E1013"), Enum.Material.SmoothPlastic },
		RoofSign = { Color3.fromHex("F2EFEA"), Enum.Material.SmoothPlastic },
		RoofSignLight = { Color3.fromHex("F2A33A"), Enum.Material.Neon },
		PianoBlack = { Color3.fromHex("0E1013"), Enum.Material.Glass },
		HazardButton = { Color3.fromHex("D8443A"), Enum.Material.Neon },
		AmbientLight = { Color3.fromHex("CFE3FF"), Enum.Material.Neon },
		ClusterScreen = { Color3.fromHex("0E1013"), Enum.Material.SmoothPlastic },
		PassengerScreen = { Color3.fromHex("0E1013"), Enum.Material.SmoothPlastic },
		SteeringWheel_Leather = { Color3.fromHex("5C3424"), Enum.Material.Leather },
		SteeringWheel_Chrome = { Color3.fromHex("C9CDD3"), Enum.Material.Metal },
		SteeringWheel_Dark = { Color3.fromHex("1E2023"), Enum.Material.Leather },
		SteeringWheel_Piano = { Color3.fromHex("0A0B0D"), Enum.Material.Glass },
		Carpet = { Color3.fromHex("2A2624"), Enum.Material.Carpet },
		HeadLens_L = { Color3.fromHex("2A3038"), Enum.Material.Glass, 0.45 },
		HeadLens_R = { Color3.fromHex("2A3038"), Enum.Material.Glass, 0.45 },
		TailLens_L = { Color3.fromHex("7A1C18"), Enum.Material.Glass, 0.3 },
		TailLens_R = { Color3.fromHex("7A1C18"), Enum.Material.Glass, 0.3 },
		DoorSkin = { Color3.fromHex("2E3238"), Enum.Material.Fabric },
	}
	local wheelParts = {
		Rim = { RIM, Enum.Material.Metal },
		Barrel = { Color3.fromHex("3B3F46"), Enum.Material.Metal },
		Disc = { Color3.fromHex("8A8F94"), Enum.Material.Metal },
	}
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") and d ~= body then
			local spec = colours[d.Name]
			if not spec then
				-- a mesh over the 20k-triangle MeshPart limit is exported as Shell, Shell_2, Shell_3...
				local base = string.match(d.Name, "^(.-)_%d+$")
				spec = base and colours[base]
			end
			if not spec and string.match(d.Name, "^Wheel_%u%u$") then
				spec = { TIRE, Enum.Material.SmoothPlastic }
			elseif not spec then
				local suffix = string.match(d.Name, "^Wheel_%u%u_(%a+)$")
				spec = suffix and wheelParts[suffix]
			end
			if spec then
				d.Color = spec[1]
				d.Material = spec[2]
				d.Transparency = spec[3] or d.Transparency
				if d:IsA("MeshPart") then
					d.TextureID = ""
				end
			end
		end
	end

	-- Interior theme (VehicleConfig.InteriorTheme): recolour upholstery, dash, carpet, wheel...
	local theme = stats.InteriorTheme and InteriorThemes[stats.InteriorTheme]
	if theme then
		for _, d in model:GetDescendants() do
			if d:IsA("BasePart") then
				local c = theme[d.Name]
				if c == nil then
					local base = string.match(d.Name, "^(.-)_%d+$") -- split MeshParts (Interior_2...)
					c = base and theme[base]
				end
				if typeof(c) == "Color3" then
					d.Color = c
				end
			end
		end
	end

	local function seatAt(markerName, className, seatName)
		local marker = model:FindFirstChild(markerName, true)
		if not marker then
			return nil
		end
		local s = newPart(model, {
			ClassName = className,
			Name = seatName,
			Size = Vector3.new(1.6, 0.4, 1.6),
			CFrame = marker.CFrame,
			Transparency = 1,
			CanTouch = true,
		})
		marker:Destroy()
		return s
	end
	-- Cockpit camera eye point measured by the converter (under the real headliner), in body space.
	local eyeMarker = model:FindFirstChild("Marker_Eye", true)
	if eyeMarker and eyeMarker:IsA("BasePart") then
		model:SetAttribute("CockpitEye", body.CFrame:PointToObjectSpace(eyeMarker.Position))
		eyeMarker:Destroy()
	end
	local seat = seatAt("Marker_DriverSeat", "VehicleSeat", "DriverSeat")
	assert(seat, "Imported car missing Marker_DriverSeat")
	seat.HeadsUpDisplay = false
	seat.MaxSpeed = 0
	seat.Torque = 0
	seat.TurnSpeed = 0
	for _, pair in { { "Marker_PassengerSeat", "PassengerSeat" }, { "Marker_RearSeat1", "RearSeat1" }, { "Marker_RearSeat2", "RearSeat2" } } do
		local s = seatAt(pair[1], "Seat", pair[2])
		if s then
			s.Disabled = true
		end
	end
	-- Weld everything else. Parts named Wheel_XX_* / SteeringWheel_* follow their wheel.
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") and d ~= body and not d:FindFirstChildWhichIsA("JointInstance") and not d:FindFirstChildWhichIsA("WeldConstraint") then
			local wheelName = string.match(d.Name, "^(Wheel_%u%u)_")
			local owner = if wheelName then model:FindFirstChild(wheelName, true)
				elseif string.match(d.Name, "^SteeringWheel_") then steering
				else body
			weldStatic(owner or body, d)
		end
	end
	for _, name in { "Light_Head_L", "Light_Head_R" } do
		local p = model:FindFirstChild(name, true)
		if p then
			addHeadlight(p)
		end
	end
	model:SetAttribute("WheelRadius", radius)
	return body
end

function VehicleFactory.Build(vehicleId: string, owner: Player): Model?
	local stats = VehicleConfig.Get(vehicleId)
	if not stats then
		return nil
	end
	local model = Instance.new("Model")
	model.Name = owner.Name .. "_" .. stats.ModelName

	local templates = ServerStorage:FindFirstChild("Vehicles")
	local template = templates and templates:FindFirstChild(stats.ModelName)
	if template and template:IsA("Model") then
		rigImported(model, template, stats)
	else
		buildPlaceholder(model, stats)
	end

	model:SetAttribute("VehicleId", vehicleId)
	model:SetAttribute("OwnerUserId", owner.UserId)
	model:SetAttribute("TopSpeed", stats.TopSpeed)
	model:SetAttribute("Acceleration", stats.Acceleration)
	model:SetAttribute("BrakeForce", stats.BrakeForce)
	model:SetAttribute("Handling", stats.Handling)
	model:SetAttribute("Durability", stats.Durability)
	model:SetAttribute("RestLength", REST_LENGTH)
	model:SetAttribute("Frozen", false)
	return model
end

return VehicleFactory
