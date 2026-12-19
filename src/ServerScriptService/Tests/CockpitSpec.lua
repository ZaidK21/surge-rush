--!nonstrict
-- CockpitSpec — the first-person cockpit's data (Config/CockpitData, generated from the bake) and the fake
-- gearbox it shifts with (Shared/MathUtil.EngineGear). Studio only (Tests/RunAll).

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CockpitData = require(ReplicatedStorage.Config.CockpitData)
local MathUtil = require(ReplicatedStorage.Shared.MathUtil)

-- the faces UI/CockpitGauges has a layout for
local UIS = { analog2 = true, virtual = true, digital_wide = true, infotainment = true, race = true,
	vintage_speedo = true, vintage_rev = true }

return function(t)
	t.test("cockpit: gears are equal speed bands, the sound's pitch follows them", function()
		local g, f = MathUtil.EngineGear(0, 100, 5)
		t.eq(g, 1)
		t.eq(f, 0)
		g, f = MathUtil.EngineGear(-30, 100, 5) -- reverse counts by speed
		t.eq(g, 2)
		t.ok(math.abs(f - 0.5) < 1e-9)
		g, f = MathUtil.EngineGear(250, 100, 5)
		t.eq(g, 5)
		t.eq(f, 1)
		t.eq(MathUtil.EnginePitch(0, 100, 5, 0.7, 0.85, 1.75), 0.7)
		t.ok(math.abs(MathUtil.EnginePitch(40, 100, 5, 0.7, 0.85, 1.75) - 0.85) < 1e-9, "3rd gear starts low")
	end)

	t.test("cockpit: every class has a wheel, hands on its rim and known gauges", function()
		for _, class in { "Economy", "Comfort", "Vintage", "Luxury", "Super" } do
			local d = CockpitData[class]
			t.ok(d ~= nil, class)
			t.ok(math.abs(d.wheel.axis.Magnitude - 1) < 0.01, class .. ": wheel axis is a unit vector")
			t.ok(d.wheel.axis.Z > 0.5, class .. ": the wheel faces the driver")
			for _, side in { "R", "L" } do
				local w = d.hands["wrist_" .. side]
				local off = w.at - d.wheel.pivot
				t.ok(off.Magnitude < d.wheel.radius * 1.6, class .. ": " .. side .. " wrist near the wheel")
				t.ok((if side == "R" then off.X > 0 else off.X < 0), class .. ": " .. side .. " wrist on its side")
				t.ok((d.hands["elbow_" .. side] - w.at).Unit:Dot(w.dir.Unit) > -0.5, class .. ": sleeve bends at most 120 degrees at the wrist")
			end
			t.eq(d.hands.wrist_RK ~= nil, class == "Vintage", class .. ": stick pose only on the manual")
			for id, g in d.gauges do
				t.ok(UIS[g.ui], class .. ": gauge " .. id .. " has a layout")
				t.ok(math.abs(g.right:Dot(g.up)) < 0.05, class .. ": gauge " .. id .. " is square")
				t.ok(g.right:Cross(g.up).Z > 0.5, class .. ": gauge " .. id .. " faces the eye")
			end
		end
	end)
end
