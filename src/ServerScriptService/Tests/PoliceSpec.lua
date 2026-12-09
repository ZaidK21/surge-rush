--!nonstrict
-- PoliceSpec — the chase rules in Services/PoliceService: heat levels, escape by staying out of
-- sight, bust by being slow next to the police. Studio only (Tests/RunAll).

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local PoliceService = require(ServerScriptService.Services.PoliceService)
local P = require(ReplicatedStorage.Config.PoliceConfig)
local GameConfig = require(ReplicatedStorage.Config.GameConfig)

local function run(s, seconds: number, seen: boolean, cornered: boolean): string?
	local out = nil
	for _ = 1, math.round(seconds * 10) do
		out = out or PoliceService.Judge(s, 0.1, seen, cornered)
	end
	return out
end

return function(t)
	t.test("police: heat rises with time in sight, capped at 3", function()
		t.eq(PoliceService.HeatFor(0), 1)
		t.eq(PoliceService.HeatFor(P.HeatRiseSeconds - 0.1), 1)
		t.eq(PoliceService.HeatFor(P.HeatRiseSeconds), 2)
		t.eq(PoliceService.HeatFor(1e6), #P.Heat)
		t.eq(#P.Heat, 3)
		for i = 2, #P.Heat do
			t.ok(P.Heat[i].Cars >= P.Heat[i - 1].Cars and P.Heat[i].Roadblocks >= P.Heat[i - 1].Roadblocks, "never fewer police at more heat")
		end
	end)

	t.test("police: escape = out of sight for LoseSightSeconds (longer before the first sighting)", function()
		local s = PoliceService.NewState()
		t.eq(run(s, P.LoseSightSeconds + 0.5, false, false), nil, "the start grace")
		t.eq(run(s, P.StartGraceSeconds, false, false), "Escaped")
		s = PoliceService.NewState()
		run(s, 1, true, false)
		t.eq(run(s, P.LoseSightSeconds - 0.5, false, false), nil)
		run(s, 0.1, true, false) -- spotted again: the count starts over
		t.eq(run(s, P.LoseSightSeconds - 0.5, false, false), nil)
		t.eq(run(s, 1, false, false), "Escaped")
	end)

	t.test("police: busted only after BustSeconds cornered in a row", function()
		local s = PoliceService.NewState()
		t.eq(run(s, GameConfig.Criminal.BustSeconds - 0.5, true, true), nil)
		run(s, 0.1, true, false) -- pulled away for a moment
		t.eq(run(s, GameConfig.Criminal.BustSeconds - 0.5, true, true), nil)
		t.eq(run(s, 1, true, true), "Busted")
	end)

	t.test("getaway jobs are on now that police exist", function()
		t.eq(GameConfig.Criminal.OffersEnabled, true)
	end)
end
