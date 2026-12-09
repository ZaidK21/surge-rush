--!nonstrict
-- Riders (ModuleScript) — ServerScriptService/Services/Riders
-- The passenger characters for TripService: wait at the kerb, walk to the car, sit in the
-- passenger seats (welded, massless, no collisions so they can never push the car or count
-- as a crash), get out at the drop-off and walk away.
-- Characters are plain R15 avatars coloured from a small palette (no catalog assets). If
-- Roblox cannot build one, a simple block figure is used, so a trip never waits on assets.
-- Only the HumanoidRootPart is ever anchored; the limbs hang on their Motor6Ds, so moving
-- the root moves the whole body. The seated pose bends the hip and knee joints (no animation
-- assets needed).

local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")
local TweenService = game:GetService("TweenService")

local Riders = {}

local SKIN = { "FFDCB8", "F1C27D", "E0AC69", "C68642", "8D5524", "5C3A21" }
local TOPS = { "1E2124", "2F3E55", "6E2F2F", "3E5641", "B8B2A7", "22303C", "7A5C3E", "D9D4CC" }
local BOTTOMS = { "2B2E35", "3A3F47", "4A3F35", "232629", "5B5E6B" }
-- Seats are filled back first, like a real ride share.
local SEAT_ORDER = { "RearSeat1", "RearSeat2", "PassengerSeat" }
local SEATED_JOINTS = { LeftHip = 90, RightHip = 90, LeftKnee = -90, RightKnee = -90 }
local WALK_SPEED = 7 -- studs/s
local SEAT_BACK_OFFSET = 0.4 -- hips sit behind the seat's centre

local folder: Folder? = nil
local baseC0 = setmetatable({}, { __mode = "k" }) -- [Motor6D] = standing C0

local function container(): Folder
	if not folder or not folder.Parent then
		local f = Instance.new("Folder")
		f.Name = "Riders"
		f.Parent = Workspace
		folder = f
	end
	return folder :: Folder
end

