--!strict
-- VehicleConfig (ModuleScript) — ReplicatedStorage/Config/VehicleConfig
-- Dealership design (2026-12-04): every car is bought with in-game cash. Rank opens a
-- CLASS (RankConfig.UnlocksClass); inside an open class you can buy any car you can afford.
-- Robux never buys a stat advantage: Robux event cars copy their class's stat budget.
-- Prices come from tools/pacing.py (a new car every ~1-3 h early, ~5-10 h late,
-- the full launch collection in ~140 h, about 2.3x the time to reach Ascendant).
-- Names are original (real brands are debadged). Source models + credits: docs/CAR_CANDIDATES.md.

export type ClassId = "Economy" | "Comfort" | "Vintage" | "Luxury" | "Super"

export type ClassInfo = {
	DisplayName: string,
	UnlockRank: number,
	Perk: string, -- the full sentence (Store / tooltips)
	Short: string?, -- one line for the dealership: "+5% fares · police rams hurt less"
	ExpBonus: number, -- multiplies trip EXP (Vintage identity)
	FareBonus: number, -- multiplies trip fare
	VipWeight: number, -- multiplies VIP passenger odds
	HasScreen: boolean, -- false = phone GPS instead of dashboard screen
	Order: number,
}

export type Vehicle = {
	Id: string,
	DisplayName: string,
	Class: ClassId,
	Price: number, -- in-game cash; 0 = free starter
	RobuxOnly: boolean?, -- event cars: bought with Robux (MonetizationConfig), same stat budget as class
	ModelName: string, -- ServerStorage/Vehicles/<ModelName>; placeholder body is used until it exists
	Source: string, -- "Ready" (converted), "Pack" (in assets_src), "Download" (docs/CAR_CANDIDATES.md)
	-- Driving (read by the chassis controller)
	TopSpeed: number, -- studs/s
	Acceleration: number, -- studs/s^2
	BrakeForce: number,
	Handling: number, -- 0..1, steering responsiveness/grip
	Durability: number, -- HP vs police rams
	-- Passenger economy
	TipBonus: number, -- additive tip chance (0.15 = +15%)
	RatingLeniency: number, -- reduces crash/late penalties by this fraction
	Seats: number, -- passenger seats (1-3)
	DefaultPaint: Color3,
	InteriorTheme: string?, -- InteriorThemes key
	Description: string,
}

local VehicleConfig = {}

VehicleConfig.Classes = {
	Economy = { DisplayName = "Economy", Short = "cheap to tune · riders forgive bumps", UnlockRank = 1, Order = 1, ExpBonus = 1.0, FareBonus = 1.0, VipWeight = 0.5, HasScreen = true,
		Perk = "Cheap to buy and tune. Passengers forgive small bumps." },
	Comfort = { DisplayName = "Comfort & SUV", Short = "+5% fares · police rams hurt less", UnlockRank = 2, Order = 2, ExpBonus = 1.0, FareBonus = 1.05, VipWeight = 1.0, HasScreen = true,
		Perk = "Tough bodies shrug off police rams. +5% fares." },
	Vintage = { DisplayName = "Vintage", Short = "+20% EXP · lively handling · no screen", UnlockRank = 4, Order = 3, ExpBonus = 1.2, FareBonus = 1.0, VipWeight = 1.0, HasScreen = false,
		Perk = "+20% EXP on every trip and lively handling. No screen: your phone is the GPS." },
	Luxury = { DisplayName = "Luxury", Short = "bigger tips · VIPs find you 2x as often", UnlockRank = 5, Order = 4, ExpBonus = 1.0, FareBonus = 1.0, VipWeight = 2.0, HasScreen = true,
		Perk = "Bigger tips, forgiving ratings, VIP clients find you twice as often." },
	Super = { DisplayName = "Super", Short = "fastest · +10% fares on long runs · fragile", UnlockRank = 8, Order = 5, ExpBonus = 1.0, FareBonus = 1.1, VipWeight = 1.0, HasScreen = true,
		Perk = "Fastest in the city. +10% fares on long runs. Fragile in police chases." },
} :: { [ClassId]: ClassInfo }

local V: { [string]: Vehicle } = {}
local order: { string } = {}

local function add(v: Vehicle)
	assert(V[v.Id] == nil, "Duplicate vehicle id " .. v.Id)
	assert(VehicleConfig.Classes[v.Class], "Unknown class " .. v.Class)
	V[v.Id] = v
	table.insert(order, v.Id)
end

local hex = Color3.fromHex

-- ── Economy (rank 1) ─────────────────────────────────────────────────────────
add({ Id = "starter_sedan", DisplayName = "Pacer Sedan", Class = "Economy", Price = 0, ModelName = "StarterSedan", Source = "Download",
	TopSpeed = 92, Acceleration = 36, BrakeForce = 1.0, Handling = 0.70, Durability = 120, TipBonus = 0, RatingLeniency = 0.10, Seats = 3,
	DefaultPaint = hex("ECE8E1"), InteriorTheme = "ModernBlack", Description = "Honest mid-size sedan. Everybody starts here." })
