--!nonstrict
-- RadioController (ModuleScript) — StarterPlayerScripts/Controllers
-- The Car Radio pass: while you drive your own car, one of RadioConfig.Stations plays (2D).
-- N, right-stick click or the pad's FM button steps Station 1 -> 2 -> 3 -> off -> 1. Ownership is the
-- Pass_CarRadio attribute MonetizationService sets (a pass bought mid-drive works at once).
-- A station starts at server time mod its length, so everyone hears the same song, like radio.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SoundService = game:GetService("SoundService")
local Workspace = game:GetService("Workspace")

local C = require(ReplicatedStorage.Config.RadioConfig)
local SettingsController = require(script.Parent.SettingsController)
local VehicleInputController = require(script.Parent.VehicleInputController)
local LiveOpsController = require(script.Parent.LiveOpsController)

local RadioController = {}

local player = Players.LocalPlayer
local station = 1 -- 0 = off; this session only
local sound: Sound? = nil

local function owns(): boolean
	return player:GetAttribute("Pass_CarRadio") == true
end

local function stop()
	if sound then
		sound:Destroy()
		sound = nil
	end
end

local function play()
	stop()
	local def = C.Stations[station]
	if not (def and owns() and VehicleInputController.Car) then
		return
	end
	local s = Instance.new("Sound")
	s.Name = "SR_Radio"
	s.SoundId = def.Id
	s.Looped = true
	s.Volume = C.Volume * SettingsController.RadioVolume()
	s.Parent = SoundService
	sound = s
	task.spawn(function()
		if not s.IsLoaded then
			s.Loaded:Wait()
		end
		if sound == s and s.TimeLength > 0 then
			s.TimePosition = Workspace:GetServerTimeNow() % s.TimeLength
			s:Play()
		end
	end)
end

function RadioController.Start()
	VehicleInputController.CarChanged:Connect(function(car)
		if car then
			play()
		else
			stop()
		end
	end)
	VehicleInputController.NextStation:Connect(function()
		if not owns() then
			LiveOpsController.Toast("Error", "Get the Car Radio pass in the Store")
			return
		end
		station = (station + 1) % (#C.Stations + 1)
		play()
		LiveOpsController.Toast("Radio", if station == 0 then "Off" else C.Stations[station].Name)
	end)
	player:GetAttributeChangedSignal("Pass_CarRadio"):Connect(play)
	SettingsController.Changed:Connect(function(key)
		if sound and (key == "Radio" or key == "Loaded") then
			sound.Volume = C.Volume * SettingsController.RadioVolume()
		end
	end)
end

return RadioController
