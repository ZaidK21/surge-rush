--!strict
-- SurgeBeamController (ModuleScript) — StarterPlayerScripts/Controllers
-- A tall amber light beam over the district with a surge (ReplicatedStorage.LiveOps:
-- SurgeDistrict, SurgeCenter, SurgeStartsAt, SurgeEndsAt), so players find it on the skyline
-- without looking at the HUD. Faint while the surge is coming, bright while it is on. Local only.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local SurgeBeamController = {}

local HEIGHT, WIDTH = 700, 14
local AMBER = Color3.fromHex("F2A33A")

function SurgeBeamController.Start()
	local state = ReplicatedStorage:WaitForChild("LiveOps")
	local beam = Instance.new("Part")
	beam.Name = "SurgeBeam"
	beam.Shape = Enum.PartType.Cylinder
	beam.Size = Vector3.new(HEIGHT, WIDTH, WIDTH)
	beam.Material = Enum.Material.Neon
	beam.Color = AMBER
	beam.Anchored = true
	beam.CanCollide = false
	beam.CanQuery = false
	beam.CanTouch = false
	beam.CastShadow = false
	beam.Transparency = 1
	beam.Parent = Workspace
	RunService.Heartbeat:Connect(function()
		local now = Workspace:GetServerTimeNow()
		local d = state:GetAttribute("SurgeDistrict")
		local centre = state:GetAttribute("SurgeCenter")
		local starts, ends = state:GetAttribute("SurgeStartsAt") or 0, state:GetAttribute("SurgeEndsAt") or 0
		if typeof(centre) ~= "Vector3" or not d or d == "" or now >= ends then
			beam.Transparency = 1
			return
		end
		beam.CFrame = CFrame.new(centre + Vector3.new(0, HEIGHT / 2, 0)) * CFrame.Angles(0, 0, math.pi / 2)
		local base = if now < starts then 0.82 else 0.55
		beam.Transparency = base + 0.06 * math.sin(now * 2.5)
	end)
end

return SurgeBeamController
