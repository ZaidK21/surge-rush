--!nonstrict
-- FlightSpec — the airport airliner's path in Shared/FlightPath. Studio only (Tests/RunAll).

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local FlightPath = require(ReplicatedStorage.Shared.FlightPath)

return function(t)
	t.test("flight: smooth path, no jumps except into the hidden gap", function()
		local away = FlightPath.PERIOD - 15
		local prev = FlightPath.Plane(0)
		for k = 1, math.floor(away * 10) - 1 do -- up to the gap, which starts at `away`
			local cf = FlightPath.Plane(k / 10)
			t.ok((cf.Position - prev.Position).Magnitude < 15, `jump at t={k / 10}`)
			t.ok(cf.LookVector:Dot(prev.LookVector) > 0.98, `snap turn at t={k / 10}`)
			prev = cf
		end
	end)

	t.test("flight: on the runway on the ground, clear of the west range in the air", function()
		for k = 0, FlightPath.PERIOD - 16 do
			local p = FlightPath.Plane(k).Position
			if p.Y < 0.01 then
				t.ok(p.X > -380 and p.X < 1800, `off the runway at t={k}`)
			end
			if p.X > -3800 and p.X < -3000 then
				t.ok(p.Y > 290, `low over the mountains at t={k}`)
			end
		end
		t.ok(FlightPath.Plane(FlightPath.PERIOD - 1).Position.Y < -1000, "hidden in the gap")
	end)
end
