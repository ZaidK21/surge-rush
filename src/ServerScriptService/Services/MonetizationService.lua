--!nonstrict
-- MonetizationService (ModuleScript) — ServerScriptService/Services/MonetizationService
-- Game passes (cached ownership) and developer products (ProcessReceipt).
-- Receipts are idempotent: the PurchaseId is stored in the profile together with the
-- grant, and we only answer PurchaseGranted once that profile is saved. If the save
-- fails we answer NotProcessedYet; Roblox retries, sees the id, and does not grant twice.

local Players = game:GetService("Players")
local MarketplaceService = game:GetService("MarketplaceService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local MonetizationConfig = require(ReplicatedStorage.Config.MonetizationConfig)
local VehicleConfig = require(ReplicatedStorage.Config.VehicleConfig)
local Remotes = require(ReplicatedStorage.Shared.Remotes)
local Economy = require(ReplicatedStorage.Shared.Economy)
local DataService = require(script.Parent.DataService)

local MonetizationService = {}
local MAX_RECEIPTS = 100

local passCache: { [Player]: { [string]: boolean } } = {}
local grantHandlers: { [string]: (Player, any, any) -> () } = {} -- set by other services

-- Other services register how to apply a grant key (e.g. DriverPassService: "PassPremium").
function MonetizationService.OnGrant(key: string, fn: (Player, any, any) -> ())
	grantHandlers[key] = fn
end

function MonetizationService.OwnsPass(player: Player, passKey: string): boolean
	local cache = passCache[player]
	if cache and cache[passKey] ~= nil then
		return cache[passKey]
	end
	local pass = MonetizationConfig.GamePasses[passKey]
	if not pass or pass.Id == 0 then
		return false
	end
	local ok, owns = pcall(MarketplaceService.UserOwnsGamePassAsync, MarketplaceService, player.UserId, pass.Id)
	owns = ok and owns == true
	if ok then
		passCache[player] = passCache[player] or {}
		passCache[player][passKey] = owns
		player:SetAttribute("Pass_" .. passKey, owns) -- the client UI reads this; the server never trusts it
	end
	return owns
end

-- Closure for Economy.HasCosmetic
function MonetizationService.PassChecker(player: Player): (string) -> boolean
	return function(key)
		return MonetizationService.OwnsPass(player, key)
	end
end

local function applyGrant(player: Player, profile, grant)
	if grant.Cash then
		profile.Cash += grant.Cash
	end
	if grant.Cosmetic then
		profile.Cosmetics[grant.Cosmetic] = true
	end
	if grant.Vehicle then
		local id = grant.Vehicle
		if VehicleConfig.Get(id) and not profile.Owned[id] then
			profile.Owned[id] = true
			profile.Cars[id] = Economy.NewCarRecord(id)
		end
	end
	for key, value in grant do
		local h = grantHandlers[key]
		if h then
			h(player, profile, value)
		end
	end
end

local function processReceipt(receipt)
	local player = Players:GetPlayerByUserId(receipt.PlayerId)
	local profile = player and DataService.Get(player)
	if not profile then
		return Enum.ProductPurchaseDecision.NotProcessedYet -- retried on their next join
	end
	local id = tostring(receipt.PurchaseId)
	if not table.find(profile.Receipts, id) then
		local key, product = MonetizationConfig.ProductByReceiptId(receipt.ProductId)
		if not product then
			warn(`[Monetization] unknown product {receipt.ProductId}`)
			return Enum.ProductPurchaseDecision.NotProcessedYet
		end
		applyGrant(player, profile, product.Grant)
		table.insert(profile.Receipts, id)
		while #profile.Receipts > MAX_RECEIPTS do
			table.remove(profile.Receipts, 1)
		end
		Remotes.Get("Notify"):FireClient(player, "Purchase", `{product.DisplayName} added. Thank you!`)
		DataService.Changed(player)
		print(`[Monetization] granted {key} to {player.UserId}`)
	end
	if DataService.SaveNow(player) then
		return Enum.ProductPurchaseDecision.PurchaseGranted
	end
	return Enum.ProductPurchaseDecision.NotProcessedYet
end

-- Client asks to buy: we only prompt products whose id is configured.
local function promptProduct(player: Player, productKey: string)
	if type(productKey) ~= "string" then
		return
	end
	local p = MonetizationConfig.Products[productKey] or MonetizationConfig.EventCarProducts[productKey]
	if p and p.Id ~= 0 then
		MarketplaceService:PromptProductPurchase(player, p.Id)
	else
		Remotes.Get("Notify"):FireClient(player, "Error", "This item isn't on sale yet.")
	end
end

local function promptPass(player: Player, passKey: string)
	local pass = type(passKey) == "string" and MonetizationConfig.GamePasses[passKey]
	if pass and pass.Id ~= 0 then
		MarketplaceService:PromptGamePassPurchase(player, pass.Id)
	else
		Remotes.Get("Notify"):FireClient(player, "Error", "This pass isn't on sale yet.")
	end
end

function MonetizationService.Start()
	MarketplaceService.ProcessReceipt = processReceipt
	MarketplaceService.PromptGamePassPurchaseFinished:Connect(function(player, passId, purchased)
		if not purchased then
			return
		end
		for key, pass in MonetizationConfig.GamePasses do
			if pass.Id == passId then
				passCache[player] = passCache[player] or {}
				passCache[player][key] = true
				player:SetAttribute("Pass_" .. key, true)
				Remotes.Get("Notify"):FireClient(player, "Purchase", `{pass.DisplayName} unlocked. Thank you!`)
				DataService.Changed(player)
			end
		end
	end)
	Remotes.Get("PromptProduct").OnServerEvent:Connect(promptProduct)
	Remotes.Get("PromptPass").OnServerEvent:Connect(promptPass)
	local function checkAllPasses(player: Player)
		for key in MonetizationConfig.GamePasses do
			task.spawn(MonetizationService.OwnsPass, player, key)
		end
	end
	Players.PlayerAdded:Connect(checkAllPasses)
	for _, p in Players:GetPlayers() do
		checkAllPasses(p)
	end
	Players.PlayerRemoving:Connect(function(player)
		passCache[player] = nil
	end)
end

return MonetizationService
