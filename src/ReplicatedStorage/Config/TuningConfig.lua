--!strict
-- TuningConfig (ModuleScript) — ReplicatedStorage/Config/TuningConfig
-- Cash buys cars (VehicleConfig), tuning (here) and cosmetics (CosmeticsConfig).
-- Mastery levels come from driving a car and unlock that car's cosmetics.
--
-- Price of next level = floor(BaseCost[class] * CostGrowth ^ owned)
-- Level 1 ≈ 3 min of income at the class's unlock rank; level 10 ≈ 45 min.
-- Maxing all 3 categories on one car ≈ 8 h of income at that rank.
-- Max bonuses stay below the gap to the next class, so new cars still feel better.

local TuningConfig = {}

TuningConfig.CostGrowth = 1.35
TuningConfig.MaxLevel = 10

-- Indexed by the vehicle's class.
TuningConfig.BaseCost = { Economy = 600, Comfort = 700, Vintage = 850, Luxury = 950, Super = 1250 }

TuningConfig.Categories = {
	Engine = { DisplayName = "Engine", PerLevel = { TopSpeed = 0.010, Acceleration = 0.012 } }, -- max +10% / +12%
	Armor = { DisplayName = "Armor", PerLevel = { Durability = 0.04 } }, -- max +40%
	Comfort = { DisplayName = "Comfort", PerLevel = { TipBonus = 0.01, RatingLeniency = 0.01 } }, -- max +0.10 each
}

function TuningConfig.PriceFor(classId: string, owned: number): number?
	if owned >= TuningConfig.MaxLevel then
		return nil
	end
	local base = TuningConfig.BaseCost[classId]
	if not base then
		return nil
	end
	return math.floor(base * TuningConfig.CostGrowth ^ owned)
end

-- Mastery: earned per car by driving it. MXP per trip = 1 + km driven on that trip.
-- Level n -> n+1 needs floor(25 * 1.12^(n-1)) MXP. Level 20 ≈ 20 h in that car.
TuningConfig.Mastery = {
	MaxLevel = 20,
	BaseMxp = 25,
	Growth = 1.12,
	-- Every 2 levels pays something (CosmeticsConfig ids, unlocked for THIS car only),
	-- so driving many cars is rewarded, not just the best one.
	Rewards = {
		[2] = { Kind = "Cash", Amount = 1500 },
		[4] = { Kind = "Cosmetic", Id = "paint_satin" },
		[6] = { Kind = "Cosmetic", Id = "plate_custom" },
		[8] = { Kind = "PassXp", Amount = 600 },
		[10] = { Kind = "Perk", Stat = "TipBonus", Value = 0.03 },
		[12] = { Kind = "Cosmetic", Id = "rims_mastery" },
		[14] = { Kind = "Cosmetic", Id = "sign_mastery" },
		[16] = { Kind = "PassXp", Amount = 1200 },
		[18] = { Kind = "Cosmetic", Id = "paint_mastery_pearl" },
		[20] = { Kind = "Badge", Id = "mastered" }, -- gold plate frame, shown in the lobby showroom
	},
}

function TuningConfig.MxpToNext(level: number): number
	return math.floor(TuningConfig.Mastery.BaseMxp * TuningConfig.Mastery.Growth ^ (level - 1))
end

return TuningConfig
