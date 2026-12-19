--!nonstrict
-- StuntSpec — stunt detection (Shared/Stunts), stunt pay (Config/StuntConfig), the coin paints and,
-- when a map is built, the Surge coins and the stunt yard. Studio only (Tests/RunAll).

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CollectionService = game:GetService("CollectionService")
local Stunts = require(ReplicatedStorage.Shared.Stunts)
local StuntConfig = require(ReplicatedStorage.Config.StuntConfig)
local CosmeticsConfig = require(ReplicatedStorage.Config.CosmeticsConfig)
local DistrictConfig = require(ReplicatedStorage.Config.DistrictConfig)

local LOOK = Vector3.new(0, 0, -1)

-- Feeds samples every 0.1 s; returns the stunts seen.
local function run(samples: { { boolean | Vector3 } }): { { any } }
	local s, seen = Stunts.New(), {}
	for _, x in samples do
		local kind, size = Stunts.Step(s, 0.1, x[1] :: boolean, x[2] :: Vector3, x[3] :: Vector3, (x[4] or LOOK) :: Vector3)
		if kind then
			table.insert(seen, { kind, size })
		end
	end
	return seen
end

local function drive(n: number, from: Vector3, vel: Vector3, grounded: boolean, look: Vector3?): ({ { any } }, Vector3)
	local out, p = {}, from
	for _ = 1, n do
		p += vel * 0.1
		table.insert(out, { grounded, p, vel, look })
	end
	return out, p
end

local function concat(...)
	local out = {}
	for _, list in { ... } do
		if typeof(list) ~= "table" then
			continue -- drive() also returns its end point
		end
		for _, x in list do
			table.insert(out, x)
		end
	end
	return out
end

return function(t)
	t.test("stunts: pay grows with rank from $25 / 5 EXP to $100 / 20 EXP", function()
		local c1, e1 = StuntConfig.Reward(1)
		local c10, e10 = StuntConfig.Reward(10)
		t.eq(c1, 25, "novice cash")
		t.eq(e1, 5, "novice EXP")
		t.eq(c10, 100, "ascendant cash")
		t.eq(e10, 20, "ascendant EXP")
		local lastC, lastE = 0, 0
		for r = 1, 10 do
			local c, e = StuntConfig.Reward(r)
			t.ok(c >= lastC and e >= lastE, `rank {r} pays no less than the rank below`)
			lastC, lastE = c, e
		end
		t.eq(StuntConfig.Cooldown, 60, "one paid stunt a minute")
	end)

	t.test("stunts: a long flight is a jump, a hop off a kerb is not", function()
		local run1, p = drive(5, Vector3.zero, Vector3.new(0, 0, -80), true)
		local fly, p2 = drive(7, p, Vector3.new(0, 0, -80), false) -- 0.7 s, 56 studs
		local land = drive(2, p2, Vector3.new(0, 0, -80), true)
		local seen = run(concat(run1, fly, land))
		t.eq(#seen, 1, "one stunt")
		t.eq(seen[1][1], "Jump", "a jump")
		t.ok(math.abs(seen[1][2] - 0.7) < 0.01, "its airtime")
		local hop, p3 = drive(2, p, Vector3.new(0, 0, -80), false)
		t.eq(#run(concat(run1, hop, drive(2, p3, Vector3.new(0, 0, -80), true))), 0, "a 0.2 s hop pays nothing")
		local fall, p4 = drive(8, p, Vector3.new(0, -40, -1), false) -- straight down off a ledge
		t.eq(#run(concat(run1, fall, drive(2, p4, Vector3.zero, true))), 0, "a fall without a run is no jump")
	end)

	t.test("stunts: a long slide is a drift, counted when it ends", function()
		local side = Vector3.new(math.sin(math.rad(30)), 0, -math.cos(math.rad(30))) * 50 -- 30 deg off the nose
		local straight, p = drive(3, Vector3.zero, Vector3.new(0, 0, -50), true)
		local slide, p2 = drive(25, p, side, true) -- 2.5 s
		local out = drive(3, p2, Vector3.new(0, 0, -50), true)
		local seen = run(concat(straight, slide, out))
		t.eq(#seen, 1, "one stunt")
		t.eq(seen[1][1], "Drift", "a drift")
		t.ok(seen[1][2] >= 2.4, "its length")
		local short, p3 = drive(8, p, side, true) -- 0.8 s
		t.eq(#run(concat(straight, short, drive(3, p3, Vector3.new(0, 0, -50), true))), 0, "a short slide pays nothing")
		local slow, p4 = drive(25, p, side.Unit * 20, true)
		t.eq(#run(concat(straight, slow, drive(3, p4, Vector3.new(0, 0, -20), true))), 0, "a slow slide pays nothing")
	end)

	t.test("stunts: a respawn mid-air is no jump", function()
		local run1, p = drive(5, Vector3.zero, Vector3.new(0, 0, -80), true)
		local fly = drive(6, p, Vector3.new(0, 0, -80), false)
		local seen = run(concat(run1, fly, { { false, Vector3.new(900, 0, 900), Vector3.zero } }, drive(2, Vector3.new(900, 0, 900), Vector3.zero, true)))
		t.eq(#seen, 0, "the teleport resets it")
	end)

	t.test("coins: every coin district has a paint to earn", function()
		for _, d in StuntConfig.CoinDistricts do
			local district = DistrictConfig.Get(d)
			t.ok(district and not district.ComingSoon, `{d} is a built district`)
			local paint = CosmeticsConfig.Get(StuntConfig.DistrictPaint[d])
			t.ok(paint and paint.Kind == "Paint" and paint.Source == "Collect", `{d} has a Collect paint`)
		end
	end)

	local map = workspace:FindFirstChild("Map")
	if not map then
		return -- no map in this run
	end
	t.test("coins: 10 in each district, ids unique, each in its own district", function()
		local Districts = require(ReplicatedStorage.Shared.Districts)
		local anchors = Districts.Collect(CollectionService:GetTagged("DistrictAnchor"))
		local per, ids = {}, {}
		for _, c in CollectionService:GetTagged("SR_Coin") do
			local id, d = c:GetAttribute("CoinId"), c:GetAttribute("District")
			t.ok(not ids[id], `coin {id} is unique`)
			ids[id] = true
			per[d] = (per[d] or 0) + 1
			t.eq(Districts.At(c.Position, anchors), d, `coin {id} lies in its district`)
			t.ok(c.CanCollide == false and c.Anchored, `coin {id} is a ghost`)
		end
		for _, d in StuntConfig.CoinDistricts do
			t.eq(per[d], StuntConfig.CoinsPerDistrict, `coins in {d}`)
		end
	end)

	t.test("stunt yard: the kicker and the gap jump stand on the apron", function()
		local ramps, landing = 0, 0
		for _, p in map.Props:GetChildren() do
			if p.Name == "JumpRamp" then
				ramps += 1
			elseif p.Name == "LandingRamp" then
				landing += 1
			end
		end
		t.eq(ramps, 4, "two old ramps and two new")
		t.eq(landing, 1, "a landing ramp for the gap")
	end)
end
