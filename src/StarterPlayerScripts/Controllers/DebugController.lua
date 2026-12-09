--!nonstrict
-- DebugController (ModuleScript) — StarterPlayerScripts/Controllers
-- Test keys:
--   G: GPS route to a random far destination (only when no trip route is active)
--   L: cycle lighting preset (Studio only; server ignores it in live games)
--   1-6: career and trip test helpers (Studio only, see ServerScriptService/Services/DebugService)

local ContextActionService = game:GetService("ContextActionService")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Remotes = require(ReplicatedStorage.Shared.Remotes)
local GPSController = require(script.Parent.GPSController)

local DebugController = {}

local PRESETS = { "Day", "GoldenHour", "Evening", "Night", "Rain" }

function DebugController.Start()
	ContextActionService:BindAction("SR_TestRoute", function(_, state)
		if state == Enum.UserInputState.Begin then
			GPSController.SetRandomTestDestination()
		end
		return Enum.ContextActionResult.Pass
	end, false, Enum.KeyCode.G)

	-- A test route clears itself 3 s after arrival. Trip routes are TripController's business.
	GPSController.Arrived:Connect(function(_, owner)
		if owner ~= "test" then
			return
		end
		task.delay(3, function()
			if GPSController.State.Arrived then
				GPSController.Clear("test")
			end
		end)
	end)

	if RunService:IsStudio() then
		local index = 1
		ContextActionService:BindAction("SR_CyclePreset", function(_, state)
			if state == Enum.UserInputState.Begin then
				index = index % #PRESETS + 1
				Remotes.Get("DebugSetPreset"):FireServer(PRESETS[index])
				print("[Debug] lighting preset:", PRESETS[index])
			end
			return Enum.ContextActionResult.Pass
		end, false, Enum.KeyCode.L)

		local CHEATS = {
			[Enum.KeyCode.One] = "Trip",
			[Enum.KeyCode.Two] = "Cash",
			[Enum.KeyCode.Three] = "Exp",
			[Enum.KeyCode.Four] = "Trial",
			[Enum.KeyCode.Five] = "Escape",
			[Enum.KeyCode.Six] = "Getaway",
		}
		local keys = {}
		for key in CHEATS do
			table.insert(keys, key)
		end
		ContextActionService:BindAction("SR_TestCheats", function(_, state, input)
			if state == Enum.UserInputState.Begin and CHEATS[input.KeyCode] then
				Remotes.Get("DebugCheat"):FireServer(CHEATS[input.KeyCode])
			end
			return Enum.ContextActionResult.Pass
		end, false, table.unpack(keys))
	end
end

return DebugController
