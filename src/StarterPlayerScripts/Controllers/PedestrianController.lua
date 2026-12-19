--!strict
-- PedestrianController (ModuleScript) — StarterPlayerScripts/Controllers
-- People in the streets, on this client only (nothing to sync, nothing for the server to run):
--   * walkers round the pavement loops of the grid blocks near the camera (Map.Props attributes
--     "Walk_<i>_<j>", set by MapBuilder), sent to another nearby block when theirs falls behind
--   * people sitting on benches and bus-shelter seats (tag SR_Bench) and shopping at the night
--     market's stalls (tag SR_Stall), about half of the places taken, the same ones every time
-- Ghost parts (no collision, no queries): cars go straight through, nothing to snag on. Fewer on
-- phones. Figures are six blocks each, posed with one BulkMoveTo a frame.

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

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

local SKIN = { "F1C27D", "E0AC69", "C68642", "8D5524", "FFDBAC", "A0522D" }
local SHIRT = { "E8556D", "2EC4B6", "F2B33D", "4F7CAC", "F4F1EA", "2F343B", "8E3B3B", "6E8B5A", "C06BB5", "FF6F61" }
local PANTS = { "2F343B", "3A4B5C", "5A4636", "1F3B47", "6B6F76", "2B2E33" }

type Figure = { Parts: { BasePart } }
type Walker = Figure & { Block: Vector3?, S: number, Dir: number, Speed: number, Phase: number }

local folder: Folder
local rng = Random.new()

local function pick(list: { string }): Color3
	return Color3.fromHex(list[rng:NextInteger(1, #list)])
end

local function figure(): Figure
	local skin, shirt, pants = pick(SKIN), pick(SHIRT), pick(PANTS)
	local colours = { shirt, skin, pants, pants, shirt, shirt }
	local parts: { BasePart } = {}
	for i, size in Pedestrians.SIZES do
		local p = Instance.new("Part")
		p.Size, p.Color, p.Material = size, colours[i], Enum.Material.SmoothPlastic
		p.Anchored, p.CanCollide, p.CanQuery, p.CanTouch = true, false, false, false
		p.CastShadow = i == 1 -- one shadow a figure is plenty
		p.CFrame = HIDDEN
		p.Parent = folder
		parts[i] = p
	end
	return { Parts = parts }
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

	for _, f in walkers do
		table.move(f.Parts, 1, #f.Parts, #parts + 1, parts)
	end
	for _, f in sitters do
		table.move(f.Parts, 1, #f.Parts, #parts + 1, parts)
	end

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
		end
		local n = 0 -- frames go in the same order as `parts`: walkers, then sitters
		local function put(cfs: { CFrame })
			for _, cf in cfs do
				n += 1
				frames[n] = cf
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
				put(Pedestrians.Pose(CFrame.lookAt(pos, pos + heading), 0.55 * math.sin(step), 0, 0.12 * math.abs(math.cos(step))))
			else
				put(Pedestrians.Pose(HIDDEN, 0, 0, 0))
			end
		end
		for i = 1, #sitters do
			local at = seats[i]
			if at then
				put(Pedestrians.Pose(at, 0.03 * math.sin(now * 0.8 + i), seatLegs[i], 0))
			else
				put(Pedestrians.Pose(HIDDEN, 0, 0, 0))
			end
		end
		Workspace:BulkMoveTo(parts, frames, Enum.BulkMoveMode.FireCFrameChanged)
	end)
end

return PedestrianController
