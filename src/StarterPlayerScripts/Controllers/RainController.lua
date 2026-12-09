--!nonstrict
-- RainController (ModuleScript) — StarterPlayerScripts/Controllers
-- Draws rain around the camera while Workspace attribute "Rain" is true (set by the server's
-- LightingService). The emitter is local to this client and runs ahead of the camera, so a
-- fast car does not drive out of its own rain.

local Workspace = game:GetService("Workspace")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local LightingConfig = require(ReplicatedStorage.Config.LightingConfig)

local RainController = {}

local FALL_SPEED = 90 -- studs/s
local LIFETIME = 0.55 -- s; drops start 40 studs up and are gone about at ground level
local PHONE = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled

function RainController.Start()
	local cfg = LightingConfig.Rain
	local box = Instance.new("Part")
	box.Name = "RainEmitter"
	box.Anchored, box.CanCollide, box.CanQuery, box.CanTouch, box.CastShadow = true, false, false, false, false
	box.Transparency = 1
	box.Size = Vector3.new(110, 1, 110)

	local drops = Instance.new("ParticleEmitter")
	drops.Texture = "rbxasset://textures/particles/smoke_main.dds"
	drops.EmissionDirection = Enum.NormalId.Bottom
	drops.Orientation = Enum.ParticleOrientation.VelocityParallel
	drops.Speed = NumberRange.new(FALL_SPEED)
	drops.Lifetime = NumberRange.new(LIFETIME)
	drops.Size = NumberSequence.new(0.09)
	drops.Squash = NumberSequence.new(4) -- stretches each drop into a streak
	drops.Transparency = NumberSequence.new(0.55)
	drops.Color = ColorSequence.new(Color3.fromRGB(205, 214, 228))
	drops.LightInfluence = 1
	drops.Rate = cfg.DropsPerSecond * (if PHONE then cfg.PhoneScale else 1)
	drops.Enabled = false
	drops.Parent = box
	box.Parent = Workspace.CurrentCamera

	local lastPos, vel = nil, Vector3.zero
	local stepConn
	local function update()
		local on = Workspace:GetAttribute("Rain") == true
		drops.Enabled = on
		if on and not stepConn then
			stepConn = RunService.RenderStepped:Connect(function(dt)
				local cam = Workspace.CurrentCamera
				if box.Parent ~= cam then
					box.Parent = cam
				end
				local pos = cam.CFrame.Position
				if lastPos and dt > 0 then
					vel = vel:Lerp((pos - lastPos) / dt, math.min(1, dt * 5)) -- smoothed: no jitter on frame spikes
				end
				lastPos = pos
				-- lead by half a drop's life so the rain is where the camera will be
				local lead = Vector3.new(vel.X, 0, vel.Z) * LIFETIME * 0.5
				box.CFrame = CFrame.new(pos + lead + Vector3.new(0, FALL_SPEED * LIFETIME * 0.8, 0))
			end)
		elseif not on and stepConn then
			stepConn:Disconnect()
			stepConn, lastPos = nil, nil
		end
	end
	Workspace:GetAttributeChangedSignal("Rain"):Connect(update)
	update()
end

return RainController
