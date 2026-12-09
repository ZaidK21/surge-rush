--!nonstrict
-- CockpitController (ModuleScript) — StarterPlayerScripts/Controllers
-- Puts the player's own avatar hands on the steering wheel (R15 IKControl).
-- The wheel itself is rotated by ArcadeChassis; the hands follow its Grip attachments.
-- (Client-local in Phase 1: other players see the normal seated pose.)

local Players = game:GetService("Players")

local VehicleInputController = require(script.Parent.VehicleInputController)

local CockpitController = {}

local player = Players.LocalPlayer
local iks = {}

local function clear()
	for _, ik in iks do
		ik:Destroy()
	end
	table.clear(iks)
end

local function setup(car: Model)
	clear()
	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	if not hum or hum.RigType ~= Enum.HumanoidRigType.R15 then
		return
	end
	local wheel = car:FindFirstChild("SteeringWheel", true)
	if not wheel then
		return
	end
	for side, gripName in { Left = "GripL", Right = "GripR" } do
		local target = wheel:FindFirstChild(gripName)
		local root = char:FindFirstChild(side .. "UpperArm")
		local hand = char:FindFirstChild(side .. "Hand")
		if target and root and hand then
			local ik = Instance.new("IKControl")
			ik.Name = "SR_Hand_" .. side
			ik.Type = Enum.IKControlType.Position
			ik.ChainRoot = root
			ik.EndEffector = hand
			ik.Target = target
			ik.Weight = 1
			ik.Parent = hum
			table.insert(iks, ik)
		end
	end
end

function CockpitController.Start()
	VehicleInputController.CarChanged:Connect(function(car)
		if car then
			task.delay(0.3, function()
				if VehicleInputController.Car == car then
					setup(car)
				end
			end)
		else
			clear()
		end
	end)
end

return CockpitController
