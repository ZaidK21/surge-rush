--!nonstrict
-- LightingSpec — the rain overlay in Services/LightingService. Studio only (Tests/RunAll).

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local LightingConfig = require(ReplicatedStorage.Config.LightingConfig)
local LightingService = require(ServerScriptService.Services.LightingService)

return function(t)
	t.test("lighting: dry presets pass through unchanged", function()
		local p = LightingConfig.Presets.Day
		t.eq(LightingService.Compose(p, false), p)
	end)

	t.test("lighting: rain darkens, greys and lights up any time of day without touching the preset", function()
		for name, p in LightingConfig.Presets do
			local wet = LightingService.Compose(p, true)
			t.ok(wet.Brightness < p.Brightness, name .. " darker")
			t.eq(wet.ClockTime, p.ClockTime, name .. " keeps its time")
			t.eq(wet.StreetLightsOn, true, name .. " lights on")
			t.eq(wet.SunRays.Intensity, 0, name .. " no sun rays")
			t.eq(wet.Atmosphere.Density, LightingConfig.Rain.Atmosphere.Density)
			t.ok(wet.ColorCorrection.Saturation < p.ColorCorrection.Saturation, name .. " less saturated")
			t.eq(wet.CloudColor, p.CloudColor:Lerp(LightingConfig.Rain.Grey, LightingConfig.Rain.GreyMix), name .. " grey clouds")
		end
		t.eq(LightingConfig.Presets.Night.Atmosphere.Density, 0.32) -- Compose cloned, never wrote into the config
	end)
end
