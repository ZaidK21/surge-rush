--!strict
-- CarLook (ModuleScript) — ReplicatedStorage/Shared/CarLook
-- Puts a car record's Look (paint, finish, rims, underglow, roof sign) on a built car model.
-- One rule set for both sides: the server paints the car you drive (VehicleService), the client
-- paints the 3D previews in the Dealership and Garage, so the preview always matches the road.
--
-- Part names follow VehicleFactory: paint goes on Shell / Shell_2.. (imported cars) and on the
-- greybox Shell, Hood, Trunk, Roof, Mirror; rims on Wheel_XX_Rim (or the greybox "Rim");
-- the sign light on RoofSignLight. Missing parts are skipped, so every car works.
-- Rim STYLE (mesh shape) needs per-style meshes that don't exist yet: only the colour applies.

local Config = script.Parent.Parent:WaitForChild("Config")
local CosmeticsConfig = require(Config.CosmeticsConfig)
local VehicleConfig = require(Config.VehicleConfig)

local CarLook = {}

local PAINT_PARTS = { Shell = true, Hood = true, Trunk = true, Roof = true, Mirror = true }
local DEFAULT_RIM = Color3.fromHex("BCBCC2")
local DEFAULT_SIGN = Color3.fromHex("F2A33A")
local GLOW_NAME = "SR_Underglow"

-- Finish -> surface. Reflectance reads as clear coat under Future lighting.
local FINISHES: { [string]: { Material: Enum.Material, Reflectance: number, Lighten: number } } = {
	Gloss = { Material = Enum.Material.SmoothPlastic, Reflectance = 0.1, Lighten = 0 },
	Metallic = { Material = Enum.Material.SmoothPlastic, Reflectance = 0.22, Lighten = 0.04 },
	Pearl = { Material = Enum.Material.SmoothPlastic, Reflectance = 0.18, Lighten = 0.08 },
	Matte = { Material = Enum.Material.SmoothPlastic, Reflectance = 0, Lighten = 0 },
	Chrome = { Material = Enum.Material.Foil, Reflectance = 0.45, Lighten = 0.1 },
}

local function baseName(name: string): string
	return string.match(name, "^(.-)_%d+$") or name
end

local function isRim(name: string): boolean
	return name == "Rim" or string.match(name, "^Wheel_%u%u_Rim$") ~= nil
end

local function cosmetic(id: any)
	return if type(id) == "string" then CosmeticsConfig.Get(id) else nil
end

-- The resolved look: colours and finish to apply (pure; tested by Tests/EconomySpec).
function CarLook.Resolve(vehicleId: string, look: any?)
	local v = VehicleConfig.Get(vehicleId)
	local l = look or {}
	local paint = cosmetic(l.Paint)
	local finishItem = cosmetic(l.Finish) or cosmetic(CosmeticsConfig.Defaults.Finish)
	local rims = cosmetic(l.Rims)
	local glow = cosmetic(l.Underglow)
	local sign = cosmetic(l.RoofSign) or cosmetic(CosmeticsConfig.Defaults.RoofSign)
	-- A special paint can carry its own finish (Master's Pearl). It shows unless the driver picked
	-- a finish other than the default one.
	local customFinish = finishItem ~= nil and finishItem.Id ~= CosmeticsConfig.Defaults.Finish
	local finish = if paint and paint.Finish and not customFinish then paint.Finish else (finishItem and finishItem.Finish) or "Gloss"
	local rimData = rims and rims.Data or {}
	return {
		Paint = (paint and paint.Color) or (v and v.DefaultPaint) or Color3.fromHex("ECE8E1"),
		Finish = if FINISHES[finish] then finish else "Gloss",
		RimColor = (rimData.Color :: Color3?) or DEFAULT_RIM,
		RimChrome = rimData.Chrome == true,
		Underglow = glow and glow.Color or nil,
		SignColor = (sign and sign.Color) or DEFAULT_SIGN,
	}
end

function CarLook.Apply(model: Model, vehicleId: string, look: any?)
	local r = CarLook.Resolve(vehicleId, look)
	local f = FINISHES[r.Finish]
	local paint = r.Paint:Lerp(Color3.new(1, 1, 1), f.Lighten)
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") then
			local n = d.Name
			if PAINT_PARTS[baseName(n)] then
				d.Color = paint
				d.Material = f.Material
				d.Reflectance = f.Reflectance
			elseif isRim(n) then
				d.Color = r.RimColor
				d.Material = if r.RimChrome then Enum.Material.Foil else Enum.Material.Metal
			elseif n == "RoofSignLight" then
				d.Color = r.SignColor
			end
		end
	end

	-- Underglow: one light under the body (PrimaryPart), shining down.
	local body = model.PrimaryPart
	if body then
		local glow = body:FindFirstChild(GLOW_NAME)
		if r.Underglow then
			if not glow then
				local light = Instance.new("SurfaceLight")
				light.Name = GLOW_NAME
				light.Face = Enum.NormalId.Bottom
				light.Angle = 120
				light.Range = 12
				light.Brightness = 4
				light.Shadows = false
				light.Parent = body
				glow = light
			end
			(glow :: SurfaceLight).Color = r.Underglow
		elseif glow then
			glow:Destroy()
		end
	end
end

return CarLook
