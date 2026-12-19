--!nonstrict
-- ModelLibrary (ModuleScript) — ServerScriptService/Services/ModelLibrary
-- Loads the converted models listed in Config/ModelAssets (uploaded by tools/upload_models.py)
-- before the other services start:
--   * player cars  -> ServerStorage.Vehicles.<Stem>      (VehicleFactory rigs them)
--   * traffic and police bodies -> ReplicatedStorage.Bodies.<Stem>: exterior only, anchored,
--     coloured, with an invisible "Body" hitbox as PrimaryPart (Shared/BoxCar clones them)
--   * city models  -> ServerStorage.CityModels.<Name>  (MapBuilder places them; see PrepareCity)
--   * wall art (Decal assets from tools/make_art.py) -> ModelLibrary.Art[Name] = its image id
--   * first-person cockpits (only with GameConfig.Camera.FirstPerson on): shell + gloves of each class
--     -> ReplicatedStorage.Cockpits.<Class> (one flat model in the cockpit frame, see CockpitData), the gauge
--     faces -> attributes <name> = image id on that folder (the client's CockpitController draws them)
-- A car already in ServerStorage.Vehicles (imported in Studio) is kept. A model that fails to
-- load is skipped with a warning: the game falls back to its placeholder bodies.

local InsertService = game:GetService("InsertService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local ModelAssets = require(ReplicatedStorage.Config.ModelAssets)
local GameConfig = require(ReplicatedStorage.Config.GameConfig)
local TrafficConfig = require(ReplicatedStorage.Config.TrafficConfig)
local PoliceConfig = require(ReplicatedStorage.Config.PoliceConfig)
local CarParts = require(ReplicatedStorage.Shared.CarParts)

local ModelLibrary = {}
ModelLibrary.Art = {} :: { [string]: string } -- image ids (rbxassetid://...) of the billboards, murals and screens

-- Parts a body seen from outside needs; everything else (cabin, markers) is left out.
local EXTERIOR = { "^Shell", "^Trim", "^Chrome", "^Glass", "^Plate", "^Light_", "^Wheel_", "^HeadLens", "^TailLens",
	"^GrilleBars", "^WheelLiner", "^WheelTubs" }
local TINT = Color3.fromHex("14181D") -- body glass: dark and opaque, there is no cabin behind it

local function folder(parent: Instance, name: string): Folder
	local f = parent:FindFirstChild(name)
	if not f then
		f = Instance.new("Folder")
		f.Name = name
		f.Parent = parent
	end
	return f
end

local function load(name: string, assetId: number): Model?
	for attempt = 1, 3 do
		local ok, result = pcall(InsertService.LoadAsset, InsertService, assetId)
		if ok then
			local inner = result:FindFirstChildWhichIsA("Model")
			if inner then
				inner.Name = name
				inner.Parent = nil
				result:Destroy()
				return inner
			end
			warn("[ModelLibrary] asset " .. assetId .. " (" .. name .. ") holds no model")
			return nil
		end
		warn(string.format("[ModelLibrary] %s (asset %d) failed to load, try %d: %s", name, assetId, attempt, tostring(result)))
		task.wait(attempt)
	end
	return nil
end

local function isExterior(name: string): boolean
	for _, pattern in EXTERIOR do
		if string.match(name, pattern) then
			return true
		end
	end
	return false
end

-- Exterior-only, anchored copy for traffic and police. Faces -Z, pivot on the road under its centre.
function ModelLibrary.MakeBody(car: Model, police: boolean?): Model
	local body = Instance.new("Model")
	body.Name = car.Name
	for _, p in car:GetChildren() do
		if p:IsA("BasePart") and isExterior(p.Name) then
			local c = p:Clone()
			c.Anchored = true
			c.CanCollide, c.CanTouch, c.CanQuery = false, false, false
			c.CastShadow = c.Name:match("^Shell") ~= nil or c.Name:match("^Trim") ~= nil
			c.Parent = body
		end
	end
	CarParts.Apply(body, Color3.new(1, 1, 1))
	for _, p in body:GetChildren() do
		if p.Name:match("^Glass") then
			p.Color, p.Material, p.Transparency = TINT, Enum.Material.Glass, 0
		end
	end
	local cf, size = body:GetBoundingBox()
	local hit = Instance.new("Part")
	hit.Name = "Body"
	hit.Anchored = true
	hit.Transparency = 1
	hit.CanCollide, hit.CanQuery, hit.CanTouch = true, true, false
	local h = math.max(2.4, size.Y * 0.55)
	hit.Size = Vector3.new(size.X * 0.92, h, size.Z * 0.96)
	hit.CFrame = CFrame.new(cf.Position.X, 0.6 + h / 2, cf.Position.Z)
	hit.Parent = body
	body.PrimaryPart = hit
	-- the pivot sits on the road under the centre; a model with a PrimaryPart ignores WorldPivot
	hit.PivotOffset = hit.CFrame:ToObjectSpace(CFrame.new(cf.Position.X, 0, cf.Position.Z))
	if police then
		-- light bar on the roof (the 1971 model has none); PoliceService flashes LightL / LightR
		local roof = -math.huge
		for _, p in body:GetChildren() do
			if p:IsA("BasePart") and CarParts.IsPaint(p.Name) then
				roof = math.max(roof, p.Position.Y + p.Size.Y / 2)
			end
		end
		local z = cf.Position.Z + size.Z * 0.04 -- just behind the roof's middle
		for _, spec in {
			-- 2.9 wide: the roof's flat top, so the ends don't hang in the air
			{ "LightBar", Vector3.new(2.9, 0.22, 0.8), 0, Color3.fromRGB(24, 26, 30), Enum.Material.SmoothPlastic },
			{ "LightL", Vector3.new(1.3, 0.3, 0.7), -0.72, Color3.fromRGB(230, 40, 40), Enum.Material.Neon },
			{ "LightR", Vector3.new(1.3, 0.3, 0.7), 0.72, Color3.fromRGB(40, 90, 240), Enum.Material.Neon },
		} do
			local p = Instance.new("Part")
			p.Name = spec[1]
			p.Anchored = true
			p.CanCollide, p.CanTouch, p.CanQuery = false, false, false
			p.Size = spec[2]
			p.CFrame = CFrame.new(cf.Position.X + spec[3], roof - 0.05 + spec[2].Y / 2 + (if spec[1] == "LightBar" then 0 else 0.2), z)
			p.Color, p.Material = spec[4], spec[5]
			p.TopSurface, p.BottomSurface = Enum.SurfaceType.Smooth, Enum.SurfaceType.Smooth
			p.Parent = body
		end
	end
	return body
end

-- A city model as MapBuilder wants it: anchored, no collision or queries (MapBuilder adds one box
-- collider per building), pivot on its ground centre (the "Pivot" part the converter adds, then removed).
function ModelLibrary.PrepareCity(m: Model)
	local pivot = m:FindFirstChild("Pivot", true)
	for _, d in m:GetDescendants() do
		if d:IsA("BasePart") then
			d.Anchored = true
			d.CanCollide, d.CanQuery, d.CanTouch = false, false, false
		end
	end
	m.PrimaryPart = nil
	if pivot and pivot:IsA("BasePart") then
		m.WorldPivot = CFrame.new(pivot.Position)
		pivot:Destroy()
	else
		warn("[ModelLibrary] city model " .. m.Name .. " has no Pivot part")
		local cf, size = m:GetBoundingBox()
		m.WorldPivot = CFrame.new(cf.Position - Vector3.new(0, size.Y / 2, 0))
	end
end

-- The GLB importer keeps every part where it was but turns the model to face +Z; the cockpit frame faces -Z.
local TURN = CFrame.Angles(0, math.pi, 0)

-- Moves the parts of an imported cockpit or hands model into `into`, in the cockpit frame, anchored and inert.
function ModelLibrary.PrepareCockpit(m: Model, into: Model)
	for _, p in m:GetDescendants() do
		if p:IsA("BasePart") then
			p.CFrame = TURN * p.CFrame
			p.Anchored = true
			p.CanCollide, p.CanQuery, p.CanTouch = false, false, false
			p.CastShadow = false -- the bake holds the cabin's shading; a closed shell would shade itself black
			p.Parent = into
		end
	end
	m:Destroy()
end

local function loadImage(name: string, assetId: number, done: (string) -> ())
	local ok, holder = pcall(InsertService.LoadAsset, InsertService, assetId)
	local decal = ok and holder:FindFirstChildWhichIsA("Decal", true)
	if decal then
		done(decal.Texture)
	else
		warn("[ModelLibrary] image " .. name .. " (asset " .. assetId .. ") did not load: " .. tostring(holder))
	end
	if ok then
		holder:Destroy()
	end
end

function ModelLibrary.Start()
	local vehicles = folder(ServerStorage, "Vehicles")
	local bodies = folder(ReplicatedStorage, "Bodies")
	local city = folder(ServerStorage, "CityModels")

	local bodyNames = { [PoliceConfig.Body] = true }
	for _, name in TrafficConfig.Bodies do
		bodyNames[name] = true
	end

	local pending = 0
	local function fetch(name: string, assetId: number, onLoaded: (Model) -> ())
		pending += 1
		task.spawn(function()
			local m = load(name, assetId)
			if m then
				onLoaded(m)
			end
			pending -= 1
		end)
	end

	for name, assetId in ModelAssets.Car do
		local existing = vehicles:FindFirstChild(name)
		if existing then
			if bodyNames[name] then
				ModelLibrary.MakeBody(existing, name == PoliceConfig.Body).Parent = bodies
			end
		else
			fetch(name, assetId, function(m)
				if bodyNames[name] then
					ModelLibrary.MakeBody(m, name == PoliceConfig.Body).Parent = bodies
				end
				m.Parent = vehicles
			end)
		end
	end
	for name, assetId in ModelAssets.City do
		if not city:FindFirstChild(name) then
			fetch(name, assetId, function(m)
				ModelLibrary.PrepareCity(m)
				m.Parent = city
			end)
		end
	end
	for name, assetId in ModelAssets.Art do
		pending += 1
		task.spawn(function()
			loadImage(name, assetId, function(image)
				ModelLibrary.Art[name] = image
			end)
			pending -= 1
		end)
	end
	if GameConfig.Camera.FirstPerson then
		local cockpits = folder(ReplicatedStorage, "Cockpits")
		local staged: { [string]: { model: Model, left: number } } = {}
		for name, assetId in ModelAssets.Cockpit do
			local class = string.gsub(name, "^Hands_", "")
			local st = staged[class] or { model = Instance.new("Model"), left = 0 }
			staged[class] = st
			st.model.Name = class
			st.left += 1
			fetch(name, assetId, function(m)
				ModelLibrary.PrepareCockpit(m, st.model)
				st.left -= 1
				if st.left == 0 then -- shell and gloves both in: the client only ever sees a whole cockpit
					st.model.Parent = cockpits
				end
			end)
		end
		for name, assetId in ModelAssets.Gauge do
			task.spawn(loadImage, name, assetId, function(image)
				cockpits:SetAttribute(name, image)
			end)
		end
	end
	local t0 = os.clock()
	while pending > 0 and os.clock() - t0 < 15 do -- players wait on this; a slow asset falls back to its placeholder
		task.wait(0.1)
	end
	print(string.format("[ModelLibrary] %d cars, %d bodies, %d city models in %.1f s", #vehicles:GetChildren(),
		#bodies:GetChildren(), #city:GetChildren(), os.clock() - t0))
end

return ModelLibrary
