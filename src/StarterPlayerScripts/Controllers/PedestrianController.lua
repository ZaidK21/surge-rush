--!strict
-- PedestrianController (ModuleScript) — StarterPlayerScripts/Controllers
-- People in the streets, on this client only (nothing to sync, nothing for the server to run):
--   * walkers on the pavements of the streets near the camera (ReplicatedStorage.RoadGraph nodes
--     with the Walk attribute), crossing at the junctions, sent somewhere nearer when left behind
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
local NEAR = 520 -- streets a walker may be sent to (studs from the camera)
local FAR = 760 -- a walker further than this is sent somewhere nearer
local SEAT_RANGE = 300
local WALK_Y = 0.9
local HIDDEN = CFrame.new(0, -500, 0)

type Figure = { Root: BasePart?, Joints: { [string]: Motor6D }, Ground: number, HipY: number }
type Walker = Figure & { Pos: Vector3?, Path: { Vector3 }, At: string, Prev: string?, Side: number, Speed: number, Phase: number }
type Node = { Pos: Vector3, Width: number, Links: { string } }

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
			d.CastShadow = d.Name == "UpperTorso" -- one shadow a figure is plenty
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

-- The streets with pavements, from the road graph (nil until it has replicated; it never changes).
local function readGraph(): { [string]: Node }?
	local folder = ReplicatedStorage:FindFirstChild("RoadGraph")
	if not folder or not folder:GetAttribute("Ready") then
		return nil
	end
	local out: { [string]: Node } = {}
	for _, v in folder:GetChildren() do
		if v:IsA("Vector3Value") and v:GetAttribute("Walk") then
			out[v.Name] = { Pos = v.Value, Width = (v:GetAttribute("Width") :: number?) or 28, Links = string.split((v:GetAttribute("Links") :: string?) or "", ",") }
		end
	end
	for _, n in out do -- keep only links to other walkable nodes
		local keep = {}
		for _, l in n.Links do
			if out[l] then
				table.insert(keep, l)
			end
		end
		n.Links = keep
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
		f.Pos, f.Path, f.At, f.Side = nil, {}, "", if rng:NextNumber() < 0.5 then 1 else -1
		f.Speed, f.Phase = rng:NextNumber(4, 6.5), rng:NextNumber(0, 6)
		table.insert(walkers, f)
	end
	local sitters: { Figure } = {}
	for _ = 1, SITTERS do
		table.insert(sitters, figure())
	end
	local seats: { CFrame } = {} -- where the sitters are, refreshed every couple of seconds
	local seatLegs: { number } = {}

	local graph: { [string]: Node }? = nil
	local nextCheck = 0
	local parts: { BasePart } = {}
	local frames: { CFrame } = {}

	-- Queue the pavement leg from w.At to the next street node.
	local function plan(w: Walker, g: { [string]: Node })
		local here = g[w.At]
		local nextId = here and Pedestrians.NextNode(here.Links, w.Prev, rng:NextNumber())
		local there = nextId and g[nextId]
		if not here or not nextId or not there then
			w.Pos = nil
			return
		end
		local s, e = Pedestrians.Leg(here.Pos, there.Pos, math.min(here.Width, there.Width), here.Width, there.Width, w.Side)
		w.Path = { s, e }
		w.Prev, w.At = w.At, nextId
	end

	local function reassign(w: Walker, cam: Vector3)
		local near = {}
		for id, n in graph or {} do
			if #n.Links > 0 and (flat(n.Pos) - flat(cam)).Magnitude < NEAR then
				table.insert(near, id)
			end
		end
		if #near == 0 or not graph then
			w.Pos = nil
			return
		end
		w.At, w.Prev = near[rng:NextInteger(1, #near)], nil
		plan(w, graph)
		local s, e = w.Path[1], w.Path[2]
		if s and e then -- start part-way along the first leg
			w.Pos = s:Lerp(e, rng:NextNumber(0, 0.9))
			w.Path = { e }
		end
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
			graph = graph or readGraph()
			local active = if SettingsController.Saver() then math.ceil(WALKERS * SAVER_SHARE) else WALKERS
			for i, w in walkers do
				if i > active then
					w.Pos = nil -- hidden
				elseif not w.Pos or (flat(w.Pos :: Vector3) - flat(cam)).Magnitude > FAR then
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
			if w.Pos and graph and not w.Path[1] then
				plan(w, graph)
			end
			local at, target = w.Pos, w.Path[1]
			if at and target then
				local to = flat(target) - flat(at)
				local stepLen = w.Speed * math.min(dt, 0.1)
				local heading = if to.Magnitude > 0.01 then to.Unit else Vector3.zAxis
				if to.Magnitude <= stepLen then
					at = target
					table.remove(w.Path, 1)
				else
					at += heading * stepLen
				end
				w.Pos = at
				local pos = Vector3.new(at.X, WALK_Y, at.Z)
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
