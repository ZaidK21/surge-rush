--!nonstrict
-- DriverPassService (ModuleScript) — ServerScriptService/Services/DriverPassService
-- Season pass XP, tier claims (free + premium), Premium and tier-skip grants.
-- A new season resets XP/claims but never takes rewards back.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local DriverPassConfig = require(ReplicatedStorage.Config.DriverPassConfig)
local Remotes = require(ReplicatedStorage.Shared.Remotes)
local Economy = require(ReplicatedStorage.Shared.Economy)
local DataService = require(script.Parent.DataService)
local MonetizationService = require(script.Parent.MonetizationService)

local DriverPassService = {}

-- The season running at time t, or nil between seasons.
function DriverPassService.CurrentSeason(t: number?): any
	t = t or os.time()
	for _, s in DriverPassConfig.Seasons do
		local start = Economy.ParseUtcDate(s.StartUtc)
		if t >= start and t < start + s.Weeks * 7 * 86400 then
			return s
		end
	end
	return nil
end

local function syncSeason(profile)
	local season = DriverPassService.CurrentSeason()
	local id = season and season.Id or ""
	if profile.Pass.Season ~= id then
		profile.Pass = { Season = id, Xp = 0, Premium = false, Claimed = { Free = {}, Premium = {} } }
	end
	return season
end

function DriverPassService.AddXp(player: Player, amount: number)
	local profile = DataService.Get(player)
	if not profile or amount <= 0 then
		return
	end
	if not syncSeason(profile) then
		return
	end
	local boost = profile.Pass.XpBoost or 0
	local before = DriverPassConfig.TierFor(profile.Pass.Xp)
	profile.Pass.Xp = math.min(profile.Pass.Xp + math.floor(amount * (1 + boost)), DriverPassConfig.Tiers * DriverPassConfig.XpPerTier)
	local after = DriverPassConfig.TierFor(profile.Pass.Xp)
	if after > before then
		Remotes.Get("Notify"):FireClient(player, "PassTier", `Driver Pass tier {after} reached`)
	end
	DataService.Changed(player)
end

local function grantReward(player, profile, reward)
	if reward.Kind == "Cash" then
		profile.Cash += reward.Amount
	elseif reward.Kind == "Cosmetic" then
		profile.Cosmetics[reward.Id] = true
	elseif reward.Kind == "PassXpBoost" then
		profile.Pass.XpBoost = (profile.Pass.XpBoost or 0) + reward.Amount
	elseif reward.Kind == "Car" then
		if not profile.Owned[reward.Id] then
			profile.Owned[reward.Id] = true
			profile.Cars[reward.Id] = Economy.NewCarRecord(reward.Id)
		end
	end
end

local function claim(player: Player, track: any, tier: any)
	local profile = DataService.Get(player)
	if not profile or (track ~= "Free" and track ~= "Premium") or type(tier) ~= "number" or tier ~= tier then -- tier ~= tier: NaN slips past < and >
		return
	end
	tier = math.floor(tier)
	local season = syncSeason(profile)
	if not season or tier < 1 or tier > DriverPassConfig.TierFor(profile.Pass.Xp) then
		return
	end
	if track == "Premium" and not profile.Pass.Premium then
		return
	end
	local key = tostring(tier)
	if profile.Pass.Claimed[track][key] then
		return
	end
	local reward = DriverPassConfig.RewardFor(season, track, tier)
	if not reward then
		return
	end
	profile.Pass.Claimed[track][key] = true
	grantReward(player, profile, reward)
	DataService.Changed(player)
end

function DriverPassService.Start()
	Remotes.Get("ClaimPassTier").OnServerEvent:Connect(claim)
	MonetizationService.OnGrant("PassPremium", function(_player, profile)
		syncSeason(profile)
		profile.Pass.Premium = true
	end)
	MonetizationService.OnGrant("PassTiers", function(_player, profile, n)
		syncSeason(profile)
		profile.Pass.Xp = math.min(profile.Pass.Xp + n * DriverPassConfig.XpPerTier, DriverPassConfig.Tiers * DriverPassConfig.XpPerTier)
	end)
	-- a Premium or tier bought between seasons would be wiped by syncSeason when the next one starts
	MonetizationService.OnCanBuy("PassPremium", function(_player, profile)
		if not syncSeason(profile) then
			return "The Driver Pass returns next season."
		end
		return if profile.Pass.Premium then "You already have Driver Pass Premium." else nil
	end)
	MonetizationService.OnCanBuy("PassTiers", function(_player, profile)
		if not syncSeason(profile) then
			return "The Driver Pass returns next season."
		end
		return if DriverPassConfig.TierFor(profile.Pass.Xp) >= DriverPassConfig.Tiers then "You're already at the top tier." else nil
	end)
	DataService.Loaded:Connect(function(_player, profile)
		syncSeason(profile)
	end)
end

return DriverPassService
