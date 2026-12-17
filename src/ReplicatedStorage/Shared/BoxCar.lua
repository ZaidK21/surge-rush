--!nonstrict
-- BoxCar (ModuleScript) — ReplicatedStorage/Shared/BoxCar
-- Bodies for AI traffic (client) and police (server): a clone of a converted model from
-- ReplicatedStorage.Bodies (ServerScriptService/Services/ModelLibrary prepares them) or, when
-- that is missing, a placeholder box car. Anchored, moved with PivotTo; the pivot sits on the
-- road, under the car's centre, facing -Z. Only the invisible "Body" (the PrimaryPart) collides.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local CarParts = require(script.Parent.CarParts)

local BoxCar = {}

local function part(model: Model, name: string, size: Vector3, cf: CFrame, color: Color3, props: { [string]: any }?): BasePart
	local p = Instance.new("Part")
	p.Name = name
	p.Anchored = true
	p.CanCollide, p.CanTouch, p.CanQuery = false, false, false
	p.Size = size
	p.CFrame = cf
	p.Color = color
	p.Material = Enum.Material.SmoothPlastic
	p.TopSurface, p.BottomSurface = Enum.SurfaceType.Smooth, Enum.SurfaceType.Smooth
	if props then
		for k, v in props do
			p[k] = v
		end
	end
	p.Parent = model
	return p
end

-- Paints the body: the Shell parts of a converted model, the "Body" box of a placeholder.
function BoxCar.Paint(model: Model, color: Color3)
	if model:GetAttribute("Converted") then
		for _, p in model:GetChildren() do
			if p:IsA("BasePart") and CarParts.IsPaint(p.Name) then
				p.Color = color
			end
		end
	elseif model.PrimaryPart then
		model.PrimaryPart.Color = color
	end
end

-- bodyName: a model in ReplicatedStorage.Bodies (falls back to the box car when it isn't there).
-- police = true: dark body and a red / blue light bar (parts "LightL", "LightR"); the box car
-- also gets white doors.
function BoxCar.Build(name: string, color: Color3, police: boolean?, bodyName: string?): Model
	local bodies = ReplicatedStorage:FindFirstChild("Bodies")
	local template = bodyName and bodies and bodies:FindFirstChild(bodyName)
	if template and template:IsA("Model") and template.PrimaryPart then
		local model = template:Clone()
		model.Name = name
		model:SetAttribute("Converted", true)
		BoxCar.Paint(model, if police then Color3.fromRGB(28, 32, 40) else color)
		return model
	end
	local model = Instance.new("Model")
	model.Name = name
	local ink = Color3.fromRGB(24, 26, 30)
	local bodyColor = if police then Color3.fromRGB(28, 32, 40) else color
	local body = part(model, "Body", Vector3.new(6, 2.4, 14), CFrame.new(0, 2.3, 0), bodyColor,
		{ CanCollide = true, CanQuery = true })
	model.PrimaryPart = body
	part(model, "Cabin", Vector3.new(5.4, 2.1, 7.2), CFrame.new(0, 4.55, 0.8), if police then Color3.fromRGB(235, 235, 232) else ink)
	if police then
		part(model, "Doors", Vector3.new(6.1, 1.2, 6.4), CFrame.new(0, 2.6, 0.6), Color3.fromRGB(235, 235, 232))
		part(model, "LightL", Vector3.new(2, 0.5, 1), CFrame.new(-1.1, 5.85, 0.8), Color3.fromRGB(230, 40, 40), { Material = Enum.Material.Neon })
		part(model, "LightR", Vector3.new(2, 0.5, 1), CFrame.new(1.1, 5.85, 0.8), Color3.fromRGB(40, 90, 240), { Material = Enum.Material.Neon })
	end
	for _, x in { -1.9, 1.9 } do
		part(model, "Head", Vector3.new(1.4, 0.5, 0.2), CFrame.new(x, 2.7, -7.05), Color3.fromRGB(240, 236, 220))
		part(model, "Tail", Vector3.new(1.4, 0.5, 0.2), CFrame.new(x, 2.7, 7.05), Color3.fromRGB(170, 30, 30))
	end
	for _, x in { -2.75, 2.75 } do
		for _, z in { -4.6, 4.6 } do
			part(model, "Wheel", Vector3.new(1.1, 2.6, 2.6), CFrame.new(x, 1.3, z), ink, { Shape = Enum.PartType.Cylinder })
		end
	end
	body.PivotOffset = body.CFrame:ToObjectSpace(CFrame.new()) -- pivot on the road (WorldPivot is ignored with a PrimaryPart)
	return model
end

-- Head and tail lights glow at night (Workspace attribute "LightsOn").
function BoxCar.SetLights(model: Model, on: boolean)
	for _, p in model:GetChildren() do
		if p:IsA("BasePart") and (p.Name == "Head" or p.Name == "Tail" or string.match(p.Name, "^Light_")) then
			p.Material = if on then Enum.Material.Neon else Enum.Material.SmoothPlastic
		end
	end
end

return BoxCar
