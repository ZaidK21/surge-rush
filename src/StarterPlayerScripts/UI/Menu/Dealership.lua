--!nonstrict
-- Dealership page (spec: docs/ui/preview_v3_minimal/04-07).
--   top     class pills (a locked class shows a small lock)
--   left    the selected car on a live 3D turntable (drag to rotate, scroll to zoom)
--   right   name; seats + the class perk in one line; four stat bars with ▲ / ▼ against the
--           car you drive; strongest / weakest; ONE button with the price on it
--           ("BUY · $68,000") and what you'd have left under it
--   bottom  the class's cars as tiles: picture, name, price (✓ once owned, "Driving" tag)
-- Compact (phones): pills, turntable with dots and ‹ ›, name + stats + button. No tiles.
-- Buying: a short confirm card, then the cash counts down in the top bar, the button flashes
-- once and becomes "✓ DRIVE IT", the tile gets its ✓.
-- Keys: A / D cars, W / S classes, Enter buys or drives (gamepad: focus ring + A).
-- What can be bought is Economy.CanBuyVehicle, the same rule the server runs. Event cars are
-- not sold here (Quests > Event, Store) and only show once owned.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local VehicleConfig = require(ReplicatedStorage.Config.VehicleConfig)
local RankConfig = require(ReplicatedStorage.Config.RankConfig)
local Economy = require(ReplicatedStorage.Shared.Economy)
local Theme = require(script.Parent.Parent.Theme)
local Kit = require(script.Parent.Parent.Kit)
local CarStage = require(script.Parent.Parent.CarStage)

-- Stats out of 10, relative to the best car in the game, so classes compare honestly.
local STATS = {
	{ Key = "TopSpeed", Name = "Top speed" },
	{ Key = "Acceleration", Name = "Acceleration" },
	{ Key = "Handling", Name = "Handling" },
	{ Key = "Durability", Name = "Toughness" },
}
local MAX = {}
for _, s in STATS do
	MAX[s.Key] = 0
	for _, v in VehicleConfig.Vehicles do
		MAX[s.Key] = math.max(MAX[s.Key], v[s.Key])
	end
end
local function score(v, key: string): number
	return math.floor(v[key] / MAX[key] * 100 + 0.5) / 10
end

local CLASSES = {}
for id, info in VehicleConfig.Classes do
	table.insert(CLASSES, { Id = id, Info = info })
end
table.sort(CLASSES, function(a, b)
	return a.Info.Order < b.Info.Order
end)

-- "Comfort & SUV" -> "Comfort" for the pill
local function shortName(info): string
	return (string.gsub(string.match(info.DisplayName, "^[^&]+") or info.DisplayName, "%s+$", ""))
end

local TILE_H, TILE_GAP = 150, 14

-- Cars the dealership lists in a class (event cars only once owned).
local function carsIn(classId: string, p): { any }
	local out = {}
	for _, v in VehicleConfig.ByClass(classId) do
		if not v.RobuxOnly or p.Owned[v.Id] then
			table.insert(out, v)
		end
	end
	return out
end

