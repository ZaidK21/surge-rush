--!nonstrict
-- TripSpec — rules in Shared/TripMath, Shared/Districts and Economy.TunedStats. Studio only (Tests/RunAll).

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TripMath = require(ReplicatedStorage.Shared.TripMath)
local Districts = require(ReplicatedStorage.Shared.Districts)
local Economy = require(ReplicatedStorage.Shared.Economy)
local GameConfig = require(ReplicatedStorage.Config.GameConfig)

local function near(a: number, b: number): boolean
	return math.abs(a - b) < 1e-6
end

-- roll() that returns the given numbers in order
local function rolls(...)
	local list, i = { ... }, 0
	return function()
		i += 1
		return list[i]
	end
end

return function(t)
	t.test("rating -> fare multiplier follows the curve and clamps", function()
		t.ok(near(TripMath.RatingMultiplier(5.0), 1.25), "5.0")
		t.ok(near(TripMath.RatingMultiplier(4.0), 1.0), "4.0")
		t.ok(near(TripMath.RatingMultiplier(4.25), 1.05), "4.25 halfway")
		t.ok(near(TripMath.RatingMultiplier(2.0), 0.8), "2.0 halfway")
		t.ok(near(TripMath.RatingMultiplier(0.5), 0.7), "below the curve")
		t.ok(near(TripMath.RatingMultiplier(9), 1.25), "above the curve")
	end)

	t.test("ETA = (base + route / speed) * passenger factor", function()
		t.ok(near(TripMath.EtaSeconds(700, 1), 8 + 10), "700 studs")
		t.ok(near(TripMath.EtaSeconds(1400, 0.75), (8 + 20) * 0.75), "airport rush")
	end)

	t.test("stars: crashes, lateness, strictness, leniency", function()
		t.eq(TripMath.Stars(0, 0.9, 1, 0), 5, "clean and on time")
		t.eq(TripMath.Stars(0, GameConfig.Trip.EtaGraceFactor, 1, 0), 5, "exactly at the on-time limit")
		t.eq(TripMath.Stars(1, 1.0, 1, 0), 5, "one bump is forgiven (4.5 rounds up)")
		t.eq(TripMath.Stars(2, 1.0, 1, 0), 4, "two bumps")
		t.eq(TripMath.Stars(1, 1.0, 2, 0), 4, "a VIP notices one bump")
		t.eq(TripMath.Stars(2, 1.0, 1, 0.5), 5, "a lenient car halves the penalty")
		t.eq(TripMath.Stars(0, 1.45, 1, 0), 4, "20% past the limit")
		t.eq(TripMath.Stars(0, 3.25, 1, 0), 1, "never below 1")
		t.eq(TripMath.Stars(10, 3.25, 0, 0), 5, "getaway crews don't rate")
	end)

	t.test("fare = (base + km * per km) * payout * multipliers", function()
		t.eq(TripMath.Fare(1.5, 1, 1), 230)
		t.eq(TripMath.Fare(2.0, 1.6, 1.25), 580)
		t.eq(TripMath.Fare(0, 1, 1), GameConfig.Progression.BaseFare)
	end)

	t.test("tips: only 4-5 stars, chance + car bonus, range of the fare", function()
		t.eq(TripMath.Tip(1000, 3, 1, { 0.1, 0.1 }, 0, rolls(0, 0.5)), 0, "3 stars never tip")
		t.eq(TripMath.Tip(1000, 5, 1, { 0.1, 0.1 }, 0, rolls(0.5, 0.5)), 100, "sure tipper")
		t.eq(TripMath.Tip(1000, 5, 0.2, { 0.1, 0.1 }, 0, rolls(0.5, 0.5)), 0, "roll above the chance")
		t.eq(TripMath.Tip(1000, 5, 0.2, { 0.1, 0.1 }, 0.4, rolls(0.5, 0.5)), 100, "car tip bonus raises the chance")
		t.eq(TripMath.Tip(1000, 4, 1, { 0, 1.5 }, 0, rolls(0, 0.5)), 750, "mystery rider range")
		t.eq(TripMath.Tip(1000, 5, 0, { 0, 0 }, 0.3, rolls(0, 0.9)), 0, "getaway range is zero")
	end)

	t.test("moods: early, clean and stunt bonuses are shares of the fare", function()
		local PC = require(ReplicatedStorage.Config.PassengerConfig)
		local byId = {}
		for _, m in PC.Moods do
			byId[m.Id] = m
		end
		t.eq(TripMath.MoodBonus(nil, 1000, 0.5, 0, false), 0, "no mood, no stunt")
		t.eq(TripMath.MoodBonus(nil, 1000, 0.5, 3, true), math.floor(1000 * PC.StuntTip), "any rider: stunt tip")
		t.eq(TripMath.MoodBonus(byId.Rush, 1000, 0.6, 0, false), 200, "in a hurry: 40% early x 0.5")
		t.eq(TripMath.MoodBonus(byId.Rush, 1000, 1.1, 0, false), 0, "in a hurry: late pays nothing extra")
		t.eq(TripMath.MoodBonus(byId.Queasy, 1000, 1.1, 0, false), 200, "car-sick: clean ride")
		t.eq(TripMath.MoodBonus(byId.Queasy, 1000, 0.5, 1, false), 0, "car-sick: one bump loses it")
		t.eq(TripMath.MoodBonus(byId.Showoff, 1000, 1, 0, true), 300, "thrill seeker: bigger stunt tip")
		t.eq(TripMath.MoodBonus(byId.Showoff, 1000, 1, 0, false), 0, "thrill seeker: no stunt, nothing")
		local rng, seen, none = Random.new(3), {}, 0
		for _ = 1, 2000 do
			local m = TripMath.PickMood(rng)
			if m then
				seen[m.Id] = true
			else
				none += 1
			end
		end
		t.ok(seen.Rush and seen.Queasy and seen.Showoff, "every mood comes up")
		t.ok(math.abs(none / 2000 - (1 - PC.MoodChance)) < 0.05, "about MoodChance of rides have a mood")
	end)

	t.test("base EXP scales with passenger and rank", function()
		t.eq(TripMath.BaseExp(1, 1.0), GameConfig.Progression.BaseTripExp)
		t.eq(TripMath.BaseExp(3, 1.4), 55)
	end)

	t.test("party size follows the weights and the cap", function()
		t.eq(TripMath.RiderCount(1, 0.99), 1, "one seat")
		t.eq(TripMath.RiderCount(3, 0.0), 1)
		t.eq(TripMath.RiderCount(3, 0.59), 1)
		t.eq(TripMath.RiderCount(3, 0.61), 2)
		t.eq(TripMath.RiderCount(3, 0.99), 3)
		t.eq(TripMath.RiderCount(2, 0.99), 2, "capped at 2")
		t.eq(TripMath.RiderCount(0, 0.5), 1, "never zero")
	end)

	t.test("passenger choice respects rank, VIP weight and the criminal switch", function()
		local rng = Random.new(7)
		for _ = 1, 200 do
			local id = TripMath.PickPassenger(1, nil, 1, 1, true, rng).Id
			t.ok(id == "standard" or id == "mystery_tipper", "rank 1 meets commuters and mystery riders only, got " .. id)
		end
		local sawCriminal, sawVip = false, false
		for _ = 1, 400 do
			local p = TripMath.PickPassenger(3, nil, 0, 1, false, rng)
			sawCriminal = sawCriminal or p.Category == "Criminal"
			sawVip = sawVip or p.Id == "vip"
		end
		t.ok(not sawCriminal, "no getaway jobs while criminal offers are off")
		t.ok(not sawVip, "VipWeight 0 never meets a VIP")
	end)

	t.test("districts: radius anchors win, otherwise the nearest anchor", function()
		local anchors = {
			{ Id = "surge_hub", Position = Vector3.new(148, 0, -148), Radius = 150 },
			{ Id = "downtown", Position = Vector3.new(0, 0, 0) },
			{ Id = "old_town", Position = Vector3.new(-444, 0, 444) },
			{ Id = "expressway", Position = Vector3.new(2300, 0, -700), Radius = 850 },
		}
		t.eq(Districts.At(Vector3.new(148, 0, -100), anchors), "surge_hub")
		t.eq(Districts.At(Vector3.new(100, 0, 100), anchors), "downtown")
		t.eq(Districts.At(Vector3.new(-600, 0, 600), anchors), "old_town")
		t.eq(Districts.At(Vector3.new(2100, 0, -500), anchors), "expressway")
		t.eq(Districts.At(Vector3.new(5, 0, 5), {}), Districts.Fallback, "no anchors")
	end)

	t.test("anti-cheat: a ride faster than the straight line at top speed is too fast", function()
		local f = GameConfig.Trip.MinTripSpeedFactor
		t.ok(TripMath.TooFast(1000, 5, 92, f), "1000 studs in 5 s at top 92")
		t.ok(not TripMath.TooFast(1000, 20, 92, f), "1000 studs in 20 s is fine")
		t.ok(not TripMath.TooFast(0, 0, 92, f), "pickup at the drop-off")
		t.ok(TripMath.TooFast(500, 1, 0, f), "no top speed never divides by zero")
	end)

	t.test("districts: coming-soon ones never unlock; the map has an anchor for every other one", function()
		local DistrictConfig = require(ReplicatedStorage.Config.DistrictConfig)
		for _, d in DistrictConfig.Unlocked(10) do
			t.ok(not d.ComingSoon, d.Id .. " is coming soon but unlocked")
		end
		local tagged = game:GetService("CollectionService"):GetTagged("DistrictAnchor")
		if #tagged > 0 then -- only once the map is built
			local onMap = {}
			for _, p in tagged do
				onMap[p:GetAttribute("DistrictId")] = true
			end
			for _, d in DistrictConfig.Districts do
				t.eq(onMap[d.Id] == true, not d.ComingSoon, d.Id .. ": on the map exactly when not coming soon")
			end
		end
	end)

	t.test("tuned stats: Engine scales speed, Comfort and perks add to tips", function()
		local car = Economy.NewCarRecord("starter_sedan")
		car.Tune.Engine = 10
		car.Tune.Comfort = 5
		car.Perks = { TipBonus = 0.03 }
		local base = Economy.TunedStats("starter_sedan", nil)
		local s = Economy.TunedStats("starter_sedan", car)
		t.ok(near(s.TopSpeed, base.TopSpeed * 1.1), "TopSpeed +10%")
		t.ok(near(s.TipBonus, base.TipBonus + 0.05 + 0.03), "TipBonus")
		t.ok(near(s.RatingLeniency, base.RatingLeniency + 0.05), "RatingLeniency")
		t.ok(near(s.Durability, base.Durability), "Armor 0")
		t.eq(Economy.TunedStats("nope", nil), nil)
	end)

	t.test("route length is flat", function()
		t.ok(near(TripMath.RouteLength({ Vector3.new(0, 0, 0), Vector3.new(3, 50, 4), Vector3.new(3, 0, 14) }), 15))
	end)

	t.test("guided first trip: a rated Commuter, short and generous", function()
		local tut = GameConfig.Tutorial
		local p = require(ReplicatedStorage.Config.PassengerConfig).Get(tut.Passenger)
		t.ok(p ~= nil and p.Category == "Standard" and p.MinRank == 1, "a rank-1 standard passenger")
		t.ok(tut.PickupMaxStuds >= GameConfig.Dispatch.PickupMinStuds, "pickup window not empty")
		t.ok(tut.TripMinStuds < tut.TripMaxStuds and tut.TripMaxStuds <= GameConfig.Dispatch.TripMinStuds + 200, "short ride")
		t.ok(tut.EtaScale >= 1 and tut.OfferExpireSeconds >= GameConfig.Dispatch.OfferExpireSeconds, "never stricter than a normal order")
		-- the welcome bonus buys one small upgrade, and no more than two (it must not skip the early game)
		local tune = require(ReplicatedStorage.Config.TuningConfig).BaseCost.Economy
		t.ok(tut.Bonus >= tune and tut.Bonus < tune * 2, "welcome bonus = one Economy tune level")
	end)
end