local function pick(list, rng: Random)
	return list[rng:NextInteger(1, #list)]
end

-- Every part: no collisions, no queries, no touch, massless (cannot change how the car drives).
local function makeGhost(model: Model, root: BasePart)
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") then
			d.CanCollide = false
			d.CanQuery = false
			d.CanTouch = false
			d.Massless = true
			d.Anchored = d == root
		elseif d:IsA("Motor6D") then
			baseC0[d] = d.C0
		end
	end
end

local function avatar(rng: Random): Model?
	local desc = Instance.new("HumanoidDescription")
	local skin = Color3.fromHex(pick(SKIN, rng))
	local top = Color3.fromHex(pick(TOPS, rng))
	local bottom = Color3.fromHex(pick(BOTTOMS, rng))
	local sleeves = if rng:NextNumber() < 0.6 then top else skin
	desc.HeadColor = skin
	desc.TorsoColor = top
	desc.LeftArmColor = sleeves
	desc.RightArmColor = sleeves
	desc.LeftLegColor = bottom
	desc.RightLegColor = bottom
	local ok, model = pcall(function()
		return Players:CreateHumanoidModelFromDescription(desc, Enum.HumanoidRigType.R15)
	end)
	desc:Destroy()
	if ok and model and model:FindFirstChild("HumanoidRootPart") and model:FindFirstChildOfClass("Humanoid") then
		return model
	end
	if model then
		model:Destroy()
	end
	return nil
end

-- Fallback figure with the same joint names the seated pose uses.
local function blockFigure(rng: Random): Model
	local skin = Color3.fromHex(pick(SKIN, rng))
	local top = Color3.fromHex(pick(TOPS, rng))
	local bottom = Color3.fromHex(pick(BOTTOMS, rng))
	local model = Instance.new("Model")
	local function p(name, size, color)
		local part = Instance.new("Part")
		part.Name = name
		part.Size = size
		part.Color = color
		part.TopSurface = Enum.SurfaceType.Smooth
		part.BottomSurface = Enum.SurfaceType.Smooth
		part.Parent = model
		return part
	end
	local root = p("HumanoidRootPart", Vector3.new(2, 2, 1), top)
	root.Transparency = 1
	local torso = p("LowerTorso", Vector3.new(2, 2, 1), top)
	local head = p("Head", Vector3.new(1.2, 1.2, 1.2), skin)
	local function motor(name, part0, part1, c0, c1)
		local m = Instance.new("Motor6D")
		m.Name = name
		m.Part0 = part0
		m.Part1 = part1
		m.C0 = c0
		m.C1 = c1
		m.Parent = part1
	end
	motor("Root", root, torso, CFrame.new(), CFrame.new())
	motor("Neck", torso, head, CFrame.new(0, 1, 0), CFrame.new(0, -0.6, 0))
	for side, x in { Left = -0.5, Right = 0.5 } do
		local upper = p(side .. "UpperLeg", Vector3.new(0.9, 1.1, 0.9), bottom)
		local lower = p(side .. "LowerLeg", Vector3.new(0.85, 1.1, 0.85), bottom)
		motor(side .. "Hip", torso, upper, CFrame.new(x, -1, 0), CFrame.new(0, 0.55, 0))
		motor(side .. "Knee", upper, lower, CFrame.new(0, -0.55, 0), CFrame.new(0, 0.55, 0))
	end
	local hum = Instance.new("Humanoid")
	hum.HipHeight = 2.2
	hum.Parent = model
	model.PrimaryPart = root
	return model
end

-- Builds `count` riders standing on the kerb at standCF (facing the road). Yields (avatar
-- loading): call from its own thread. isAlive() is checked after every yield; when it returns
-- false the new rider is destroyed and the list built so far is returned.
function Riders.Spawn(count: number, standCF: CFrame, rng: Random, isAlive: () -> boolean): { Model }
	local list = {}
	for i = 1, count do
		local model = avatar(rng) or blockFigure(rng)
		if not isAlive() then
			model:Destroy()
			break
		end
		model.Name = "Rider"
		local root = model:FindFirstChild("HumanoidRootPart") :: BasePart
		local hum = model:FindFirstChildOfClass("Humanoid") :: Humanoid
		hum.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
		hum.HealthDisplayType = Enum.HumanoidHealthDisplayType.AlwaysOff
		hum.BreakJointsOnDeath = false
		hum.EvaluateStateMachine = false -- never applies forces (it may ride in the car's assembly)
		model.PrimaryPart = root
		makeGhost(model, root)

		-- Height of the root above the ground, and above the hip line (for sitting).
		local groundOffset = hum.HipHeight + root.Size.Y / 2
		local hip = model:FindFirstChild("LowerTorso")
		local seatLift = if hip and hip:IsA("BasePart") then root.Position.Y - (hip.Position.Y - hip.Size.Y / 2) else 1
		model:SetAttribute("GroundOffset", groundOffset)
		model:SetAttribute("SeatLift", math.clamp(seatLift, 0.2, 2))

		local spread = (i - (count + 1) / 2) * 2.6
		local at = standCF * CFrame.new(spread, groundOffset, 0)
		root.CFrame = at
		model:SetAttribute("Kerb", at)
		pcall(function()
			model.ModelStreamingMode = Enum.ModelStreamingMode.Atomic
		end)
		model.Parent = container()
		table.insert(list, model)
	end
	return list
end

local function setSeated(model: Model, seated: boolean)
	for _, d in model:GetDescendants() do
		if d:IsA("Motor6D") and SEATED_JOINTS[d.Name] and baseC0[d] then
			d.C0 = if seated then baseC0[d] * CFrame.Angles(math.rad(SEATED_JOINTS[d.Name]), 0, 0) else baseC0[d]
		end
	end
end

local function rootOf(model: Model): BasePart?
	local r = model.PrimaryPart
	return if r and r.Parent then r else nil
end

-- A walk tween writes the root's CFrame every frame; it MUST be cancelled before the rider is
-- welded into a car, or it would drag the car's whole assembly with it.
local tweens = setmetatable({}, { __mode = "k" }) -- [Model] = Tween
local function stopTween(model: Model)
	local t = tweens[model]
	if t then
		tweens[model] = nil
		t:Cancel()
	end
end

local function walkTo(model: Model, target: CFrame, maxSeconds: number?)
	local root = rootOf(model)
	if not root or not root.Anchored then
		return
	end
	stopTween(model)
	local d = (target.Position - root.Position).Magnitude
	local seconds = math.clamp(d / WALK_SPEED, 0.15, maxSeconds or 3)
	local tween = TweenService:Create(root, TweenInfo.new(seconds, Enum.EasingStyle.Linear), { CFrame = target })
	tweens[model] = tween
	tween:Play()
end

local function seatPart(car: Model, name: string): BasePart?
	local s = car:FindFirstChild(name)
	return if s and s:IsA("BasePart") then s else nil
end

-- The passenger seats of a car, in the order riders fill them.
function Riders.Seats(car: Model): { BasePart }
	local out = {}
	for _, name in SEAT_ORDER do
		local s = seatPart(car, name)
		if s then
			table.insert(out, s)
		end
	end
	return out
end

-- Riders who are standing walk up to the side of the car (boarding has started).
function Riders.Approach(list: { Model }, car: Model)
	local body = car.PrimaryPart
	if not body then
		return
	end
	local halfWidth = car:GetExtentsSize().X / 2
	for _, model in list do
		local root = rootOf(model)
		if root and root.Anchored and model.Parent then
			local toRider = root.Position - body.Position
			local flat = Vector3.new(toRider.X, 0, toRider.Z)
			local dir = if flat.Magnitude > 0.1 then flat.Unit else body.CFrame.RightVector
			local p = body.Position + dir * (halfWidth + 1.6)
			local target = Vector3.new(p.X, root.Position.Y, p.Z)
			walkTo(model, CFrame.lookAt(target, Vector3.new(body.Position.X, target.Y, body.Position.Z)), 1)
		end
	end
end

-- Boarding was interrupted (the car drove off): back to the kerb.
function Riders.Retreat(list: { Model })
	for _, model in list do
		local kerb = model:GetAttribute("Kerb")
		local root = rootOf(model)
		if root and root.Anchored and typeof(kerb) == "CFrame" then
			walkTo(model, kerb)
		end
	end
end

-- Puts every rider in a seat of `car` (idempotent: riders already in this car stay put).
-- Riders without a free seat are stashed (they still ride, just unseen). Returns true when
-- the riders' welds changed (the caller re-asserts network ownership).
function Riders.SeatAll(list: { Model }, car: Model): boolean
	local body = car.PrimaryPart
	if not body then
		return false
	end
	local seats = Riders.Seats(car)
	local changed = false
	for i, model in list do
		local root = model.PrimaryPart
		local seat = seats[i]
		if not root then
			continue
		end
		local weld = root:FindFirstChild("SR_RiderWeld")
		if seat and weld and weld:IsA("WeldConstraint") and weld.Part0 == seat and model.Parent then
			continue -- already riding in this seat
		end
		if weld then
			weld:Destroy()
		end
		stopTween(model)
		if not seat then
			root.Anchored = true
			model.Parent = nil
			continue
		end
		setSeated(model, true)
		local top = seat.Position + seat.CFrame.UpVector * (seat.Size.Y / 2)
		local lift = model:GetAttribute("SeatLift") or 1
		local pos = top + body.CFrame.UpVector * lift - body.CFrame.LookVector * SEAT_BACK_OFFSET
		root.Anchored = true
		root.CFrame = CFrame.lookAt(pos, pos + body.CFrame.LookVector, body.CFrame.UpVector)
		model.Parent = container()
		local w = Instance.new("WeldConstraint")
		w.Name = "SR_RiderWeld"
		w.Part0 = seat
		w.Part1 = root
		w.Parent = root
		root.Anchored = false
		changed = true
	end
	return changed
end

-- The car is gone: keep the riders (unseen) until a car is back.
function Riders.Stash(list: { Model })
	for _, model in list do
		stopTween(model)
		local root = model.PrimaryPart
		if root then
			local weld = root:FindFirstChild("SR_RiderWeld")
			if weld then
				weld:Destroy()
			end
			root.Anchored = true
		end
		model.Parent = nil
	end
end

-- Riders get out at `standCF` (kerb, facing the road), walk away from the road and vanish.
-- The list is emptied straight away; the characters clean themselves up.
function Riders.Leave(list: { Model }, standCF: CFrame?)
	for i, model in list do
		stopTween(model)
		local root = model.PrimaryPart
		if not root then
			model:Destroy()
			continue
		end
		local weld = root:FindFirstChild("SR_RiderWeld")
		if weld then
			weld:Destroy()
		end
		root.Anchored = true
		setSeated(model, false)
		local groundOffset = model:GetAttribute("GroundOffset") or 3
		local from = if standCF then standCF * CFrame.new((i - 1) * 2.6, groundOffset, 0) else root.CFrame
		-- standCF faces the road; walk the other way.
		local away = CFrame.lookAt(from.Position, from.Position - from.LookVector)
		root.CFrame = away
		model.Parent = container()
		walkTo(model, away * CFrame.new(0, 0, -10), 2)
		task.delay(1.6, function()
			for _, d in model:GetDescendants() do
				if d:IsA("BasePart") and d ~= root then
					TweenService:Create(d, TweenInfo.new(0.6), { Transparency = 1 }):Play()
				elseif d:IsA("Decal") then
					TweenService:Create(d, TweenInfo.new(0.6), { Transparency = 1 }):Play()
				end
			end
			task.wait(0.7)
			model:Destroy()
		end)
	end
	table.clear(list)
end

function Riders.DestroyAll(list: { Model })
	for _, model in list do
		stopTween(model)
		model:Destroy()
	end
	table.clear(list)
end

return Riders
