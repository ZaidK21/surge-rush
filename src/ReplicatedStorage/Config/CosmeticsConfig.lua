--!strict
-- CosmeticsConfig (ModuleScript) — ReplicatedStorage/Config/CosmeticsConfig
-- Everything a player can change on a car's LOOK. Cosmetics never change stats.
-- Sources:
--   "Cash"     bought with in-game cash at the Paint Shop (a cash sink with no power)
--   "Pass"     owned by everyone with a game pass (MonetizationConfig.GamePasses[PassKey])
--   "Robux"    bought one by one with a developer product (MonetizationConfig.Products)
--   "Mastery"  unlocked on ONE car by its mastery level (TuningConfig.Mastery.Rewards)
--   "DriverPass" reward on a Driver Pass tier (DriverPassConfig)
--   "Event"    earned in a limited-time event (EventConfig), then kept forever
--   "Rank"     unlocked by reaching a rank or an Ascendant Level
--   "Streak" / "Leaderboard"  login streak / weekly leaderboard rewards
-- Paint is applied per car (each car remembers its own look).

export type Kind = "Paint" | "Finish" | "Rims" | "Underglow" | "RoofSign" | "Horn" | "Plate" | "Title"

export type Cosmetic = {
	Id: string,
	Kind: Kind,
	DisplayName: string,
	Source: string,
	Price: number?, -- cash price for "Cash"
	PassKey: string?, -- for "Pass"
	ProductKey: string?, -- for "Robux"
	Color: Color3?,
	Finish: string?, -- "Gloss" | "Metallic" | "Matte" | "Pearl" | "Chrome"
	Data: { [string]: any }?,
}

local CosmeticsConfig = {}
local C: { [string]: Cosmetic } = {}
local function add(c: Cosmetic)
	assert(C[c.Id] == nil, "Duplicate cosmetic " .. c.Id)
	C[c.Id] = c
end
local hex = Color3.fromHex

-- Solid paints: cheap, so everyone can make a car their own from hour one.
local SOLIDS = {
	{ "white", "Chalk White", "F2EFEA" }, { "graphite", "Graphite", "1E2124" }, { "concrete", "Concrete", "8A8F94" },
	{ "amber", "Signal Amber", "F2A33A" }, { "red", "Brick Red", "B0352C" }, { "blue", "Harbor Blue", "2F6FB2" },
	{ "navy", "Midnight Navy", "1F2A44" }, { "green", "Racing Green", "1F3B2E" }, { "mint", "Mint", "9ED9C3" },
	{ "yellow", "Taxi Yellow", "E8C547" }, { "orange", "Sunset Orange", "E0562F" }, { "purple", "Plum", "5B3A6B" },
	{ "pink", "Blossom", "E89BB0" }, { "sand", "Sand", "D8C7A3" }, { "sky", "Sky", "8CC4E8" }, { "black", "Jet", "0E1013" },
}
for _, p in SOLIDS do
	add({ Id = "paint_" .. p[1], Kind = "Paint", DisplayName = p[2], Source = "Cash", Price = 500, Color = hex(p[3]) })
end

-- Finishes go on top of any paint colour.
add({ Id = "finish_gloss", Kind = "Finish", DisplayName = "Gloss", Source = "Cash", Price = 0, Finish = "Gloss" })
add({ Id = "finish_metallic", Kind = "Finish", DisplayName = "Metallic", Source = "Cash", Price = 6000, Finish = "Metallic" })
add({ Id = "finish_matte", Kind = "Finish", DisplayName = "Matte", Source = "Pass", PassKey = "PaintStudio", Finish = "Matte" })
add({ Id = "finish_pearl", Kind = "Finish", DisplayName = "Pearl", Source = "Pass", PassKey = "PaintStudio", Finish = "Pearl" })
add({ Id = "finish_chrome", Kind = "Finish", DisplayName = "Chrome", Source = "DriverPass", Finish = "Chrome" })

-- Mastery cosmetics (unlocked per car)
add({ Id = "paint_satin", Kind = "Finish", DisplayName = "Satin", Source = "Mastery", Finish = "Matte" })
add({ Id = "paint_mastery_pearl", Kind = "Paint", DisplayName = "Master's Pearl", Source = "Mastery", Color = hex("F4F1EC"), Finish = "Pearl" })
add({ Id = "rims_mastery", Kind = "Rims", DisplayName = "Master Forged", Source = "Mastery", Data = { Style = "forged", Color = hex("BCBCC2") } })
add({ Id = "sign_mastery", Kind = "RoofSign", DisplayName = "Mastered Sign", Source = "Mastery", Color = hex("F2A33A"), Data = { Glow = true } })
add({ Id = "plate_custom", Kind = "Plate", DisplayName = "Custom Plate Text", Source = "Mastery", Data = { MaxChars = 7 } }) -- filtered by TextService

-- Rims
for i, r in { { "classic", "Classic 5-Spoke", 3000 }, { "mesh", "Mesh", 8000 }, { "turbine", "Turbine", 12000 }, { "deepdish", "Deep Dish", 15000 } } do
	add({ Id = "rims_" .. r[1], Kind = "Rims", DisplayName = r[2], Source = "Cash", Price = r[3], Data = { Style = r[1], Order = i } })
end

-- Underglow (night city looks great with it)
for _, u in { { "amber", "F2A33A" }, { "ice", "8CC4E8" }, { "magenta", "E0408F" }, { "lime", "9BE04A" } } do
	add({ Id = "glow_" .. u[1], Kind = "Underglow", DisplayName = "Underglow: " .. u[1], Source = "Robux", ProductKey = "Underglow_" .. u[1], Color = hex(u[2]) })
