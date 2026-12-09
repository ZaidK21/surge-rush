--!strict
-- Objectives (ModuleScript) — ReplicatedStorage/Shared/Objectives
-- One place that turns a game fact into progress for quests, promotion trials and
-- event quests (they all use the same objective strings, see QuestConfig).
-- Pure: given the old progress and a fact, returns the new progress.

local Config = script.Parent.Parent:WaitForChild("Config")
local PassengerConfig = require(Config.PassengerConfig)
local VehicleConfig = require(Config.VehicleConfig)

local Objectives = {}


local function passengerOk(filter: any, s: any): boolean
	if filter and filter.PassengerId and s.PassengerId ~= filter.PassengerId then
		return false
	end
	if filter and filter.OnTime and not s.OnTime then
		return false
	end
	return true
end

-- fact = { Kind = "Trip", Summary = <GameEvents summary> } | { Kind = "Escape" }
-- record = the stored progress table { Progress = n, Seen = {...}? }
-- Returns the new progress number.
function Objectives.Apply(objective: string, filter: any, record: any, fact: any): number
	local p = record.Progress or 0
	local consecutive = filter and filter.Consecutive

	if fact.Kind == "Escape" then
		return if objective == "CriminalEscapes" then p + 1 else p
	end
	local s = fact.Summary
	if objective == "CompleteTrips" then
		return p + 1
	elseif objective == "FiveStarTrips" then
		if s.Rated == false then
			return p -- an unrated ride neither counts nor breaks a streak
		end
		if s.Stars >= 5 and passengerOk(filter, s) then
			return p + 1
		end
		return if consecutive then 0 else p
	elseif objective == "OnTimeStreak" then
		return if s.OnTime then p + 1 else 0
	elseif objective == "EarnCash" then
		return p + s.Fare + s.Tip
	elseif objective == "TipsEarned" then
		return p + s.Tip
	elseif objective == "DriveDistanceKm" then
		return p + s.Km
	elseif objective == "SpecialPassengers" then
		local t = PassengerConfig.Get(s.PassengerId)
		local special = t ~= nil and t.Category == "Special"
		return if special and passengerOk(filter, s) then p + 1 else p
	elseif objective == "NoCrashTrips" then
		if s.Crashes == 0 then
			return p + 1
		end
		return if consecutive then 0 else p
	elseif objective == "FastTrips" then
		local maxFrac = filter and filter.MaxEtaFraction or 0.75
		return if s.EtaFraction <= maxFrac then p + 1 else p
	elseif objective == "SurgeTrips" then
		return if s.Surge then p + 1 else p
	elseif objective == "ClassTrips" then
		local v = VehicleConfig.Get(s.VehicleId)
		return if v and filter and v.Class == filter.Class then p + 1 else p
	elseif objective == "DistinctCarsDriven" then
		record.Seen = record.Seen or {}
		record.Seen[s.VehicleId] = true
		local n = 0
		for _ in record.Seen do
			n += 1
		end
		return n
	end
	return p
end

return Objectives
