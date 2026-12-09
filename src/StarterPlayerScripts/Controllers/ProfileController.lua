--!nonstrict
-- ProfileController (ModuleScript) — StarterPlayerScripts/Controllers
-- Client copy of the player's profile (read-only mirror of DataService.Snapshot).
-- UI reads ProfileController.Profile and listens to ProfileController.Changed.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Remotes = require(ReplicatedStorage.Shared.Remotes)
local Signal = require(ReplicatedStorage.Shared.Signal)

local ProfileController = {}
ProfileController.Profile = nil
ProfileController.Changed = Signal.new()

function ProfileController.Start()
	Remotes.Get("ProfileUpdated").OnClientEvent:Connect(function(snapshot)
		ProfileController.Profile = snapshot
		ProfileController.Changed:Fire(snapshot)
	end)
	task.spawn(function()
		local ok, snap = pcall(function()
			return Remotes.Get("GetProfile"):InvokeServer()
		end)
		if ok and snap and not ProfileController.Profile then
			ProfileController.Profile = snap
			ProfileController.Changed:Fire(snap)
		end
	end)
end

return ProfileController
