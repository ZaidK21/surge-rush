--!strict
-- AvatarService (ModuleScript) — ServerScriptService/Services/AvatarService
-- Real Roblox avatars for the city's people: a pool of finished R15 models in
-- ReplicatedStorage.AvatarPool that the client's pedestrians (PedestrianController) and the
-- server's passengers (Riders) clone from. Only the server can build a model from a
-- HumanoidDescription, so it builds them once here.
--   * CURATED looks: Roblox-made catalog items (hair, classic shirts and pants, some hats and
--     glasses) mixed by a fixed seed, so the same 30 people live in the city every time
--   * FRIENDS: up to FRIENDS_PER_PLAYER of each player's Roblox friends, tagged ForUser so that
--     player's client (and their passengers) prefer them
-- Every model is a ghost: no collisions, queries or touches, massless, only the root anchored.
-- Attributes: GroundOffset (root height above the feet), HipY (hip joint height above the feet).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local AvatarService = {}

local CURATED = 30
local FRIENDS_PER_PLAYER = 8

local SKIN = { "FFDCB8", "F1C27D", "E0AC69", "C68642", "8D5524", "5C3A21" }
-- Roblox-made catalog items (creator "Roblox"), picked from AvatarEditorService:SearchCatalog
local HAIR = { 63690008, 451221329, 1103003368, 376526888, 376524487, 376548738, 376527350, 451220849, 13745548, 553722174,
	398673196, 727320877, 323476364, 17877340, 398672920, 1708329071, 11913660, 20573078, 13476917, 29952810, 417457139,
	1772372988, 2956239660, 16630147, 76059443 }
local SHIRTS = { 144076358, 398633584, 144076436, 398634295, 382538059, 398635081, 382537702, 382537085, 382538295, 4047886060 }
local PANTS = { 144076760, 398634487, 398633812, 398635338, 382537806, 129459077, 382538503, 382537569, 129458426, 382537950 }
local HATS = { 63689493, 96079043, 1016143686, 68259961 }
local GLASSES = { 376526673, 376527500, 11884330, 62690529, 51245241, 30331986, 125369932, 25931812 }

local pool: Folder

local function pick(list: { any }, rng: Random): any
	return list[rng:NextInteger(1, #list)]
end

-- The curated look number i (same every server).
function AvatarService.Look(i: number): HumanoidDescription
	local rng = Random.new(i * 7919 + 17)
	local d = Instance.new("HumanoidDescription")
	local skin = Color3.fromHex(pick(SKIN, rng))
	d.HeadColor, d.TorsoColor, d.LeftArmColor, d.RightArmColor, d.LeftLegColor, d.RightLegColor = skin, skin, skin, skin, skin, skin
	d.Shirt = pick(SHIRTS, rng)
	d.Pants = pick(PANTS, rng)
	local roll = rng:NextNumber()
	d.HairAccessory = tostring(pick(HAIR, rng))
	if roll < 0.2 then
		d.HatAccessory = tostring(pick(HATS, rng))
	end
	if rng:NextNumber() < 0.22 then
		d.FaceAccessory = tostring(pick(GLASSES, rng))
	end
	return d
end

-- Ghost parts, the root anchored, measurements stamped. Returns nil if Roblox could not build it.
local function build(desc: HumanoidDescription, name: string): Model?
	local ok, model = pcall(function()
		return Players:CreateHumanoidModelFromDescription(desc, Enum.HumanoidRigType.R15)
	end)
	if not ok or not model then
		return nil
	end
	local root = model:FindFirstChild("HumanoidRootPart") :: BasePart?
	local hum = model:FindFirstChildOfClass("Humanoid")
	if not root or not hum then
		model:Destroy()
		return nil
	end
	model.Name = name
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") then
			d.CanCollide, d.CanQuery, d.CanTouch, d.Massless = false, false, false, true
			d.Anchored = d == root
		elseif d:IsA("Script") or d:IsA("LocalScript") then
			d:Destroy() -- the default Animate/Health scripts: these people are posed by code
		end
	end
	hum.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
	hum.HealthDisplayType = Enum.HumanoidHealthDisplayType.AlwaysOff
	hum.BreakJointsOnDeath = false
	model.PrimaryPart = root
	local ground = hum.HipHeight + root.Size.Y / 2
	local hip = model:FindFirstChild("LeftHip", true)
	local hipY = 2
	if hip and hip:IsA("Motor6D") and hip.Part0 then
		hipY = ((hip.Part0 :: BasePart).CFrame * hip.C0).Position.Y - (root.Position.Y - ground)
	end
	model:SetAttribute("GroundOffset", ground)
	model:SetAttribute("HipY", math.clamp(hipY, 1, 4))
	root.CFrame = CFrame.new(0, -500, 0)
	return model
end

-- A clone of a random pool model, preferring `forUser`'s friends (friendShare of the time).
-- nil while the pool is still empty.
function AvatarService.Clone(rng: Random, forUser: number?, friendShare: number?): Model?
	if not pool then
		return nil
	end
	local mine, all = {}, {}
	for _, m in pool:GetChildren() do
		if m:IsA("Model") then
			local owner = m:GetAttribute("ForUser")
			if owner == nil then
				table.insert(all, m)
			elseif forUser and owner == forUser then
				table.insert(mine, m)
			end
		end
	end
	local src = if #mine > 0 and rng:NextNumber() < (friendShare or 0.3) then pick(mine, rng) elseif #all > 0 then pick(all, rng) else nil
	return if src then (src :: Model):Clone() else nil
end

local function addFriends(player: Player)
	local ok, pages = pcall(function()
		return Players:GetFriendsAsync(player.UserId)
	end)
	if not ok or not pages then
		return
	end
	local ids = {}
	for _, f in (pages :: FriendPages):GetCurrentPage() do
		table.insert(ids, f.Id)
	end
	local rng = Random.new()
	for _ = 1, math.min(FRIENDS_PER_PLAYER, #ids) do
		if not player.Parent then
			return
		end
		local id = table.remove(ids, rng:NextInteger(1, #ids))
		local okD, desc = pcall(function()
			return Players:GetHumanoidDescriptionFromUserId(id)
		end)
		if okD and desc and player.Parent then
			local model = build(desc, "Friend")
			desc:Destroy()
			if model then
				model:SetAttribute("ForUser", player.UserId)
				model.Parent = pool
			end
		end
	end
end

function AvatarService.Start()
	pool = Instance.new("Folder")
	pool.Name = "AvatarPool"
	pool.Parent = ReplicatedStorage
	task.spawn(function()
		for i = 1, CURATED do
			local desc = AvatarService.Look(i)
			local model = build(desc, "Local" .. i)
			desc:Destroy()
			if model then
				model.Parent = pool
			end
		end
	end)
	Players.PlayerAdded:Connect(function(p)
		task.spawn(addFriends, p)
	end)
	for _, p in Players:GetPlayers() do
		task.spawn(addFriends, p)
	end
	Players.PlayerRemoving:Connect(function(p)
		for _, m in pool:GetChildren() do
			if m:GetAttribute("ForUser") == p.UserId then
				m:Destroy()
			end
		end
	end)
end

return AvatarService
