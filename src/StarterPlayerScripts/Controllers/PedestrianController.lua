--!strict
-- PedestrianController (ModuleScript) — StarterPlayerScripts/Controllers
-- People in the streets, on this client only (nothing to sync, nothing for the server to run):
--   * walkers round the pavement loops of the grid blocks near the camera (Map.Props attributes
--     "Walk_<i>_<j>", set by MapBuilder), sent to another nearby block when theirs falls behind
--   * people sitting on benches and bus-shelter seats (tag SR_Bench) and shopping at the night
--     market's stalls (tag SR_Stall), about half of the places taken, the same ones every time
-- The people are real Roblox avatars cloned from ReplicatedStorage.AvatarPool (AvatarService:
-- curated looks, plus your own friends about a third of the time). Ghost parts (no collision, no
-- queries): cars go straight through. Fewer on phones. One BulkMoveTo a frame moves every root;
-- legs and arms swing on their Motor6D.Transform (no animation tracks to run).

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")
local Players = game:GetService("Players")

local Pedestrians = require(ReplicatedStorage.Shared.Pedestrians)
local SettingsController = require(script.Parent.SettingsController)

local PedestrianController = {}

local PHONE = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled
local WALKERS = if PHONE then 18 else 40
local SITTERS = if PHONE then 8 else 18
local SAVER_SHARE = 0.45 -- "Saver" graphics: this share of the figures (the rest stay hidden)
local NEAR = 520 -- blocks a walker may be sent to (studs from the camera)
local FAR = 760 -- a walker whose block is further than this is sent somewhere nearer
local SEAT_RANGE = 300
local WALK_Y = 0.9
local HIDDEN = CFrame.new(0, -500, 0)

type Figure = { Root: BasePart?, Joints: { [string]: Motor6D }, Ground: number, HipY: number }
type Walker = Figure & { Block: Vector3?, S: number, Dir: number, Speed: number, Phase: number }

local JOINTS = { "LeftHip", "RightHip", "LeftKnee", "RightKnee", "LeftShoulder", "RightShoulder" }
local FRIEND_SHARE = 0.35
local BLOCK_HIP = 2.2 -- the seat spots below are measured for a hip this high above the feet
local folder: Folder
local rng = Random.new()

