--!nonstrict
-- StuntService (ModuleScript) — ServerScriptService/Services/StuntService
-- Stunt bonuses and Surge coins (Config/StuntConfig has the rules and numbers).
--   * Every 0.1 s each driver's car is sampled (position, velocity, a ray down for the ground) and
--     Shared/Stunts spots jumps and drifts. A near miss arrives as a claim from the client
--     ("StuntClaim"); it pays only if the server sees the player driving their car at speed.
--   * A stunt pays StuntConfig.Reward(rank) cash and EXP, at most once per Cooldown (any kind).
--   * Surge coins: the tagged SR_Coin parts MapBuilder placed. A coin is found when the player's car
--     (or the player on foot) passes within CoinRadius, checked along the path since the last sample
--     so a fast car cannot skip one. All of a district's coins unlock its paint.

local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local StuntConfig = require(ReplicatedStorage.Config.StuntConfig)
local CosmeticsConfig = require(ReplicatedStorage.Config.CosmeticsConfig)
local DistrictConfig = require(ReplicatedStorage.Config.DistrictConfig)
local Remotes = require(ReplicatedStorage.Shared.Remotes)
local Stunts = require(ReplicatedStorage.Shared.Stunts)
local DataService = require(script.Parent.DataService)
local ProgressService = require(script.Parent.ProgressService)
local VehicleService = require(script.Parent.VehicleService)
local GameEvents = require(script.Parent.GameEvents)

local StuntService = {}

local STEP = 0.1
local CLAIM_GAP = 2 -- seconds between near-miss claims the server looks at
local states: { [Player]: any } = {}
local coins: { { Id: string, District: string, Pos: Vector3 } } = {}

local function notify(player: Player, kind: string, text: string)
	Remotes.Get("Notify"):FireClient(player, kind, text)
end

local function state(player: Player)
	local s = states[player]
	if not s then
		s = { Stunt = Stunts.New(), LastPaid = -math.huge, Warned = -math.huge, LastClaim = -math.huge, Last = nil }
		states[player] = s
	end
	return s
end

-- The player's car and its body while they sit in its driver seat.
local function driving(player: Player): (Model?, BasePart?)
	local car = VehicleService.GetCar(player)
	local seat = car and car:FindFirstChild("DriverSeat")
	local hum = player.Character and player.Character:FindFirstChildOfClass("Humanoid")
	if not car or not car.PrimaryPart or not seat or not hum or seat.Occupant ~= hum then
		return nil, nil
	end
	return car, car.PrimaryPart
end

local NAMES = { Jump = "Big jump", Drift = "Drift", NearMiss = "Near miss" }

local function award(player: Player, kind: string, size: number?)
	local profile = DataService.Get(player)
	if not profile then
		return
	end
	GameEvents.Stunt:Fire(player, kind) -- riders on board tip for it (TripService), cooldown or not
	local s, now = state(player), os.clock()
	local label = NAMES[kind] or kind
	if size and kind ~= "NearMiss" then
		label ..= string.format(" %.1f s", size)
	end
	local wait = StuntConfig.Cooldown - (now - s.LastPaid)
	if wait > 0 then
		if now - s.Warned >= StuntConfig.Cooldown then -- one reminder per cooldown, not a toast per stunt
			s.Warned = now
			notify(player, "Stunt", `{label}! Next stunt bonus in {math.ceil(wait)} s`)
		end
		return
	end
	s.LastPaid = now
	local cash, exp = StuntConfig.Reward(profile.Rank or 1)
	profile.Cash += cash
	ProgressService.AddExp(player, exp)
	DataService.Changed(player)
	notify(player, "Stunt", `{label}! +${cash} · +{exp} EXP`)
end
StuntService.Award = award

-- ── Surge coins ──────────────────────────────────────────────────────────────
local function districtName(id: string): string
	local d = DistrictConfig.Get(id)
	return if d then d.DisplayName else id
end

local function collect(player: Player, coin)
	local profile = DataService.Get(player)
	if not profile or profile.Coins[coin.Id] then
		return
	end
	profile.Coins[coin.Id] = true
	local found, total = 0, 0
	for _, c in coins do
		if c.District == coin.District then
			total += 1
			if profile.Coins[c.Id] then
				found += 1
			end
		end
	end
	local paintId = StuntConfig.DistrictPaint[coin.District]
	local paint = paintId and CosmeticsConfig.Get(paintId)
	if found >= total and paint and not profile.Cosmetics[paintId] then
		profile.Cosmetics[paintId] = true
		notify(player, "Coin", `All {total} {districtName(coin.District)} coins! {paint.DisplayName} paint unlocked in the Garage`)
	else
		notify(player, "Coin", `{found}/{total} in {districtName(coin.District)}`)
	end
	DataService.Changed(player)
