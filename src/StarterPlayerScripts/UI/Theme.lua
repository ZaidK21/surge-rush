--!strict
-- Theme (ModuleScript) — StarterPlayerScripts/UI/Theme
-- The one place for UI colours and fonts (spec: docs/ui/dealership_v2.html, STYLE_GUIDE.md).
-- Every screen — menu pages, HUD, phone, toasts — reads from here, so they always match.
--
-- Surfaces, darkest to lightest: Ink (backdrop) < Graphite < Card < Card2 < Raised.
-- Text: OffWhite (primary) > Sub (secondary) > Mute (hints, disabled).
-- Lines are OffWhite at LineT / Line2T transparency (Roblox has no rgba colours).
-- One accent: Amber (money, the active thing, the GPS route). Mint = gains, Red = losses / errors.

local BUILDER = "rbxasset://fonts/families/BuilderSans.json"
local GOTHAM = "rbxasset://fonts/families/GothamSSm.json"

local Theme = {
	-- Surfaces
	Ink = Color3.fromHex("0E1013"),
	Graphite = Color3.fromHex("1E2124"),
	Card = Color3.fromHex("202428"),
	Card2 = Color3.fromHex("262A2F"),
	Raised = Color3.fromHex("2C3136"),
	Modal = Color3.fromHex("1B1E22"),

	-- Text
	OffWhite = Color3.fromHex("F2EFEA"),
	Sub = Color3.fromHex("B4B8BD"),
	Mute = Color3.fromHex("8E9398"),
	Concrete = Color3.fromHex("8A8F94"), -- brand grey (kept for older code; prefer Sub / Mute for text)

	-- Accents
	Amber = Color3.fromHex("F2A33A"),
	AmberHover = Color3.fromHex("FFB653"),
	AmberDim = Color3.fromHex("8A6230"),
	Red = Color3.fromHex("E0685F"),
	Mint = Color3.fromHex("8FD9BE"),
	Premium = Color3.fromHex("8A5CFF"),
	PremiumText = Color3.fromHex("B9A2FF"),

	-- Lines (OffWhite at these transparencies)
	LineT = 0.9,
	Line2T = 0.82,

	-- Map
	RoadOnMap = Color3.fromHex("5B5E6B"),
	MapBackground = Color3.fromHex("15171A"),
	MapBuilding = Color3.fromHex("2A2D33"),
	MapPark = Color3.fromHex("243A2A"),
	MapWater = Color3.fromHex("1C2E44"),

	-- Fonts. Display = big italic headings, car names, prices on buttons. Everything else BuilderSans.
	Display = Font.new(GOTHAM, Enum.FontWeight.Heavy, Enum.FontStyle.Italic),
	Body = Font.new(BUILDER, Enum.FontWeight.Regular),
	Medium = Font.new(BUILDER, Enum.FontWeight.Medium),
	SemiBold = Font.new(BUILDER, Enum.FontWeight.SemiBold),
	Bold = Font.new(BUILDER, Enum.FontWeight.Bold),
	Heavy = Font.new(BUILDER, Enum.FontWeight.ExtraBold),

	-- Corner radii
	Radius = 10,
	RadiusSmall = 6,
}

-- Older names (Phone, HUD) map onto the new fonts.
Theme.FontHeavyItalic = Theme.Display
Theme.FontBold = Theme.Bold
Theme.FontMedium = Theme.Medium

return Theme
