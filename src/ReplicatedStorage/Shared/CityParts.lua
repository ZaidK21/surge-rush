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

-- District looks: flat colours, each district its own family; only the roles that differ from BASE.
CityParts.Palettes = {
	-- light towers with tinted facades (sky, sage, sand, terracotta, slate blue) and coloured fins
	downtown = {
		Wall = hex({ "E4E1DB", "A9CBE3", "B9D4B0", "E8C890", "DDA085", "8FB0D4", "C9CCD1", "E8D2B8" }),
		Trim = hex({ "3A3F47", "2F343B", "34485C" }),
		Accent = hex({ "2EC4B6", "FF6F61", "F2B33D", "4F7CAC", "8E98A4" }),
		Paint = hex({ "4F7CAC", "2E8A7E", "C8553D", "5A6B7A" }),
	},
	-- deep saturated walls (plum, wine, petrol, indigo) so the neon reads by day as well
	neon_market = {
		Wall = hex({ "3B2B4A", "4A2A3A", "1F3B47", "2B3155", "3A3540", "45303F", "24404A" }),
		Trim = hex({ "1C1F24", "2A1F33" }),
		Dark = hex({ "141619" }),
		Accent = hex({ "FF4FA3", "3FD6E8", "9B6BFF", "FFB347", "FF6F61", "2EC4B6" }),
		Paint = hex({ "6B2E5A", "2E5A6B", "5A3E8C" }),
	},
	old_town = {
		Brick = hex({ "8C4B3B", "9A5B4A", "7A4436", "A0674F", "6E4A3E", "B0603F" }),
		Paint = hex({ "2E4A6B", "2F5D50", "D9A441", "8E3B3B", "E8DCC4", "3E6E8E", "C46A4A", "6E8B5A" }),
		Wall = hex({ "E4DCCF", "D8CFC0", "EFD9B4", "E7C6B5", "CFDCCB" }),
		Trim = hex({ "3B3A3A" }),
		Dark = hex({ "2A2726" }),
		Accent = hex({ "2F5D50", "8E3B3B", "2E4A6B", "D9A441" }),
	},
	-- seaside pastels (shell pink, butter, sea foam, sky) under terracotta and slate roofs
	coast = {
		Wall = hex({ "F2EFEA", "F6D6CC", "F7E6B5", "CDE8DF", "D2E3F2", "F3DCC2", "E8E2D6" }),
		Roof = hex({ "B5654A", "3A4B5C", "A35A43", "2F7F8A", "C77B4F" }),
		Trim = hex({ "5E6670", "FFFFFF", "3E6E8E" }),
		Dark = hex({ "2B2E33" }),
		Accent = hex({ "C9A56A", "2EC4B6", "FF6F61", "3E6E8E" }),
		Plant = hex({ "5E9A4A" }),
	},
	airport = { Wall = hex({ "C9CCD1", "D9D6D0" }), Trim = hex({ "5A616B" }), Dark = hex({ "2B2E33" }), Accent = hex({ "F2C230" }) },
	-- the belt between the city and the ring road
	suburbs = {
		Wall = hex({ "F2EFEA", "E8E0D2", "DCE3E6", "E9DCCB", "D8DDD2", "F3D9C9", "F2E5B8", "D5E6D8", "D6DFEE", "EBD3DC" }),
		Roof = hex({ "8E4B3A", "4A535C", "6E5A4A", "3E4F5E", "9A6A4F", "2F6A73", "7A3E3E" }),
		Trim = hex({ "4A4F57", "5E6670", "FFFFFF" }),
		Dark = hex({ "2B2E33" }),
		Accent = hex({ "C9A56A", "7A8C6E", "A86A4F", "3E6E8E", "C8553D", "2E8A7E" }),
		Plant = hex({ "5E9A4A", "4E7A45" }),
	},
	industry = {
		Wall = hex({ "C9CCD1", "BFB8AC", "A9AEB5", "D2CCC0" }),
		Trim = hex({ "4C535C", "5A616B" }),
		Dark = hex({ "2B2E33", "34393F" }),
		Accent = hex({ "B5452F", "2F6A9A", "D08A2E", "3F7F6A", "8C8F94" }), -- also the shipping containers
	},
	nature = { Plant = hex({ "4E7A45", "5E9A4A", "567F3F" }), Accent = hex({ "6B4F3A" }), Dark = hex({ "5A4636" }) },
	pine = { Plant = hex({ "2F5E3C", "36693F", "2B5638" }), Accent = hex({ "5A4334" }) },
	birch = { Plant = hex({ "8DBA58", "9CC566", "7FAF50", "D9A441" }), Accent = hex({ "E8E4D8" }), Dark = hex({ "3B3B3B" }) },
	bush = { Plant = hex({ "4F8A43", "5C9A4C", "467A3E" }), Accent = hex({ "E8556D", "F2C14E", "F4F1EA", "C06BB5" }) },
	-- landmarks (build_landmarks.py): Paint is each one's signature colour, Accent its sign band
	hospital = { Wall = hex({ "F4F6F8" }), Trim = hex({ "2E8A7E" }), Paint = hex({ "D63A3A" }), Accent = hex({ "F4F6F8" }), Roof = hex({ "C9CCD1" }), Dark = hex({ "3A3F47" }) },
	police = { Wall = hex({ "E4E1DB" }), Trim = hex({ "34485C" }), Paint = hex({ "2F5DA8" }), Accent = hex({ "2F5DA8" }) },
	fire = { Wall = hex({ "E8DCC4" }), Trim = hex({ "3B3A3A" }), Paint = hex({ "C8302F" }), Accent = hex({ "C8302F" }) },
	school = { Brick = hex({ "9A5B4A" }), Wall = hex({ "E4DCCF" }), Trim = hex({ "F2EFEA" }), Paint = hex({ "2F5D50" }), Accent = hex({ "2F5D50" }), Dark = hex({ "2A2726" }) },
	clock = { Brick = hex({ "8C4B3B" }), Wall = hex({ "D8CFC0" }), Trim = hex({ "F2EFEA" }), Dark = hex({ "2A2726" }) },
	stadium = { Wall = hex({ "E4E1DB" }), Trim = hex({ "F4F6F8" }), Paint = hex({ "2EC4B6" }), Plant = hex({ "5E9A4A" }), Roof = hex({ "3A4B5C" }), Dark = hex({ "3A3F47" }), Accent = hex({ "F2B33D" }) },
	ferris = { Wall = hex({ "D8CFC0" }), Trim = hex({ "F4F6F8" }), Paint = hex({ "FF6F61" }), Dark = hex({ "3A3F47" }), Accent = hex({ "F2B33D" }) },
} :: { [string]: Palette }

-- Surface textures: Roblox materials are tinted by the part colour, so the palettes still decide the look.
local ROLE_MATERIAL: { [string]: Enum.Material } = { Brick = Enum.Material.Brick, Roof = Enum.Material.Slate }
local WALL_MATERIAL: { [string]: Enum.Material } = {
	old_town = Enum.Material.Plaster,
	coast = Enum.Material.Plaster,
	suburbs = Enum.Material.Plaster,
	industry = Enum.Material.Concrete,
	airport = Enum.Material.Concrete,
	stadium = Enum.Material.Concrete,
}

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
				d.Color = c
				d.Material = ROLE_MATERIAL[role] or (role == "Wall" and WALL_MATERIAL[district]) or Enum.Material.SmoothPlastic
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