return function(page: Frame, ctx)
	local compact = ctx.compact
	local profile = nil
	local classId = nil -- selected class
	local carId = nil -- selected car
	local stripKey = nil -- rebuild the tiles only when this changes
	local tiles = {} -- [vehicleId] = { Button, Stroke }
	local tileOrder = {}
	local buyButton = nil
	local justBought: { [string]: boolean } = {} -- bought while this page was up: "✓ DRIVE IT"
	local ownedBefore: { [string]: boolean }? = nil
	local flashNext = false

	-- ── Static layout ─────────────────────────────────────────────────────────
	local pills = Kit.make("Frame", { Parent = page, BackgroundTransparency = 1,
		Position = if compact then UDim2.fromOffset(16, 13) else UDim2.fromOffset(40, 6),
		Size = if compact then UDim2.new(1, -16 - ctx.cornerWidth, 0, 38) else UDim2.new(1, -80, 0, 38) }) :: Frame

	local stageArea, spec, strip, dots
	if compact then
		stageArea = Kit.make("Frame", { Parent = page, BackgroundTransparency = 1, Position = UDim2.fromOffset(0, 58),
			Size = UDim2.new(0.48, 0, 1, -58 - 26) }) :: Frame
		spec = Kit.make("Frame", { Parent = page, BackgroundTransparency = 1, Position = UDim2.new(0.5, 0, 0, 60),
			Size = UDim2.new(0.5, -18, 1, -64) }) :: Frame
		dots = Kit.make("Frame", { Parent = page, BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.new(0.24, 0, 1, -4),
			Size = UDim2.fromOffset(300, 22) }) :: Frame
	else
		stageArea = Kit.make("Frame", { Parent = page, BackgroundTransparency = 1, Position = UDim2.fromOffset(40, 52),
			Size = UDim2.new(1, -40 - 620, 1, -52 - TILE_H - 44) }) :: Frame
		spec = Kit.make("Frame", { Parent = page, BackgroundTransparency = 1, AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -56, 0, 66),
			Size = UDim2.new(0, 520, 1, -66 - TILE_H - 44) }) :: Frame
		strip = Kit.scroll({ Parent = page, AnchorPoint = Vector2.new(0, 1), Position = UDim2.new(0, 40, 1, -20),
			Size = UDim2.new(1, -80, 0, TILE_H + 8), ScrollingDirection = Enum.ScrollingDirection.X,
			AutomaticCanvasSize = Enum.AutomaticSize.X, ScrollBarThickness = 3, ClipsDescendants = true })
	end

	-- Turntable: a soft floor shadow + the car
	Kit.make("Frame", { Parent = stageArea, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.8),
		Size = UDim2.fromScale(0.8, 0.17), BackgroundColor3 = Color3.new(0, 0, 0), BackgroundTransparency = 0.6, BorderSizePixel = 0 },
		{ Kit.make("UICorner", { CornerRadius = UDim.new(1, 0) }) })
	local stage = CarStage.new(stageArea, { Interactive = true, AutoSpin = true, Size = UDim2.fromScale(1, 0.96) })
	-- "Drag to rotate": the first time only, then it fades away
	local rotateHint = Kit.label("", 13, { Parent = stageArea, Visible = false, AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.new(0.5, 0, 1, -2),
		Size = UDim2.new(1, 0, 0, 18), FontFace = Theme.Medium, TextColor3 = Theme.Mute, TextXAlignment = Enum.TextXAlignment.Center })
	local hintDone = false
	local function maybeRotateHint()
		if hintDone or not page.Visible then
			return
		end
		hintDone = true
		if ctx.seen("DealerRotate") or Kit.Mode == "Gamepad" then
			return
		end
		ctx.markSeen("DealerRotate")
		rotateHint.Text = if Kit.Mode == "Touch" then "Drag to rotate · pinch to zoom" else "Drag to rotate · scroll to zoom"
		Kit.fadeOut(rotateHint, 6, 1)
	end

	local render -- forward

	local function select(newClass: string?, newCar: string?)
		local changed = (newClass ~= nil and newClass ~= classId) or newCar ~= carId
		classId = newClass or classId
		carId = newCar
		if changed then
			ctx.sound(if newClass then "Tab" else "Tap")
		end
		render()
	end

	-- ── Buy / drive ───────────────────────────────────────────────────────────
	local function confirmBuy(v)
		local p = profile
		local card, close = ctx.modal(if compact then 520 else 560, function()
			ctx.fire("BuyVehicle", v.Id)
		end)
		local heroH = if compact then 170 else 220
		local hero = Kit.make("Frame", { Parent = card, BackgroundColor3 = Theme.Card2, BorderSizePixel = 0, Size = UDim2.new(1, 0, 0, heroH) })
		Kit.make("UIGradient", { Parent = hero, Rotation = 90, Color = ColorSequence.new(Color3.fromHex("25292E"), Theme.Modal) })
		CarStage.new(hero, { AutoSpin = true }):SetCar(v.Id)
		local body = Kit.make("Frame", { Parent = card, BackgroundTransparency = 1, Position = UDim2.fromOffset(0, heroH), Size = UDim2.new(1, 0, 0, 0),
			AutomaticSize = Enum.AutomaticSize.Y }, { Kit.padding(20, 26, 24, 26) })
		Kit.list(body, 6)
		Kit.label(`BUY {string.upper(v.DisplayName)}?`, 30, { Parent = body, LayoutOrder = 1, FontFace = Theme.Display, TextWrapped = false,
			TextTruncate = Enum.TextTruncate.AtEnd, Size = UDim2.new(1, 0, 0, 36) })
		Kit.label(`{Kit.money(v.Price)}  ·  Left after: {Kit.money(p.Cash - v.Price)}`, 16, { Parent = body, LayoutOrder = 2,
			FontFace = Theme.Medium, TextColor3 = Theme.Sub, TextWrapped = false })
		Kit.make("Frame", { Parent = body, LayoutOrder = 3, BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 10) })
		local btns = Kit.make("Frame", { Parent = body, LayoutOrder = 4, BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 56) })
		local cancel = Kit.button("Cancel", false, { Parent = btns, Size = UDim2.new(0.42, -6, 1, 0) })
		local buy = Kit.button("BUY IT", true, { Parent = btns, AnchorPoint = Vector2.new(1, 0), Position = UDim2.fromScale(1, 0),
			Size = UDim2.new(0.58, -6, 1, 0), TextSize = 20 })
		Kit.keycap("Confirm", { Parent = buy, AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -14, 0.5, 0), TextColor3 = Theme.Graphite,
			BackgroundTransparency = 1, StrokeColor = Theme.Graphite, StrokeT = 0.55 })
		Kit.glow(buy)
		Kit.click(cancel, close)
		Kit.click(buy, function()
			close()
			ctx.fire("BuyVehicle", v.Id)
		end, false)
		ctx.select(buy)
	end

	local function primaryAction()
		local p, v = profile, carId and VehicleConfig.Get(carId)
		if not p or not v then
			return
		end
		if p.Owned[v.Id] then
			if p.Equipped ~= v.Id then
				ctx.fire("EquipVehicle", v.Id)
				ctx.drive(v.Id)
			elseif justBought[v.Id] then
				ctx.drive(v.Id)
			end
		elseif VehicleConfig.ClassUnlocked(v.Class, p.Rank) and Economy.CanBuyVehicle(p, v.Id) then
			confirmBuy(v)
		end
	end

	-- ── Class pills ───────────────────────────────────────────────────────────
	local function renderPills(p)
		pills:ClearAllChildren()
		local l = Kit.list(pills, if compact then 8 else 10, true)
		l.VerticalAlignment = Enum.VerticalAlignment.Center
		for i, c in CLASSES do
			local unlocked = VehicleConfig.ClassUnlocked(c.Id, p.Rank)
			local b = Kit.pill(pills, shortName(c.Info), c.Id == classId, not unlocked, { LayoutOrder = i,
				Size = UDim2.fromOffset(0, if compact then 36 else 38) })
			b.Activated:Connect(function()
				if classId ~= c.Id then
					select(c.Id, nil)
				end
			end)
		end
	end

	-- ── Spec panel ────────────────────────────────────────────────────────────
	local function renderSpec(p, v)
		spec:ClearAllChildren()
		buyButton = nil
		if not v then
			return
		end
		Kit.list(spec, 0)
		local order = 0
		local function nextOrder()
			order += 1
			return order
		end
		local function gap(h: number)
			Kit.make("Frame", { Parent = spec, LayoutOrder = nextOrder(), BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, h) })
		end
		local class = VehicleConfig.Classes[v.Class]
		local unlocked = VehicleConfig.ClassUnlocked(v.Class, p.Rank)
		local owned = p.Owned[v.Id] == true

		-- name (+ seats on the same line in compact)
		local nameH = if compact then 46 else 70
		local nameRow = Kit.make("Frame", { Parent = spec, LayoutOrder = nextOrder(), BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, nameH) })
		local name = Kit.label(string.upper(v.DisplayName), if compact then 40 else 64, { Parent = nameRow, FontFace = Theme.Display, TextWrapped = false,
			TextScaled = true, Size = UDim2.new(if compact then 0.78 else 1, 0, 1, 0) })
		Kit.make("UITextSizeConstraint", { Parent = name, MaxTextSize = if compact then 40 else 64 })
		if compact then
			Kit.label(`{v.Seats} seats`, 15, { Parent = nameRow, AnchorPoint = Vector2.new(1, 1), Position = UDim2.new(1, 0, 1, -6),
				Size = UDim2.new(0.22, 0, 0, 20), FontFace = Theme.Medium, TextColor3 = Theme.Sub, TextXAlignment = Enum.TextXAlignment.Right,
				TextWrapped = false })
			gap(6)
		else
			gap(4)
			Kit.label(`{v.Seats} seats · {shortName(class)}: {class.Short or class.Perk}`, 16, { Parent = spec, LayoutOrder = nextOrder(),
				FontFace = Theme.Medium, TextColor3 = Theme.Sub, TextWrapped = false, TextTruncate = Enum.TextTruncate.AtEnd })
			gap(24)
		end

		-- stats: bars + ▲ / ▼ against the car you drive
		local mine = VehicleConfig.Get(p.Equipped)
		local compare = mine ~= nil and mine.Id ~= v.Id
		local rowH = if compact then 30 else 40
		local labelW = if compact then 116 else 128
		local deltaW = if compare then 64 else 0
		for _, s in STATS do
			local val = score(v, s.Key)
			local row = Kit.make("Frame", { Parent = spec, LayoutOrder = nextOrder(), BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, rowH) })
			Kit.label(s.Name, if compact then 15 else 17, { Parent = row, FontFace = Theme.Medium, TextColor3 = Theme.Sub,
				Size = UDim2.new(0, labelW, 1, 0), TextWrapped = false })
			Kit.segments(row, val, { Position = UDim2.new(0, labelW + 12, 0.5, -5), Size = UDim2.new(1, -(labelW + 12) - deltaW - 8, 0, 10) })
			if compare then
				local d = math.floor((val - score(mine, s.Key)) * 10 + 0.5) / 10
				Kit.delta(row, d, { AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.fromScale(1, 0.5), Size = UDim2.fromOffset(deltaW, 20) })
			end
		end

		if not compact then
			-- strongest / weakest (shape + colour)
			local best, worst = STATS[1], STATS[1]
			for _, s in STATS do
				if score(v, s.Key) > score(v, best.Key) then
					best = s
				end
				if score(v, s.Key) < score(v, worst.Key) then
					worst = s
				end
			end
			gap(14)
			Kit.label(`Strongest <font color="#8FD9BE">▲ {best.Name}</font>   ·   Weakest <font color="#E0685F">▼ {worst.Name}</font>`, 15,
				{ Parent = spec, LayoutOrder = nextOrder(), RichText = true, FontFace = Theme.Medium, TextColor3 = Theme.Sub, TextWrapped = false })
		end
		gap(if compact then 16 else 32)

		-- the one button
		local btnH = if compact then 56 else 64
		local text, kind, enabled, note, noteColor = "", true, false, nil, Theme.Mute
		local ok, why = Economy.CanBuyVehicle(p, v.Id)
		if not unlocked then
			local r = RankConfig.Ranks[class.UnlockRank]
			text, kind, enabled = `Rank {class.UnlockRank}` .. (if r then ` · {r.Name}` else ""), "card", false
		elseif owned and justBought[v.Id] then
			text, enabled = "✓ DRIVE IT", true
		elseif owned and p.Equipped == v.Id then
			text, kind, enabled = "Driving", "card", false
		elseif owned then
			text, enabled = "DRIVE IT", true
		else
			text = if v.Price == 0 then "GET · FREE" else `BUY · {Kit.money(v.Price)}`
			enabled = ok
			if ok then
				note = `Left after: {Kit.money(p.Cash - v.Price)}`
			elseif why == "Not enough cash" then
				note, noteColor = `Need {Kit.money(v.Price - p.Cash)} more`, Theme.Red
			else
				note = why
			end
		end
		local buy = Kit.button(if kind == "card" then "" else text, kind, { Parent = spec, LayoutOrder = nextOrder(),
			Size = UDim2.new(1, 0, 0, btnH), TextXAlignment = if compact then Enum.TextXAlignment.Center else Enum.TextXAlignment.Left,
			TextSize = if compact then 24 else 26 })
		if kind == "card" then
			-- locked / driving: a quiet state, centred, sentence case (not an action)
			local inner = Kit.make("Frame", { Parent = buy, BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5),
				AutomaticSize = Enum.AutomaticSize.X, Size = UDim2.fromOffset(0, 24) }) :: Frame
			local il = Kit.list(inner, 10, true)
			il.VerticalAlignment = Enum.VerticalAlignment.Center
			Kit.icon(if unlocked then "✓" else "lock", if unlocked then 16 else 14, if unlocked then Theme.Mint else Theme.Sub,
				{ Parent = inner, LayoutOrder = 1 })
			Kit.label(text, 18, { Parent = inner, LayoutOrder = 2, FontFace = Theme.SemiBold, TextColor3 = Theme.Sub,
				AutomaticSize = Enum.AutomaticSize.X, Size = UDim2.fromOffset(0, 24), TextWrapped = false })
		else
			if not compact then
				Kit.padding(0, 96, 0, 24).Parent = buy
			end
			if enabled then
				Kit.keycap("Confirm", { Parent = buy, AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, 72, 0.5, 0), TextColor3 = Theme.Graphite,
					BackgroundTransparency = 1, StrokeColor = Theme.Graphite, StrokeT = 0.55 })
				Kit.glow(buy)
			end
		end
		Kit.setEnabled(buy, enabled, why)
		if kind == "card" then
			buy.BackgroundColor3, buy.BackgroundTransparency = Theme.Card2, 0
		end
		Kit.click(buy, primaryAction, if kind == "card" then false else nil)
		buyButton = buy
		if flashNext and enabled then
			flashNext = false
			Kit.flash(buy)
			Kit.pop(buy)
		end
		if note then
			gap(10)
			Kit.label(note, 15, { Parent = spec, LayoutOrder = nextOrder(), FontFace = Theme.Medium, TextColor3 = noteColor, TextWrapped = false,
				TextXAlignment = if compact then Enum.TextXAlignment.Center else Enum.TextXAlignment.Left })
		end
		-- the first car you buy: one quiet line about the Garage (first time only)
		if owned and justBought[v.Id] and not compact and not ctx.seen("GarageTune") then
			gap(10)
			Kit.label("Paint and tune it in the Garage.", 15, { Parent = spec, LayoutOrder = nextOrder(), FontFace = Theme.Medium,
				TextColor3 = Theme.Mute, TextWrapped = false })
			ctx.markSeen("GarageTune")
		end
	end

	-- ── Tiles (wide) ──────────────────────────────────────────────────────────
	local function layoutTiles()
		if not strip then
			return
		end
		local s = math.max(Kit.totalScale(strip), 0.01)
		local w = strip.AbsoluteSize.X / s
		local tileW = math.max(math.floor((w - 4 - TILE_GAP * 4) / 5), 240) -- five slots; more cars scroll
		for _, id in tileOrder do
			local t = tiles[id]
			if t then
				t.Button.Size = UDim2.fromOffset(tileW, TILE_H)
			end
		end
	end
	if strip then
		strip:GetPropertyChangedSignal("AbsoluteSize"):Connect(layoutTiles)
	end

	local function renderStrip(p, list)
		if not strip then
			return
		end
		local unlocked = VehicleConfig.ClassUnlocked(classId, p.Rank)
		local key = classId .. "|" .. p.Equipped .. "|" .. tostring(unlocked)
		for _, v in list do
			key ..= "|" .. v.Id .. (if p.Owned[v.Id] then "+" else "")
		end
		if key ~= stripKey then
			stripKey = key
			strip:ClearAllChildren()
			table.clear(tiles)
			table.clear(tileOrder)
			local l = Kit.list(strip, TILE_GAP, true)
			l.VerticalAlignment = Enum.VerticalAlignment.Top
			Kit.padding(2, 2, 4, 2).Parent = strip
			for i, v in list do
				local owned = p.Owned[v.Id] == true
				local tile = Kit.make("TextButton", { Parent = strip, LayoutOrder = i, Text = "", AutoButtonColor = false,
					Size = UDim2.fromOffset(300, TILE_H), BackgroundColor3 = Theme.Card, BorderSizePixel = 0,
					SelectionImageObject = Kit.FocusRing, ClipsDescendants = true }, { Kit.corner() }) :: TextButton
				local stroke = Kit.stroke(tile)
				local thumb = Kit.make("Frame", { Parent = tile, BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 100), ClipsDescendants = true })
				CarStage.new(thumb, { Size = UDim2.new(1, 0, 1, 16), Position = UDim2.fromOffset(0, -2), Zoom = 0.86 }):SetCar(v.Id)
				local cap = Kit.make("Frame", { Parent = tile, BackgroundTransparency = 1, AnchorPoint = Vector2.new(0, 1), Position = UDim2.fromScale(0, 1),
					Size = UDim2.new(1, 0, 0, 44) }, { Kit.padding(0, 16, 6, 16) })
				Kit.label(string.upper(v.DisplayName), 16, { Parent = cap, FontFace = Theme.Display, Size = UDim2.new(1, -70, 1, 0), TextWrapped = false,
					TextTruncate = Enum.TextTruncate.AtEnd })
				if owned then
					Kit.icon("✓", 16, Theme.Mint, { Parent = cap, AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.fromScale(1, 0.5) })
				else
					Kit.label(if v.Price == 0 then "Free" else Kit.money(v.Price), 15, { Parent = cap, FontFace = Theme.Medium, TextColor3 = Theme.Sub,
						Size = UDim2.fromScale(1, 1), TextXAlignment = Enum.TextXAlignment.Right, TextWrapped = false })
				end
				if p.Equipped == v.Id then
					local tag = Kit.label("Driving", 12, { Parent = tile, ZIndex = 3, Position = UDim2.fromOffset(10, 10), AutomaticSize = Enum.AutomaticSize.X,
						Size = UDim2.fromOffset(0, 20), FontFace = Theme.Bold, TextColor3 = Theme.Graphite, BackgroundColor3 = Theme.OffWhite,
						BackgroundTransparency = 0, TextWrapped = false })
					Kit.corner(4).Parent = tag
					Kit.padding(0, 7).Parent = tag
				end
				if not unlocked then
					Kit.make("Frame", { Parent = tile, ZIndex = 4, Size = UDim2.fromScale(1, 1), BackgroundColor3 = Theme.Ink, BackgroundTransparency = 0.45,
						BorderSizePixel = 0 })
				end
				tile.MouseEnter:Connect(function()
					if tile:GetAttribute("Active") ~= true then
						stroke.Transparency = Theme.Line2T
					end
				end)
				tile.MouseLeave:Connect(function()
					if tile:GetAttribute("Active") ~= true then
						stroke.Transparency = Theme.LineT
					end
				end)
				tile.Activated:Connect(function()
					if carId ~= v.Id then
						select(nil, v.Id)
					end
				end)
				tiles[v.Id] = { Button = tile, Stroke = stroke }
				table.insert(tileOrder, v.Id)
			end
			layoutTiles()
		end
		-- selection paint (cheap, every render)
		for id, t in tiles do
			local on = id == carId
			t.Button:SetAttribute("Active", on)
			t.Button.BackgroundColor3 = if on then Theme.Card2 else Theme.Card
			t.Stroke.Thickness = if on then 2 else 1
			t.Stroke.Transparency = if on then 0 else Theme.LineT
			if on then
				-- keep the selected tile in view
				local x = t.Button.AbsolutePosition.X - strip.AbsolutePosition.X
				local s = Kit.totalScale(strip)
				if s > 0 and (x < 0 or x + t.Button.AbsoluteSize.X > strip.AbsoluteSize.X) then
					strip.CanvasPosition = Vector2.new(math.max(0, strip.CanvasPosition.X + x / s - 20), 0)
				end
			end
		end
	end

	-- ── Dots + arrows (compact) ───────────────────────────────────────────────
	local function stepCar(dir: number)
		local p = profile
		if not p then
			return
		end
		local list = carsIn(classId, p)
		if #list == 0 then
			return
		end
		local i = 1
		for k, x in list do
			if x.Id == carId then
				i = k
			end
		end
		select(nil, list[(i - 1 + dir) % #list + 1].Id)
	end

	if compact then
		for _, dir in { -1, 1 } do
			local b = Kit.make("TextButton", { Parent = stageArea, ZIndex = 3, Text = if dir < 0 then "‹" else "›", TextSize = 34, FontFace = Theme.Medium,
				TextColor3 = Theme.Mute, BackgroundTransparency = 1, AutoButtonColor = false, AnchorPoint = Vector2.new(if dir < 0 then 0 else 1, 0.5),
				Position = UDim2.new(if dir < 0 then 0 else 1, if dir < 0 then 6 else -6, 0.5, 0), Size = UDim2.fromOffset(40, 60) })
			Kit.click(b, function()
				stepCar(dir)
			end, false)
		end
	end

	local function renderDots(p, list)
		if not dots then
			return
		end
		dots:ClearAllChildren()
		local l = Kit.list(dots, 0, true)
		l.HorizontalAlignment = Enum.HorizontalAlignment.Center
		l.VerticalAlignment = Enum.VerticalAlignment.Center
		for i, v in list do
			local on = v.Id == carId
			local hit = Kit.make("TextButton", { Parent = dots, LayoutOrder = i, Text = "", AutoButtonColor = false, BackgroundTransparency = 1,
				Size = UDim2.fromOffset(if on then 34 else 16, 22) }) :: TextButton
			Kit.make("Frame", { Parent = hit, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5),
				Size = UDim2.fromOffset(if on then 22 else 7, 7), BorderSizePixel = 0, BackgroundColor3 = if on then Theme.OffWhite else Theme.Mute },
				{ Kit.make("UICorner", { CornerRadius = UDim.new(1, 0) }) })
			hit.Activated:Connect(function()
				if carId ~= v.Id then
					select(nil, v.Id)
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
		-- the purchase moment: a car became yours while this page was up
		if ownedBefore then
			for id in p.Owned do
				if not ownedBefore[id] then
					justBought[id] = true
					ctx.sound("Buy")
					if id == carId then
						flashNext = true
					end
				end
			end
		end
		ownedBefore = table.clone(p.Owned)

		if not classId or not VehicleConfig.Classes[classId] then
			local eq = VehicleConfig.Get(p.Equipped)
			classId = if eq then eq.Class else CLASSES[1].Id
		end
		local list = carsIn(classId, p)
		local valid = false
		for _, v in list do
			valid = valid or v.Id == carId
		end
		if not valid then
			carId = nil
			for _, v in list do
				if v.Id == p.Equipped then
					carId = v.Id
				end
			end
			-- otherwise the cheapest car you don't own yet, else the first
			if not carId then
				for _, v in list do
					if not p.Owned[v.Id] and not carId then
						carId = v.Id
					end
				end
			end
			carId = carId or (list[1] and list[1].Id)
		end
		local v = carId and VehicleConfig.Get(carId)
		renderPills(p)
		renderSpec(p, v)
		renderStrip(p, list)
		renderDots(p, list)
		if stage.VehicleId ~= carId then
			stage:SetCar(carId)
			-- a quick fade-in so switching cars feels deliberate
			local vp = stageArea:FindFirstChildWhichIsA("ViewportFrame", true)
			if vp then
				vp.ImageTransparency = 0.6
				TweenService:Create(vp, TweenInfo.new(0.25, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { ImageTransparency = 0 }):Play()
			end
		end
		maybeRotateHint()
	end

	local function step(listOf: { any }, currentId: string?, dir: number): string?
		if #listOf == 0 then
			return nil
		end
		local i = 1
		for k, x in listOf do
			if x.Id == currentId then
				i = k
			end
		end
		return listOf[(i - 1 + dir) % #listOf + 1].Id
	end

	local extra = {
		OnKey = function(action: string)
			local p = profile
			if not p then
				return
			end
			if action == "Left" or action == "Right" then
				stepCar(if action == "Right" then 1 else -1)
			elseif action == "Up" or action == "Down" then
				local id = step(CLASSES, classId, if action == "Down" then 1 else -1)
				if id then
					select(id, nil)
				end
			elseif action == "Confirm" then
				if buyButton and not buyButton:GetAttribute("Disabled") then
					ctx.sound("Tap")
				end
				primaryAction()
			end
		end,
		Focus = function()
			return buyButton
		end,
	}

	return function(p)
		profile = p
		render()
	end, extra
end