add({ Id = "eco_lumo", DisplayName = "Lumo Hatch", Class = "Economy", Price = 8000, ModelName = "LumoHatch", Source = "Download",
	TopSpeed = 94, Acceleration = 38, BrakeForce = 1.0, Handling = 0.74, Durability = 110, TipBonus = 0, RatingLeniency = 0.12, Seats = 3,
	DefaultPaint = hex("3E7CB1"), InteriorTheme = "ModernBlack", Description = "Boxy 90s hatch. Tiny, tough, surprisingly roomy." })
add({ Id = "eco_mareva", DisplayName = "Mareva Saloon", Class = "Economy", Price = 12000, ModelName = "MarevaSaloon", Source = "Download",
	TopSpeed = 96, Acceleration = 38, BrakeForce = 1.0, Handling = 0.70, Durability = 140, TipBonus = 0.02, RatingLeniency = 0.12, Seats = 3,
	DefaultPaint = hex("8C2F2B"), InteriorTheme = "ModernBlack", Description = "The city's favourite budget cab. Built to last." })
add({ Id = "eco_sprite", DisplayName = "Sprite Type-S", Class = "Economy", Price = 17000, ModelName = "SpriteTypeS", Source = "Download",
	TopSpeed = 100, Acceleration = 42, BrakeForce = 1.1, Handling = 0.80, Durability = 100, TipBonus = 0, RatingLeniency = 0.08, Seats = 3,
	DefaultPaint = hex("F2EFEA"), InteriorTheme = "ModernBlack", Description = "Revvy hot hatch. Beats the ETA in tight streets." })
add({ Id = "eco_kaze", DisplayName = "Kaze Sedan", Class = "Economy", Price = 23000, ModelName = "KazeSedan", Source = "Download",
	TopSpeed = 100, Acceleration = 41, BrakeForce = 1.05, Handling = 0.76, Durability = 125, TipBonus = 0.04, RatingLeniency = 0.12, Seats = 3,
	DefaultPaint = hex("C23B2E"), InteriorTheme = "ModernBlack", Description = "Modern compact sedan. Quiet, sharp, well liked." })

-- ── Comfort & SUV (rank 2) ───────────────────────────────────────────────────
add({ Id = "com_trailo", DisplayName = "Trailo", Class = "Comfort", Price = 30000, ModelName = "Trailo", Source = "Download",
	TopSpeed = 100, Acceleration = 38, BrakeForce = 1.0, Handling = 0.68, Durability = 190, TipBonus = 0.04, RatingLeniency = 0.15, Seats = 3,
	DefaultPaint = hex("8A8F94"), InteriorTheme = "ModernBlack", Description = "Compact SUV. Sits high, takes hits." })
add({ Id = "com_nordvik", DisplayName = "Nordvik Estate", Class = "Comfort", Price = 38000, ModelName = "NordvikEstate", Source = "Download",
	TopSpeed = 110, Acceleration = 46, BrakeForce = 1.1, Handling = 0.78, Durability = 160, TipBonus = 0.05, RatingLeniency = 0.15, Seats = 3,
	DefaultPaint = hex("2F6FB2"), InteriorTheme = "ModernBlack", Description = "Fast family estate. Sleeper speed." })
add({ Id = "com_volta", DisplayName = "Volta Q", Class = "Comfort", Price = 47000, ModelName = "VoltaQ", Source = "Download",
	TopSpeed = 106, Acceleration = 48, BrakeForce = 1.05, Handling = 0.72, Durability = 180, TipBonus = 0.07, RatingLeniency = 0.18, Seats = 3,
	DefaultPaint = hex("6E7378"), InteriorTheme = "ModernNavy", Description = "Silent electric crossover. Instant torque." })
add({ Id = "com_ostra", DisplayName = "Ostra E", Class = "Comfort", Price = 57000, ModelName = "OstraE", Source = "Ready",
	TopSpeed = 108, Acceleration = 44, BrakeForce = 1.05, Handling = 0.74, Durability = 170, TipBonus = 0.09, RatingLeniency = 0.22, Seats = 3,
	DefaultPaint = hex("1E2124"), InteriorTheme = "ModernBrown", Description = "Executive saloon. Smooth enough to nap in." })
add({ Id = "com_bastion", DisplayName = "Bastion X", Class = "Comfort", Price = 68000, ModelName = "BastionX", Source = "Ready",
	TopSpeed = 104, Acceleration = 42, BrakeForce = 1.0, Handling = 0.66, Durability = 230, TipBonus = 0.08, RatingLeniency = 0.22, Seats = 3,
	DefaultPaint = hex("2A2D33"), InteriorTheme = "ModernBrown", Description = "Full-size SUV. The police bounce off it." })