-- Dresses a figure with a clone from the avatar pool (once the server has built some).
local function dress(f: Figure, pool: Instance): boolean
	local mine, all = {}, {}
	for _, m in pool:GetChildren() do
		local owner = m:GetAttribute("ForUser")
		if owner == nil then
			table.insert(all, m)
		elseif owner == Players.LocalPlayer.UserId then
			table.insert(mine, m)
		end
	end
	local list = if #mine > 0 and rng:NextNumber() < FRIEND_SHARE then mine else all
	if #list == 0 then
		return false
	end
	local model = (list[rng:NextInteger(1, #list)] :: Model):Clone()
	local root = model.PrimaryPart
	if not root then
		model:Destroy()
		return false
	end
	for _, name in JOINTS do
		local j = model:FindFirstChild(name, true)
		if j and j:IsA("Motor6D") then
			f.Joints[name] = j
		end
	end
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") then
			d.CastShadow = d == root or d.Name == "UpperTorso" -- one shadow a figure is plenty
		elseif d:IsA("Animator") then
			d:Destroy() -- it would reset the joints' Transform we pose them with
		end
	end
	f.Ground = (model:GetAttribute("GroundOffset") :: number?) or 3
	f.HipY = (model:GetAttribute("HipY") :: number?) or 2
	root.CFrame = HIDDEN
	model.Parent = folder
	f.Root = root
	return true
end

local function figure(): Figure
	return { Root = nil, Joints = {}, Ground = 3, HipY = 2 }
end

-- swing: legs (arms the other way); legs: extra forward angle for both legs (pi/2 sits, knees bent)
local function pose(f: Figure, swing: number, legs: number)
	local j = f.Joints
	local function set(name: string, a: number)
		local m = j[name]
		if m then
			m.Transform = CFrame.Angles(a, 0, 0)
		end
	end
	set("LeftHip", legs + swing)
	set("RightHip", legs - swing)
	set("LeftKnee", -legs)
	set("RightKnee", -legs)
	set("LeftShoulder", -swing * 0.8)
	set("RightShoulder", swing * 0.8)
end

-- Walk loops of the grid blocks, from the map's attributes (none until the map has replicated).
local function blocks(): { Vector3 }
	local map = Workspace:FindFirstChild("Map")
	local props = map and map:FindFirstChild("Props")
	local out = {}
	if props then
		for name, v in props:GetAttributes() do
			if string.sub(name, 1, 5) == "Walk_" and typeof(v) == "Vector3" then
				table.insert(out, v)
			end
		end
	end
	return out
end

-- A place is taken or free the same way on every visit (a hash of where it is), about half taken.
local function taken(p: Vector3, salt: number): boolean
	return (math.floor(p.X * 7.31 + p.Z * 3.17 + salt) % 2) == 0
end

local function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

function PedestrianController.Start()
	folder = Instance.new("Folder")
	folder.Name = "Pedestrians"
	folder.Parent = Workspace

	local walkers: { Walker } = {}
	for _ = 1, WALKERS do
		local f = figure() :: Walker
		f.S, f.Dir, f.Speed, f.Phase = 0, if rng:NextNumber() < 0.5 then 1 else -1, rng:NextNumber(4, 6.5), rng:NextNumber(0, 6)
		table.insert(walkers, f)
	end
	local sitters: { Figure } = {}
	for _ = 1, SITTERS do
		table.insert(sitters, figure())
	end
	local seats: { CFrame } = {} -- where the sitters are, refreshed every couple of seconds
	local seatLegs: { number } = {}

	local loops: { Vector3 } = {}
	local nextCheck = 0
	local parts: { BasePart } = {}
	local frames: { CFrame } = {}

	local function reassign(w: Walker, cam: Vector3)
		local near = {}
		for _, c in loops do
			if (flat(c) - flat(cam)).Magnitude < NEAR then
				table.insert(near, c)
			end
		end
		if #near == 0 then
			w.Block = nil
			return
		end
		w.Block = near[rng:NextInteger(1, #near)]
		w.S = rng:NextNumber(0, Pedestrians.LENGTH)
	end

	local function refreshSeats(cam: Vector3)
		table.clear(seats)
		table.clear(seatLegs)
		local spots = {}
		for _, tag in { "SR_Bench", "SR_Stall" } do
			for _, p in CollectionService:GetTagged(tag) do
				if p:IsA("BasePart") and (p.Position - cam).Magnitude < SEAT_RANGE then
					local salt = if tag == "SR_Bench" then 0 else 1
					if taken(p.Position, salt) then
						table.insert(spots, { Part = p, Bench = tag == "SR_Bench", D = (p.Position - cam).Magnitude })
					end
				end
			end
		end
		table.sort(spots, function(a, b)
			return a.D < b.D
		end)
		local cap = if SettingsController.Saver() then math.ceil(SITTERS * SAVER_SHARE) else SITTERS
		for i = 1, math.min(#spots, cap) do
			local s = spots[i]
			local cf = s.Part.CFrame
			if s.Bench then -- on the seat, facing its front (-Z), hips on the seat's top
				local side = if taken(cf.Position, 2) then -1.4 else 1.4
				table.insert(seats, cf * CFrame.new(side, s.Part.Size.Y / 2 + 0.45 - 2.2, -0.1))
				table.insert(seatLegs, math.pi / 2)
			else -- at the stall's front, facing it
				local x = if taken(cf.Position, 3) then -3 else 3
				table.insert(seats, CFrame.new((cf * CFrame.new(x, 0, -6)).Position) * CFrame.new(0, -s.Part.Size.Y / 2, 0) * cf.Rotation * CFrame.Angles(0, math.pi, 0))
				table.insert(seatLegs, 0)
			end
		end
	end

	local everyone: { Figure } = table.clone(walkers :: { any })
	table.move(sitters, 1, #sitters, #everyone + 1, everyone)
	local pool = ReplicatedStorage:WaitForChild("AvatarPool")

	RunService.Heartbeat:Connect(function(dt: number)
		local camera = Workspace.CurrentCamera
		if not camera then
			return
		end
		local cam = camera.CFrame.Position
		local now = os.clock()
		if now >= nextCheck then
			nextCheck = now + 1.5
			loops = blocks()
			local active = if SettingsController.Saver() then math.ceil(WALKERS * SAVER_SHARE) else WALKERS
			for i, w in walkers do
				if i > active then
					w.Block = nil -- hidden
				elseif not w.Block or (flat(w.Block) - flat(cam)).Magnitude > FAR then
					reassign(w, cam)
				end
			end
			refreshSeats(cam)
			-- the pool fills in the background: dress whoever is still bare (a few a check)
			local dressed = 0
			for _, f in everyone do
				if not f.Root and dressed < 6 and dress(f, pool) then
					dressed += 1
				end
			end
		end
		local n = 0
		local function put(f: Figure, feet: CFrame, bob: number)
			local root = f.Root
			if root then
				n += 1
				parts[n] = root
				frames[n] = feet * CFrame.new(0, f.Ground + bob, 0)
			end
		end
		for _, w in walkers do
			local block = w.Block
			if block then
				w.S += w.Dir * w.Speed * math.min(dt, 0.1)
				local off, dir = Pedestrians.LoopPoint(w.S)
				local pos = Vector3.new(block.X + off.X, WALK_Y, block.Z + off.Z)
				local heading = dir * w.Dir
				local step = now * w.Speed * 1.1 + w.Phase
				put(w, CFrame.lookAt(pos, pos + heading), 0.12 * math.abs(math.cos(step)))
				pose(w, 0.55 * math.sin(step), 0)
			else
				put(w, HIDDEN, 0)
			end
		end
		for i, f in sitters do
			local at = seats[i]
			if at then
				local legs = seatLegs[i]
				-- benches were measured for a BLOCK_HIP-high hip: line this avatar's hips up with the seat
				put(f, if legs > 0 then at * CFrame.new(0, BLOCK_HIP - f.HipY, 0) else at, 0)
				pose(f, 0.03 * math.sin(now * 0.8 + i), legs)
			else
				put(f, HIDDEN, 0)
			end
		end
		for k = n + 1, #parts do
			parts[k] = nil
			frames[k] = nil
		end
		Workspace:BulkMoveTo(parts, frames, Enum.BulkMoveMode.FireCFrameChanged)
	end)
end

return PedestrianController
