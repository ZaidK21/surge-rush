--!strict
-- PassengerConfig (ModuleScript) — ReplicatedStorage/Config/PassengerConfig
-- To add a new passenger type: add ONE entry below. No core script changes.
-- Optional custom behaviour: set Behavior = "ModuleName" and add a module in
-- ServerScriptService/PassengerBehaviors exposing OnPickup/OnTick/OnDropoff hooks.

export type Category = "Standard" | "Special" | "Criminal"

export type PassengerType = {
	Id: string,
	DisplayName: string,
	Category: Category,
	MinRank: number,
	Weight: number, -- relative spawn weight among eligible types
	PayoutMultiplier: number,
	ExpMultiplier: number,
	EtaFactor: number, -- < 1 = tighter deadline
	TipChance: number,
	TipRange: { number }, -- {min, max} as fraction of fare
	RatingStrictness: number, -- multiplies crash/late penalties
	PhoneColor: Color3, -- accent colour on the phone order card
	TriggersPolice: boolean?,
	Behavior: string?,
	MaxRiders: number?, -- party size cap (default 3; the car's seats cap it too)
}

local P: { PassengerType } = {
	{ Id = "standard", DisplayName = "Commuter", Category = "Standard", MinRank = 1, Weight = 100,
		PayoutMultiplier = 1.0, ExpMultiplier = 1.0, EtaFactor = 1.0, TipChance = 0.20, TipRange = { 0.05, 0.15 },
		RatingStrictness = 1.0, PhoneColor = Color3.fromRGB(46, 170, 90) },

	{ Id = "airport_rush", DisplayName = "Airport Rush", Category = "Special", MinRank = 3, Weight = 15, -- Airport unlocks at rank 3
		PayoutMultiplier = 1.6, ExpMultiplier = 1.4, EtaFactor = 0.75, TipChance = 0.50, TipRange = { 0.10, 0.30 },
		RatingStrictness = 1.5, PhoneColor = Color3.fromRGB(240, 150, 30), Behavior = "UrgentTimer" },

	{ Id = "vip", DisplayName = "VIP Client", Category = "Special", MinRank = 3, Weight = 8,
		PayoutMultiplier = 2.2, ExpMultiplier = 1.5, EtaFactor = 1.1, TipChance = 0.70, TipRange = { 0.20, 0.50 },
		RatingStrictness = 2.0, PhoneColor = Color3.fromRGB(200, 165, 60), MaxRiders = 1 },

	{ Id = "mystery_tipper", DisplayName = "Mystery Rider", Category = "Special", MinRank = 1, Weight = 6,
		PayoutMultiplier = 0.9, ExpMultiplier = 1.0, EtaFactor = 1.0, TipChance = 1.0, TipRange = { 0.0, 1.5 },
		RatingStrictness = 1.0, PhoneColor = Color3.fromRGB(130, 90, 210) },

	{ Id = "bank_robber", DisplayName = "Getaway Job", Category = "Criminal", MinRank = 2, Weight = 0, -- weight 0: only via criminal roll
		PayoutMultiplier = 4.0, ExpMultiplier = 3.0, EtaFactor = 1.3, TipChance = 0, TipRange = { 0, 0 },
		RatingStrictness = 0, PhoneColor = Color3.fromRGB(210, 40, 50), TriggersPolice = true, Behavior = "Getaway", MaxRiders = 2 },
}

local PassengerConfig = {}
PassengerConfig.Types = P

-- Rider moods: a twist on some rides (not getaways or the first trip), shown on the order card.
-- Each pays a bonus at the drop-off on top of the normal tip (TripMath.MoodBonus), shares of the fare:
--   EarlyTip: x how much sooner than the ETA you arrive (0.5 = arrive at 60% of the ETA: +20%)
--   CleanTip: a ride with no crashes; StuntTip: a stunt during the ride (instead of StuntTip below)
--   EtaFactor and Strictness tighten the ride's ETA and rating.
export type Mood = { Id: string, Label: string, Line: string, Weight: number, EtaFactor: number?, Strictness: number?,
	EarlyTip: number?, CleanTip: number?, StuntTip: number? }
PassengerConfig.MoodChance = 0.4
PassengerConfig.Moods = {
	{ Id = "Rush", Label = "In a hurry", Line = "Get there early for a bigger tip", Weight = 1, EtaFactor = 0.85, EarlyTip = 0.5 },
	{ Id = "Queasy", Label = "Car-sick", Line = "No bumps for a bigger tip", Weight = 1, Strictness = 1.5, CleanTip = 0.2 },
	{ Id = "Showoff", Label = "Thrill seeker", Line = "Pull a stunt for a big tip", Weight = 1, StuntTip = 0.3 },
} :: { Mood }
-- Any rider: the first stunt (jump, drift, near miss) during a ride adds this share of the fare,
-- paid at the drop-off. Not limited by the stunt bonus cooldown; once per ride.
PassengerConfig.StuntTip = 0.1

local byId: { [string]: PassengerType } = {}
for _, t in P do
	assert(byId[t.Id] == nil, "Duplicate passenger id " .. t.Id)
	byId[t.Id] = t
end

function PassengerConfig.Get(id: string): PassengerType?
	return byId[id]
end

function PassengerConfig.Eligible(rank: number, category: Category?): { PassengerType }
	local out = {}
	for _, t in P do
		if t.MinRank <= rank and (category == nil or t.Category == category) then
			table.insert(out, t)
		end
	end
	return out
end

return PassengerConfig
