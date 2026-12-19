--!nonstrict
-- SettingsSpec — Shared/SettingsSchema (what the server stores from the client), mph distances
-- in Shared/MathUtil, and one-way links in Shared/RoadGraph. Studio only (Tests/RunAll).

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SettingsSchema = require(ReplicatedStorage.Shared.SettingsSchema)
local MathUtil = require(ReplicatedStorage.Shared.MathUtil)
local RoadGraph = require(ReplicatedStorage.Shared.RoadGraph)

return function(t)
	t.test("settings: junk from the client becomes defaults", function()
		t.eq(SettingsSchema.Sanitize(nil, nil).Units, "kmh") -- a nil in the list below would be skipped
		for _, raw in { 5, "x", { Units = "furlongs", CamShake = 0 / 0, GpsChime = "yes", Steering = 1 } } do
			local s = SettingsSchema.Sanitize(raw, nil)
			t.eq(s.Units, "kmh")
			t.eq(s.CamShake, 0.6)
			t.eq(s.GpsChime, true)
			t.eq(s.Steering, "Buttons")
		end
	end)

	t.test("settings: valid values kept, out of range falls back to the saved value", function()
		local base = SettingsSchema.Sanitize({ Units = "mph", CamShake = 0.2 }, nil)
		local s = SettingsSchema.Sanitize({ CamShake = 5, MinimapZoom = "Far", Hack = true }, base)
		t.eq(s.Units, "mph")
		t.eq(s.CamShake, 0.2)
		t.eq(s.MinimapZoom, "Far")
		t.eq(s.Hack, nil)
		t.eq(SettingsSchema.Sanitize({ MenuSounds = 0.333333 }, nil).MenuSounds, 0.33)
	end)

	t.test("settings: seen flags only turn on, and only known keys", function()
		local base = SettingsSchema.Sanitize({ Seen = { Streak = true } }, nil)
		local s = SettingsSchema.Sanitize({ Seen = { Streak = false, Trial = true, Bogus = true } }, base)
		t.eq(s.Seen.Streak, true)
		t.eq(s.Seen.Trial, true)
		t.eq(s.Seen.Bogus, nil)
	end)

	t.test("settings: drive hints show for the first sessions only unless set", function()
		t.eq(SettingsSchema.DriveHintsOn({ DriveHints = "Auto" }, SettingsSchema.DRIVE_HINT_SESSIONS), true)
		t.eq(SettingsSchema.DriveHintsOn({ DriveHints = "Auto" }, SettingsSchema.DRIVE_HINT_SESSIONS + 1), false)
		t.eq(SettingsSchema.DriveHintsOn({ DriveHints = "On" }, 99), true)
		t.eq(SettingsSchema.DriveHintsOn({ DriveHints = "Off" }, 0), false)
	end)

	t.test("distances: metric and mph", function()
		-- STUDS_PER_KM = 1000: 1 stud = 1 m
		t.eq(MathUtil.FormatDistance(184), "180 m")
		t.eq(MathUtil.FormatDistance(2000), "2.0 km")
		t.eq(MathUtil.FormatDistance(100, "mph"), "350 ft") -- 328 ft rounds to 350
		t.eq(MathUtil.FormatDistance(1609.344, "mph"), "1.0 mi")
		t.eq(MathUtil.FormatDistance(100, "kmh"), "100 m")
	end)

	t.test("road graph: one-way links go one way only", function()
		local folder = Instance.new("Folder")
		local function node(id, x, links, oneWay)
			local v = Instance.new("Vector3Value")
			v.Name = id
			v.Value = Vector3.new(x, 0, 0)
			v:SetAttribute("Links", links)
			if oneWay then
				v:SetAttribute("OneWay", true)
			end
			v.Parent = folder
		end
		node("a", 0, "b", true) -- a -> b only
		node("b", 100, "c", false) -- b <-> c
		node("c", 200, "", false)
		local g = RoadGraph.FromFolder(folder)
		local a, b, c = g.Nodes.a, g.Nodes.b, g.Nodes.c
		t.ok(table.find(a.Links, b) ~= nil, "a reaches b")
		t.eq(table.find(b.Links, a), nil, "b must not lead back to a")
		t.ok(table.find(c.Links, b) ~= nil, "two-way link works both ways")
		t.eq(#g.Edges, 2, "one edge per road for drawing")
		t.ok(g:FindPath(a, c) ~= nil, "a to c")
		t.eq(g:FindPath(c, a), nil, "no way back against a one-way link")
		folder:Destroy()
	end)

	t.test("engine pitch: idle at rest, rises in each gear, drops on a shift", function()
		local function p(v)
			return MathUtil.EnginePitch(v, 100, 5, 0.7, 0.85, 1.75)
		end
		local function near(a, b, eps, msg)
			t.ok(math.abs(a - b) <= eps, (msg or "") .. " got " .. a .. " want " .. b)
		end
		near(p(0), 0.7, 1e-6)
		near(p(19.9), 1.75, 0.01)
		near(p(20), 0.85, 1e-6) -- 2nd gear starts low again
		t.ok(p(30) > p(25), "rises within a gear")
		near(p(100), 1.75, 1e-6)
		near(p(500), 1.75, 1e-6) -- over top speed stays at the top
		near(p(-10), p(10), 1e-6) -- reverse sounds like forward
	end)
end
