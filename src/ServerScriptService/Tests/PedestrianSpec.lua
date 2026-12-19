--!nonstrict
-- PedestrianSpec — Shared/Pedestrians (the walking people's loop). Studio only (Tests/RunAll).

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
end
