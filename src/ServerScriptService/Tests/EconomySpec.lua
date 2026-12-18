--!nonstrict
-- EconomySpec — rules in Shared/Economy and Shared/Objectives. Studio only (Tests/RunAll).

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Economy = require(ReplicatedStorage.Shared.Economy)
local Objectives = require(ReplicatedStorage.Shared.Objectives)
local RankConfig = require(ReplicatedStorage.Config.RankConfig)
local VehicleConfig = require(ReplicatedStorage.Config.VehicleConfig)
local TuningConfig = require(ReplicatedStorage.Config.TuningConfig)
local CarLook = require(ReplicatedStorage.Shared.CarLook)
local CosmeticsConfig = require(ReplicatedStorage.Config.CosmeticsConfig)
local DataService = require(script.Parent.Parent.Services.DataService)
local MonetizationService = require(script.Parent.Parent.Services.MonetizationService)

local function fresh()
	return DataService._defaultProfile()
end

local function trip(over)
	local s = { VehicleId = "starter_sedan", PassengerId = "standard", Stars = 5, OnTime = true, EtaFraction = 0.9,
		Km = 1.5, Crashes = 0, Fare = 200, Tip = 20, BaseExp = 30, StartDistrict = "downtown", EndDistrict = "old_town",
		Surge = false, Criminal = false }
	for k, v in over or {} do
		s[k] = v
	end
	return { Kind = "Trip", Summary = s }
end

