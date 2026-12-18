--!strict
-- Economy (ModuleScript) — ReplicatedStorage/Shared/Economy
-- Pure rules shared by server (authority) and client (to grey out buttons).
-- No Instances, no services, no yielding: every function here is a plain calculation
-- on a profile table, so it can be unit-tested and the client can show the same
-- answer the server will give. The SERVER always re-checks before changing anything.

local Config = script.Parent.Parent:WaitForChild("Config")
local VehicleConfig = require(Config.VehicleConfig)
local CosmeticsConfig = require(Config.CosmeticsConfig)
local RankConfig = require(Config.RankConfig)
local GameConfig = require(Config.GameConfig)
local LiveOpsConfig = require(Config.LiveOpsConfig)
local TuningConfig = require(Config.TuningConfig)

local Economy = {}

export type OwnsPass = (passKey: string) -> boolean

-- ── Cars ─────────────────────────────────────────────────────────────────────
function Economy.CanBuyVehicle(profile: any, vehicleId: string): (boolean, string?)
	local v = VehicleConfig.Get(vehicleId)
	if not v then
		return false, "Unknown car"
	end
	if profile.Owned[vehicleId] then
		return false, "Already owned"
	end
	if v.RobuxOnly then
		return false, "Event car: earn it in its event or buy it with Robux"
	end
	local class = VehicleConfig.Classes[v.Class]
	if profile.Rank < class.UnlockRank then
		return false, `Reach rank {class.UnlockRank} ({RankConfig.Ranks[class.UnlockRank].Name}) to open {class.DisplayName}`
	end
	if profile.Cash < v.Price then
		return false, "Not enough cash"
	end
	return true, nil
end

-- A fresh per-car record (tuning, mastery, look).
function Economy.NewCarRecord(vehicleId: string): any
	return {
		Tune = { Engine = 0, Armor = 0, Comfort = 0 },
		Mastery = 1,
		Mxp = 0,
		Look = {
			Finish = CosmeticsConfig.Defaults.Finish,
			RoofSign = CosmeticsConfig.Defaults.RoofSign,
			Horn = CosmeticsConfig.Defaults.Horn,
		},
		Unlocked = {}, -- mastery cosmetics for THIS car: [cosmeticId] = true
	}
end

-- A car's stats with its tuning levels and mastery perks applied.
-- Engine/Armor levels scale TopSpeed, Acceleration, Durability by a percentage per level;
-- Comfort levels and perks ADD to TipBonus and RatingLeniency (they are already fractions).
local SCALED_STATS = { TopSpeed = true, Acceleration = true, Durability = true }
function Economy.TunedStats(vehicleId: string, car: any?): any
	local v = VehicleConfig.Get(vehicleId)
	if not v then
		return nil
	end
	local out = {
		TopSpeed = v.TopSpeed,
		Acceleration = v.Acceleration,
		Durability = v.Durability,
		TipBonus = v.TipBonus,
		RatingLeniency = v.RatingLeniency,
	}
	local tune = car and car.Tune or {}
	for category, def in TuningConfig.Categories do
		local level = tune[category] or 0
		for stat, per in def.PerLevel do
			if SCALED_STATS[stat] then
				out[stat] *= 1 + per * level
			elseif out[stat] ~= nil then
				out[stat] += per * level
			end
		end
	end
	for stat, value in (car and car.Perks or {}) do
		if out[stat] ~= nil and not SCALED_STATS[stat] then
			out[stat] += value
		end
	end
	return out
end

function Economy.TunePrice(profile: any, vehicleId: string, category: string): number?
	local v = VehicleConfig.Get(vehicleId)
	local car = profile.Cars[vehicleId]
	if not v or not car or car.Tune[category] == nil then
		return nil
	end
	return TuningConfig.PriceFor(v.Class, car.Tune[category])
end

