--!nonstrict
-- TripController (ModuleScript) — StarterPlayerScripts/Controllers
-- Client side of the trip loop. Shows orders and the trip on the phone (UI/Phone), hands the
-- pickup / drop-off to the GPS (as owner "trip"), and sends intent only: accept, decline,
-- cancel. The server (TripService) decides everything else.
--   E / D-pad right: accept an order      Q / D-pad left: decline it
-- The short hints under the trip pill ("Slow down", "Picking up…") show only near the stop; they mirror the server's rules from
-- GameConfig.Trip; they are guidance only, the server measures for itself.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")
local UserInputService = game:GetService("UserInputService")
local ContextActionService = game:GetService("ContextActionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local GameConfig = require(ReplicatedStorage.Config.GameConfig)
local PoliceConfig = require(ReplicatedStorage.Config.PoliceConfig)
local Remotes = require(ReplicatedStorage.Shared.Remotes)
local MathUtil = require(ReplicatedStorage.Shared.MathUtil)
local Theme = require(script.Parent.Parent.UI.Theme)
local Phone = require(script.Parent.Parent.UI.Phone)
local GPSController = require(script.Parent.GPSController)
local VehicleInputController = require(script.Parent.VehicleInputController)
local SettingsController = require(script.Parent.SettingsController)

local TripController = {
	Phase = "Idle", -- "Idle" | "ToPickup" | "ToDropoff"
	Info = nil, -- the server's trip info for the current phase
	Offer = nil, -- the order on the phone, if any
}

local T = GameConfig.Trip
local SUMMARY_SECONDS = 6
local ACTION = "SR_TripOffer"

local player = Players.LocalPlayer

local function fmt(studs: number): string
	return MathUtil.FormatDistance(studs, SettingsController.Get("Units"))
end
local phone
local summaryUntil = 0
local respondedTo = nil -- order id we already answered (ignore repeat key presses)

local function serverNow(): number
	return Workspace:GetServerTimeNow()
end

local function keyHints()
	local last = UserInputService:GetLastInputType()
	if last == Enum.UserInputType.Touch then
		return nil
	end
	if string.find(last.Name, "Gamepad") then
		return { Accept = "▶", Decline = "◀" }
	end
	return { Accept = "E", Decline = "Q" }
end

local function unbindOffer()
	ContextActionService:UnbindAction(ACTION)
end

local function respond(accept: boolean)
	local offer = TripController.Offer
	if not offer or respondedTo == offer.Id then
		return
	end
	respondedTo = offer.Id
	phone:SetPending()
	unbindOffer()
	Remotes.Get("RespondToOrder"):FireServer(offer.Id, accept)
end

local function bindOffer()
	ContextActionService:BindActionAtPriority(ACTION, function(_, state, input)
		if state ~= Enum.UserInputState.Begin then
			return Enum.ContextActionResult.Pass
		end
		local k = input.KeyCode
		if k == Enum.KeyCode.E or k == Enum.KeyCode.DPadRight then
			respond(true)
		elseif k == Enum.KeyCode.Q or k == Enum.KeyCode.DPadLeft then
			respond(false)
		end
		return Enum.ContextActionResult.Sink
	end, false, Enum.ContextActionPriority.High.Value + 20, Enum.KeyCode.E, Enum.KeyCode.Q, Enum.KeyCode.DPadRight, Enum.KeyCode.DPadLeft)
end

local function hideUnlessSummary()
	if os.clock() >= summaryUntil then
		phone:Hide()
	end
end

-- ── Server messages ──────────────────────────────────────────────────────────
local function onOffer(offer)
	if TripController.Phase ~= "Idle" then
		return
	end
	TripController.Offer = offer
	respondedTo = nil
	summaryUntil = 0 -- a new order replaces the last summary
	phone:ShowOffer(offer, keyHints(), function()
		respond(true)
	end, function()
		respond(false)
	end)
	bindOffer()
end

local function onExpired(orderId)
	local offer = TripController.Offer
	if offer and offer.Id == orderId then
		TripController.Offer = nil
		unbindOffer()
		if TripController.Phase == "Idle" then
			hideUnlessSummary()
		end
	end
end

local function cancel()
	Remotes.Get("CancelTrip"):FireServer()
end

local function onState(state: string, info)
	if state == "Crash" then
		if TripController.Info then
			TripController.Info.Crashes = info.Crashes
		end
		phone:Flash()
		return
	end
	if state == "ToPickup" or state == "ToDropoff" then
		TripController.Offer = nil
		unbindOffer()
		summaryUntil = 0
		TripController.Phase = state
		TripController.Info = info
		if state == "ToPickup" then
			GPSController.SetDestination(info.Target, "Pickup · " .. info.Name, "trip")
		else
			GPSController.SetDestination(info.Target, "Drop-off · " .. info.District, "trip")
		end
		phone:ShowTrip(info, state, cancel)
		return
	end
	-- "Idle": the trip ended (completed, cancelled or lost). TripCompleted follows a completion.
	TripController.Phase = "Idle"
	TripController.Info = nil
	GPSController.Clear("trip")
	if not TripController.Offer then
		hideUnlessSummary()
	end
end

local function onCompleted(summary)
	GPSController.Clear("trip")
	if TripController.Offer then
		return -- a new order is already on the phone; it matters more than the receipt
	end
	phone:ShowSummary(summary)
	summaryUntil = os.clock() + SUMMARY_SECONDS
	task.delay(SUMMARY_SECONDS, function()
		if phone.Mode == "Summary" and os.clock() >= summaryUntil then
			phone:Hide()
		end
	end)
end

-- ── Live numbers on the phone ────────────────────────────────────────────────
local function distanceTo(target: Vector3, pos: Vector3): number
	local st = GPSController.State
	if st.Active and st.Owner == "trip" and st.Destination == target and #st.Points >= 2 then
		return st.Remaining
	end
	return MathUtil.FlatDistance(pos, target)
end

local function stopHint(pos: Vector3, speed: number, target: Vector3, radius: number, maxSpeed: number, inZone: string, slow: string, away: string): string
	if not VehicleInputController.Car then
		return "Get in your car"
	end
	if MathUtil.FlatDistance(pos, target) <= radius then
		return if speed > maxSpeed then slow else inZone
	end
	return away
end

-- During a getaway chase (player attributes Heat / PoliceSeen from PoliceService): the heat as
-- filled dots, or the countdown to losing them while no police car can see you.
local unseenSince = nil
local function heatHint(): string?
	local heat = player:GetAttribute("Heat") or 0
	if heat <= 0 then
		unseenSince = nil
		return nil
	end
	if player:GetAttribute("PoliceSeen") ~= false then
		unseenSince = nil
		return "Lose the police " .. string.rep("●", heat) .. string.rep("○", #PoliceConfig.Heat - heat)
	end
	unseenSince = unseenSince or os.clock()
	return `Out of sight {math.max(1, math.ceil(PoliceConfig.LoseSightSeconds - (os.clock() - unseenSince)))}`
end

local function live()
	local pos, speed = GPSController.GetPosition()
	local now = serverNow()
	local offer = TripController.Offer
	if offer and phone.Mode == "Offer" then
		local left = math.max(0, offer.ExpiresAt - now)
		phone:Live({
			Timer = string.format("%ds", math.ceil(left)),
			TimerColor = if left < 5 then Theme.Red else Theme.Sub,
			Bar = left / offer.Seconds,
			Pickup = if pos then fmt(MathUtil.FlatDistance(pos, offer.Pickup)) else "",
		})
		return
	end
	local info = TripController.Info
	if not info or not pos then
		return
	end
	if TripController.Phase == "ToPickup" then
		local wait = info.Deadline - now
		phone:Live({
			Timer = Phone.Clock(wait),
			TimerColor = if wait < 15 then Theme.Red else Theme.Sub,
			Distance = fmt(distanceTo(info.Target, pos)),
			Hint = stopHint(pos, speed, info.Target, T.PickupRadius, T.PickupMaxSpeed,
				"Picking up…", "Slow down to pick up", ""),
		})
	elseif TripController.Phase == "ToDropoff" then
		local left = info.OnTimeSeconds - (now - info.StartedAt)
		phone:Live({
			Timer = if left >= 0 then Phone.Clock(left) else "Late " .. Phone.Clock(-left),
			TimerColor = if left < 10 then Theme.Red else Theme.Sub,
			Distance = fmt(distanceTo(info.Target, pos)),
			Hint = heatHint() or stopHint(pos, speed, info.Target, T.DropoffRadius, T.DropoffMaxSpeed,
				"Dropping off…", "Slow down to drop off", ""),
			Bumps = info.Crashes or 0,
		})
	end
end

function TripController.Start()
	local gui = Instance.new("ScreenGui")
	gui.Name = "SurgeTrip"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.DisplayOrder = 15 -- above the menu (10): a new order is never hidden
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.Parent = player:WaitForChild("PlayerGui")
	phone = Phone.new(gui)

	Remotes.Get("OrderOffered").OnClientEvent:Connect(onOffer)
	Remotes.Get("OrderExpired").OnClientEvent:Connect(onExpired)
	Remotes.Get("TripStateChanged").OnClientEvent:Connect(onState)
	Remotes.Get("TripCompleted").OnClientEvent:Connect(onCompleted)

	local acc = 0
	RunService.Heartbeat:Connect(function(dt)
		acc += dt
		if acc >= 0.1 then
			acc = 0
			live()
		end
	end)
end

return TripController
