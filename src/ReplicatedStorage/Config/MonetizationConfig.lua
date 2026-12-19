--!strict
-- MonetizationConfig (ModuleScript) — ReplicatedStorage/Config/MonetizationConfig
-- Rules (never break these, they are why players will trust the game):
--   1. Robux never buys a rank, a class unlock, or a stat above what cash can buy.
--   2. Robux cars (events) copy their class's stat budget and can also be EARNED free
--      during their event (EventConfig). After the event they return to the shop for Robux.
--   3. Everything purchasable shows exactly what you get. No random loot boxes.
--   4. Cash packs only save time: the class gate still applies.
--
-- Ids are 0 until created on the Creator Dashboard (Monetization > Passes / Developer Products).
-- MonetizationService refuses to sell anything whose id is still 0.

export type GamePass = { Id: number, Robux: number, DisplayName: string, Description: string }
export type Product = { Id: number, Robux: number, DisplayName: string, Grant: { [string]: any } }

local MonetizationConfig = {}

-- One-time purchases.
MonetizationConfig.GamePasses = {
	VIP = { Id = 0, Robux = 399, DisplayName = "VIP Driver",
		Description = "+20% cash from trips (not EXP), the VIP Driver title and the VIP lounge at the Hub." },
	PaintStudio = { Id = 0, Robux = 249, DisplayName = "Paint Studio",
		Description = "Matte and Pearl finishes on every car you own." },
	CarRadio = { Id = 0, Robux = 99, DisplayName = "Car Radio",
		Description = "In-car radio: 3 original Surge Rush stations." }, -- tracks: tools/make_radio.py, Config/RadioConfig
	GaragePlus = { Id = 0, Robux = 149, DisplayName = "Showroom",
		Description = "Display 3 of your cars at your Hub parking spot for others to see." },
} :: { [string]: GamePass }

MonetizationConfig.VipCashBonus = 0.20

-- Repeatable purchases (developer products). Grant keys are read by MonetizationService.
MonetizationConfig.Products = {
	Cash_S = { Id = 0, Robux = 49, DisplayName = "5,000 Cash", Grant = { Cash = 5000 } },
	Cash_M = { Id = 0, Robux = 129, DisplayName = "15,000 Cash", Grant = { Cash = 15000 } },
	Cash_L = { Id = 0, Robux = 299, DisplayName = "40,000 Cash", Grant = { Cash = 40000 } },
	Cash_XL = { Id = 0, Robux = 649, DisplayName = "100,000 Cash", Grant = { Cash = 100000 } },
	Cash_XXL = { Id = 0, Robux = 1399, DisplayName = "250,000 Cash", Grant = { Cash = 250000 } },

	DriverPass_Premium = { Id = 0, Robux = 449, DisplayName = "Driver Pass: Premium", Grant = { PassPremium = true } },
	DriverPass_Bundle = { Id = 0, Robux = 999, DisplayName = "Driver Pass: Premium + 15 tiers", Grant = { PassPremium = true, PassTiers = 15 } },
	DriverPass_Tier = { Id = 0, Robux = 59, DisplayName = "Driver Pass: +1 tier", Grant = { PassTiers = 1 } },

	StreakSaver = { Id = 0, Robux = 25, DisplayName = "Streak Saver", Grant = { StreakRepair = true } },

	Underglow_amber = { Id = 0, Robux = 149, DisplayName = "Amber Underglow", Grant = { Cosmetic = "glow_amber" } },
	Underglow_ice = { Id = 0, Robux = 149, DisplayName = "Ice Underglow", Grant = { Cosmetic = "glow_ice" } },
	Underglow_magenta = { Id = 0, Robux = 149, DisplayName = "Magenta Underglow", Grant = { Cosmetic = "glow_magenta" } },
	Underglow_lime = { Id = 0, Robux = 149, DisplayName = "Lime Underglow", Grant = { Cosmetic = "glow_lime" } },
	Horn_tune = { Id = 0, Robux = 79, DisplayName = "Tune Horn", Grant = { Cosmetic = "horn_tune" } },
} :: { [string]: Product }

-- Event cars, during their event (for players who don't want to earn them) and after it.
-- Built from LiveOpsConfig.Events: key "EventCar_<vehicleId>", Id = the event's Car.ProductId.
MonetizationConfig.EventCarProducts = {} :: { [string]: Product }
do
	local LiveOpsConfig = require(script.Parent.LiveOpsConfig)
	for _, e in LiveOpsConfig.Events do
		if e.Car then
			MonetizationConfig.EventCarProducts["EventCar_" .. e.Car.Id] = {
				Id = e.Car.ProductId or 0,
				Robux = e.Car.Robux,
				DisplayName = e.Name .. " car",
				Grant = { Vehicle = e.Car.Id },
			}
		end
	end
end

-- Private servers: set the price on the Creator Dashboard (Places > Server > Private servers).
-- Suggested: 100 Robux / month. Premium Payouts are automatic (engagement-based), no setup.
MonetizationConfig.PrivateServerRobuxPerMonth = 100

function MonetizationConfig.ProductByReceiptId(productId: number): (string?, Product?)
	if productId == 0 then
		return nil, nil
	end
	for key, p in MonetizationConfig.Products do
		if p.Id == productId then
			return key, p
		end
	end
	for key, p in MonetizationConfig.EventCarProducts do
		if p.Id == productId then
			return key, p
		end
	end
	return nil, nil
end

return MonetizationConfig
