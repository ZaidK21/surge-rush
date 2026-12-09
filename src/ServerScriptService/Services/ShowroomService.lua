--!nonstrict
-- ShowroomService (ModuleScript) — ServerScriptService/Services/ShowroomService
-- Display copies of the cars for the client's 3D previews (Dealership turntable, tiles,
-- Garage). The real car models live in ServerStorage, which clients can't see, so at start
-- every car with an imported model is built once by VehicleFactory (so it looks exactly like
-- the car on the road), stripped to visuals only, and put in ReplicatedStorage.CarPreviews,
-- named by vehicle id. Cars still waiting for their model get no preview: the UI shows an
-- outline and "3D model not imported yet".
--
-- Preview contract (UI/CarStage): Model, PrimaryPart = "Body" (invisible), every part anchored,
-- no collisions, no seats, no scripts, no lights, no prompts. The car faces -Z.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local VehicleConfig = require(ReplicatedStorage.Config.VehicleConfig)
local VehicleFactory = require(script.Parent.VehicleFactory)

local ShowroomService = {}

local KEEP = { BasePart = true, SpecialMesh = true, Decal = true, Texture = true, SurfaceAppearance = true, Model = true, Folder = true }

local function keep(inst: Instance): boolean
	for className in KEEP do
		if inst:IsA(className) then
			return true
		end
	end
	return false
end

local function strip(model: Model)
	for _, d in model:GetDescendants() do
		if d.Parent and not keep(d) then
			d:Destroy()
		end
	end
	for _, d in model:GetDescendants() do
		if d:IsA("Seat") or d:IsA("VehicleSeat") then
			-- seats are invisible markers on our cars; a plain part keeps the hierarchy simple
			d:Destroy()
		elseif d:IsA("BasePart") then
			d.Anchored = true
			d.CanCollide = false
			d.CanQuery = false
			d.CanTouch = false
			d.CastShadow = false
		end
	end
	for _, name in { "OwnerUserId", "Frozen", "RestLength" } do
		model:SetAttribute(name, nil)
	end
end

-- Builds one preview. Returns nil when the car has no imported model yet.
local function build(vehicleId: string, templates: Instance?): Model?
	local v = VehicleConfig.Get(vehicleId)
	if not v or not templates or not templates:FindFirstChild(v.ModelName) then
		return nil
	end
	local ok, model = pcall(VehicleFactory.Build, vehicleId, { Name = "Preview", UserId = 0 })
	if not ok or not model then
		warn(`[Showroom] {vehicleId}: {model}`)
		return nil
	end
	strip(model)
	model.Name = vehicleId
	if model.PrimaryPart then
		model:PivotTo(CFrame.new(0, 0, 0) * (model:GetPivot() - model:GetPivot().Position))
	end
	return model
end

function ShowroomService.Start()
	local folder = Instance.new("Folder")
	folder.Name = "CarPreviews"
	local templates = ServerStorage:FindFirstChild("Vehicles")
	local count = 0
	for _, v in VehicleConfig.Vehicles do
		local m = build(v.Id, templates)
		if m then
			m.Parent = folder
			count += 1
		end
	end
	folder.Parent = ReplicatedStorage -- parented last: clients see a complete set at once
	print(`[Showroom] {count} car previews ready`)
end

return ShowroomService
