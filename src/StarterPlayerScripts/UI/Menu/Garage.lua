--!nonstrict
-- Garage page (spec: docs/ui/preview_v3_minimal/08_garage.png).
--   left    the selected car on the 3D turntable, wearing its look (and whatever you try on)
--           one bar under it with the single action that matters right now:
--           "Signal Amber  [BUY · $500]", "R$ 49", how to earn it, or "DRIVE IT"
--   right   name; Mastery N + thin bar + the next mastery reward; Paint as colour circles;
--           Finish / Rims / Underglow / Roof sign / Horn as chips; Tuning rows; plate and
--           driver title once you have them
--   bottom  your cars as tiles (compact: a row of car pills on top instead)
-- Tap an item you own: you wear it (tap again to take it off, where that's allowed).
-- Tap one you don't own: it's tried on the car and the bar under the car says how to get it.
-- Pointing at an item (mouse / focus ring) tries it on too. Buying a paint puts it on.
-- Keys: W / S cars, Enter runs the bar's action. The server checks every request.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local VehicleConfig = require(ReplicatedStorage.Config.VehicleConfig)
local TuningConfig = require(ReplicatedStorage.Config.TuningConfig)
local CosmeticsConfig = require(ReplicatedStorage.Config.CosmeticsConfig)
local MonetizationConfig = require(ReplicatedStorage.Config.MonetizationConfig)
local Economy = require(ReplicatedStorage.Shared.Economy)
local Theme = require(script.Parent.Parent.Theme)
local Kit = require(script.Parent.Parent.Kit)
local CarStage = require(script.Parent.Parent.CarStage)

local KINDS = {
	{ Kind = "Paint", Title = "Paint" },
	{ Kind = "Finish", Title = "Finish" },
	{ Kind = "Rims", Title = "Rims" },
	{ Kind = "Underglow", Title = "Underglow" },
	{ Kind = "RoofSign", Title = "Roof sign" },
	{ Kind = "Horn", Title = "Horn" },
}
local CLEARABLE = { Paint = true, Rims = true, Underglow = true }
local TILE_H, TILE_W, TILE_GAP = 150, 250, 14

-- Mastery level that unlocks each mastery cosmetic
local MASTERY_LEVEL = {}
for level, r in TuningConfig.Mastery.Rewards do
	if r.Kind == "Cosmetic" then
		MASTERY_LEVEL[r.Id] = level
	end
end

local SOURCE_HINT = {
	DriverPass = "Driver Pass reward",
	Event = "Event reward",
	Streak = "7-day login streak",
	Leaderboard = "Weekly top 10",
}

local byKind: { [string]: { any } } = {}
for _, c in CosmeticsConfig.Items do
	byKind[c.Kind] = byKind[c.Kind] or {}
	table.insert(byKind[c.Kind], c)
end
for _, list in byKind do
	table.sort(list, function(a, b)
		local pa, pb = a.Price or 1e9, b.Price or 1e9
		if pa ~= pb then
			return pa < pb
		end
		return a.DisplayName < b.DisplayName
	end)
end

local function hintFor(c): string
	if c.Source == "Mastery" then
		return `Mastery {MASTERY_LEVEL[c.Id] or "?"} on this car`
	elseif c.Source == "Collect" then
		return c.Data and c.Data.Hint or "Surge coins"
	elseif c.Source == "Rank" then
		if c.Data and c.Data.AscendantLevel then
			return `Ascendant {c.Data.AscendantLevel}`
		end
		return `Rank {c.Data and c.Data.Rank or "?"}`
	end
	return SOURCE_HINT[c.Source] or c.Source
end

local function swatchOf(c): Color3?
	return c.Color or (c.Data and c.Data.Color)
end

local function rewardText(r): string
	if r.Kind == "Cash" then
		return Kit.money(r.Amount)
	elseif r.Kind == "Cosmetic" then
		local c = CosmeticsConfig.Get(r.Id)
		return if c then c.DisplayName else r.Id
	elseif r.Kind == "PassXp" then
		return `+{Kit.number(r.Amount)} Pass XP`
	elseif r.Kind == "Perk" then
		return `+{math.floor(r.Value * 100 + 0.5)}% tips`
	elseif r.Kind == "Badge" then
		return "Mastered badge"
	end
	return r.Kind
end

local function sortedOwned(p): { any }
	local owned = {}
	for id in p.Owned do
		local v = VehicleConfig.Get(id)
		if v then
			table.insert(owned, v)
		end
	end
	table.sort(owned, function(a, b)
		local ca, cb = VehicleConfig.Classes[a.Class].Order, VehicleConfig.Classes[b.Class].Order
		if ca ~= cb then
			return ca < cb
		end
		if a.Price ~= b.Price then
			return a.Price < b.Price
		end
		return a.Id < b.Id
	end)
	return owned
end

-- Readable mark on top of a colour (dark on light paints, light on dark ones).
local function inkOn(c: Color3): Color3
	local l = 0.2126 * c.R + 0.7152 * c.G + 0.0722 * c.B
	return if l > 0.55 then Theme.Graphite else Theme.OffWhite
end

return function(page: Frame, ctx)
	local compact = ctx.compact
	local profile = nil
	local selected: string? = nil -- the car
	local pick = nil -- { Kind, Id } an item you don't own, being tried on
	local hover = nil -- { Kind, Id } under the pointer / focus ring
	local pendingEquip = nil -- { Vid, Kind, Id } put it on once the purchase lands
	local firstItem: GuiObject? = nil
	local actionButton: GuiObject? = nil
	local barAction: (() -> ())? = nil
	local cosmeticsBefore, tuneBefore = nil, nil

	-- ── Static layout ─────────────────────────────────────────────────────────
	local stageArea, right, strip, carPills
	if compact then
		carPills = Kit.scroll({ Parent = page, Position = UDim2.fromOffset(16, 13), Size = UDim2.new(1, -16 - ctx.cornerWidth, 0, 40),
			ScrollingDirection = Enum.ScrollingDirection.X, AutomaticCanvasSize = Enum.AutomaticSize.X, ScrollBarThickness = 0 })
		stageArea = Kit.make("Frame", { Parent = page, BackgroundTransparency = 1, Position = UDim2.fromOffset(0, 58),
			Size = UDim2.new(0.48, 0, 1, -58 - 66) }) :: Frame
		right = Kit.scroll({ Parent = page, Position = UDim2.new(0.5, 0, 0, 60), Size = UDim2.new(0.5, -12, 1, -64), ScrollBarThickness = 3 })
	else
		stageArea = Kit.make("Frame", { Parent = page, BackgroundTransparency = 1, Position = UDim2.fromOffset(40, 0),
			Size = UDim2.new(1, -40 - 640, 1, -TILE_H - 44 - 76) }) :: Frame
		right = Kit.scroll({ Parent = page, AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -56, 0, 8), Size = UDim2.new(0, 548, 1, -28),
			ScrollBarThickness = 3 })
		strip = Kit.scroll({ Parent = page, AnchorPoint = Vector2.new(0, 1), Position = UDim2.new(0, 40, 1, -20),
			Size = UDim2.new(1, -80 - 620, 0, TILE_H + 8), ScrollingDirection = Enum.ScrollingDirection.X,
			AutomaticCanvasSize = Enum.AutomaticSize.X, ScrollBarThickness = 3 })
	end
	Kit.make("Frame", { Parent = stageArea, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.8),
		Size = UDim2.fromScale(0.8, 0.17), BackgroundColor3 = Color3.new(0, 0, 0), BackgroundTransparency = 0.6, BorderSizePixel = 0 },
		{ Kit.make("UICorner", { CornerRadius = UDim.new(1, 0) }) })
	local stage = CarStage.new(stageArea, { Interactive = true, AutoSpin = true })

	-- the action bar under the car
	local bar = Kit.make("Frame", { Parent = page, Visible = false, ZIndex = 4, AnchorPoint = Vector2.new(0.5, 1),
		Position = if compact then UDim2.new(0.24, 0, 1, -8) else UDim2.new(0, 40 + 0, 1, -TILE_H - 44 - 8),
		Size = UDim2.fromOffset(0, 58), AutomaticSize = Enum.AutomaticSize.X, BackgroundColor3 = Theme.Card, BorderSizePixel = 0 },
		{ Kit.corner(12), Kit.padding(0, 7, 0, 18) }) :: Frame
	Kit.stroke(bar)
	local barList = Kit.list(bar, 16, true)
	barList.VerticalAlignment = Enum.VerticalAlignment.Center
	if not compact then
		-- centre the bar under the stage
		local function place()
			local s = math.max(Kit.totalScale(page), 0.01)
			local cx = (stageArea.AbsolutePosition.X - page.AbsolutePosition.X + stageArea.AbsoluteSize.X / 2) / s
			bar.Position = UDim2.new(0, cx, 1, -TILE_H - 44 - 8)
		end
		stageArea:GetPropertyChangedSignal("AbsoluteSize"):Connect(place)
		stageArea:GetPropertyChangedSignal("AbsolutePosition"):Connect(place)
		task.defer(place)
	end

	local function look(): any
		local car = profile and selected and profile.Cars[selected]
		return car and car.Look
	end

	-- What the car wears on screen: its look + the tried-on item + the pointed-at item.
	local function showLook()
		local l = table.clone(look() or {})
		for _, t in { pick, hover } do
			if t and t.Kind ~= "Horn" then
				l[t.Kind] = t.Id
			end
		end
		stage:SetLook(l)
	end

	local render -- forward

	-- ── The bar ───────────────────────────────────────────────────────────────
	local function setBar(name: string?, makeButton: ((Frame) -> GuiObject?)?)
		for _, c in bar:GetChildren() do
			if c:IsA("GuiObject") then
				c:Destroy()
			end
		end
		actionButton, barAction = nil, nil
		if not name then
			bar.Visible = false
			return
		end
		bar.Visible = true
		Kit.label(name, 17, { Parent = bar, LayoutOrder = 1, FontFace = Theme.SemiBold, AutomaticSize = Enum.AutomaticSize.X,
			Size = UDim2.fromOffset(0, 24), TextWrapped = false })
		if makeButton then
			actionButton = makeButton(bar)
		end
	end

	local function primary(text: string, fn: () -> (), glow: boolean)
		return function(parent)
			local b = Kit.button(text, true, { Parent = parent, LayoutOrder = 2, AutomaticSize = Enum.AutomaticSize.X, Size = UDim2.fromOffset(0, 44),
				TextSize = 18 })
			Kit.padding(0, if Kit.keyText("Confirm") then 62 else 18, 0, 18).Parent = b
			Kit.keycap("Confirm", { Parent = b, AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, 50, 0.5, 0), TextColor3 = Theme.Graphite,
				BackgroundTransparency = 1, StrokeColor = Theme.Graphite, StrokeT = 0.55 })
			if glow then
				Kit.glow(b)
			end
			Kit.click(b, fn, false)
			barAction = fn
			return b
		end
	end

	local function renderBar(p, vid: string)
		local c = pick and CosmeticsConfig.Get(pick.Id)
		if c then
			if c.Source == "Cash" then
				local ok, why = Economy.CanBuyCosmetic(p, c.Id)
				if ok then
					setBar(c.DisplayName, primary(`BUY · {Kit.money(c.Price or 0)}`, function()
						pendingEquip = { Vid = vid, Kind = c.Kind, Id = c.Id }
						ctx.fire("BuyCosmetic", c.Id)
					end, true))
				else
					setBar(c.DisplayName, function(parent)
						Kit.label(if why == "Not enough cash" then `Need {Kit.money((c.Price or 0) - p.Cash)} more` else (why or ""), 15,
							{ Parent = parent, LayoutOrder = 2, FontFace = Theme.Medium, TextColor3 = Theme.Red, AutomaticSize = Enum.AutomaticSize.X,
								Size = UDim2.fromOffset(0, 44), TextWrapped = false })
						return nil
					end)
				end
			elseif c.Source == "Robux" or c.Source == "Pass" then
				local prod = c.Source == "Robux" and MonetizationConfig.Products[c.ProductKey]
				local pass = c.Source == "Pass" and MonetizationConfig.GamePasses[c.PassKey]
				local text = if prod then `R$ {prod.Robux}` elseif pass then `{string.upper(pass.DisplayName)} · R$ {pass.Robux or "?"}` else "R$"
				setBar(c.DisplayName, function(parent)
					local b = Kit.button(text, "store", { Parent = parent, LayoutOrder = 2, AutomaticSize = Enum.AutomaticSize.X,
						Size = UDim2.fromOffset(0, 44), TextSize = 16 })
					Kit.padding(0, 18).Parent = b
					local fn = function()
						if prod then
							ctx.fire("PromptProduct", c.ProductKey)
						else
							ctx.fire("PromptPass", c.PassKey)
						end
					end
					Kit.click(b, fn)
					barAction = fn
					return b
				end)
			else
				setBar(c.DisplayName, function(parent)
					local row = Kit.make("Frame", { Parent = parent, LayoutOrder = 2, BackgroundTransparency = 1, AutomaticSize = Enum.AutomaticSize.X,
						Size = UDim2.fromOffset(0, 44) }, { Kit.padding(0, 12, 0, 0) })
					local l = Kit.list(row, 8, true)
					l.VerticalAlignment = Enum.VerticalAlignment.Center
					Kit.icon("lock", 13, Theme.Mute, { Parent = row, LayoutOrder = 1 })
					Kit.label(hintFor(c), 15, { Parent = row, LayoutOrder = 2, FontFace = Theme.Medium, TextColor3 = Theme.Sub,
						AutomaticSize = Enum.AutomaticSize.X, Size = UDim2.fromOffset(0, 20), TextWrapped = false })
					return nil
				end)
			end
		elseif p.Equipped ~= vid then
			local v = VehicleConfig.Get(vid)
			setBar(v and v.DisplayName or vid, primary("DRIVE IT", function()
				ctx.fire("EquipVehicle", vid)
				ctx.drive(vid)
			end, true))
		else
			setBar(nil)
		end
	end

	-- ── Right panel ───────────────────────────────────────────────────────────
	local order = 0
	local function nextOrder(): number
		order += 1
		return order
	end
	local function gap(h: number)
		Kit.make("Frame", { Parent = right, LayoutOrder = nextOrder(), BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, h) })
	end
	local function section(title: string)
		gap(if compact then 10 else 16)
		Kit.section(title, { Parent = right, LayoutOrder = nextOrder(), Size = UDim2.new(1, -8, 0, 22) })
		gap(6)
	end
	-- A row that wraps onto new lines (chips have their own widths).
	local function flow(): Frame
		local f = Kit.make("Frame", { Parent = right, LayoutOrder = nextOrder(), BackgroundTransparency = 1, Size = UDim2.new(1, -8, 0, 0),
			AutomaticSize = Enum.AutomaticSize.Y }) :: Frame
		local l = Kit.list(f, 10, true)
		l.Wraps = true
		l.VerticalAlignment = Enum.VerticalAlignment.Center
		return f
	end

	-- One look item. Paint = colour circle, everything else = a chip.
	local function item(parent: Instance, c, p, vid: string, car, n: number)
		local kind = c.Kind
		local equipped = car.Look[kind] == c.Id
		local has = Economy.HasCosmetic(p, vid, c.Id, ctx.ownsPass)
		local picked = pick ~= nil and pick.Id == c.Id
		local earnOnly = not has and c.Source ~= "Cash" and c.Source ~= "Robux" and c.Source ~= "Pass"
		local b
		if kind == "Paint" then
			b = Kit.make("TextButton", { Parent = parent, LayoutOrder = n, Text = "", AutoButtonColor = false, BackgroundTransparency = 1,
				Size = UDim2.fromOffset(54, 54), SelectionImageObject = Kit.FocusRing }) :: TextButton
			local ring = Kit.make("Frame", { Parent = b, Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1 },
				{ Kit.make("UICorner", { CornerRadius = UDim.new(1, 0) }) })
			local ringStroke = Kit.stroke(ring, if equipped then 0 elseif picked then 0.55 else 1, Theme.OffWhite, 2)
			local sw = swatchOf(c) or Theme.Mute
			local dot = Kit.make("Frame", { Parent = b, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5),
				Size = UDim2.fromOffset(44, 44), BackgroundColor3 = sw, BorderSizePixel = 0 }, { Kit.make("UICorner", { CornerRadius = UDim.new(1, 0) }) })
			Kit.stroke(dot, 0.82)
			if equipped then
				Kit.icon("✓", 18, inkOn(sw), { Parent = dot, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5) })
			elseif earnOnly then
				Kit.icon("lock", 13, inkOn(sw), { Parent = dot, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5) })
			end
			b.MouseEnter:Connect(function()
				if not equipped and not picked then
					ringStroke.Transparency = 0.75
				end
			end)
			b.MouseLeave:Connect(function()
				if not equipped and not picked then
					ringStroke.Transparency = 1
				end
			end)
		else
			b = Kit.make("TextButton", { Parent = parent, LayoutOrder = n, Text = "", AutoButtonColor = false, BackgroundColor3 = Theme.Ink,
				BackgroundTransparency = 0.6, AutomaticSize = Enum.AutomaticSize.X, Size = UDim2.fromOffset(0, 42), SelectionImageObject = Kit.FocusRing },
				{ Kit.make("UICorner", { CornerRadius = UDim.new(1, 0) }), Kit.padding(0, 16) }) :: TextButton
			local stroke = Kit.stroke(b, if equipped then 0 elseif picked then 0.5 else Theme.LineT, nil, if equipped then 2 else 1)
			local l = Kit.list(b, 7, true)
			l.VerticalAlignment = Enum.VerticalAlignment.Center
			if equipped then
				Kit.icon("✓", 14, Theme.OffWhite, { Parent = b, LayoutOrder = 0 })
			end
			local sw = swatchOf(c)
			if sw then
				Kit.make("Frame", { Parent = b, LayoutOrder = 1, Size = UDim2.fromOffset(12, 12), BackgroundColor3 = sw, BorderSizePixel = 0 },
					{ Kit.make("UICorner", { CornerRadius = UDim.new(1, 0) }) })
			end
			Kit.label(c.DisplayName, 16, { Parent = b, LayoutOrder = 2, FontFace = Theme.SemiBold, AutomaticSize = Enum.AutomaticSize.X,
				Size = UDim2.fromOffset(0, 22), TextWrapped = false, TextColor3 = if equipped or has then Theme.OffWhite else Theme.Sub })
			if earnOnly then
				Kit.icon("lock", 11, Theme.Mute, { Parent = b, LayoutOrder = 3 })
			end
			b.MouseEnter:Connect(function()
				if not equipped and not picked then
					stroke.Transparency = Theme.Line2T
				end
			end)
			b.MouseLeave:Connect(function()
				if not equipped and not picked then
					stroke.Transparency = Theme.LineT
				end
			end)
		end
		-- try it on while pointed at
		local function over(on: boolean)
			hover = if on then { Kind = kind, Id = c.Id } else nil
			showLook()
		end
		b.MouseEnter:Connect(function()
			over(true)
		end)
		b.MouseLeave:Connect(function()
			over(false)
		end)
		b.SelectionGained:Connect(function()
			over(true)
		end)
		b.SelectionLost:Connect(function()
			over(false)
		end)
		Kit.click(b, function()
			if equipped then
				if CLEARABLE[kind] then
					ctx.fire("EquipCosmetic", vid, kind, "")
				end
				pick = nil
			elseif has then
				ctx.fire("EquipCosmetic", vid, kind, c.Id)
				pick = nil
			else
				pick = if picked then nil else { Kind = kind, Id = c.Id }
			end
			render()
		end)
		firstItem = firstItem or b
	end

	local function renderRight(p, vid: string)
		right:ClearAllChildren()
		firstItem = nil
		order = 0
		local v = VehicleConfig.Get(vid)
		local car = p.Cars[vid]
		if not v or not car then
			return
		end
		Kit.list(right, 0)
		Kit.padding(0, 4, 16, 4).Parent = right

		-- name
		local name = Kit.label(string.upper(v.DisplayName), if compact then 36 else 64, { Parent = right, LayoutOrder = nextOrder(),
			FontFace = Theme.Display, TextScaled = true, TextWrapped = false, Size = UDim2.new(1, -8, 0, if compact then 42 else 70) })
		Kit.make("UITextSizeConstraint", { Parent = name, MaxTextSize = if compact then 36 else 64 })

		-- mastery: level, thin bar, the next reward
		local maxM = TuningConfig.Mastery.MaxLevel
		local need = if car.Mastery < maxM then TuningConfig.MxpToNext(car.Mastery) else 0
		local nextReward = nil
		for lvl = car.Mastery + 1, maxM do
			if TuningConfig.Mastery.Rewards[lvl] then
				nextReward = TuningConfig.Mastery.Rewards[lvl]
				break
			end
		end
		local m = Kit.make("Frame", { Parent = right, LayoutOrder = nextOrder(), BackgroundTransparency = 1, Size = UDim2.new(1, -8, 0, 24) })
		Kit.label(`Mastery {car.Mastery}`, 16, { Parent = m, FontFace = Theme.Medium, TextColor3 = Theme.Sub, Size = UDim2.new(0, 96, 1, 0),
			TextWrapped = false })
		local nextText = if car.Mastery >= maxM then "Mastered" elseif nextReward then `Next: {rewardText(nextReward)}` else ""
		local nextW = if compact then 0 else 170
		if not compact then
			Kit.label(nextText, 14, { Parent = m, AnchorPoint = Vector2.new(1, 0), Position = UDim2.fromScale(1, 0), Size = UDim2.new(0, nextW, 1, 0),
				FontFace = Theme.Medium, TextColor3 = Theme.Mute, TextXAlignment = Enum.TextXAlignment.Right, TextWrapped = false,
				TextTruncate = Enum.TextTruncate.AtEnd })
		end
		Kit.progress(m, if need > 0 then math.clamp(car.Mxp / need, 0, 1) else 1, { AnchorPoint = Vector2.new(0, 0.5),
			Position = UDim2.new(0, 100, 0.5, 0), Size = UDim2.new(1, -100 - nextW - (if compact then 0 else 14), 0, 3) })

		-- look
		for _, k in KINDS do
			local list = {}
			for _, c in byKind[k.Kind] or {} do
				-- past seasons' pass items are hidden unless you own them (no dead ends)
				if c.Source == "DriverPass" and string.sub(c.Id, 1, 3) == "s1_" and not p.Cosmetics[c.Id] and p.Pass.Season ~= "s1" then
					continue
				end
				table.insert(list, c)
			end
			if #list > 0 then
				section(k.Title)
				local f = flow()
				for n, c in list do
					item(f, c, p, vid, car, n)
				end
			end
		end

		-- tuning
		section("Tuning")
		for _, cat in { "Engine", "Armor", "Comfort" } do
			local info = TuningConfig.Categories[cat]
			local lvl = car.Tune[cat] or 0
			local row = Kit.make("Frame", { Parent = right, LayoutOrder = nextOrder(), BackgroundTransparency = 1, Size = UDim2.new(1, -8, 0, 46) })
			Kit.label(info.DisplayName, 17, { Parent = row, FontFace = Theme.Medium, Size = UDim2.new(0, 100, 1, 0), TextWrapped = false })
			Kit.segments(row, lvl / TuningConfig.MaxLevel * 10, { Position = UDim2.new(0, 104, 0.5, -5), Size = UDim2.new(1, -104 - 126, 0, 10) })
			local price = Economy.TunePrice(p, vid, cat)
			if price then
				local b = Kit.button(`+ {Kit.money(price)}`, false, { Parent = row, AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.fromScale(1, 0.5),
					Size = UDim2.fromOffset(112, 36), TextSize = 15, FontFace = Theme.Bold })
				Kit.setEnabled(b, p.Cash >= price, if p.Cash < price then "Not enough cash" else nil)
				Kit.click(b, function()
					ctx.fire("TuneVehicle", vid, cat)
				end)
			else
				Kit.label("Max", 15, { Parent = row, AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.fromScale(1, 0.5), Size = UDim2.fromOffset(112, 22),
					FontFace = Theme.SemiBold, TextColor3 = Theme.Mint, TextXAlignment = Enum.TextXAlignment.Center })
			end
		end

		-- plate (only once this car has it)
		if car.Unlocked.plate_custom then
			section("Plate")
			local plateRow = Kit.make("Frame", { Parent = right, LayoutOrder = nextOrder(), BackgroundTransparency = 1, Size = UDim2.new(1, -8, 0, 44) })
			local maxChars = CosmeticsConfig.Get("plate_custom").Data.MaxChars
			local box = Kit.make("TextBox", { Parent = plateRow, Size = UDim2.new(0, 220, 1, 0), Text = car.Look.Plate or "",
				PlaceholderText = `up to {maxChars} letters`, ClearTextOnFocus = false, TextSize = 20, FontFace = Theme.Heavy,
				BackgroundColor3 = Theme.OffWhite, TextColor3 = Theme.Graphite, PlaceholderColor3 = Theme.Mute }, { Kit.corner(6) })
			local set = Kit.button("Set", false, { Parent = plateRow, Position = UDim2.fromOffset(232, 0), Size = UDim2.new(0, 100, 1, 0) })
			Kit.click(set, function()
				ctx.fire("SetPlate", vid, string.upper(string.sub(box.Text, 1, maxChars)))
			end)
		end

		-- driver title (only the ones you have)
		local titles = {}
		for _, c in byKind.Title or {} do
			if Economy.HasCosmetic(p, nil, c.Id, ctx.ownsPass) then
				table.insert(titles, c)
			end
		end
		if #titles > 0 then
			section("Driver title")
			local f = flow()
			local options = { { Id = "", DisplayName = "None" } }
			for _, c in titles do
				table.insert(options, c)
			end
			for n, c in options do
				local on = (p.Title or "") == c.Id
				local b = Kit.make("TextButton", { Parent = f, LayoutOrder = n, Text = "", AutoButtonColor = false, BackgroundColor3 = Theme.Ink,
					BackgroundTransparency = 0.6, AutomaticSize = Enum.AutomaticSize.X, Size = UDim2.fromOffset(0, 42), SelectionImageObject = Kit.FocusRing },
					{ Kit.make("UICorner", { CornerRadius = UDim.new(1, 0) }), Kit.padding(0, 16) }) :: TextButton
				Kit.stroke(b, if on then 0 else Theme.LineT, nil, if on then 2 else 1)
				local l = Kit.list(b, 7, true)
				l.VerticalAlignment = Enum.VerticalAlignment.Center
				if on then
					Kit.icon("✓", 14, Theme.OffWhite, { Parent = b, LayoutOrder = 0 })
				end
				Kit.label(c.DisplayName, 16, { Parent = b, LayoutOrder = 1, FontFace = Theme.SemiBold, AutomaticSize = Enum.AutomaticSize.X,
					Size = UDim2.fromOffset(0, 22), TextWrapped = false, TextColor3 = if on then Theme.OffWhite else Theme.Sub })
				Kit.click(b, function()
					if not on then
						ctx.fire("SetTitle", c.Id)
					end
				end)
			end
		end
	end

	-- ── Your cars ─────────────────────────────────────────────────────────────
	local function renderCars(p, owned)
		local holder = if compact then carPills else strip
		holder:ClearAllChildren()
		local l = Kit.list(holder, if compact then 8 else TILE_GAP, true)
		l.VerticalAlignment = Enum.VerticalAlignment.Center
		for i, v in owned do
			local on = v.Id == selected
			local b
			if compact then
				b = Kit.pill(holder, v.DisplayName, on, false, { LayoutOrder = i, Size = UDim2.fromOffset(0, 36) })
			else
				b = Kit.make("TextButton", { Parent = holder, LayoutOrder = i, Text = "", AutoButtonColor = false, Size = UDim2.fromOffset(TILE_W, TILE_H),
					BackgroundColor3 = if on then Theme.Card2 else Theme.Card, BorderSizePixel = 0, SelectionImageObject = Kit.FocusRing,
					ClipsDescendants = true }, { Kit.corner() }) :: TextButton
				local stroke = Kit.stroke(b, if on then 0 else Theme.LineT, nil, if on then 2 else 1)
				local thumb = Kit.make("Frame", { Parent = b, BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 100), ClipsDescendants = true })
				local car = p.Cars[v.Id]
				CarStage.new(thumb, { Size = UDim2.new(1, 0, 1, 16), Position = UDim2.fromOffset(0, -2), Zoom = 0.86 }):SetCar(v.Id, car and car.Look)
				Kit.label(string.upper(v.DisplayName), 16, { Parent = b, FontFace = Theme.Display, AnchorPoint = Vector2.new(0, 1),
					Position = UDim2.new(0, 16, 1, -12), Size = UDim2.new(1, -32, 0, 22), TextWrapped = false, TextTruncate = Enum.TextTruncate.AtEnd })
				if p.Equipped == v.Id then
					local tag = Kit.label("Driving", 12, { Parent = b, ZIndex = 3, Position = UDim2.fromOffset(10, 10), AutomaticSize = Enum.AutomaticSize.X,
						Size = UDim2.fromOffset(0, 20), FontFace = Theme.Bold, TextColor3 = Theme.Graphite, BackgroundColor3 = Theme.OffWhite,
						BackgroundTransparency = 0, TextWrapped = false })
					Kit.corner(4).Parent = tag
					Kit.padding(0, 7).Parent = tag
				end
				b.MouseEnter:Connect(function()
					if not on then
						stroke.Transparency = Theme.Line2T
					end
				end)
				b.MouseLeave:Connect(function()
					if not on then
						stroke.Transparency = Theme.LineT
					end
				end)
			end
			b.Activated:Connect(function()
				if selected ~= v.Id then
					selected = v.Id
					pick, hover = nil, nil
					ctx.sound("Tap")
					render()
				end
			end)
		end
	end

	-- ── Render ────────────────────────────────────────────────────────────────
	function render()
		local p = profile
		if not p then
			return
		end
		-- purchases that landed: a sound, and a bought item goes straight on the car
		if cosmeticsBefore then
			for id in p.Cosmetics do
				if not cosmeticsBefore[id] then
					ctx.sound("Buy")
					if pendingEquip and pendingEquip.Id == id and p.Owned[pendingEquip.Vid] then
						ctx.fire("EquipCosmetic", pendingEquip.Vid, pendingEquip.Kind, id)
						pendingEquip = nil
						if pick and pick.Id == id then
							pick = nil
						end
					end
				end
			end
		end
		cosmeticsBefore = table.clone(p.Cosmetics)
		local tuneKey = ""
		for vid, car in p.Cars do
			for cat, n in car.Tune or {} do
				tuneKey ..= vid .. cat .. n .. ";"
			end
		end
		if tuneBefore and tuneKey ~= tuneBefore and #tuneKey >= #tuneBefore then
			ctx.sound("Buy")
		end
		tuneBefore = tuneKey

		if not selected or not p.Owned[selected] or not p.Cars[selected] then
			selected = p.Equipped
			pick = nil
		end
		local owned = sortedOwned(p)
		renderCars(p, owned)
		if not selected then
			return
		end
		renderRight(p, selected)
		renderBar(p, selected)
		if stage.VehicleId ~= selected then
			stage:SetCar(selected, look())
		end
		showLook()
	end

	local extra = {
		OnKey = function(action: string)
			local p = profile
			if not p then
				return
			end
			if action == "Up" or action == "Down" then
				local owned = sortedOwned(p)
				if #owned == 0 then
					return
				end
				local i = 1
				for k, v in owned do
					if v.Id == selected then
						i = k
					end
				end
				selected = owned[(i - 1 + (if action == "Down" then 1 else -1)) % #owned + 1].Id
				pick, hover = nil, nil
				ctx.sound("Tap")
				render()
			elseif action == "Confirm" then
				if barAction and actionButton and not actionButton:GetAttribute("Disabled") then
					ctx.sound("Tap")
					barAction()
				end
			end
		end,
		Focus = function()
			return actionButton or firstItem
		end,
	}

	return function(p)
		profile = p
		render()
	end, extra
end