-- ── Cosmetics ────────────────────────────────────────────────────────────────
-- Does the player have this cosmetic available on this car?
function Economy.HasCosmetic(profile: any, vehicleId: string?, cosmeticId: string, ownsPass: OwnsPass): boolean
	local c = CosmeticsConfig.Get(cosmeticId)
	if not c then
		return false
	end
	if c.Source == "Cash" and (c.Price or 0) == 0 then
		return true
	end
	if c.Source == "Pass" then
		return c.PassKey ~= nil and ownsPass(c.PassKey)
	end
	if c.Source == "Mastery" then
		local car = vehicleId and profile.Cars[vehicleId]
		return car ~= nil and car.Unlocked[cosmeticId] == true
	end
	return profile.Cosmetics[cosmeticId] == true
end

function Economy.CanBuyCosmetic(profile: any, cosmeticId: string): (boolean, string?)
	local c = CosmeticsConfig.Get(cosmeticId)
	if not c then
		return false, "Unknown item"
	end
	if c.Source ~= "Cash" then
		return false, "Not sold for cash"
	end
	if profile.Cosmetics[cosmeticId] then
		return false, "Already owned"
	end
	if profile.Cash < (c.Price or 0) then
		return false, "Not enough cash"
	end
	return true, nil
end

-- ── Trip rewards ─────────────────────────────────────────────────────────────
export type TripMods = {
	Rank: number,
	RatingMultiplier: number,
	VehicleId: string,
	Surge: boolean,
	RushHour: boolean,
	Vip: boolean,
}

function Economy.FareMultiplier(m: TripMods): number
	local rank = RankConfig.Ranks[m.Rank]
	local class = VehicleConfig.ClassOf(m.VehicleId)
	local mult = (rank and rank.PayoutMultiplier or 1) * m.RatingMultiplier * (class and class.FareBonus or 1)
	if m.Surge then
		mult *= LiveOpsConfig.Surge.FareMultiplier
	end
	if m.RushHour then
		mult *= LiveOpsConfig.Surge.RushHour.FareMultiplier
	end
	if m.Vip then
		mult *= 1 + require(Config.MonetizationConfig).VipCashBonus
	end
	return mult
end

function Economy.ExpMultiplier(vehicleId: string, surge: boolean): number
	local class = VehicleConfig.ClassOf(vehicleId)
	local mult = class and class.ExpBonus or 1
	if surge then
		mult *= LiveOpsConfig.Surge.ExpMultiplier
	end
	return mult
end

-- ── Rank EXP ─────────────────────────────────────────────────────────────────
-- Adds EXP and promotes while the bar is full AND the trial (if any) is passed.
-- Returns a list of events for the caller to announce/pay:
--   { Kind = "Tier", Rank, Tier } | { Kind = "RankUp", Rank } | { Kind = "AscendantLevel", Level }
function Economy.AddExp(profile: any, amount: number): { any }
	local events = {}
	local P = GameConfig.Progression
	while true do
		local rank = RankConfig.Ranks[profile.Rank]
		if rank.ExpToNext <= 0 then
			-- Ascendant: endless levels
			profile.AscExp += amount
			while profile.AscExp >= P.AscendantLevelExp do
				profile.AscExp -= P.AscendantLevelExp
				profile.AscLevel += 1
				table.insert(events, { Kind = "AscendantLevel", Level = profile.AscLevel })
			end
			break
		end
		local tierBefore = RankConfig.TierFor(profile.Rank, profile.Exp)
		local room = rank.ExpToNext - profile.Exp
		if amount < room then
			profile.Exp += amount
			amount = 0
		else
			profile.Exp = rank.ExpToNext
			amount -= room
		end
		local tierAfter = RankConfig.TierFor(profile.Rank, profile.Exp)
		for t = tierBefore + 1, tierAfter do
			table.insert(events, { Kind = "Tier", Rank = profile.Rank, Tier = t })
		end
		if profile.Exp < rank.ExpToNext then
			break
		end
		local trialPassed = rank.PromotionTrial == nil or profile.TrialPassed == true
		local ratingOk = Economy.OverallRating(profile) >= rank.MinRating
		if not (trialPassed and ratingOk) then
			-- Bank overflow (capped) until the trial/rating gate opens.
			local nextRank = RankConfig.Ranks[profile.Rank + 1]
			local cap = math.floor((nextRank and nextRank.ExpToNext or 0) * P.TrialOverflowCap)
			profile.BankedExp = math.min((profile.BankedExp or 0) + amount, cap)
			amount = 0
			break
		end
		profile.Rank += 1
		profile.Exp = 0
		profile.TrialPassed = false
		table.insert(events, { Kind = "RankUp", Rank = profile.Rank })
		amount += profile.BankedExp or 0
		profile.BankedExp = 0
	end
	return events
