-- Main (LocalScript) — StarterPlayerScripts/Main
-- Boots client controllers in dependency order.

local Controllers = script.Parent:WaitForChild("Controllers")

for _, name in {
	"VehicleInputController",
	"CameraController",
	"CockpitController",
	"GPSController",
	"HudController",
	"DashboardController",
	"RainController",
	"TrafficController",
	"SignalController",
	"SkytrainController",
	"AmbientController",
	"CarSoundController",
	"RadioController",
	"CarFxController",
	"PedestrianController",
	"SurgeBeamController",
	"TripController",
	"CarPickerController",
	"TutorialController",
	"DebugController",
	"ProfileController",
	"CoinController",
	"SettingsController",
	"LiveOpsController",
	"MenuController",
	"HomeController",
} do
	local ok, err = pcall(function()
		require(Controllers:WaitForChild(name)).Start()
	end)
	if not ok then
		warn("[Surge Rush] " .. name .. " failed to start: " .. tostring(err))
	end
end

print("[Surge Rush] client ready")