end

-- Distance from p to the segment a-b.
local function segDistance(p: Vector3, a: Vector3, b: Vector3): number
	local ab = b - a
	local len2 = ab:Dot(ab)
	local t = if len2 > 0 then math.clamp((p - a):Dot(ab) / len2, 0, 1) else 0
	return (p - (a + ab * t)).Magnitude
end

local function checkCoins(player: Player, s, pos: Vector3)
	local from = s.Last or pos
	s.Last = pos
	if (pos - from).Magnitude > 200 then
		from = pos -- a respawn: no sweeping across the map
	end
	local profile = DataService.Get(player)
	if not profile then
		return
	end
	for _, c in coins do
		if not profile.Coins[c.Id] and segDistance(c.Pos, from, pos) <= StuntConfig.CoinRadius then
			collect(player, c)
		end
	end
end

-- ── Sampling ─────────────────────────────────────────────────────────────────
local rayParams = RaycastParams.new()
rayParams.FilterType = Enum.RaycastFilterType.Exclude
rayParams.RespectCanCollide = true

local function grounded(car: Model, body: BasePart): boolean
	local ignore = { car }
	for _, p in Players:GetPlayers() do
		if p.Character then
			table.insert(ignore, p.Character)
		end
	end
	rayParams.FilterDescendantsInstances = ignore
	-- like ArcadeChassis' wheels: any wheel with ground within its reach (+1.5 slack) is on the ground
	local reach = (car:GetAttribute("RestLength") or 1.5) + (car:GetAttribute("WheelRadius") or 1.35) + 1.5
	local found = false
	for _, id in { "FL", "FR", "RL", "RR" } do
		local att = body:FindFirstChild("Susp_" .. id)
		if att and att:IsA("Attachment") then
			found = true
			if Workspace:Raycast(att.WorldPosition, Vector3.new(0, -reach, 0), rayParams) then
				return true
			end
		end
	end
	if found then
		return false
	end
	local _, size = car:GetBoundingBox() -- no suspension points: the old body-centre ray
	return Workspace:Raycast(body.Position, Vector3.new(0, -(size.Y / 2 + 3), 0), rayParams) ~= nil
end

local function sample(dt: number)
	for _, player in Players:GetPlayers() do
		local s = state(player)
		local car, body = driving(player)
		if car and body then
			local kind, size = Stunts.Step(s.Stunt, dt, grounded(car, body), body.Position, body.AssemblyLinearVelocity, body.CFrame.LookVector)
			if kind then
				award(player, kind, size)
			end
			checkCoins(player, s, body.Position)
		else
			s.Stunt = Stunts.New() -- out of the car: a stunt in progress ends unpaid
			local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart")
			if root and root:IsA("BasePart") then
				checkCoins(player, s, root.Position)
			else
				s.Last = nil
			end
		end
	end
end

-- A near miss the client saw with its own traffic: paid only for a fast, driving car.
local function onClaim(player: Player, kind: any)
	if kind ~= "NearMiss" then
		return
	end
	local s, now = state(player), os.clock()
	if now - s.LastClaim < CLAIM_GAP then
		return
	end
	s.LastClaim = now
	local _, body = driving(player)
	if not body then
		return
	end
	local v = body.AssemblyLinearVelocity
	if Vector3.new(v.X, 0, v.Z).Magnitude < StuntConfig.NearMissSpeed then
		return
	end
	award(player, "NearMiss", nil)
end

function StuntService.Start()
	for _, part in CollectionService:GetTagged("SR_Coin") do
		local id, district = part:GetAttribute("CoinId"), part:GetAttribute("District")
		if part:IsA("BasePart") and type(id) == "string" and type(district) == "string" then
			table.insert(coins, { Id = id, District = district, Pos = part.Position })
		end
	end
	Remotes.Get("StuntClaim").OnServerEvent:Connect(onClaim)
	Players.PlayerRemoving:Connect(function(player)
		states[player] = nil
	end)
	task.spawn(function()
		local last = os.clock()
		while true do
			task.wait(STEP)
			local now = os.clock()
			local ok, err = pcall(sample, math.min(now - last, 0.5))
			last = now
			if not ok then
				warn("[StuntService] " .. tostring(err))
			end
		end
	end)
end

return StuntService
