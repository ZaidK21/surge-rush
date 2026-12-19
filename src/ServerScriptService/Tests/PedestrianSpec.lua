--!nonstrict
-- PedestrianSpec — Shared/Pedestrians (where walking people go). Studio only (Tests/RunAll).

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Pedestrians = require(ReplicatedStorage.Shared.Pedestrians)

return function(t)
	t.test("pedestrians: a leg runs on the pavement beside the road, short of a junction", function()
		local a, b = Vector3.new(0, 0, 0), Vector3.new(100, 0, 0)
		local s, e = Pedestrians.Leg(a, b, 28, 62, 28, 1)
		t.ok(math.abs(s.Z - (14 + Pedestrians.PAVE)) < 1e-6, "right of travel, kerb + half a pavement out")
		t.ok(math.abs(s.X - 35) < 1e-6, "stops short of the junction disc")
		t.ok(math.abs(e.X - 100) < 1e-6, "runs to the end at a plain node")
		local s2 = Pedestrians.Leg(a, b, 28, 28, 28, -1)
		t.ok(s2.Z < 0, "the other side")
	end)
	t.test("pedestrians: never straight back unless it is a dead end", function()
		for k = 0, 9 do
			t.ok(Pedestrians.NextNode({ "a", "b", "c" }, "a", k / 10) ~= "a", "turned back")
		end
		t.eq(Pedestrians.NextNode({ "a" }, "a", 0.5), "a", "dead end")
		t.ok(Pedestrians.NextNode({ "a", "b" }, nil, 0.99) == "b", "last option reachable")
	end)
end
