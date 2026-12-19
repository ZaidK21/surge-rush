--!nonstrict
-- Store page, Robux (spec: docs/ui/preview_v3_minimal/12_store.png).
-- Plain section labels, a name and one line per item, the price on a purple outline button.
-- Owned things say "✓ Owned"; items whose Creator Dashboard id is still 0 say "Coming soon"
-- instead of opening a broken prompt. Cash packs show only the amount and the price.
-- The trust rules (no loot boxes, nothing that buys rank or stats) live in MonetizationConfig
-- and are enforced by the server, not printed here.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local MonetizationConfig = require(ReplicatedStorage.Config.MonetizationConfig)
local CosmeticsConfig = require(ReplicatedStorage.Config.CosmeticsConfig)
local Theme = require(script.Parent.Parent.Theme)
local Kit = require(script.Parent.Parent.Kit)

local SECTIONS = {
	{ Title = "Game passes", Kind = "Pass", Keys = { "VIP", "PaintStudio", "GaragePlus" } }, -- CarRadio: hidden until the radio and its tracks exist
	{ Title = "Driver Pass", Kind = "Product", Keys = { "DriverPass_Premium", "DriverPass_Bundle", "DriverPass_Tier" } },
	{ Title = "Cash", Kind = "Product", Cash = true, Keys = { "Cash_S", "Cash_M", "Cash_L", "Cash_XL", "Cash_XXL" } },
	{ Title = "Style", Kind = "Product", Keys = { "Underglow_amber", "Underglow_ice", "Underglow_magenta", "Underglow_lime", "Horn_tune" } },
	{ Title = "Streak", Kind = "Product", Keys = { "StreakSaver" } },
}

-- Short names and one line each. Anything missing falls back to the config's own text.
local SHORT = {
	VIP = { nil, "+20% trip cash and the VIP lounge." },
	PaintStudio = { nil, "Matte and Pearl on every car." },
	CarRadio = { nil, "Surge Rush stations in your car." },
	GaragePlus = { nil, "Show 3 cars at your Hub spot." },
	DriverPass_Premium = { "Premium", "A reward on every tier + the season car." },
	DriverPass_Bundle = { "Premium + 15 tiers", "Premium and 15 tiers now." },
	DriverPass_Tier = { "+1 tier", "Skip one tier." },
	StreakSaver = { nil, "Missed a few days? Keep your streak." },
	Underglow_amber = { nil, "On every car you own." },
	Underglow_ice = { nil, "On every car you own." },
	Underglow_magenta = { nil, "On every car you own." },
	Underglow_lime = { nil, "On every car you own." },
	Horn_tune = { nil, "On every car you own." },
}

local function swatchOf(item): Color3?
	local id = item.Grant and item.Grant.Cosmetic
	local c = id and CosmeticsConfig.Get(id)
	return c and (c.Color or (c.Data and c.Data.Color)) or nil
end

