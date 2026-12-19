--!nonstrict
-- TrafficController (ModuleScript) — StarterPlayerScripts/Controllers
-- AI traffic around this player's camera: Shared/Traffic decides where every car is, this
-- moves local bodies (Shared/BoxCar: converted models from TrafficConfig.Bodies) there. Local parts: other players see their
-- own traffic, the server sees none (so traffic never counts as a crash on a trip).
-- Fewer cars on phones (TrafficConfig.PhoneCount).

local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local TrafficConfig = require(ReplicatedStorage.Config.TrafficConfig)
local RoadGraph = require(ReplicatedStorage.Shared.RoadGraph)
local Traffic = require(ReplicatedStorage.Shared.Traffic)
local BoxCar = require(ReplicatedStorage.Shared.BoxCar)
local Signals = require(ReplicatedStorage.Shared.Signals)
local Remotes = require(ReplicatedStorage.Shared.Remotes)
local SettingsController = require(script.Parent.SettingsController)
local StuntConfig = require(ReplicatedStorage.Config.StuntConfig)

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
		local folder = Instance.new("Folder")
		folder.Name = "Traffic"
		folder.Parent = Workspace
		local sim, models, built = nil, {}, nil
		-- (Re)builds the traffic for the current "Graphics" setting ("Saver": about half the cars).
		local function build()
			local count = if PHONE then TrafficConfig.PhoneCount else TrafficConfig.Count
			if SettingsController.Saver() then
				count = math.ceil(count * TrafficConfig.SaverShare)
			end
			if count == built then
				return
			end
			built = count
			for _, m in models do
				m:Destroy()
			end
			sim = Traffic.Sim.new(graph, TrafficConfig, count, rng)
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
			models = {}
			for i, car in sim.Cars do
				local bodies = TrafficConfig.Bodies
				models[car] = BoxCar.Build("Traffic" .. i, TrafficConfig.Colors[1], false, bodies[(i - 1) % #bodies + 1])
				models[car].Parent = folder
			end
		end
		build()
		local function lights()
			local on = Workspace:GetAttribute("LightsOn") == true
			for _, m in models do
				BoxCar.SetLights(m, on)
			end
		end
		Workspace:GetAttributeChangedSignal("LightsOn"):Connect(lights)
		lights()
		SettingsController.Changed:Connect(function(key)
			if key == "Graphics" or key == "Loaded" then
				build()
				lights()
			end
		end)

		-- near misses: this player's car passing a traffic car closer than a lane (5.5-10 studs between
		-- centres, no contact) at speed. Claimed to StuntService, which checks the car's real speed.
		local passing: { [any]: { Min: number, Rel: number } } = {}
		local lastClaim = 0
		local function nearMisses()
			local hum = Players.LocalPlayer.Character and Players.LocalPlayer.Character:FindFirstChildOfClass("Humanoid")
			local seat = hum and hum.SeatPart
			local car = seat and seat.Name == "DriverSeat" and seat.Parent
			local body = car and car:IsA("Model") and car.PrimaryPart
			if not body then
				table.clear(passing)
				return
			end
			local v = body.AssemblyLinearVelocity
			local mine = Vector3.new(v.X, 0, v.Z)
			for c in models do
				if not c.Pos then
					passing[c] = nil
					continue
				end
				local d = Vector3.new(c.Pos.X - body.Position.X, 0, c.Pos.Z - body.Position.Z).Magnitude
				local st = passing[c]
				if d < 14 and math.abs(c.Pos.Y - body.Position.Y) < 8 then
					local rel = (mine - c.Dir * c.Speed).Magnitude
					passing[c] = { Min = math.min(st and st.Min or d, d), Rel = math.max(st and st.Rel or 0, rel) }
				elseif st then
					passing[c] = nil
					local now = os.clock()
					if st.Min > 5.5 and st.Min < 10 and st.Rel >= StuntConfig.NearMissSpeed and mine.Magnitude >= StuntConfig.NearMissSpeed and now - lastClaim > 2 then
						lastClaim = now
						Remotes.Get("StuntClaim"):FireServer("NearMiss")
					end
				end
			end
		end

		RunService.Heartbeat:Connect(function(dt)
			sim:Step(math.min(dt, 0.1), Workspace.CurrentCamera.CFrame.Position, obstacles())
			nearMisses()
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
