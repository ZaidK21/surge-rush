--!nonstrict
-- TrafficController (ModuleScript) — StarterPlayerScripts/Controllers
-- AI traffic around this player's camera: Shared/Traffic decides where every car is, this
-- moves local bodies (Shared/BoxCar: converted models from TrafficConfig.Bodies) there. Local parts: other players see their
-- own traffic, the server sees none (so traffic never counts as a crash on a trip).
-- Fewer cars on phones (TrafficConfig.PhoneCount).

local Workspace = game:GetService("Workspace")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local TrafficConfig = require(ReplicatedStorage.Config.TrafficConfig)
local RoadGraph = require(ReplicatedStorage.Shared.RoadGraph)
local Traffic = require(ReplicatedStorage.Shared.Traffic)
local BoxCar = require(ReplicatedStorage.Shared.BoxCar)
local Signals = require(ReplicatedStorage.Shared.Signals)

local TrafficController = {}

local PHONE = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled

-- Positions of the cars traffic must stop behind: every player's car and the police.
local function obstacles(): { Vector3 }
	local out = {}
	for _, name in { "Vehicles", "Police" } do
		local folder = Workspace:FindFirstChild(name)
		if folder then
			for _, m in folder:GetChildren() do
				local p = m:IsA("Model") and m.PrimaryPart
				if p then
					table.insert(out, p.Position)
				end
			end
		end
	end
	return out
end

function TrafficController.Start()
	task.spawn(function()
		local graph
		repeat
			graph = RoadGraph.Wait()
		until graph
		local rng = Random.new()
		local sim = Traffic.Sim.new(graph, TrafficConfig, if PHONE then TrafficConfig.PhoneCount else TrafficConfig.Count, rng)
		-- traffic lights at the grid's junctions (Shared/Signals), on the server's clock like the lamps
		sim.Signals = {}
		for _, n in graph.NodeList do
			if Signals.IsSignalNode(n.Id) and sim.Junction[n] then
				sim.Signals[n] = true
			end
		end
		sim.Clock = function()
			return Workspace:GetServerTimeNow()
		end

		local folder = Instance.new("Folder")
		folder.Name = "Traffic"
		folder.Parent = Workspace
		local models = {}
		for i, car in sim.Cars do
			local bodies = TrafficConfig.Bodies
			models[car] = BoxCar.Build("Traffic" .. i, TrafficConfig.Colors[1], false, bodies[(i - 1) % #bodies + 1])
			models[car].Parent = folder
		end
		local function lights()
			local on = Workspace:GetAttribute("LightsOn") == true
			for _, m in models do
				BoxCar.SetLights(m, on)
			end
		end
		Workspace:GetAttributeChangedSignal("LightsOn"):Connect(lights)
		lights()

		RunService.Heartbeat:Connect(function(dt)
			sim:Step(math.min(dt, 0.1), Workspace.CurrentCamera.CFrame.Position, obstacles())
			for car, m in models do
				if car.Pos then
					if car.Respawned then
						car.Respawned = false
						BoxCar.Paint(m, TrafficConfig.Colors[rng:NextInteger(1, #TrafficConfig.Colors)])
					end
					m:PivotTo(CFrame.lookAt(car.Pos, car.Pos + car.Dir))
				end
			end
		end)
	end)
end

return TrafficController
