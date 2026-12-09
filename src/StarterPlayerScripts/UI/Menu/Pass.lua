--!nonstrict
-- Driver Pass page (spec: docs/ui/preview_v3_minimal/09_driver_pass.png).
--   header  season name, "Tier 12 / 50", days left, one thin bar
--   right   Premium: one line, the price button, the bundle as a text link
--   road    tiers left to right; Free on top, Premium below. A card shows only the reward and
--           its state: ✓ claimed, CLAIM, or a lock (Premium not owned)
-- CLAIM ALL (the one glowing button) takes everything that's ready. The Pass XP explainer
-- shows the first time only.
-- Keys: A / D scroll the road, Enter claims everything ready.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")
local DriverPassConfig = require(ReplicatedStorage.Config.DriverPassConfig)
local CosmeticsConfig = require(ReplicatedStorage.Config.CosmeticsConfig)
local VehicleConfig = require(ReplicatedStorage.Config.VehicleConfig)
local MonetizationConfig = require(ReplicatedStorage.Config.MonetizationConfig)
local Economy = require(ReplicatedStorage.Shared.Economy)
local Theme = require(script.Parent.Parent.Theme)
local Kit = require(script.Parent.Parent.Kit)

local PREMIUM_BG = Color3.fromHex("231D33")
local KIND_PREFIX = { Paint = "Paint", Rims = "Rims", RoofSign = "Sign", Finish = "Finish", Title = "Title", Horn = "Horn" }

-- "Paint: Dusk", "$2,000", "+5% Pass XP", "Kessel S5 Night Owl"
local function describe(r): string
	if not r then
		return ""
	elseif r.Kind == "Cash" then
		return Kit.money(r.Amount)
	elseif r.Kind == "Cosmetic" then
		local c = CosmeticsConfig.Get(r.Id)
		if not c then
			return r.Id
		end
		local prefix = KIND_PREFIX[c.Kind]
		if prefix and not string.find(c.DisplayName, prefix, 1, true) then
			return `{prefix}: {c.DisplayName}`
		end
		return c.DisplayName
	elseif r.Kind == "PassXpBoost" then
		return `+{math.floor(r.Amount * 100)}% Pass XP`
	elseif r.Kind == "Car" then
		local v = VehicleConfig.Get(r.Id)
		return v and v.DisplayName or r.Id
	end
	return r.Kind
end

local function seasonById(id: string)
	for _, s in DriverPassConfig.Seasons do
		if s.Id == id then
			return s
		end
	end
	return nil
end

