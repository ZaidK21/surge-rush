--!strict
-- CarParts (ModuleScript) — ReplicatedStorage/Shared/CarParts
-- Colour and material of every part of a converted car, by part name (the converter's names,
-- blender/scripts/preview_car.py renders the same colours). The models carry no materials:
-- the look comes from here, so paint and trim changes are config, not re-imports.
-- Used by VehicleFactory (player cars) and ModelLibrary (traffic and police bodies).

local CarParts = {}

type Spec = { any } -- { Color3, Enum.Material, transparency? }

local TRIM = Color3.fromHex("1E2124")
local TIRE = Color3.fromHex("23272E")
local RIM = Color3.fromHex("BCBCC2")
local HEAD = Color3.fromHex("F2F3F7")
local TAIL = Color3.fromHex("D8443A")

local COLOURS: { [string]: Spec } = {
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
	-- the rest of the converter's part names (blender/scripts/preview_car.py uses the same colours)
	InteriorSecondary = { Color3.fromHex("5C3424"), Enum.Material.Leather },
	InteriorSeam = { Color3.fromHex("2A1A12"), Enum.Material.Fabric },
	GaugeFaces = { Color3.fromHex("0E1013"), Enum.Material.SmoothPlastic },
	WheelLiner = { Color3.fromHex("16181B"), Enum.Material.SmoothPlastic },
	WheelTubs = { Color3.fromHex("16181B"), Enum.Material.SmoothPlastic },
}

local WHEEL_PARTS: { [string]: Spec } = {
	Rim = { RIM, Enum.Material.Metal },
	Barrel = { Color3.fromHex("3B3F46"), Enum.Material.Metal },
	Disc = { Color3.fromHex("8A8F94"), Enum.Material.Metal },
}

-- Spec for a part name; nil for paint (Shell) and unknown names.
function CarParts.Spec(name: string): Spec?
	-- a mesh over the 20k-triangle MeshPart limit is exported as Shell, Shell_2, Shell_3...
	local spec = COLOURS[name] or COLOURS[string.match(name, "^(.-)_%d+$") or name]
	if spec then
		return spec
	end
	if string.match(name, "^Wheel_%u%u$") then
		return { TIRE, Enum.Material.SmoothPlastic } :: Spec
	end
	local suffix = string.match(name, "^Wheel_%u%u_(%a+)$")
	return suffix and WHEEL_PARTS[suffix] or nil
end

function CarParts.IsPaint(name: string): boolean
	return name == "Shell" or string.match(name, "^Shell_%d+$") ~= nil
end

-- Colours every part of the model: paint on Shell parts, the table on the rest. skip: a part to leave alone.
function CarParts.Apply(model: Instance, paint: Color3, skip: Instance?)
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") and d ~= skip then
			local spec: Spec? = if CarParts.IsPaint(d.Name) then { paint, Enum.Material.SmoothPlastic } :: Spec else CarParts.Spec(d.Name)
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
end

return CarParts
