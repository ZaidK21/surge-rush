--!nonstrict
-- DebugService (ModuleScript) — ServerScriptService/Services
-- STUDIO ONLY test helpers for the career/shop systems and the trip loop.
-- In a live server Start() returns at once and the remote has no listener, so nothing here can run.
--   "Trip"   a fake 5-star, on-time trip in your equipped car (goes through GameEvents.TripCompleted,
--            exactly like a real trip will: cash, EXP, quests, trial, mastery, pass XP, leaderboards)
--   "Cash"   +$50,000
--   "Exp"    fill the current rank bar
--   "Trial"  mark the current promotion trial as passed (then rank up if the bar is full)
--   "Escape" a fake police escape (getaway quests and trials)
--   "Getaway" the next phone order is a Getaway job (criminal orders are off until police exist)

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Remotes = require(ReplicatedStorage.Shared.Remotes)
local RankConfig = require(ReplicatedStorage.Config.RankConfig)
local DataService = require(script.Parent.DataService)
local GameEvents = require(script.Parent.GameEvents)
local ProgressService = require(script.Parent.ProgressService)
local LiveOpsService = require(script.Parent.LiveOpsService)
local TripService = require(script.Parent.TripService)

local DebugService = {}

local function fakeTrip(player: Player, profile)
	local surge = ReplicatedStorage.LiveOps:GetAttribute("SurgeDistrict")
	local inSurge = surge ~= "" and LiveOpsService.SurgeActive(surge)
	GameEvents.TripCompleted:Fire(player, {
		VehicleId = profile.Equipped, PassengerId = "standard", Stars = 5, OnTime = true, EtaFraction = 0.7,
		Km = 1.5, Crashes = 0, Fare = 250, Tip = 40, BaseExp = 60,
		StartDistrict = if inSurge then surge else "downtown", EndDistrict = "old_town",
		Surge = inSurge, Criminal = false,
	})
end

local ACTIONS = {
	Trip = fakeTrip,
	Cash = function(_player, profile)
		profile.Cash += 50000
	end,
	Exp = function(player, profile)
		local r = RankConfig.Ranks[profile.Rank]
		local need = if r and r.ExpToNext > 0 then r.ExpToNext - profile.Exp else 27000
		ProgressService.AddExp(player, math.max(1, need))
	end,
	Trial = function(player, profile)
		profile.TrialPassed = true
		ProgressService.AddExp(player, 0)
	end,
	Escape = function(player)
		GameEvents.CriminalEscaped:Fire(player)
	end,
	Getaway = function(player)
		if not TripService.ForceNextOffer(player, "bank_robber") then
			Remotes.Get("Notify"):FireClient(player, "Error", "[Test] Finish or cancel your trip first")
		end
	end,
}

function DebugService.Start()
	if not RunService:IsStudio() then
		return
	end
	Remotes.Get("DebugCheat").OnServerEvent:Connect(function(player, action)
		local fn = type(action) == "string" and ACTIONS[action]
		local profile = DataService.Get(player)
		if fn and profile then
			fn(player, profile)
			DataService.Changed(player)
			Remotes.Get("Notify"):FireClient(player, "Purchase", "[Test] " .. action)
		end
	end)
	print("[Surge Rush] Studio test keys: 1 trip, 2 +$50k, 3 fill rank bar, 4 pass trial, 5 police escape, 6 getaway order")
end

return DebugService
