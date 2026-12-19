-- Main (Script) — ServerScriptService/Main
-- Boots server services in dependency order.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

require(ReplicatedStorage.Shared.Remotes) -- creates all RemoteEvents before clients look for them

local Services = script.Parent:WaitForChild("Services")

require(Services.ModelLibrary).Start() -- converted cars and city models (Config/ModelAssets), before the map
local MapBuilder = require(Services.MapBuilder)
MapBuilder.Build()

require(Services.LightingService).Start()
require(Services.AvatarService).Start() -- avatar pool for pedestrians and passengers (builds in the background)
-- Order matters: services register grant handlers / listeners before players load.
require(Services.MonetizationService).Start()
require(Services.DriverPassService).Start()
require(Services.LiveOpsService).Start()
require(Services.ProgressService).Start()
require(Services.ShopService).Start()
require(Services.DataService).Start() -- last: starts loading players
require(Services.VehicleService).Start()
require(Services.ShowroomService).Start() -- 3D car previews for the Dealership / Garage
require(Services.TripService).Start() -- after VehicleService (reads the player's car)
require(Services.PoliceService).Start() -- after TripService (chases getaway jobs, calls TripService.Bust)
require(Services.StuntService).Start() -- after the map (reads its Surge coins) and VehicleService
require(Services.DebugService).Start() -- does nothing outside Studio

if game:GetService("RunService"):IsStudio() then
	local tests = script.Parent:FindFirstChild("Tests")
	if tests then
		require(tests.RunAll)()
	end
end

print("[Surge Rush] server ready")
