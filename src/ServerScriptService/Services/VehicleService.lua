--!nonstrict
-- VehicleService (ModuleScript) — ServerScriptService/Services/VehicleService
-- Spawns one car per player, gives the driver network ownership (lag-free driving),
-- and sanity-checks the car's motion (speed + teleport) because the client simulates it.

local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")
local PhysicsService = game:GetService("PhysicsService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Remotes = require(ReplicatedStorage.Shared.Remotes)
local RoadGraph = require(ReplicatedStorage.Shared.RoadGraph)
local MathUtil = require(ReplicatedStorage.Shared.MathUtil)
local Economy = require(ReplicatedStorage.Shared.Economy)
local CarLook = require(ReplicatedStorage.Shared.CarLook)
local VehicleFactory = require(script.Parent.VehicleFactory)
local MapBuilder = require(script.Parent.MapBuilder)

local VehicleService = {}

local SPAWN_COOLDOWN = 3
local CHECK_INTERVAL = 0.5
local FLY_SECONDS = 3 -- no ground within FLY_PROBE studs below the car this long = flying (the longest jump is ~0.7 s)
local FLY_PROBE = 25
local ABANDON_SECONDS = 90 -- an empty car this long, with its owner ABANDON_STUDS away, is put away (C brings it back)
local ABANDON_STUDS = 150
local DEFAULT_VEHICLE = "starter_sedan"
local DataService = require(script.Parent.DataService)

local cars: { [Player]: Model } = {}
local guard = {}
local lastSpawn = {}
local styleKey: { [Model]: string } = setmetatable({}, { __mode = "k" }) :: any -- last look + tune applied to a car
local graph
local vehiclesFolder

local applyStyle -- forward declaration (defined above Spawn)

local function owns(player: Player, vehicleId: string): boolean
	local profile = DataService.Get(player)
	if not profile then
		return vehicleId == DEFAULT_VEHICLE -- profile still loading: allow the starter
	end
	return profile.Owned[vehicleId] == true
end

local function uprightAt(pos: Vector3, look: Vector3): CFrame
	local flat = MathUtil.FlatUnit(look)
	return CFrame.lookAt(pos, pos + flat)
end

-- Player cars (and whoever sits in one) pass through each other: no ramming, no blocked pickups.
-- They still hit the world, traffic and police.
local CAR_GROUP = "PlayerCars"
local seatedChar: { [Player]: Model } = {}
-- Hats and other accessories that would poke out through the roof are hidden while seated (for everyone).
local function hideTallHats(char: Model, car: Model, hide: boolean)
	local roof = 0
	if hide then
		local cf, size = car:GetBoundingBox()
		roof = cf.Position.Y + size.Y / 2
	end
	for _, acc in char:GetChildren() do
		local h = acc:IsA("Accessory") and acc:FindFirstChild("Handle")
		if h and h:IsA("BasePart") then
			if hide then
				local r = h.CFrame
				local halfY = (math.abs(r.RightVector.Y) * h.Size.X + math.abs(r.UpVector.Y) * h.Size.Y + math.abs(r.LookVector.Y) * h.Size.Z) / 2
				if h.Position.Y + halfY > roof + 0.2 and h:GetAttribute("SR_HatT") == nil then
					h:SetAttribute("SR_HatT", h.Transparency)
					h.Transparency = 1
				end
			elseif h:GetAttribute("SR_HatT") ~= nil then
				h.Transparency = h:GetAttribute("SR_HatT")
				h:SetAttribute("SR_HatT", nil)
			end
		end
	end
end

local function setGroup(root: Instance, group: string)
	for _, d in root:GetDescendants() do
		if d:IsA("BasePart") then
			d.CollisionGroup = group
		end
	end
end

function VehicleService.GetCar(player: Player): Model?
	return cars[player]
end

function VehicleService.Despawn(player: Player)
	local char = seatedChar[player]
	if char then -- the seat goes with the car, so its Occupant event may never fire
		seatedChar[player] = nil
		setGroup(char, "Default")
		hideTallHats(char, char, false)
	end
	local car = cars[player]
	cars[player] = nil
	guard[player] = nil
	if car then
		car:Destroy()
	end
end

-- Nearest road (within 500 studs) in the right-hand lane, else the Hub pad. Measured from the player's current car
-- when they have one: the character's position is the client's word, and calling the car to it let an exploiter skip
-- the drive to a pickup or drop-off.
local function findSpawnCFrame(player: Player): CFrame
	local old = cars[player]
	local char = player.Character
	local root = (old and old.PrimaryPart) or (char and char:FindFirstChild("HumanoidRootPart"))
	if root and graph then
		local node = graph:Nearest(root.Position)
		if node and MathUtil.FlatDistance(node.Position, root.Position) < 500 and #node.Links > 0 then
			local other = node.Links[1]
			for _, l in node.Links do
				if MathUtil.FlatDistance(l.Position, root.Position) < MathUtil.FlatDistance(other.Position, root.Position) then
					other = l
				end
			end
			local dir = MathUtil.FlatUnit(other.Position - node.Position)
			local right = Vector3.new(-dir.Z, 0, dir.X)
			local pos = node.Position + dir * (node.Width / 2 + 12) + right * (node.Width * 0.375) + Vector3.new(0, 3.5, 0)
			return CFrame.lookAt(pos, pos + dir)
		end
	end
	return MapBuilder.HubPadCFrame * CFrame.new(0, 3.5, 0)
end

-- Tuning (Engine / Armor: the chassis and the speed guard read these attributes) and the Look
-- (paint, finish, rims, underglow, roof sign: Shared/CarLook) of the player's saved car record.
-- Cheap to call often: it only touches the car when the record changed.
function applyStyle(player: Player, car: Model)
	local vehicleId = car:GetAttribute("VehicleId")
	local profile = DataService.Get(player)
	local record = profile and profile.Cars[vehicleId]
	local look = record and record.Look or {}
	local tune = record and record.Tune or {}
	local key = table.concat({ tostring(look.Paint), tostring(look.Finish), tostring(look.Rims), tostring(look.Underglow),
		tostring(look.RoofSign), tostring(tune.Engine), tostring(tune.Armor), tostring(tune.Comfort) }, "|")
	if styleKey[car] == key then
		return
	end
	styleKey[car] = key
	local tuned = Economy.TunedStats(vehicleId, record)
	if tuned then
		car:SetAttribute("TopSpeed", tuned.TopSpeed)
		car:SetAttribute("Acceleration", tuned.Acceleration)
		car:SetAttribute("Durability", tuned.Durability)
	end
	CarLook.Apply(car, vehicleId, look)
end

function VehicleService.Spawn(player: Player, vehicleId: string, at: CFrame?)
	if not owns(player, vehicleId) then
		return
	end
	local now = os.clock()
	if lastSpawn[player] and now - lastSpawn[player] < SPAWN_COOLDOWN then
		return
	end
	lastSpawn[player] = now

	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	if not hum or hum.Health <= 0 then
		return
	end

	local cf = at or findSpawnCFrame(player)
	-- build first: a model that fails to build (a missing marker asserts) must not leave the player without a car
	local ok, car = pcall(VehicleFactory.Build, vehicleId, player)
	if not ok or not car then
		warn(`[VehicleService] could not build {vehicleId}: {car}`)
		return
	end
	VehicleService.Despawn(player)
	applyStyle(player, car)
	setGroup(car, CAR_GROUP)
	car.DescendantAdded:Connect(function(d) -- restyles add parts (underglow, plates)
		if d:IsA("BasePart") then
			d.CollisionGroup = CAR_GROUP
		end
	end)
	car:PivotTo(cf)
	car.Parent = vehiclesFolder
	local body = car.PrimaryPart
	body:SetNetworkOwner(player)
	pcall(function()
		car.ModelStreamingMode = Enum.ModelStreamingMode.PersistentPerPlayer
		car:AddPersistentPlayer(player)
	end)
	cars[player] = car
	guard[player] = { LastPos = body.Position, LastValid = cf, LastTime = os.clock(), Strikes = 0, AirTime = 0, EmptyTime = 0 }

	local seat = car:FindFirstChild("DriverSeat")
	local prompt = Instance.new("ProximityPrompt")
	prompt.ActionText = "Drive"
	prompt.ObjectText = car.Name
	prompt.HoldDuration = 0
	prompt.MaxActivationDistance = 12
	prompt.RequiresLineOfSight = false
	prompt.Enabled = false
	prompt.Parent = seat
	prompt.Triggered:Connect(function(who)
		local h = who.Character and who.Character:FindFirstChildOfClass("Humanoid")
		if who == player and h and seat.Occupant == nil then
			seat:Sit(h)
		end
	end)
	-- Only the owner may drive; anyone else is ejected.
	seat:GetPropertyChangedSignal("Occupant"):Connect(function()
		local occ = seat.Occupant
		prompt.Enabled = occ == nil
		if occ and occ.Parent then
			setGroup(occ.Parent, CAR_GROUP) -- a driver's body is a ghost to other cars too
			seatedChar[player] = occ.Parent
			local char = occ.Parent
			task.delay(0.3, function() -- once the seat weld has pulled the avatar into place
				if seat.Occupant == occ and car.Parent then
					hideTallHats(char, car, true)
				end
			end)
		elseif seatedChar[player] then
			setGroup(seatedChar[player], "Default")
			hideTallHats(seatedChar[player], car, false)
			seatedChar[player] = nil
		end
		if occ and occ.Parent ~= player.Character then
			local weld = seat:FindFirstChild("SeatWeld")
			if weld then
				weld:Destroy()
			end
		end
	end)
	task.defer(function()
		if hum.Parent and car.Parent then
			seat:Sit(hum)
		end
	end)
end

local function freezeAndReturn(player: Player, car: Model, st, reason: string)
	st.Strikes += 1
	warn(string.format("[VehicleService] %s: %s (strike %d)", player.Name, reason, st.Strikes))
	local body = car.PrimaryPart
	car:SetAttribute("Frozen", true)
	body:SetNetworkOwner(nil)
	body.AssemblyLinearVelocity = Vector3.zero
	body.AssemblyAngularVelocity = Vector3.zero
	car:PivotTo(st.LastValid)
	st.LastPos = st.LastValid.Position
	task.delay(1, function()
		if car.Parent and cars[player] == car then
			body:SetNetworkOwner(player)
			car:SetAttribute("Frozen", false)
		end
	end)
	-- TODO (later phase): repeated strikes -> flag for review / kick.
end

local flyParams = RaycastParams.new()
flyParams.FilterType = Enum.RaycastFilterType.Exclude
flyParams.IgnoreWater = false

-- Put away a car its owner left: empty for ABANDON_SECONDS, the owner far from it, no trip (TripService's OnTrip) or chase.
local function checkAbandoned(player: Player, car: Model, st, dt: number)
	local seat = car:FindFirstChild("DriverSeat")
	local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart")
	local body = car.PrimaryPart
	local away = not root or not body or MathUtil.FlatDistance(root.Position, body.Position) > ABANDON_STUDS
	local busy = player:GetAttribute("OnTrip") == true or (player:GetAttribute("Heat") or 0) > 0
	if seat and seat.Occupant == nil and away and not busy then
		st.EmptyTime += dt
		if st.EmptyTime >= ABANDON_SECONDS then
			VehicleService.Despawn(player)
		end
	else
		st.EmptyTime = 0
	end
end

local function checkCar(player: Player, car: Model, st)
	local body = car.PrimaryPart
	if not body or car:GetAttribute("Frozen") then
		st.LastTime = os.clock()
		return
	end
	local now = os.clock()
	local dt = now - st.LastTime
	st.LastTime = now
	local top = car:GetAttribute("TopSpeed") or 100
	local pos = body.Position
	local moved = MathUtil.FlatDistance(pos, st.LastPos)
	local allowed = (top * 1.5 + 40) * dt + 25 -- generous: drops, ramps, the R reset
	local flatSpeed = (body.AssemblyLinearVelocity * Vector3.new(1, 0, 1)).Magnitude
	st.LastPos = pos
	local exclude = { vehiclesFolder }
	for _, p in Players:GetPlayers() do
		if p.Character then
			table.insert(exclude, p.Character)
		end
	end
	flyParams.FilterDescendantsInstances = exclude
	local grounded = Workspace:Raycast(pos, Vector3.new(0, -FLY_PROBE, 0), flyParams) ~= nil
	st.AirTime = if grounded then 0 else st.AirTime + dt
	if moved > allowed then
		freezeAndReturn(player, car, st, string.format("moved %.0f studs in %.2fs", moved, dt))
	elseif flatSpeed > top * 1.4 + 25 then
		freezeAndReturn(player, car, st, string.format("speed %.0f > limit", flatSpeed))
	elseif pos.Y < Workspace.FallenPartsDestroyHeight + 50 then
		freezeAndReturn(player, car, st, "fell out of the world")
	elseif st.AirTime > FLY_SECONDS then
		st.AirTime = 0
		freezeAndReturn(player, car, st, "no ground under the car for " .. FLY_SECONDS .. " s")
	elseif grounded then -- a return point is only ever on the ground (never mid-jump or mid-flight)
		st.LastValid = uprightAt(pos + Vector3.new(0, 2, 0), body.CFrame.LookVector)
	end
end

function VehicleService.Start()
	PhysicsService:RegisterCollisionGroup(CAR_GROUP)
	PhysicsService:CollisionGroupSetCollidable(CAR_GROUP, CAR_GROUP, false)
	vehiclesFolder = Instance.new("Folder")
	vehiclesFolder.Name = "Vehicles"
	vehiclesFolder.Parent = Workspace

	local graphFolder = ReplicatedStorage:WaitForChild("RoadGraph")
	graph = RoadGraph.FromFolder(graphFolder)

	local function onPlayer(player: Player)
		player:SetAttribute("EquippedVehicle", DEFAULT_VEHICLE)
	end
	Players.PlayerAdded:Connect(onPlayer)
	for _, p in Players:GetPlayers() do
		task.spawn(onPlayer, p)
	end
	-- The saved choice of car (ShopService EquipVehicle / BuyVehicle) drives the kiosk.
	local function syncEquipped(player: Player)
		local profile = DataService.Get(player)
		if profile and profile.Owned[profile.Equipped] then
			player:SetAttribute("EquippedVehicle", profile.Equipped)
		end
	end
	DataService.Loaded:Connect(syncEquipped)
	task.spawn(function()
		while true do
			task.wait(1)
			for _, p in Players:GetPlayers() do
				syncEquipped(p)
				local car = cars[p]
				if car and car.Parent then
					applyStyle(p, car) -- a new paint or tune level shows within a second
				end
			end
		end
	end)
	Players.PlayerRemoving:Connect(function(player)
		VehicleService.Despawn(player)
		lastSpawn[player] = nil
	end)

	-- where = "Hub": the home screen's PLAY (the car appears on the Hub pad where the home screen showed it);
	-- not during a trip or a chase, so it can't be used to jump across the city with a rider
	Remotes.Get("SpawnVehicle").OnServerEvent:Connect(function(player, vehicleId, where)
		if typeof(vehicleId) ~= "string" then
			return
		end
		local at = nil
		local free = player:GetAttribute("OnTrip") ~= true and (player:GetAttribute("Heat") or 0) == 0
		if where == "Hub" and free and MapBuilder.HubPadCFrame then
			at = MapBuilder.HubPadCFrame * CFrame.new(0, 3.5, 0)
		end
		VehicleService.Spawn(player, vehicleId, at)
	end)

	local kiosk = MapBuilder.HubKiosk
	if kiosk then
		kiosk:FindFirstChildOfClass("ProximityPrompt").Triggered:Connect(function(player)
			VehicleService.Spawn(player, player:GetAttribute("EquippedVehicle") or DEFAULT_VEHICLE, MapBuilder.HubPadCFrame * CFrame.new(0, 3.5, 0))
		end)
	end

	task.spawn(function()
		while true do
			task.wait(CHECK_INTERVAL)
			for player, car in cars do
				local st = guard[player]
				if st and car.Parent then
					checkCar(player, car, st)
					checkAbandoned(player, car, st, CHECK_INTERVAL)
				end
			end
		end
	end)
end

return VehicleService
