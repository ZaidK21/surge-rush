--!strict
-- CityParts (ModuleScript) — ReplicatedStorage/Shared/CityParts
-- Colours a converted city model (blender/scripts/convert_city.py) by part name, like CarParts for
-- cars. Every building comes as parts named after their role; a district palette gives each role
-- its colour, so one model fits several districts. Glass is real (Glass, see-through) with a dark
-- backing behind it; WindowLit backings glow at night (tag SR_NightGlow, LightingService).

local CollectionService = game:GetService("CollectionService")

export type Palette = { [string]: { Color3 } } -- role -> colours to pick from (one per building)

local CityParts = {}

local function hex(list: { string }): { Color3 }
	local out = {}
	for i, h in list do
		out[i] = Color3.fromHex(h)
	end
	return out
end

local BASE: Palette = {
	Wall = hex({ "D9D6D0" }),
	Trim = hex({ "3A3F47" }),
	Dark = hex({ "23262B" }),
	Accent = hex({ "B8925A" }),
	Brick = hex({ "8C4B3B" }),
	Paint = hex({ "5A6B7A" }),
	Roof = hex({ "2E3238" }),
	Plant = hex({ "4E7A45" }),
}

-- District looks: flat, dark-premium; only the roles that differ from BASE.
CityParts.Palettes = {
	downtown = { Wall = hex({ "D9D6D0", "C9CCD1", "B9BEC6", "E4E1DB" }), Trim = hex({ "3A3F47", "2F343B" }), Accent = hex({ "8E98A4" }) },
	neon_market = {
		Wall = hex({ "2E323A", "3A3540", "343B45", "40383A" }),
		Trim = hex({ "1C1F24" }),
		Dark = hex({ "141619" }),
		Accent = hex({ "FF4FA3", "3FD6E8", "9B6BFF", "FFB347" }),
	},
	old_town = {
		Brick = hex({ "8C4B3B", "9A5B4A", "7A4436", "A0674F", "6E4A3E" }),
		Paint = hex({ "2E4A6B", "2F5D50", "B98A4B", "6B2E2E", "D8CFC0", "3E4A52" }),
		Wall = hex({ "E4DCCF", "D8CFC0" }),
		Trim = hex({ "3B3A3A" }),
		Dark = hex({ "2A2726" }),
		Accent = hex({ "2F5D50", "6B2E2E", "2E4A6B" }),
	},
	coast = {
		Wall = hex({ "F2EFEA", "EAE4D8", "E8E2D6" }),
		Roof = hex({ "B5654A", "3A4B5C", "A35A43" }),
		Trim = hex({ "5E6670" }),
		Dark = hex({ "2B2E33" }),
		Accent = hex({ "C9A56A" }),
		Plant = hex({ "5E9A4A" }),
	},
	airport = { Wall = hex({ "C9CCD1", "D9D6D0" }), Trim = hex({ "5A616B" }), Dark = hex({ "2B2E33" }), Accent = hex({ "F2C230" }) },
	-- the belt between the city and the ring road
	suburbs = {
		Wall = hex({ "F2EFEA", "E8E0D2", "DCE3E6", "E9DCCB", "D8DDD2" }),
		Roof = hex({ "8E4B3A", "4A535C", "6E5A4A", "3E4F5E", "9A6A4F" }),
		Trim = hex({ "4A4F57", "5E6670" }),
		Dark = hex({ "2B2E33" }),
		Accent = hex({ "C9A56A", "7A8C6E", "A86A4F" }),
		Plant = hex({ "5E9A4A", "4E7A45" }),
	},
	industry = {
		Wall = hex({ "C9CCD1", "BFB8AC", "A9AEB5", "D2CCC0" }),
		Trim = hex({ "4C535C", "5A616B" }),
		Dark = hex({ "2B2E33", "34393F" }),
		Accent = hex({ "B5452F", "2F6A9A", "D08A2E", "3F7F6A", "8C8F94" }), -- also the shipping containers
	},
	nature = { Plant = hex({ "4E7A45", "5E9A4A", "567F3F" }), Accent = hex({ "6B4F3A" }), Dark = hex({ "5A4636" }) },
} :: { [string]: Palette }

local GLASS = Color3.fromHex("2B3A48")
local BACKING = Color3.fromHex("121417")
local LIT_DAY = Color3.fromHex("15181C")
local LIT_NIGHT = Color3.fromHex("FFE2A8")
-- Neon Market accents light up at night in their own colour
local GLOWING_ACCENTS = { neon_market = true }

-- Role of a part name: "Wall", "Wall_2" (a mesh split at the triangle limit) -> "Wall".
function CityParts.Role(name: string): string
	return string.match(name, "^(.-)_%d+$") or name
end

-- Colours every part of `model` for `district`; rng picks one colour per role for the whole building.
function CityParts.Apply(model: Instance, district: string, rng: Random)
	local pal = CityParts.Palettes[district] or {}
	local pick: { [string]: Color3 } = {}
	local function colour(role: string): Color3?
		local c = pick[role]
		if not c then
			local list = pal[role] or BASE[role]
			if not list then
				return nil
			end
			c = list[rng:NextInteger(1, #list)]
			pick[role] = c
		end
		return c
	end
	for _, d in model:GetDescendants() do
		if not d:IsA("BasePart") then
			continue
		end
		local role = CityParts.Role(d.Name)
		if d:IsA("MeshPart") then
			d.TextureID = ""
		end
		d.Reflectance = 0
		if role == "Pivot" then
			d.Transparency = 1
		elseif role == "Glass" then
			d.Color, d.Material, d.Transparency, d.Reflectance = GLASS, Enum.Material.Glass, 0.35, 0.1
			d.CastShadow = false
		elseif role == "WindowDark" or role == "WindowLit" then
			d.Color, d.Material = if role == "WindowLit" then LIT_DAY else BACKING, Enum.Material.SmoothPlastic
			d.CastShadow = false
			if role == "WindowLit" then
				d:SetAttribute("DayColor", LIT_DAY)
				d:SetAttribute("GlowColor", LIT_NIGHT)
				CollectionService:AddTag(d, "SR_NightGlow")
			end
		else
			local c = colour(role)
			if c then
				d.Color, d.Material = c, Enum.Material.SmoothPlastic
				if role == "Accent" and GLOWING_ACCENTS[district] then
					d:SetAttribute("DayColor", c)
					d:SetAttribute("GlowColor", c)
					CollectionService:AddTag(d, "SR_NightGlow")
				end
			end
		end
	end
end

return CityParts
