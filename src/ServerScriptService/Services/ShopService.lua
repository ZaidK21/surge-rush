--!nonstrict
-- ShopService (ModuleScript) — ServerScriptService/Services/ShopService
-- Dealership (buy cars), garage (choose car), tuning, Paint Shop (buy + apply cosmetics).
-- Every remote is intent only: the server prices, validates and applies. Rules live in
-- Shared/Economy so the client UI shows the same answer.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TextService = game:GetService("TextService")

local VehicleConfig = require(ReplicatedStorage.Config.VehicleConfig)
local CosmeticsConfig = require(ReplicatedStorage.Config.CosmeticsConfig)
local TuningConfig = require(ReplicatedStorage.Config.TuningConfig)
local Remotes = require(ReplicatedStorage.Shared.Remotes)
local Economy = require(ReplicatedStorage.Shared.Economy)
local DataService = require(script.Parent.DataService)
local MonetizationService = require(script.Parent.MonetizationService)

local ShopService = {}
ShopService.VehicleBought = require(ReplicatedStorage.Shared.Signal).new() -- (player, vehicleId)

local RATE_LIMIT = 0.25
local last: { [Player]: number } = {}

local function gate(player: Player): any
	local now = os.clock()
	if last[player] and now - last[player] < RATE_LIMIT then
		return nil
	end
	last[player] = now
	return DataService.Get(player)
end

local function notify(player, kind, text)
	Remotes.Get("Notify"):FireClient(player, kind, text)
end

local function buyVehicle(player: Player, vehicleId: any)
	local profile = gate(player)
	if not profile or type(vehicleId) ~= "string" then
		return
	end
	local ok, reason = Economy.CanBuyVehicle(profile, vehicleId)
	if not ok then
		notify(player, "Error", reason)
		return
	end
	local v = VehicleConfig.Get(vehicleId)
	profile.Cash -= v.Price
	profile.Owned[vehicleId] = true
	profile.Cars[vehicleId] = profile.Cars[vehicleId] or Economy.NewCarRecord(vehicleId)
	profile.Equipped = vehicleId
	notify(player, "Purchase", `{v.DisplayName} is yours. It's waiting at the Hub.`)
	DataService.Changed(player)
	ShopService.VehicleBought:Fire(player, vehicleId)
end

local function equipVehicle(player: Player, vehicleId: any)
	local profile = gate(player)
	if not profile or type(vehicleId) ~= "string" or not profile.Owned[vehicleId] then
		return
	end
	profile.Equipped = vehicleId
	DataService.Changed(player)
end

local function tune(player: Player, vehicleId: any, category: any)
	local profile = gate(player)
	if not profile or type(vehicleId) ~= "string" or type(category) ~= "string" then
		return
	end
	if not profile.Owned[vehicleId] or not TuningConfig.Categories[category] then
		return
	end
	local price = Economy.TunePrice(profile, vehicleId, category)
	if not price then
		notify(player, "Error", "Already at max level")
		return
	end
	if profile.Cash < price then
		notify(player, "Error", "Not enough cash")
		return
	end
	profile.Cash -= price
	profile.Cars[vehicleId].Tune[category] += 1
	DataService.Changed(player)
end

local function buyCosmetic(player: Player, cosmeticId: any)
	local profile = gate(player)
	if not profile or type(cosmeticId) ~= "string" then
		return
	end
	local ok, reason = Economy.CanBuyCosmetic(profile, cosmeticId)
	if not ok then
		notify(player, "Error", reason)
		return
	end
	local c = CosmeticsConfig.Get(cosmeticId)
	profile.Cash -= c.Price or 0
	profile.Cosmetics[cosmeticId] = true
	DataService.Changed(player)
end

-- Apply (or clear with cosmeticId = "") a cosmetic on one owned car.
local function equipCosmetic(player: Player, vehicleId: any, kind: any, cosmeticId: any)
	local profile = gate(player)
	if not profile or type(vehicleId) ~= "string" or type(kind) ~= "string" or type(cosmeticId) ~= "string" then
		return
	end
	local car = profile.Owned[vehicleId] and profile.Cars[vehicleId]
	if not car then
		return
	end
	if cosmeticId == "" then
		if kind == "Underglow" or kind == "Rims" or kind == "Paint" or kind == "Plate" then
			car.Look[kind] = nil
			DataService.Changed(player)
		end
		return
	end
	local c = CosmeticsConfig.Get(cosmeticId)
	if not c or c.Kind ~= kind or kind == "Title" or kind == "Plate" then
		return
	end
	if not Economy.HasCosmetic(profile, vehicleId, cosmeticId, MonetizationService.PassChecker(player)) then
		notify(player, "Error", "You don't own that yet")
		return
	end
	car.Look[kind] = cosmeticId
	DataService.Changed(player)
end

local function setTitle(player: Player, cosmeticId: any)
	local profile = gate(player)
	if not profile or type(cosmeticId) ~= "string" then
		return
	end
	if cosmeticId == "" then
		profile.Title = nil
	else
		local c = CosmeticsConfig.Get(cosmeticId)
		if not c or c.Kind ~= "Title" or not Economy.HasCosmetic(profile, nil, cosmeticId, MonetizationService.PassChecker(player)) then
			return
		end
		profile.Title = cosmeticId
	end
	DataService.Changed(player)
end

-- Custom plate (mastery unlock): filtered for everyone who can see it.
local function setPlate(player: Player, vehicleId: any, text: any)
	local profile = gate(player)
	if not profile or type(vehicleId) ~= "string" or type(text) ~= "string" then
		return
	end
	local car = profile.Owned[vehicleId] and profile.Cars[vehicleId]
	local def = CosmeticsConfig.Get("plate_custom")
	if not car or not car.Unlocked["plate_custom"] then
		return
	end
	text = string.upper(string.sub(string.gsub(text, "[^%w ]", ""), 1, def.Data.MaxChars))
	local ok, filtered = pcall(function()
		return TextService:FilterStringAsync(text, player.UserId):GetNonChatStringForBroadcastAsync()
	end)
	if not ok or filtered ~= text then
		notify(player, "Error", "That plate can't be used.")
		return
	end
	car.Look.Plate = text
	DataService.Changed(player)
end

function ShopService.Start()
	Remotes.Get("BuyVehicle").OnServerEvent:Connect(buyVehicle)
	Remotes.Get("EquipVehicle").OnServerEvent:Connect(equipVehicle)
	Remotes.Get("TuneVehicle").OnServerEvent:Connect(tune)
	Remotes.Get("BuyCosmetic").OnServerEvent:Connect(buyCosmetic)
	Remotes.Get("EquipCosmetic").OnServerEvent:Connect(equipCosmetic)
	Remotes.Get("SetTitle").OnServerEvent:Connect(setTitle)
	Remotes.Get("SetPlate").OnServerEvent:Connect(setPlate)
	Players.PlayerRemoving:Connect(function(p)
		last[p] = nil
	end)
end

return ShopService