return function(page: Frame, ctx)
	local compact = ctx.compact
	local COL_W, COL_GAP = if compact then 150 else 180, if compact then 10 else 12
	local CARD_H = if compact then 88 else 128
	local profile = nil
	local road: ScrollingFrame? = nil
	local scrolledOnce = false
	local claimAll: GuiObject? = nil
	local claimList = {}
	local showXpHelp: boolean? = nil -- decided once per session, so it doesn't vanish on the next refresh

	local function doClaimAll()
		if #claimList == 0 then
			return
		end
		if claimAll then
			Kit.setEnabled(claimAll :: any, false)
		end
		ctx.sound("Claim")
		for _, c in claimList do
			ctx.fire("ClaimPassTier", c[1], c[2])
		end
		table.clear(claimList)
	end

	-- One reward card on the road.
	local function rewardCard(parent: Instance, season, track: string, n: number, p, tier: number, order: number)
		local r = DriverPassConfig.RewardFor(season, track, n)
		local premium = track == "Premium"
		local reached = n <= tier
		local claimed = p.Pass.Claimed[track][tostring(n)] == true
		local locked = premium and not p.Pass.Premium
		local can = r ~= nil and reached and not claimed and not locked
		local card = Kit.make("Frame", { Parent = parent, LayoutOrder = order, Size = UDim2.new(1, 0, 0, CARD_H), BorderSizePixel = 0,
			BackgroundColor3 = if premium then PREMIUM_BG else Theme.Card, BackgroundTransparency = if reached then 0 else 0.45 },
			{ Kit.corner(), Kit.padding(if compact then 10 else 14, if compact then 10 else 14) }) :: Frame
		Kit.stroke(card, if premium then 0.72 else Theme.LineT, if premium then Theme.Premium else nil)
		if not r then
			return
		end
		local isCar = r.Kind == "Car"
		Kit.label(describe(r), if isCar then (if compact then 15 else 17) else (if compact then 14 else 16), { Parent = card,
			Size = UDim2.new(1, 0, 0, if compact then 38 else 44), FontFace = if isCar then Theme.Display else Theme.SemiBold,
			TextYAlignment = Enum.TextYAlignment.Top, TextTruncate = Enum.TextTruncate.AtEnd, TextColor3 = if reached then Theme.OffWhite else Theme.Sub })
		local bottom = { AnchorPoint = Vector2.new(0, 1), Position = UDim2.fromScale(0, 1) }
		if claimed then
			Kit.icon("✓", 15, Theme.Mint, { Parent = card, AnchorPoint = bottom.AnchorPoint, Position = bottom.Position })
		elseif can then
			local b = Kit.button("CLAIM", true, { Parent = card, AnchorPoint = bottom.AnchorPoint, Position = bottom.Position,
				Size = UDim2.new(1, 0, 0, if compact then 30 else 32), TextSize = 14 })
			Kit.click(b, function()
				Kit.setEnabled(b, false)
				ctx.fire("ClaimPassTier", track, n)
			end, "Claim")
		elseif locked then
			Kit.icon("lock", 12, Theme.PremiumText, { Parent = card, AnchorPoint = bottom.AnchorPoint, Position = bottom.Position })
		end
	end

	local function render()
		local p = profile
		if not p then
			return
		end
		local keepX = road and road.CanvasPosition.X
		page:ClearAllChildren()
		road, claimAll = nil, nil
		table.clear(claimList)

		local season = seasonById(p.Pass.Season)
		if not season then
			local now = Workspace:GetServerTimeNow()
			local nextS
			for _, s in DriverPassConfig.Seasons do
				if Economy.ParseUtcDate(s.StartUtc) > now and (not nextS or s.StartUtc < nextS.StartUtc) then
					nextS = s
				end
			end
			local box = Kit.make("Frame", { Parent = page, BackgroundTransparency = 1, Position = UDim2.fromOffset(if compact then 16 else 40, if compact then 14 else 30),
				Size = UDim2.new(1, -80 - ctx.cornerWidth, 0, 200) })
			Kit.list(box, 8)
			Kit.label(if nextS then string.upper(nextS.Name) else "NEXT SEASON SOON", if compact then 32 else 56, { Parent = box, LayoutOrder = 1,
				FontFace = Theme.Display, TextWrapped = false })
			Kit.label(if nextS then `Starts {nextS.StartUtc}.` else "Pass XP you earn now is kept for the season.", 16,
				{ Parent = box, LayoutOrder = 2, FontFace = Theme.Medium, TextColor3 = Theme.Sub })
			return
		end

		local tier = DriverPassConfig.TierFor(p.Pass.Xp)
		local intoTier = p.Pass.Xp - tier * DriverPassConfig.XpPerTier
		local endsAt = Economy.ParseUtcDate(season.StartUtc) + season.Weeks * 7 * 86400
		local daysLeft = math.max(0, math.ceil((endsAt - Workspace:GetServerTimeNow()) / 86400))
		local maxed = tier >= DriverPassConfig.Tiers
		for n = 1, tier do
			for _, track in { "Free", "Premium" } do
				if (track == "Free" or p.Pass.Premium) and not p.Pass.Claimed[track][tostring(n)] and DriverPassConfig.RewardFor(season, track, n) then
					table.insert(claimList, { track, n })
				end
			end
		end
		local P = MonetizationConfig.Products

		-- ── Header ───────────────────────────────────────────────────────────
		local x0 = if compact then 16 else 40
		local headW = if compact then -(x0 + 400) else -(x0 + 40 + 560)
		local head = Kit.make("Frame", { Parent = page, BackgroundTransparency = 1, Position = UDim2.fromOffset(x0, if compact then 10 else 14),
			Size = UDim2.new(1, headW, 0, if compact then 96 else 150) }) :: Frame
		local title = Kit.label(string.upper(season.Name), if compact then 30 else 60, { Parent = head, Size = UDim2.new(1, 0, 0, if compact then 36 else 66),
			FontFace = Theme.Display, TextScaled = true, TextWrapped = false })
		Kit.make("UITextSizeConstraint", { Parent = title, MaxTextSize = if compact then 30 else 60 })
		local tierY = if compact then 40 else 76
		Kit.label(`Tier {tier} <font color="#8E9398">/ {DriverPassConfig.Tiers}</font>`, if compact then 18 else 26, { Parent = head, RichText = true,
			Position = UDim2.fromOffset(0, tierY), Size = UDim2.new(0.6, 0, 0, if compact then 24 else 32), FontFace = Theme.SemiBold, TextWrapped = false })
		Kit.label(`{daysLeft} day{if daysLeft == 1 then "" else "s"} left`, 14, { Parent = head, AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, 0, 0, tierY + 8), Size = UDim2.new(0.4, 0, 0, 20), FontFace = Theme.Medium, TextColor3 = Theme.Sub,
			TextXAlignment = Enum.TextXAlignment.Right, TextWrapped = false })
		local barY = tierY + (if compact then 30 else 42)
		Kit.progress(head, if maxed then 1 else math.clamp(intoTier / DriverPassConfig.XpPerTier, 0, 1), { Position = UDim2.fromOffset(0, barY), Height = 4 })
		if showXpHelp == nil then
			showXpHelp = not compact and not ctx.seen("PassXp")
			if showXpHelp then
				ctx.markSeen("PassXp")
			end
		end
		if showXpHelp then
			Kit.label("Pass XP comes from trips, quests and your daily streak.", 14, { Parent = head, Position = UDim2.fromOffset(0, barY + 12),
				Size = UDim2.new(1, 0, 0, 20), FontFace = Theme.Medium, TextColor3 = Theme.Mute, TextWrapped = false })
		end

		-- ── Premium + claim all ──────────────────────────────────────────────
		local function premiumLink(parent: Instance, text: string, key: string, props)
			local l = Kit.make("TextButton", { Parent = parent, Text = text, TextSize = 15, FontFace = Theme.SemiBold, TextColor3 = Theme.PremiumText,
				BackgroundTransparency = 1, AutoButtonColor = false, AutomaticSize = Enum.AutomaticSize.X, Size = UDim2.fromOffset(0, 46),
				SelectionImageObject = Kit.FocusRing })
			for k, v in props or {} do
				l[k] = v
			end
			Kit.click(l, function()
				ctx.fire("PromptProduct", key)
			end)
			return l
		end

		if compact then
			local row = Kit.make("Frame", { Parent = page, BackgroundTransparency = 1, AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -16, 0, 62),
				Size = UDim2.fromOffset(ctx.cornerWidth + 120, 44) }) :: Frame
			local rl = Kit.list(row, 10, true)
			rl.HorizontalAlignment = Enum.HorizontalAlignment.Right
			rl.VerticalAlignment = Enum.VerticalAlignment.Center
			if not p.Pass.Premium then
				local b = Kit.button(`PREMIUM · R$ {P.DriverPass_Premium.Robux}`, "premium", { Parent = row, LayoutOrder = 2,
					AutomaticSize = Enum.AutomaticSize.X, Size = UDim2.fromOffset(0, 42), TextSize = 15 })
				Kit.padding(0, 14).Parent = b
				Kit.click(b, function()
					ctx.fire("PromptProduct", "DriverPass_Premium")
				end)
			end
			if #claimList > 0 then
				local all = Kit.button(`CLAIM ALL · {#claimList}`, true, { Parent = row, LayoutOrder = 1, AutomaticSize = Enum.AutomaticSize.X,
					Size = UDim2.fromOffset(0, 42), TextSize = 15 })
				Kit.padding(0, 14).Parent = all
				Kit.glow(all)
				Kit.click(all, doClaimAll, false)
				claimAll = all
			end
		else
			local prem = Kit.make("Frame", { Parent = page, AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -40, 0, 20), Size = UDim2.fromOffset(520, 150),
				BackgroundColor3 = Color3.fromHex("1F1A2E"), BorderSizePixel = 0 }, { Kit.corner(12), Kit.padding(20, 22) }) :: Frame
			Kit.stroke(prem, 0.55, Theme.Premium)
			Kit.make("UIGradient", { Parent = prem, Rotation = 120, Color = ColorSequence.new(Color3.fromHex("2A2140"), Color3.fromHex("17151F")) })
			Kit.label(if p.Pass.Premium then "Premium ✓" else "Premium", 21, { Parent = prem, FontFace = Theme.SemiBold, Size = UDim2.new(1, 0, 0, 26),
				TextWrapped = false })
			Kit.label(if p.Pass.Premium then "Every premium reward is yours as you reach it." else "A reward on every tier, plus the season car.", 15,
				{ Parent = prem, Position = UDim2.fromOffset(0, 28), Size = UDim2.new(1, 0, 0, 20), FontFace = Theme.Medium, TextColor3 = Theme.Sub,
					TextWrapped = false })
			local buttons = Kit.make("Frame", { Parent = prem, BackgroundTransparency = 1, AnchorPoint = Vector2.new(0, 1), Position = UDim2.fromScale(0, 1),
				Size = UDim2.new(1, 0, 0, 46) })
			local bl = Kit.list(buttons, 18, true)
			bl.VerticalAlignment = Enum.VerticalAlignment.Center
			if not p.Pass.Premium then
				local b = Kit.button(`R$ {P.DriverPass_Premium.Robux}`, "premium", { Parent = buttons, LayoutOrder = 1, Size = UDim2.fromOffset(230, 46) })
				Kit.click(b, function()
					ctx.fire("PromptProduct", "DriverPass_Premium")
				end)
				premiumLink(buttons, `+15 tiers · R$ {P.DriverPass_Bundle.Robux}`, "DriverPass_Bundle", { LayoutOrder = 2 })
			elseif not maxed then
				premiumLink(buttons, `+1 tier · R$ {P.DriverPass_Tier.Robux}`, "DriverPass_Tier", { LayoutOrder = 1 })
			end

			if #claimList > 0 then
				local all = Kit.button(`CLAIM ALL · {#claimList}`, true, { Parent = page, AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -40, 0, 196),
					AutomaticSize = Enum.AutomaticSize.X, Size = UDim2.fromOffset(0, 46), TextSize = 17 })
				Kit.padding(0, if Kit.keyText("Confirm") then 72 else 20, 0, 20).Parent = all
				Kit.keycap("Confirm", { Parent = all, AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, 60, 0.5, 0), TextColor3 = Theme.Graphite,
					BackgroundTransparency = 1, StrokeColor = Theme.Graphite, StrokeT = 0.55 })
				Kit.glow(all)
				Kit.click(all, doClaimAll, false)
				claimAll = all
			end
		end

		-- ── The road ─────────────────────────────────────────────────────────
		local roadY = if compact then 116 else 262
		local labelW = if compact then 0 else 80
		if not compact then
			for i, track in { "Free", "Premium" } do
				Kit.label(track, 14, { Parent = page, Position = UDim2.fromOffset(40, roadY + 44 + (i - 1) * (CARD_H + 10) + CARD_H / 2 - 10),
					Size = UDim2.fromOffset(labelW, 20), FontFace = Theme.SemiBold, TextColor3 = if track == "Premium" then Theme.PremiumText else Theme.Sub,
					TextWrapped = false })
			end
		end
		local r = Kit.scroll({ Parent = page, Position = UDim2.fromOffset(x0 + labelW, roadY), Size = UDim2.new(1, -(x0 + labelW) - (if compact then 16 else 40), 1, -roadY - 12),
			ScrollingDirection = Enum.ScrollingDirection.X, AutomaticCanvasSize = Enum.AutomaticSize.X, ScrollBarThickness = 3 })
		Kit.list(r, COL_GAP, true)
		Kit.padding(0, 2, 8, 2).Parent = r
		road = r
		for n = 1, DriverPassConfig.Tiers do
			local reached = n <= tier
			local col = Kit.make("Frame", { Parent = r, LayoutOrder = n, BackgroundTransparency = 1, Size = UDim2.fromOffset(COL_W, 0),
				AutomaticSize = Enum.AutomaticSize.Y }) :: Frame
			Kit.list(col, if compact then 8 else 10)
			local num = Kit.make("Frame", { Parent = col, LayoutOrder = 1, BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, if compact then 26 else 34) })
			local nl = Kit.list(num, 8, true)
			nl.VerticalAlignment = Enum.VerticalAlignment.Center
			Kit.label(tostring(n), if compact then 20 else 24, { Parent = num, LayoutOrder = 1, FontFace = Theme.Display, AutomaticSize = Enum.AutomaticSize.X,
				Size = UDim2.fromOffset(0, 30), TextWrapped = false, TextColor3 = if reached then Theme.OffWhite else Theme.Mute })
			if n == tier then
				local you = Kit.label("You", 12, { Parent = num, LayoutOrder = 2, FontFace = Theme.Bold, TextColor3 = Theme.Graphite, BackgroundColor3 = Theme.OffWhite,
					BackgroundTransparency = 0, AutomaticSize = Enum.AutomaticSize.X, Size = UDim2.fromOffset(0, 18), TextWrapped = false })
				Kit.corner(4).Parent = you
				Kit.padding(0, 6).Parent = you
			end
			rewardCard(col, season, "Free", n, p, tier, 2)
			rewardCard(col, season, "Premium", n, p, tier, 3)
		end
		-- keep the scroll across refreshes; the first time, start a little before your tier
		if keepX and scrolledOnce then
			Kit.restoreScroll(r, Vector2.new(keepX, 0))
		else
			scrolledOnce = true
			Kit.restoreScroll(r, Vector2.new(math.max(0, (tier - 3) * (COL_W + COL_GAP)), 0))
		end
	end

	local extra = {
		OnKey = function(action: string)
			if action == "Left" or action == "Right" then
				local r = road
				if r then
					local x = r.CanvasPosition.X + (if action == "Right" then 3 else -3) * (COL_W + COL_GAP)
					r.CanvasPosition = Vector2.new(math.max(0, x), 0)
				end
			elseif action == "Confirm" then
				doClaimAll()
			end
		end,
		Focus = function()
			return if claimAll and claimAll.Selectable then claimAll else nil
		end,
	}

	return function(p)
		profile = p
		render()
	end, extra
end