-- ── Vintage (rank 4): +20% EXP, lively handling, phone GPS ──────────────────
add({ Id = "vin_stalwart", DisplayName = "Stalwart 38", Class = "Vintage", Price = 70000, ModelName = "Stalwart38", Source = "Pack",
	TopSpeed = 98, Acceleration = 36, BrakeForce = 0.9, Handling = 0.82, Durability = 170, TipBonus = 0.06, RatingLeniency = 0.15, Seats = 3,
	DefaultPaint = hex("1F3B2E"), InteriorTheme = "VintageTan", Description = "1930s grand tourer. Everyone waves." })
add({ Id = "vin_sakura", DisplayName = "Sakura 240", Class = "Vintage", Price = 85000, ModelName = "Sakura240", Source = "Pack",
	TopSpeed = 108, Acceleration = 44, BrakeForce = 1.0, Handling = 0.88, Durability = 120, TipBonus = 0.04, RatingLeniency = 0.12, Seats = 3,
	DefaultPaint = hex("E8C547"), InteriorTheme = "VintageTan", Description = "70s coupe that dances through corners." })
add({ Id = "vin_kessel88", DisplayName = "Kessel 88", Class = "Vintage", Price = 100000, ModelName = "Kessel88", Source = "Pack",
	TopSpeed = 112, Acceleration = 48, BrakeForce = 1.1, Handling = 0.92, Durability = 120, TipBonus = 0.04, RatingLeniency = 0.12, Seats = 3,
	DefaultPaint = hex("F2EFEA"), InteriorTheme = "VintageTan", Description = "80s touring legend. Pure handling." })
add({ Id = "vin_ember", DisplayName = "Ember 455", Class = "Vintage", Price = 120000, ModelName = "Ember455", Source = "Pack",
	TopSpeed = 118, Acceleration = 50, BrakeForce = 0.95, Handling = 0.80, Durability = 150, TipBonus = 0.05, RatingLeniency = 0.12, Seats = 3,
	DefaultPaint = hex("B0352C"), InteriorTheme = "VintageTan", Description = "Big-block muscle. Loud and proud." })
add({ Id = "vin_stallion", DisplayName = "Stallion 67", Class = "Vintage", Price = 140000, ModelName = "Stallion67", Source = "Pack",
	TopSpeed = 120, Acceleration = 52, BrakeForce = 1.0, Handling = 0.84, Durability = 140, TipBonus = 0.06, RatingLeniency = 0.14, Seats = 3,
	DefaultPaint = hex("2C4E7A"), InteriorTheme = "VintageTan", Description = "The fastback every movie chase wants." })

-- ── Luxury (rank 5): tips, leniency, VIPs ────────────────────────────────────
add({ Id = "lux_gourami", DisplayName = "Gourami", Class = "Luxury", Price = 110000, ModelName = "Gourami", Source = "Download",
	TopSpeed = 112, Acceleration = 44, BrakeForce = 1.0, Handling = 0.72, Durability = 160, TipBonus = 0.15, RatingLeniency = 0.28, Seats = 3,
	DefaultPaint = hex("F2EFEA"), InteriorTheme = "ModernBrown", Description = "A V12 saloon from an independent coachbuilder." })
add({ Id = "lux_liberty", DisplayName = "Liberty V", Class = "Luxury", Price = 140000, ModelName = "LibertyV", Source = "Download",
	TopSpeed = 118, Acceleration = 50, BrakeForce = 1.1, Handling = 0.78, Durability = 150, TipBonus = 0.16, RatingLeniency = 0.28, Seats = 3,
	DefaultPaint = hex("C0452C"), InteriorTheme = "ModernBlack", Description = "Sporty luxury sedan. Business up front, fun underneath." })
add({ Id = "lux_kessel_s5", DisplayName = "Kessel S5", Class = "Luxury", Price = 175000, ModelName = "KesselS5", Source = "Download",
	TopSpeed = 126, Acceleration = 58, BrakeForce = 1.2, Handling = 0.82, Durability = 150, TipBonus = 0.17, RatingLeniency = 0.28, Seats = 3,
	DefaultPaint = hex("1E2124"), InteriorTheme = "ModernBlack", Description = "Super-saloon. Late for the airport? Not any more." })
add({ Id = "lux_regent", DisplayName = "Regent S", Class = "Luxury", Price = 215000, ModelName = "RegentS", Source = "Pack",
	TopSpeed = 116, Acceleration = 48, BrakeForce = 1.1, Handling = 0.74, Durability = 180, TipBonus = 0.22, RatingLeniency = 0.32, Seats = 3,
	DefaultPaint = hex("2A2D33"), InteriorTheme = "ModernBrown", Description = "Chauffeur-grade limousine. VIPs ask for it by name." })
