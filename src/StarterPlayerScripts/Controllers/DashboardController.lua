--!nonstrict
-- DashboardController (ModuleScript) — StarterPlayerScripts/Controllers
-- Shows GPS directions on the car's DashScreen while you drive (both camera modes).

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local MathUtil = require(ReplicatedStorage.Shared.MathUtil)
local DashboardScreen = require(script.Parent.Parent.UI.DashboardScreen)
local VehicleInputController = require(script.Parent.VehicleInputController)
local GPSController = require(script.Parent.GPSController)
local SettingsController = require(script.Parent.SettingsController)

local DashboardController = {}

local player = Players.LocalPlayer
local screen

function DashboardController.Start()
	VehicleInputController.CarChanged:Connect(function(car)
		if screen then
			screen:Destroy()
			screen = nil
		end
		-- vintage cars have no dashboard screen: the phone is the navigation
		local part = car and (car:FindFirstChild("DashScreen", true) or car:FindFirstChild("PhoneScreen", true))
		if part then
			screen = DashboardScreen.new(player:WaitForChild("PlayerGui"), part)
		end
	end)
	local function fmt(studs: number): string
		return MathUtil.FormatDistance(studs, SettingsController.Get("Units"))
	end
	local acc = 0
	RunService.Heartbeat:Connect(function(dt)
		acc += dt
		if screen and acc >= 0.1 then
			acc = 0
			screen:Update(GPSController.State, fmt, MathUtil.FormatEta)
		end
	end)
end

return DashboardController
