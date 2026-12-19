--!nonstrict
-- GameEvents (ModuleScript) — ServerScriptService/Services/GameEvents
-- Server-only event bus. Gameplay services FIRE facts; progression services LISTEN.
-- This keeps TripService ignorant of ranks, passes, quests and leaderboards.
--
-- TripCompleted(player, summary) — summary fields:
--   VehicleId: string, PassengerId: string, Stars: number (1-5), OnTime: boolean,
--   EtaFraction: number (time taken / ETA), Km: number, Crashes: number,
--   Fare: number (already multiplied, before tip), Tip: number, BaseExp: number,
--   StartDistrict: string, EndDistrict: string, Surge: boolean, Criminal: boolean,
--   Rated: boolean (false = the rider doesn't rate: no rating history, streak or 5-star credit)
--   Bonus: number (cash paid on top: the first-trip welcome bonus, else 0)
-- TripCancelled(player, { PassengerId: string, Stars: number?, Criminal: boolean })
--   a ride cancelled AFTER pickup (by the driver, or the riders gave up). Stars = the rating
--   the rider leaves (nil = this rider does not rate). No pay, no EXP.
-- CriminalEscaped(player)
-- Busted(player) — caught on a getaway: the job ends with no fare (no other penalty)
-- PursuitStarted(player, dropoff: Vector3) — a getaway crew boarded: PoliceService starts the chase
-- Stunt(player, kind: string) — the server saw a stunt (paid or not: the bonus cooldown does not apply)

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Signal = require(ReplicatedStorage.Shared.Signal)

return {
	TripCompleted = Signal.new(),
	TripCancelled = Signal.new(),
	CriminalEscaped = Signal.new(),
	Busted = Signal.new(),
	PursuitStarted = Signal.new(),
	Stunt = Signal.new(),
}