add({ Id = "lux_ashcombe", DisplayName = "Ashcombe", Class = "Luxury", Price = 260000, ModelName = "Ashcombe", Source = "Download",
	TopSpeed = 118, Acceleration = 50, BrakeForce = 1.1, Handling = 0.72, Durability = 190, TipBonus = 0.25, RatingLeniency = 0.35, Seats = 3,
	DefaultPaint = hex("14161A"), InteriorTheme = "ModernBrown", Description = "The quietest car in the city. Tips flow." })

-- ── Super (rank 8): speed ────────────────────────────────────────────────────
add({ Id = "sup_lithe", DisplayName = "Lithe S", Class = "Super", Price = 280000, ModelName = "LitheS", Source = "Download",
	TopSpeed = 138, Acceleration = 64, BrakeForce = 1.3, Handling = 0.95, Durability = 80, TipBonus = 0.06, RatingLeniency = 0.10, Seats = 1,
	DefaultPaint = hex("E0562F"), InteriorTheme = "ModernBlack", Description = "Featherweight roadster. Corners like it's on rails." })
add({ Id = "sup_falke", DisplayName = "Falke GT", Class = "Super", Price = 340000, ModelName = "FalkeGT", Source = "Download",
	TopSpeed = 146, Acceleration = 68, BrakeForce = 1.35, Handling = 0.92, Durability = 85, TipBonus = 0.07, RatingLeniency = 0.10, Seats = 1,
	DefaultPaint = hex("E07A2F"), InteriorTheme = "ModernBlack", Description = "Track-bred rear-engine icon." })
add({ Id = "sup_apex", DisplayName = "Apex R", Class = "Super", Price = 400000, ModelName = "ApexR", Source = "Download",
	TopSpeed = 152, Acceleration = 70, BrakeForce = 1.35, Handling = 0.88, Durability = 90, TipBonus = 0.08, RatingLeniency = 0.12, Seats = 1,
	DefaultPaint = hex("E8B530"), InteriorTheme = "ModernBlack", Description = "Mid-engine V10. All-wheel grip, all-day speed." })
add({ Id = "sup_vireo", DisplayName = "Vireo P", Class = "Super", Price = 470000, ModelName = "VireoP", Source = "Pack",
	TopSpeed = 160, Acceleration = 76, BrakeForce = 1.4, Handling = 0.90, Durability = 85, TipBonus = 0.10, RatingLeniency = 0.12, Seats = 1,
	DefaultPaint = hex("F2A33A"), InteriorTheme = "ModernBlack", Description = "Hybrid hypercar. The fastest fare in town." })

-- ── Event cars (RobuxOnly = shop route; also earnable free during their event) ────
-- Special editions of existing models: unique livery, rims and roof sign, so each event
-- adds a car without a new conversion. Stats sit inside their class budget.
add({ Id = "evt_ribbon", DisplayName = "Pacer Ribbon Edition", Class = "Economy", Price = 0, RobuxOnly = true, ModelName = "StarterSedan", Source = "Download",
	TopSpeed = 98, Acceleration = 40, BrakeForce = 1.05, Handling = 0.76, Durability = 125, TipBonus = 0.03, RatingLeniency = 0.12, Seats = 3,
	DefaultPaint = hex("F2A33A"), InteriorTheme = "ModernNavy", Description = "Launch edition in Surge amber, with ribbon decals." })
add({ Id = "evt_nightowl", DisplayName = "Kessel S5 Night Owl", Class = "Luxury", Price = 0, RobuxOnly = true, ModelName = "KesselS5", Source = "Download",
	TopSpeed = 124, Acceleration = 56, BrakeForce = 1.2, Handling = 0.80, Durability = 150, TipBonus = 0.17, RatingLeniency = 0.28, Seats = 3,
	DefaultPaint = hex("1A2140"), InteriorTheme = "ModernNavy", Description = "Season 1 Premium reward. Midnight pearl, violet glow." })

VehicleConfig.Vehicles = V
VehicleConfig.Order = order -- dealership display order

function VehicleConfig.Get(id: string): Vehicle?
	return V[id]
end

function VehicleConfig.ClassOf(id: string): ClassInfo?
	local v = V[id]
	return v and VehicleConfig.Classes[v.Class] or nil
end

-- True if this rank has opened the car's class.
function VehicleConfig.ClassUnlocked(classId: ClassId, rank: number): boolean
	local c = VehicleConfig.Classes[classId]
	return c ~= nil and rank >= c.UnlockRank
end

function VehicleConfig.ByClass(classId: ClassId): { Vehicle }
	local out = {}
	for _, id in order do
		if V[id].Class == classId then
			table.insert(out, V[id])
		end
	end
	return out
end

return VehicleConfig