end

-- Call when a trial is passed or the rating recovers: releases a waiting promotion.
function Economy.TryPromote(profile: any): { any }
	return Economy.AddExp(profile, 0)
end

function Economy.OverallRating(profile: any): number
	local h = profile.RatingHistory
	if #h == 0 then
		return GameConfig.Rating.StartRating
	end
	local sum = 0
	for _, s in h do
		sum += s
	end
	return sum / #h
end

-- ── Mastery ──────────────────────────────────────────────────────────────────
-- Adds mastery XP to one car; returns the list of levels reached.
function Economy.AddMxp(car: any, mxp: number): { number }
	local reached = {}
	local M = TuningConfig.Mastery
	car.Mxp += mxp
	while car.Mastery < M.MaxLevel and car.Mxp >= TuningConfig.MxpToNext(car.Mastery) do
		car.Mxp -= TuningConfig.MxpToNext(car.Mastery)
		car.Mastery += 1
		table.insert(reached, car.Mastery)
	end
	if car.Mastery >= M.MaxLevel then
		car.Mxp = 0
	end
	return reached
end

-- ── Time helpers (UTC) ───────────────────────────────────────────────────────
function Economy.UtcDay(t: number): number
	return math.floor(t / 86400)
end

-- ISO week key, e.g. "2027w03". Weeks start Monday 00:00 UTC. The ISO week belongs to
-- the year of its Thursday, and its number is that Thursday's day-of-year divided by 7.
function Economy.WeekKey(t: number): string
	local day = Economy.UtcDay(t) -- day 0 = Thursday 1970-01-01
	local weekday = (day + 3) % 7 -- 0 = Monday
	local thursday = day - weekday + 3
	local d = os.date("!*t", thursday * 86400) :: any
	return string.format("%dw%02d", d.year, math.floor((d.yday - 1) / 7) + 1)
end

-- "YYYY-MM-DD" -> unix time of 00:00 UTC that day (Roblox os.time(table) reads UTC).
function Economy.ParseUtcDate(s: string): number
	local y, m, d = string.match(s, "^(%d+)-(%d+)-(%d+)$")
	assert(y, "bad date " .. s)
	return os.time({ year = tonumber(y) :: number, month = tonumber(m) :: number, day = tonumber(d) :: number, hour = 0, min = 0, sec = 0 })
end

function Economy.RushHourActive(t: number): boolean
	local R = LiveOpsConfig.Surge.RushHour
	local d = os.date("!*t", t) :: any
	if not table.find(R.Days, d.wday) then
		return false
	end
	return d.hour >= R.StartHour and d.hour < R.EndHour
end

-- Login streak. Returns the new streak state and the 1-based day to reward, or nil if
-- today's reward was already claimed.
function Economy.StreakStep(streak: any, today: number): (any, number?)
	if streak.LastDay == today then
		return streak, nil
	end
	local gap = today - streak.LastDay
	local count = if gap <= 1 + LiveOpsConfig.Streak.GraceDays then streak.Count + 1 else 1
	local new = { LastDay = today, Count = count, Weeks = streak.Weeks, SignGiven = streak.SignGiven }
	if count == 1 and streak.Count > 0 then -- broken today: the Streak Saver can give these days back (today only)
		new.Broken, new.BrokenDay = streak.Count, today
	end
	local dayIndex = (count - 1) % #LiveOpsConfig.Streak.Days + 1
	if dayIndex == #LiveOpsConfig.Streak.Days then
		new.Weeks += 1
	end
	return new, dayIndex
end

return Economy
