--!nonstrict
-- PedestrianSpec — Shared/Pedestrians (the walking people's loop and pose). Studio only (Tests/RunAll).

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Pedestrians = require(ReplicatedStorage.Shared.Pedestrians)

return function(t)
	t.test("pedestrians: the loop is closed and continuous, on the pavement band", function()
		local prev = Pedestrians.LoopPoint(0)
		for k = 1, Pedestrians.LENGTH * 2 do
			local p, dir = Pedestrians.LoopPoint(k)
			t.ok((p - prev).Magnitude < 1.01, `jump at s={k}`)
			t.ok(math.abs(dir.Magnitude - 1) < 1e-6, "unit direction")
			local edge = math.max(math.abs(p.X), math.abs(p.Z))
			t.ok(math.abs(edge - Pedestrians.HALF) < 1e-6, `off the loop at s={k}`)
			prev = p
		end
	end)

	t.test("pedestrians: a standing figure's feet are on the ground, a seated one's legs point forward", function()
		local cf = Pedestrians.Pose(CFrame.new(), 0, 0, 0)
		t.eq(#cf, #Pedestrians.SIZES)
		t.ok(math.abs(cf[3].Position.Y - 1.1) < 1e-6, "leg centre half a leg up")
		local sit = Pedestrians.Pose(CFrame.new(), 0, math.pi / 2, 0)
		t.ok(sit[3].Position.Z < -1, "thigh forward (-Z)")
	end)
end