return function(page: Frame, ctx)
	local compact = ctx.compact
	local top = if compact then 62 else 8 -- phone: under the cash / gear / close corner
	local scroll = Kit.scroll({ Parent = page, Position = UDim2.fromOffset(if compact then 16 else 40, top),
		Size = UDim2.new(1, if compact then -32 else -80, 1, -top - 12), ScrollBarThickness = 3 })
	local firstButton: GuiObject? = nil

	local function refresh(p)
		local keep = scroll.CanvasPosition
		scroll:ClearAllChildren()
		firstButton = nil
		Kit.list(scroll, 8)
		Kit.padding(0, 4, 16, 0).Parent = scroll

		for si, s in SECTIONS do
			local h = Kit.make("Frame", { Parent = scroll, LayoutOrder = si * 2, BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, if si == 1 then 24 else 38) })
			Kit.section(s.Title, { Parent = h, AnchorPoint = Vector2.new(0, 1), Position = UDim2.fromScale(0, 1), Size = UDim2.new(1, 0, 0, 20) })
			local grid = Kit.make("Frame", { Parent = scroll, LayoutOrder = si * 2 + 1, BackgroundTransparency = 1,
				Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y })
			if s.Cash then
				Kit.grid(grid, if compact then 150 else 290, if compact then 112 else 150, 14)
			else
				Kit.grid(grid, if compact then 260 else 360, if compact then 140 else 168, 14)
			end
			for i, key in s.Keys do
				local item = if s.Kind == "Pass" then MonetizationConfig.GamePasses[key] else MonetizationConfig.Products[key]
				if not item then
					continue
				end
				local owned = s.Kind == "Pass" and ctx.ownsPass(key)
				if s.Kind == "Product" and string.sub(key, 1, 10) == "DriverPass" and key ~= "DriverPass_Tier" and p.Pass.Premium then
					owned = true
				end
				if item.Grant and item.Grant.Cosmetic and p.Cosmetics and p.Cosmetics[item.Grant.Cosmetic] then
					owned = true
				end
				local ready = item.Id ~= 0
				local pad = if compact then 14 else 18
				local card = Kit.make("Frame", { Parent = grid, LayoutOrder = i, BackgroundColor3 = Theme.Card, BorderSizePixel = 0 },
					{ Kit.corner(12), Kit.padding(pad) }) :: Frame
				Kit.stroke(card)

				local cash = item.Grant and item.Grant.Cash
				if cash then
					Kit.label(Kit.money(cash), if compact then 22 else 32, { Parent = card, FontFace = Theme.Display, Size = UDim2.new(1, 0, 0, if compact then 28 else 38),
						TextWrapped = false, TextScaled = true })
				else
					local short = SHORT[key] or {}
					local nameRow = Kit.make("Frame", { Parent = card, BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 24) })
					local nl = Kit.list(nameRow, 8, true)
					nl.VerticalAlignment = Enum.VerticalAlignment.Center
					local sw = swatchOf(item)
					if sw then
						Kit.make("Frame", { Parent = nameRow, LayoutOrder = 1, Size = UDim2.fromOffset(12, 12), BackgroundColor3 = sw, BorderSizePixel = 0 },
							{ Kit.make("UICorner", { CornerRadius = UDim.new(1, 0) }) })
					end
					Kit.label(short[1] or item.DisplayName, if compact then 17 else 19, { Parent = nameRow, LayoutOrder = 2, FontFace = Theme.SemiBold,
						AutomaticSize = Enum.AutomaticSize.X, Size = UDim2.fromOffset(0, 24), TextWrapped = false })
					Kit.label(short[2] or item.Description or "", 14, { Parent = card, Position = UDim2.fromOffset(0, 30), Size = UDim2.new(1, 0, 0, 36),
						FontFace = Theme.Medium, TextColor3 = Theme.Sub, TextYAlignment = Enum.TextYAlignment.Top, TextTruncate = Enum.TextTruncate.AtEnd })
				end

				local bottom = { AnchorPoint = Vector2.new(0, 1), Position = UDim2.fromScale(0, 1) }
				if owned or not ready then
					Kit.label(if owned then "✓ Owned" else "Coming soon", 15, { Parent = card, AnchorPoint = bottom.AnchorPoint, Position = bottom.Position,
						Size = UDim2.new(1, 0, 0, 22), FontFace = if owned then Theme.SemiBold else Theme.Medium,
						TextColor3 = if owned then Theme.Mint else Theme.Mute, TextWrapped = false })
				else
					local b = Kit.button(`R$ {Kit.number(item.Robux)}`, "store", { Parent = card, AnchorPoint = bottom.AnchorPoint, Position = bottom.Position,
						Size = UDim2.new(1, 0, 0, if compact then 38 else 42), TextSize = 15 })
					Kit.click(b, function()
						ctx.fire(if s.Kind == "Pass" then "PromptPass" else "PromptProduct", key)
					end)
					firstButton = firstButton or b
				end
			end
		end
		Kit.label(`Private servers: R$ {MonetizationConfig.PrivateServerRobuxPerMonth} a month, from the game page.`, 13,
			{ Parent = scroll, LayoutOrder = 100, FontFace = Theme.Medium, TextColor3 = Theme.Mute, Size = UDim2.new(1, 0, 0, 40), TextWrapped = false })
		Kit.restoreScroll(scroll, keep)
	end

	return refresh, {
		Focus = function()
			return firstButton
		end,
	}
end
