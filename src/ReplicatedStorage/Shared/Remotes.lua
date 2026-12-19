--!strict
-- Remotes (ModuleScript) — ReplicatedStorage/Shared/Remotes
-- Single source of truth for networking. The server creates these instances at boot;
-- clients WaitForChild them. Clients only ever send *intent*; the server validates
-- position, speed, timing and state before anything changes.

local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local DEFINITIONS = {
	-- Client -> Server (intent only)
	RespondToOrder = "RemoteEvent", -- (orderId: string, accept: boolean)
	CancelTrip = "RemoteEvent", -- () — before pickup: free; after pickup: the rider rates 1 star
	SpawnVehicle = "RemoteEvent", -- (vehicleId: string, where: "Hub"?)
	ClaimQuest = "RemoteEvent", -- (questId: string)
	StartPromotionTrial = "RemoteEvent", -- ()
	BuyVehicle = "RemoteEvent", -- (vehicleId) — dealership, server prices it
	EquipVehicle = "RemoteEvent", -- (vehicleId) — choose the car to drive
	TuneVehicle = "RemoteEvent", -- (vehicleId: string, category: string) — server prices it
	BuyCosmetic = "RemoteEvent", -- (cosmeticId) — Paint Shop, cash items only
	EquipCosmetic = "RemoteEvent", -- (vehicleId, kind, cosmeticId | "")
	SetTitle = "RemoteEvent", -- (cosmeticId | "")
	SetPlate = "RemoteEvent", -- (vehicleId, text) — filtered server-side
	ClaimPassTier = "RemoteEvent", -- ("Free" | "Premium", tier)
	ClaimStreak = "RemoteEvent", -- ()
	BuyEventCar = "RemoteEvent", -- () — with event tokens
	PromptProduct = "RemoteEvent", -- (productKey) — server prompts the Robux purchase
	PromptPass = "RemoteEvent", -- (passKey)
	SaveSettings = "RemoteEvent", -- (settings) — Shared/SettingsSchema.Sanitize runs on the server
	DebugSetPreset = "RemoteEvent", -- (presetName: string) — honoured in Studio only
	DebugCheat = "RemoteEvent", -- (action) — Studio only test helpers (DebugService)
	StuntClaim = "RemoteEvent", -- ("NearMiss") — the client saw one with its own traffic; StuntService checks the car

	-- Server -> Client
	OrderOffered = "RemoteEvent", -- (offer) — see TripService.makeOffer
	OrderExpired = "RemoteEvent", -- (orderId)
	TripStateChanged = "RemoteEvent", -- (state: "ToPickup" | "ToDropoff" | "Crash" | "Idle", info)
	TripCompleted = "RemoteEvent", -- (summary: Stars, Fare, Tip, Exp, OnTime, Km, Crashes, Surge, ...)
	ProfileUpdated = "RemoteEvent", -- (snapshot) — DataService.Snapshot
	QuestsUpdated = "RemoteEvent",
	TrialUpdated = "RemoteEvent", -- (trialTitle, progress, target)
	TierReached = "RemoteEvent", -- (rankId, tier, cashReward)
	Notify = "RemoteEvent", -- (kind, text) — toasts: Purchase, Error, RankUp, Mastery, PassTier, Streak, Event, Leaderboard, Trial, Stunt, Coin
	StreakOffered = "RemoteEvent", -- (dayIndex, rewardTable)

	-- Request/response
	GetProfile = "RemoteFunction",
	GetLeaderboards = "RemoteFunction",
}

local folderName = "Remotes"
local Remotes = {}

local folder: Folder
if RunService:IsServer() then
	folder = ReplicatedStorage:FindFirstChild(folderName) :: Folder
	if not folder then
		folder = Instance.new("Folder")
		folder.Name = folderName
		folder.Parent = ReplicatedStorage
	end
	for name, className in DEFINITIONS do
		if not folder:FindFirstChild(name) then
			local r = Instance.new(className)
			r.Name = name
			r.Parent = folder
		end
	end
else
	folder = ReplicatedStorage:WaitForChild(folderName) :: Folder
end

function Remotes.Get(name: string): Instance
	assert(DEFINITIONS[name], "Unknown remote: " .. name)
	return folder:WaitForChild(name)
end

return Remotes