end
add({ Id = "glow_white", Kind = "Underglow", DisplayName = "Underglow: white", Source = "DriverPass", Color = hex("F2EFEA") })

-- Roof signs (the ride-hailing identity piece)
add({ Id = "sign_standard", Kind = "RoofSign", DisplayName = "Surge Rush Sign", Source = "Cash", Price = 0, Color = hex("F2A33A") })
add({ Id = "sign_ascendant", Kind = "RoofSign", DisplayName = "Ascendant Gold", Source = "Rank", Color = hex("E8C547"), Data = { Rank = 10, Glow = true } })
add({ Id = "sign_top10", Kind = "RoofSign", DisplayName = "Weekly Top 10", Source = "Leaderboard", Color = hex("FFFFFF"), Data = { Glow = true, Animated = true } })
add({ Id = "sign_streak", Kind = "RoofSign", DisplayName = "7-Day Streak", Source = "Streak", Color = hex("9ED9C3"), Data = { Glow = true } })

-- Horns
add({ Id = "horn_standard", Kind = "Horn", DisplayName = "Standard", Source = "Cash", Price = 0 })
add({ Id = "horn_vintage", Kind = "Horn", DisplayName = "Old-Timer", Source = "Cash", Price = 4000 })
add({ Id = "horn_truck", Kind = "Horn", DisplayName = "Big Rig", Source = "DriverPass" })
add({ Id = "horn_tune", Kind = "Horn", DisplayName = "Surge Jingle", Source = "Robux", ProductKey = "Horn_tune" }) -- original jingle only

-- Titles (shown over the player and on leaderboards)
add({ Id = "title_vip", Kind = "Title", DisplayName = "VIP Driver", Source = "Pass", PassKey = "VIP" })
add({ Id = "title_top10", Kind = "Title", DisplayName = "Top 10 Driver", Source = "Leaderboard" })
add({ Id = "title_legend", Kind = "Title", DisplayName = "Legend", Source = "Rank", Data = { AscendantLevel = 25 } })

-- Season 1 Driver Pass (DriverPassConfig) — Premium track unless noted.
add({ Id = "s1_sign_night", Kind = "RoofSign", DisplayName = "Night Shift Sign", Source = "DriverPass", Color = hex("6C7BFF"), Data = { Glow = true } })
add({ Id = "s1_sign_moon", Kind = "RoofSign", DisplayName = "Crescent Sign", Source = "DriverPass", Color = hex("F4F1EC"), Data = { Glow = true, Shape = "moon" } })
add({ Id = "s1_paint_neon_blue", Kind = "Paint", DisplayName = "Neon Blue", Source = "DriverPass", Color = hex("2E6BFF"), Finish = "Metallic" })
add({ Id = "s1_paint_dusk", Kind = "Paint", DisplayName = "Dusk", Source = "DriverPass", Color = hex("7A4A8C"), Finish = "Metallic" })
add({ Id = "s1_paint_aurora", Kind = "Paint", DisplayName = "Aurora", Source = "DriverPass", Color = hex("3FC7A8"), Finish = "Pearl" })
add({ Id = "s1_paint_midnight_pearl", Kind = "Paint", DisplayName = "Midnight Pearl", Source = "DriverPass", Color = hex("1A2140"), Finish = "Pearl" })
add({ Id = "s1_rims_night", Kind = "Rims", DisplayName = "Night Spoke", Source = "DriverPass", Data = { Style = "turbine", Color = hex("1E2124") } })
add({ Id = "s1_rims_chrome", Kind = "Rims", DisplayName = "Chrome Mesh", Source = "DriverPass", Data = { Style = "mesh", Color = hex("E6E8EC"), Chrome = true } })
add({ Id = "s1_glow_violet", Kind = "Underglow", DisplayName = "Underglow: violet", Source = "DriverPass", Color = hex("8A5CFF") })
add({ Id = "s1_glow_aurora", Kind = "Underglow", DisplayName = "Underglow: aurora", Source = "DriverPass", Color = hex("3FC7A8"), Data = { Animated = true } })
add({ Id = "s1_horn_siren_chime", Kind = "Horn", DisplayName = "Night Chime", Source = "DriverPass" })
add({ Id = "s1_title_nightowl", Kind = "Title", DisplayName = "Night Owl", Source = "DriverPass" })

-- District paints: found all 10 Surge coins of a district (StuntConfig, StuntService)
for _, p in {
	{ "downtown", "Skyline Silver", "C9D1DB", "Downtown", "Metallic" },
	{ "old_town", "Old Town Rose", "C7656B", "Old Town", "Gloss" },
	{ "neon_market", "Neon Magenta", "E0308F", "Neon Market", "Metallic" },
	{ "airport", "Runway Blue", "3E7FD9", "Airport", "Metallic" },
	{ "coast", "Coast Teal", "1FA6A0", "Coast", "Pearl" },
	{ "expressway", "Fast Lane Gold", "E3B23C", "Expressway Ring", "Metallic" },
} do
	add({ Id = "paint_coin_" .. p[1], Kind = "Paint", DisplayName = p[2], Source = "Collect", Color = hex(p[3]), Finish = p[5],
		Data = { District = p[1], Hint = `All 10 Surge coins in {p[4]}` } })
end

-- Special token used by LiveOpsConfig.Streak: resolved at claim time to an unowned solid paint.
CosmeticsConfig.RandomSolidPaintToken = "random_solid_paint_unowned"

CosmeticsConfig.Items = C

function CosmeticsConfig.Get(id: string): Cosmetic?
	return C[id]
end

-- Default look for a fresh car (always owned).
CosmeticsConfig.Defaults = { Finish = "finish_gloss", RoofSign = "sign_standard", Horn = "horn_standard" }

return CosmeticsConfig
