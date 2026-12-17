--!nonstrict
-- PoliceService (ModuleScript) — ServerScriptService/Services/PoliceService
-- The chase on a Getaway job, server-authoritative. TripService fires GameEvents.PursuitStarted
-- when the crew boards; from then on (numbers in Config/PoliceConfig and GameConfig.Criminal):
--   * Heat 1-3 rises with the time the police keep you in sight: more cars, then roadblocks
--     across your road route to the drop-off.
--   * Police cars follow road routes to you (Shared/RoadGraph); once close and in sight they
--     drive straight at you and settle behind / beside you.
--   * Escaped: no police car can see you (buildings and hills block sight) for LoseSightSeconds.
--     The police leave; the drop-off now completes the job (TripService waits for Heat 0).
--   * Busted: slower than BustMaxSpeed within BustRadius of any police car for BustSeconds.
--     TripService.Bust ends the job: no fare, no other penalty.
-- Player attributes for the HUD: Heat (0 = no chase), PoliceSeen (bool).
-- Bodies from Shared/BoxCar (the converted PoliceConfig.Body), anchored and moved every Heartbeat. Chasing cars play the
-- siren (PoliceConfig.Siren, 3D, each at its own point of the wail so they don't drone in unison).

local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local GameConfig = require(ReplicatedStorage.Config.GameConfig)
local P = require(ReplicatedStorage.Config.PoliceConfig)
local RoadGraph = require(ReplicatedStorage.Shared.RoadGraph)
local Traffic = require(ReplicatedStorage.Shared.Traffic)
local BoxCar = require(ReplicatedStorage.Shared.BoxCar)
local Remotes = require(ReplicatedStorage.Shared.Remotes)
local GameEvents = require(script.Parent.GameEvents)
local TripService = require(script.Parent.TripService)
local VehicleService = require(script.Parent.VehicleService)

local PoliceService = {}

local C = GameConfig.Criminal
local UP_EYE = Vector3.new(0, 4, 0)
local FLASH_SECONDS = 0.3
local RED, BLUE = Color3.fromRGB(230, 40, 40), Color3.fromRGB(40, 90, 240)

local graph = nil
local folder = nil
local worldParams = nil -- rays that only hit the map and terrain
local pursuits = {} -- [key (a Player, or anything in tests)] = pursuit
local rng = Random.new()

local function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

local function flatUnit(v: Vector3, fallback: Vector3?): Vector3
	local f = flat(v)
	return if f.Magnitude > 1e-3 then f.Unit else (fallback or Vector3.new(0, 0, -1))
end

-- ── Pure rules (Tests/PoliceSpec) ────────────────────────────────────────────
function PoliceService.HeatFor(seenSeconds: number): number
	return math.clamp(1 + math.floor(seenSeconds / P.HeatRiseSeconds), 1, #P.Heat)
end

function PoliceService.NewState()
	return { SeenTime = 0, Unseen = -P.StartGraceSeconds, Cornered = 0 }
end

-- One step of the chase clock: "Busted", "Escaped" or nil (still on).
function PoliceService.Judge(s, dt: number, seen: boolean, cornered: boolean): string?
	if seen then
		s.Unseen = 0
		s.SeenTime += dt
	else
		s.Unseen += dt
	end
	s.Cornered = if cornered then s.Cornered + dt else 0
	if s.Cornered >= C.BustSeconds then
		return "Busted"
	elseif s.Unseen >= P.LoseSightSeconds then
		return "Escaped"
	end
	return nil
end

-- ── World helpers ────────────────────────────────────────────────────────────
local function ground(pos: Vector3): Vector3
	local hit = Workspace:Raycast(pos + Vector3.new(0, 40, 0), Vector3.new(0, -120, 0), worldParams)
	return if hit then hit.Position else pos
end

local function canSee(from: Vector3, to: Vector3): boolean
	if flat(to - from).Magnitude > P.SightRange then
		return false
	end
	local a, b = from + UP_EYE, to + Vector3.new(0, 2, 0)
	return Workspace:Raycast(a, b - a, worldParams) == nil
end

local function newCar(pos: Vector3, dir: Vector3, siren: boolean?)
	local model = BoxCar.Build("Police", RED, true, P.Body)
	model:PivotTo(CFrame.lookAt(pos, pos + dir))
	if siren then
		local s = Instance.new("Sound")
		s.Name = "Siren"
		s.SoundId = P.Siren.Id
		s.Volume = P.Siren.Volume
		s.Looped = true
		s.RollOffMode = Enum.RollOffMode.InverseTapered
		s.RollOffMinDistance = P.Siren.MinDistance
		s.RollOffMaxDistance = P.Siren.MaxDistance
		s.Parent = model.PrimaryPart
		s.TimePosition = rng:NextNumber(0, 4)
		s:Play()
	end
	model.Parent = folder
	return { Model = model, Pos = pos, Dir = dir, RepathAt = 0 }
end

-- A road node SpawnMin..SpawnMax studs from the target, behind it if possible.
local function spawnCar(target: Vector3, heading: Vector3)
	local behind, any = {}, {}
	for _, n in graph.NodeList do
		local d = flat(n.Position - target).Magnitude
		if d >= P.SpawnMinStuds and d <= P.SpawnMaxStuds then
			table.insert(any, n)
			if flatUnit(n.Position - target):Dot(heading) < -0.2 then
				table.insert(behind, n)
			end
		end
	end
	local list = if #behind > 0 then behind else any
	local pos = if #list > 0 then list[rng:NextInteger(1, #list)].Position else ground(target - heading * P.SpawnMinStuds)
	return newCar(pos, flatUnit(target - pos), true)
end

-- Police cars side by side across the road just before a junction on the way to the drop-off.
local function placeRoadblock(p, target: Vector3, heading: Vector3): boolean
	if not p.Dropoff then
		return false
	end
	local path = graph:FindBestPath(target, p.Dropoff, heading)
	if not path then
		return false
	end
	local along, prev = 0, target
	for _, node in path do
		along += flat(node.Position - prev).Magnitude
		if along >= P.RoadblockAheadMin and along <= P.RoadblockAheadMax and flat(node.Position - prev).Magnitude > node.Width then
			for _, b in p.Blocks do
				if flat(b.Pos - node.Position).Magnitude < 100 then
					return false
				end
			end
			local d = flatUnit(node.Position - prev)
			local r = Traffic.RightOf(d)
			local center = node.Position - d * (node.Width / 2 + 8)
			local count = math.max(2, math.ceil(node.Width / 13))
			local block = { Pos = center, Cars = {} }
			for k = 1, count do
				local s = (k - 0.5) / count - 0.5 -- -0.5..0.5 across the road
				local pos = ground(center + r * (s * node.Width))
				table.insert(block.Cars, newCar(pos, if k % 2 == 0 then r else -r))
			end
			table.insert(p.Blocks, block)
			return true
		end
		prev = node.Position
	end
	return false
end

-- Where car i settles around the target: behind, left, right, further behind.
local function slot(i: number, tdir: Vector3): Vector3
	local r = Traffic.RightOf(tdir)
	local g = P.BoxGapStuds
	local slots = { -tdir * g * 1.5, r * g, -r * g, -tdir * g * 3 }
	return slots[(i - 1) % #slots + 1]
end

local function turn(dir: Vector3, want: Vector3, dt: number): Vector3
	local v = dir:Lerp(want, math.min(1, P.TurnRate * dt))
	return if v.Magnitude > 1e-3 then flatUnit(v) else want
end

local function moveCar(car, i: number, target: BasePart, speed: number, dt: number)
	local tpos, tvel = target.Position, flat(target.AssemblyLinearVelocity)
	local tdir = if tvel.Magnitude > 3 then tvel.Unit else flatUnit(target.CFrame.LookVector)
	local pos
	if car.Sees and flat(tpos - car.Pos).Magnitude < P.DirectChaseStuds then
		local toAim = flat(tpos + slot(i, tdir) - car.Pos)
		local want = math.min(speed, toAim.Magnitude * 3 + tvel.Magnitude)
		car.Dir = turn(car.Dir, flatUnit(toAim, car.Dir), dt)
		pos = car.Pos + car.Dir * math.min(want * dt, toAim.Magnitude)
		car.Pts = nil
	else
		if not car.Pts or os.clock() >= car.RepathAt then
			local pts = { car.Pos }
			for _, n in graph:FindBestPath(car.Pos, tpos, car.Dir) or {} do
				table.insert(pts, n.Position)
			end
			table.insert(pts, tpos)
			car.Pts, car.Cum, car.D = pts, Traffic.Measure(pts), 0
			car.RepathAt = os.clock() + P.RepathSeconds
		end
		car.D += speed * dt
		local dir
		pos, dir = Traffic.At(car.Pts, car.Cum, car.D)
		car.Dir = turn(car.Dir, dir, dt)
	end
	car.Pos = ground(pos)
	car.Model:PivotTo(CFrame.lookAt(car.Pos, car.Pos + car.Dir))
end

local function notify(player: Player?, text: string)
	if typeof(player) == "Instance" then
		Remotes.Get("Notify"):FireClient(player, "Trip", text)
	end
end

local function setHud(player: Player?, heat: number, seen: boolean?)
	if typeof(player) == "Instance" then
		player:SetAttribute("Heat", heat)
		player:SetAttribute("PoliceSeen", seen)
	end
end

local function endPursuit(p, outcome: string)
	if pursuits[p.Key] ~= p then
		return
	end
	pursuits[p.Key] = nil
	for _, car in p.Cars do
		car.Model:Destroy()
	end
	for _, b in p.Blocks do
		for _, car in b.Cars do
			car.Model:Destroy()
		end
	end
	setHud(p.Player, 0, nil)
	p.Outcome = outcome
	if outcome == "Busted" and p.Player then
		TripService.Bust(p.Player)
	elseif outcome == "Escaped" then
		notify(p.Player, "You lost them. Head to the drop-off.")
	end
end

local function step(p, dt: number)
	local target = p.Target()
	if not target then
		return -- no car and no character: the chase waits
	end
	local tpos = target.Position
	local tvel = flat(target.AssemblyLinearVelocity)
	local heading = if tvel.Magnitude > 3 then tvel.Unit else flatUnit(target.CFrame.LookVector)

	local seen, near = false, false
	for _, car in p.Cars do
		car.Sees = canSee(car.Pos, tpos)
		seen = seen or car.Sees
		near = near or flat(car.Pos - tpos).Magnitude <= C.BustRadius
	end
	for i = #p.Blocks, 1, -1 do
		local b = p.Blocks[i]
		if flat(b.Pos - tpos).Magnitude > P.RoadblockClearStuds then
			for _, car in b.Cars do
				car.Model:Destroy()
			end
			table.remove(p.Blocks, i)
		else
			for _, car in b.Cars do
				near = near or flat(car.Pos - tpos).Magnitude <= C.BustRadius
			end
		end
	end

	local outcome = PoliceService.Judge(p.State, dt, seen, near and tvel.Magnitude < C.BustMaxSpeed)
	if outcome then
		endPursuit(p, outcome)
		return
	end

	local heat = PoliceService.HeatFor(p.State.SeenTime)
	if heat > p.Heat then
		p.Heat = heat
		notify(p.Player, `Heat {heat} · roadblocks ahead`)
	end
	local level = P.Heat[p.Heat]
	while #p.Cars < level.Cars do
		table.insert(p.Cars, spawnCar(tpos, heading))
	end
	if #p.Blocks < level.Roadblocks and os.clock() >= p.NextBlockTry then
		p.NextBlockTry = os.clock() + 3
		placeRoadblock(p, tpos, heading)
	end
	for i, car in p.Cars do
		moveCar(car, i, target, level.Speed, dt)
	end
	setHud(p.Player, p.Heat, p.State.Unseen <= 0)
end

-- ── Public API ───────────────────────────────────────────────────────────────
-- Starts a chase. getTarget returns the part being chased (or nil while there is none);
-- dropoff = where the job ends (roadblocks go on the way there). Returns the pursuit.
function PoliceService.Chase(key: any, getTarget: () -> BasePart?, dropoff: Vector3?, player: Player?)
	if pursuits[key] then
		endPursuit(pursuits[key], "Ended")
	end
	local p = {
		Key = key,
		Player = player,
		Target = getTarget,
		Dropoff = dropoff,
		State = PoliceService.NewState(),
		Heat = 1,
		Cars = {},
		Blocks = {},
		NextBlockTry = 0,
	}
	pursuits[key] = p
	local target = getTarget()
	if target then
		for _ = 1, P.Heat[1].Cars do
			table.insert(p.Cars, spawnCar(target.Position, flatUnit(target.CFrame.LookVector)))
		end
	end
	setHud(player, 1, true)
	return p
end

function PoliceService.Stop(key: any)
	if pursuits[key] then
		endPursuit(pursuits[key], "Ended")
	end
end

-- Advances every chase by dt (Heartbeat calls this; tests call it directly).
function PoliceService.Step(dt: number)
	for _, p in pursuits do
		if p.Player and (not p.Player.Parent or not TripService.HasGetaway(p.Player)) then
			endPursuit(p, "Ended") -- the job ended some other way (dropped off, cancelled, left)
			continue
		end
		local ok, err = pcall(step, p, dt)
		if not ok then
			warn("[PoliceService] " .. tostring(err))
		end
	end
end

function PoliceService.Start()
	graph = RoadGraph.FromFolder(ReplicatedStorage:WaitForChild("RoadGraph"))
	folder = Workspace:FindFirstChild("Police") or Instance.new("Folder")
	folder.Name = "Police"
	folder.Parent = Workspace
	worldParams = RaycastParams.new()
	worldParams.FilterType = Enum.RaycastFilterType.Include
	worldParams.FilterDescendantsInstances = { Workspace:WaitForChild("Map"), Workspace.Terrain }

	GameEvents.PursuitStarted:Connect(function(player: Player, dropoff: Vector3)
		PoliceService.Chase(player, function()
			local car = VehicleService.GetCar(player)
			local body = car and car.Parent and car.PrimaryPart
			if body then
				return body
			end
			local char = player.Character
			return char and char:FindFirstChild("HumanoidRootPart")
		end, dropoff, player)
	end)
	Players.PlayerRemoving:Connect(PoliceService.Stop)

	RunService.Heartbeat:Connect(PoliceService.Step)
	task.spawn(function()
		local red = true
		while true do
			task.wait(FLASH_SECONDS)
			red = not red
			for _, m in folder:GetChildren() do
				local l, r = m:FindFirstChild("LightL"), m:FindFirstChild("LightR")
				if l and r then
					l.Color, r.Color = if red then RED else BLUE, if red then BLUE else RED
				end
			end
		end
	end)
end

return PoliceService