return function(t)
	t.test("starter is owned, class gate blocks Comfort at rank 1", function()
		local p = fresh()
		p.Cash = 1e9
		t.ok(p.Owned.starter_sedan)
		local ok, why = Economy.CanBuyVehicle(p, "com_trailo")
		t.eq(ok, false)
		t.ok(string.find(why, "rank 2") ~= nil, why)
		p.Rank = 2
		t.eq((Economy.CanBuyVehicle(p, "com_trailo")), true)
	end)

	t.test("cannot buy without cash, owned twice, or Robux-only cars", function()
		local p = fresh()
		t.eq((Economy.CanBuyVehicle(p, "eco_lumo")), false)
		p.Cash = 1e9
		t.eq((Economy.CanBuyVehicle(p, "starter_sedan")), false)
		p.Rank = 10
		t.eq((Economy.CanBuyVehicle(p, "evt_ribbon")), false)
		t.eq((Economy.CanBuyVehicle(p, "nope")), false)
	end)

	t.test("every class opens at the rank RankConfig says", function()
		for _, r in RankConfig.Ranks do
			if r.UnlocksClass then
				t.eq(VehicleConfig.Classes[r.UnlocksClass].UnlockRank, r.Id, r.UnlocksClass)
			end
		end
	end)

	t.test("EXP fills tiers and promotes rank 1 -> 2 (no trial at rank 1)", function()
		local p = fresh()
		local events = Economy.AddExp(p, RankConfig.Ranks[1].ExpToNext + 10)
		t.eq(p.Rank, 2)
		t.eq(p.Exp, 10)
		local sawRankUp = false
		for _, e in events do
			sawRankUp = sawRankUp or (e.Kind == "RankUp" and e.Rank == 2)
		end
		t.ok(sawRankUp)
	end)

	t.test("trial gate banks overflow (capped) and TryPromote releases it", function()
		local p = fresh()
		p.Rank = 2
		Economy.AddExp(p, RankConfig.Ranks[2].ExpToNext + 999999)
		t.eq(p.Rank, 2, "held by trial")
		local cap = math.floor(RankConfig.Ranks[3].ExpToNext * 0.25)
		t.eq(p.BankedExp, cap)
		p.TrialPassed = true
		Economy.TryPromote(p)
		t.eq(p.Rank, 3)
		t.eq(p.Exp, cap)
		t.eq(p.TrialPassed, false)
	end)

	t.test("rating gate holds promotion at rank 4 until rating >= 4.0", function()
		local p = fresh()
		p.Rank = 4
		p.TrialPassed = true
		p.RatingHistory = { 3, 3, 3 }
		Economy.AddExp(p, RankConfig.Ranks[4].ExpToNext)
		t.eq(p.Rank, 4)
		p.RatingHistory = { 5, 5, 5 }
		Economy.TryPromote(p)
		t.eq(p.Rank, 5)
	end)

	t.test("Ascendant levels are endless", function()
		local p = fresh()
		p.Rank = 10
		local events = Economy.AddExp(p, 27000 * 3 + 5)
		t.eq(p.AscLevel, 3)
		t.eq(p.AscExp, 5)
		t.eq(#events, 3)
	end)

	t.test("mastery levels up and caps", function()
		local car = Economy.NewCarRecord("starter_sedan")
		local reached = Economy.AddMxp(car, TuningConfig.MxpToNext(1) + TuningConfig.MxpToNext(2))
		t.eq(car.Mastery, 3)
		t.eq(#reached, 2)
		Economy.AddMxp(car, 1e9)
		t.eq(car.Mastery, TuningConfig.Mastery.MaxLevel)
		t.eq(car.Mxp, 0)
	end)

	t.test("streak: consecutive, grace day, reset, once per day", function()
		local s = { LastDay = 0, Count = 0, Weeks = 0 }
		local s1, d1 = Economy.StreakStep(s, 100)
		t.eq(d1, 1)
		local _, again = Economy.StreakStep(s1, 100)
		t.eq(again, nil)
		local s2, d2 = Economy.StreakStep(s1, 101)
		t.eq(d2, 2)
		local s3, d3 = Economy.StreakStep(s2, 103) -- missed one day: grace keeps it
		t.eq(d3, 3)
		local s4, d4 = Economy.StreakStep(s3, 106) -- missed two: reset
		t.eq(d4, 1)
		t.eq(s4.Broken, 3) -- remembered for the Streak Saver, that day only
		t.eq(s4.BrokenDay, 106)
		local w = { LastDay = 0, Count = 6, Weeks = 0 }
		local w2, d7 = Economy.StreakStep(w, 1)
		t.eq(d7, 7)
		t.eq(w2.Weeks, 1)
	end)

	t.test("purchases: owned items and hook refusals block the prompt", function()
		local p = fresh()
		local nobody: any = nil -- whyNot only hands the player to hooks
		p.Cosmetics.glow_amber = true
		p.Owned.starter_sedan = true
		t.ok(MonetizationService._whyNot(nobody, p, { Cosmetic = "glow_amber" }) ~= nil)
		t.ok(MonetizationService._whyNot(nobody, p, { Vehicle = "starter_sedan" }) ~= nil)
		t.eq(MonetizationService._whyNot(nobody, p, { Cosmetic = "glow_ice" }), nil)
		t.eq(MonetizationService._whyNot(nobody, p, { Cash = 5000 }), nil)
		MonetizationService.OnCanBuy("_TestKey", function(_, _, v)
			return if v then "no" else nil
		end)
		t.eq(MonetizationService._whyNot(nobody, p, { _TestKey = true }), "no")
		t.eq(MonetizationService._whyNot(nobody, p, { _TestKey = false }), nil)
		MonetizationService.OnCanBuy("_TestKey", nil :: any)
	end)

	t.test("ISO week keys", function()
		t.eq(Economy.WeekKey(Economy.ParseUtcDate("2027-01-04")), "2027w01") -- Monday
		t.eq(Economy.WeekKey(Economy.ParseUtcDate("2027-01-03")), "2026w53") -- Sunday before
		t.eq(Economy.WeekKey(Economy.ParseUtcDate("2026-12-31")), "2026w53")
		t.eq(Economy.WeekKey(Economy.ParseUtcDate("2027-01-11") - 1), "2027w01")
	end)

	t.test("fare multiplier stacks rank, rating, class, surge, rush hour, VIP", function()
		local base = Economy.FareMultiplier({ Rank = 1, RatingMultiplier = 1, VehicleId = "starter_sedan", Surge = false, RushHour = false, Vip = false })
		t.eq(base, 1)
		local all = Economy.FareMultiplier({ Rank = 1, RatingMultiplier = 1, VehicleId = "sup_vireo", Surge = true, RushHour = true, Vip = true })
		t.ok(math.abs(all - 1.1 * 2 * 1.25 * 1.2) < 1e-9, tostring(all))
		t.eq(Economy.ExpMultiplier("vin_stalwart", false), 1.2)
	end)

	t.test("objectives: consecutive five-stars reset, specials, distinct cars", function()
		local rec = { Progress = 0 }
		rec.Progress = Objectives.Apply("FiveStarTrips", { Consecutive = true }, rec, trip())
		rec.Progress = Objectives.Apply("FiveStarTrips", { Consecutive = true }, rec, trip())
		t.eq(rec.Progress, 2)
		rec.Progress = Objectives.Apply("FiveStarTrips", { Consecutive = true }, rec, trip({ Rated = false, Stars = 5 }))
		t.eq(rec.Progress, 2, "an unrated getaway neither counts nor breaks the streak")
		rec.Progress = Objectives.Apply("FiveStarTrips", { Consecutive = true }, rec, trip({ Stars = 4 }))
		t.eq(rec.Progress, 0)
		local sp = { Progress = 0 }
		t.eq(Objectives.Apply("SpecialPassengers", nil, sp, trip()), 0)
		t.eq(Objectives.Apply("SpecialPassengers", { PassengerId = "airport_rush", OnTime = true }, sp, trip({ PassengerId = "airport_rush" })), 1)
		local d = { Progress = 0 }
		Objectives.Apply("DistinctCarsDriven", nil, d, trip())
		Objectives.Apply("DistinctCarsDriven", nil, d, trip())
		t.eq(Objectives.Apply("DistinctCarsDriven", nil, d, trip({ VehicleId = "eco_lumo" })), 2)
		t.eq(Objectives.Apply("CriminalEscapes", nil, { Progress = 4 }, { Kind = "Escape" }), 5)
	end)

	t.test("cosmetics: free defaults, cash items, mastery per car", function()
		local p = fresh()
		local noPass = function()
			return false
		end
		t.ok(Economy.HasCosmetic(p, "starter_sedan", "sign_standard", noPass))
		t.eq(Economy.HasCosmetic(p, "starter_sedan", "paint_red", noPass), false)
		t.eq(Economy.HasCosmetic(p, "starter_sedan", "finish_matte", noPass), false)
		t.ok(Economy.HasCosmetic(p, "starter_sedan", "finish_matte", function(k)
			return k == "PaintStudio"
		end))
		p.Cars.starter_sedan.Unlocked.rims_mastery = true
		t.ok(Economy.HasCosmetic(p, "starter_sedan", "rims_mastery", noPass))
		t.eq(Economy.HasCosmetic(p, "eco_lumo", "rims_mastery", noPass), false)
		p.Cash = 400
		t.eq((Economy.CanBuyCosmetic(p, "paint_red")), false)
		p.Cash = 500
		t.eq((Economy.CanBuyCosmetic(p, "paint_red")), true)
		t.eq((Economy.CanBuyCosmetic(p, "glow_amber")), false, "Robux item is not sold for cash")
	end)

	-- CarLook: what the Dealership / Garage previews and the car on the road show
	t.test("car look: empty look is the car's own paint in gloss with the standard sign", function()
		local r = CarLook.Resolve("starter_sedan", nil)
		t.eq(r.Paint, VehicleConfig.Get("starter_sedan").DefaultPaint)
		t.eq(r.Finish, "Gloss")
		t.eq(r.Underglow, nil)
		t.eq(r.RimChrome, false)
		t.eq(r.SignColor, CosmeticsConfig.Get(CosmeticsConfig.Defaults.RoofSign).Color)
	end)

	t.test("car look: paint colour, a paint's own finish, and a chosen finish winning over it", function()
		t.eq(CarLook.Resolve("starter_sedan", { Paint = "paint_red" }).Paint, CosmeticsConfig.Get("paint_red").Color)
		t.eq(CarLook.Resolve("starter_sedan", { Paint = "paint_mastery_pearl" }).Finish, "Pearl")
		t.eq(CarLook.Resolve("starter_sedan", { Paint = "paint_mastery_pearl", Finish = "finish_gloss" }).Finish, "Pearl",
			"the default finish doesn't hide a special paint")
		t.eq(CarLook.Resolve("starter_sedan", { Paint = "paint_mastery_pearl", Finish = "finish_matte" }).Finish, "Matte")
		t.eq(CarLook.Resolve("starter_sedan", { Paint = "paint_red", Finish = "finish_metallic" }).Finish, "Metallic")
	end)

	t.test("car look: rims colour, underglow, unknown ids fall back safely", function()
		local r = CarLook.Resolve("starter_sedan", { Rims = "rims_mastery", Underglow = "glow_amber" })
		t.eq(r.RimColor, CosmeticsConfig.Get("rims_mastery").Data.Color)
		t.eq(r.Underglow, CosmeticsConfig.Get("glow_amber").Color)
		local bad = CarLook.Resolve("starter_sedan", { Paint = "no_such_paint", Finish = "no_such_finish", Rims = 5 })
		t.eq(bad.Paint, VehicleConfig.Get("starter_sedan").DefaultPaint)
		t.eq(bad.Finish, "Gloss")
	end)
end
