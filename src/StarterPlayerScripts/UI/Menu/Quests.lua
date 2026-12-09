--!nonstrict
-- Quests page (spec: docs/ui/preview_v3_minimal/10_quests.png).
--   left    Rank trial (one line + bar) and the login streak (Day N + seven cells)
--   middle  Daily and Weekly: title + reward on one line, a thin bar, then CLAIM / count / ✓
--   right   the running event: name, its car, tokens toward the car, event quests
-- CLAIM ALL (the one glowing button) shows when two or more quests are ready; with one, that
-- quest's CLAIM glows instead. Helper lines (trial, streak) show the first time only.
-- On a phone everything is one scrolling column. Same remotes as before; the server checks
-- everything.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")
local QuestConfig = require(ReplicatedStorage.Config.QuestConfig)
local RankConfig = require(ReplicatedStorage.Config.RankConfig)
local LiveOpsConfig = require(ReplicatedStorage.Config.LiveOpsConfig)
local VehicleConfig = require(ReplicatedStorage.Config.VehicleConfig)
local Economy = require(ReplicatedStorage.Shared.Economy)
local Theme = require(script.Parent.Parent.Theme)
local Kit = require(script.Parent.Parent.Kit)
local CarStage = require(script.Parent.Parent.CarStage)

local QUESTS = {}
for _, pool in { QuestConfig.Daily.Pool, QuestConfig.Weekly.Pool } do
	for _, q in pool do
		QUESTS[q.Id] = q
	end
end

local function untilText(seconds: number): string
	local h = math.floor(seconds / 3600)
	if h >= 24 then
		return `{math.floor(h / 24)}d {h % 24}h`
	end
	return `{h}h {math.floor(seconds % 3600 / 60)}m`
end

local function box(parent: Instance, order: number): Frame
	local f = Kit.make("Frame", { Parent = parent, LayoutOrder = order, BackgroundColor3 = Theme.Card, BorderSizePixel = 0,
		Size = UDim2.new(1, -4, 0, 0), AutomaticSize = Enum.AutomaticSize.Y }, { Kit.corner(), Kit.padding(16, 18) }) :: Frame
	Kit.stroke(f)
	return f
end

-- "Daily ............ 9h 41m"
local function heading(parent: Instance, order: number, title: string, note: string?)
	local h = Kit.make("Frame", { Parent = parent, LayoutOrder = order, BackgroundTransparency = 1, Size = UDim2.new(1, -4, 0, 28) })
	Kit.section(title, { Parent = h, AnchorPoint = Vector2.new(0, 1), Position = UDim2.fromScale(0, 1), Size = UDim2.new(0.6, 0, 0, 20) })
	if note then
		Kit.label(note, 13, { Parent = h, AnchorPoint = Vector2.new(1, 1), Position = UDim2.fromScale(1, 1), Size = UDim2.new(0.4, 0, 0, 20),
			FontFace = Theme.Medium, TextColor3 = Theme.Mute, TextXAlignment = Enum.TextXAlignment.Right, TextWrapped = false })
	end
end

local function gap(parent: Instance, order: number, h: number)
	Kit.make("Frame", { Parent = parent, LayoutOrder = order, BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, h) })
end

-- One quest: title and reward on a line, a thin bar under them, the state on the right.
-- state: nil (in progress), "claim", "done"
local function questRow(parent: Instance, order: number, title: string, progress: number, target: number, reward: string, state: string?, compact: boolean): Frame
	local done = state == "done"
	local RIGHT = if compact then 112 else 136
	local card = Kit.make("Frame", { Parent = parent, LayoutOrder = order, BackgroundColor3 = Theme.Card, BorderSizePixel = 0,
		BackgroundTransparency = if done then 0.4 else 0, Size = UDim2.new(1, -4, 0, if compact then 64 else 72) },
		{ Kit.corner(), Kit.padding(0, 16) }) :: Frame
	Kit.stroke(card)
	Kit.label(title, 16, { Parent = card, Position = UDim2.fromOffset(0, if compact then 14 else 17), Size = UDim2.new(1, -RIGHT - 156, 0, 22),
		FontFace = Theme.SemiBold, TextWrapped = false, TextTruncate = Enum.TextTruncate.AtEnd, TextColor3 = if done then Theme.Mute else Theme.OffWhite })
	Kit.label(reward, 13, { Parent = card, AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -RIGHT, 0, if compact then 16 else 19),
		Size = UDim2.fromOffset(150, 18), FontFace = Theme.Medium, TextColor3 = if done then Theme.Mute else Theme.Sub,
		TextXAlignment = Enum.TextXAlignment.Right, TextWrapped = false })
	Kit.progress(card, math.clamp(progress / math.max(target, 1), 0, 1), { AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 0, 1, if compact then -14 else -16), Size = UDim2.new(1, -RIGHT, 0, 3), Height = 3,
		Color = if done then Theme.Mute else nil })
	if done then
		Kit.icon("✓", 15, Theme.Mint, { Parent = card, AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.fromScale(1, 0.5) })
	elseif state == nil then
		Kit.label(`{Kit.number(math.min(progress, target))} / {Kit.number(target)}`, 15, { Parent = card, AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.fromScale(1, 0.5), Size = UDim2.fromOffset(RIGHT - 16, 22), FontFace = Theme.SemiBold,
			TextXAlignment = Enum.TextXAlignment.Right, TextWrapped = false })
	end
	return card
end

return function(page: Frame, ctx)
	local compact = ctx.compact
	local profile = nil
	local claimable = {} -- quest ids ready to claim
	local firstButton: GuiObject? = nil
	local allButton: GuiObject? = nil
	local help: { [string]: boolean } = {} -- first-time helper lines, decided once per session

	local function firstTime(key: string): boolean
		if help[key] == nil then
			help[key] = not ctx.seen(key)
			if help[key] then
				ctx.markSeen(key)
			end
		end
		return help[key]
	end

	local function claimAll()
		if #claimable == 0 then
			return
		end
		if allButton then
			Kit.setEnabled(allButton :: any, false)
		end
		ctx.sound("Claim")
		for _, id in claimable do
			ctx.fire("ClaimQuest", id)
		end
		table.clear(claimable)
	end

	local function buyEventCar()
		ctx.sound("Buy")
		ctx.fire("BuyEventCar")
	end

	local function confirmEventCar(event, v, rec)
		local card, close = ctx.modal(if compact then 520 else 560, buyEventCar)
		local hero = Kit.make("Frame", { Parent = card, BackgroundColor3 = Theme.Card2, BorderSizePixel = 0, Size = UDim2.new(1, 0, 0, if compact then 150 else 210) })
		CarStage.new(hero, { AutoSpin = true }):SetCar(v.Id)
		local body = Kit.make("Frame", { Parent = card, BackgroundTransparency = 1, Position = UDim2.fromOffset(0, if compact then 150 else 210),
			Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y }, { Kit.padding(20, 26, 24, 26) })
		Kit.list(body, 10)
		Kit.label(`GET {string.upper(v.DisplayName)}?`, 30, { Parent = body, LayoutOrder = 1, FontFace = Theme.Display, TextWrapped = false,
			TextTruncate = Enum.TextTruncate.AtEnd, Size = UDim2.new(1, 0, 0, 36) })
		Kit.label(`{Kit.number(event.Car.TokenPrice)} {event.Token} · Left after: {Kit.number(rec.Tokens - event.Car.TokenPrice)}`, 15,
			{ Parent = body, LayoutOrder = 2, FontFace = Theme.Medium, TextColor3 = Theme.Sub, Size = UDim2.new(1, 0, 0, 20), TextWrapped = false })
		local btns = Kit.make("Frame", { Parent = body, LayoutOrder = 3, BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 54) })
		local cancel = Kit.button("Cancel", false, { Parent = btns, Size = UDim2.new(0.4, -6, 1, 0) })
		local buy = Kit.button("GET IT", true, { Parent = btns, AnchorPoint = Vector2.new(1, 0), Position = UDim2.fromScale(1, 0), Size = UDim2.new(0.6, -6, 1, 0) })
		Kit.glow(buy)
		Kit.click(cancel, close)
		Kit.click(buy, function()
			close()
			buyEventCar()
		end, false)
		ctx.select(buy)
	end

	local function render()
		local p = profile
		if not p then
			return
		end
		local scrolls = {}
		for _, s in page:GetChildren() do
			if s:IsA("ScrollingFrame") then
				scrolls[s.Name] = s.CanvasPosition
			end
		end
		page:ClearAllChildren()
		table.clear(claimable)
		firstButton, allButton = nil, nil
		local now = Workspace:GetServerTimeNow()

		-- columns (wide) or one scrolling column (phone)
		local top = 64 -- on a phone: under the cash / gear / close corner
		local function column(name: string, x: number, w: number, xOff: number, wOff: number): ScrollingFrame
			local s = Kit.scroll({ Name = name, Parent = page, Position = UDim2.new(x, xOff, 0, top), Size = UDim2.new(w, wOff, 1, -top - 12),
				ScrollBarThickness = 3 })
			Kit.list(s, 10)
			Kit.padding(0, 0, 12, 0).Parent = s
			local keep = scrolls[name]
			if keep then
				Kit.restoreScroll(s, keep)
			end
			return s
		end
		local left, mid, right
		if compact then
			local one = column("All", 0, 1, 16, -32)
			left, mid, right = one, one, one
		else
			left = column("Left", 0, 0.28, 40, -50)
			mid = column("Mid", 0.28, 0.38, 10, -20)
			right = column("Right", 0.66, 0.34, 10, -50)
		end
		-- order inside the phone's single column: quests, then trial and streak, then the event
		local O_QUESTS, O_TRIAL, O_STREAK, O_EVENT = 0, 100, 200, 300
		if not compact then
			O_TRIAL, O_STREAK, O_EVENT = 0, 100, 0
		end

		-- ── Rank trial ───────────────────────────────────────────────────────
		local rank = RankConfig.Ranks[p.Rank]
		local trial = rank and rank.PromotionTrial
		if compact then
			gap(left, O_TRIAL, 8)
		end
		heading(left, O_TRIAL + 1, "Rank trial")
		local tc = box(left, O_TRIAL + 2)
		Kit.list(tc, 8)
		if trial and rank.ExpToNext > 0 then
			local prog = if p.TrialPassed then trial.Target else (p.TrialProgress or 0)
			Kit.label(`TO RANK {p.Rank + 1}`, 26, { Parent = tc, LayoutOrder = 1, FontFace = Theme.Display, TextWrapped = false, Size = UDim2.new(1, 0, 0, 30) })
			Kit.label(trial.Title, 15, { Parent = tc, LayoutOrder = 2, FontFace = Theme.Medium, TextColor3 = Theme.Sub, Size = UDim2.new(1, 0, 0, 20),
				TextWrapped = false, TextTruncate = Enum.TextTruncate.AtEnd })
			if trial.Description and firstTime("Trial") then
				Kit.label(trial.Description, 13, { Parent = tc, LayoutOrder = 3, FontFace = Theme.Body, TextColor3 = Theme.Mute,
					AutomaticSize = Enum.AutomaticSize.Y, Size = UDim2.new(1, 0, 0, 0) })
			end
			local row = Kit.make("Frame", { Parent = tc, LayoutOrder = 4, BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 22) })
			Kit.progress(row, math.clamp(prog / math.max(trial.Target, 1), 0, 1), { AnchorPoint = Vector2.new(0, 0.5), Position = UDim2.fromScale(0, 0.5),
				Size = UDim2.new(1, -70, 0, 4), Height = 4, Color = if p.TrialPassed then Theme.Mint else nil })
			if p.TrialPassed then
				Kit.icon("✓", 16, Theme.Mint, { Parent = row, AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.fromScale(1, 0.5) })
			else
				Kit.label(`{Kit.number(math.min(prog, trial.Target))} / {Kit.number(trial.Target)}`, 15, { Parent = row, AnchorPoint = Vector2.new(1, 0.5),
					Position = UDim2.fromScale(1, 0.5), Size = UDim2.fromOffset(64, 22), FontFace = Theme.SemiBold, TextWrapped = false,
					TextXAlignment = Enum.TextXAlignment.Right })
			end
			-- the rating rule only needs a line when you're below it
			local rating = p.OverallRating or 0
			if rating < rank.MinRating then
				Kit.label(`Needs {rank.MinRating}★ rating · yours {string.format("%.2f", rating)}★`, 13, { Parent = tc, LayoutOrder = 5,
					FontFace = Theme.Medium, TextColor3 = Theme.Red, Size = UDim2.new(1, 0, 0, 18), TextWrapped = false })
			elseif p.TrialPassed then
				Kit.label("Fill your EXP bar to rank up.", 13, { Parent = tc, LayoutOrder = 5, FontFace = Theme.Medium, TextColor3 = Theme.Mint,
					Size = UDim2.new(1, 0, 0, 18), TextWrapped = false })
			end
		else
			local isTop = rank ~= nil and rank.ExpToNext <= 0
			Kit.label(if isTop then "TOP RANK" else `TO RANK {p.Rank + 1}`, 26, { Parent = tc, LayoutOrder = 1, FontFace = Theme.Display,
				TextWrapped = false, Size = UDim2.new(1, 0, 0, 30) })
			Kit.label(if isTop then "Keep driving for Ascendant levels." else "Fill your EXP bar.", 15, { Parent = tc, LayoutOrder = 2,
				FontFace = Theme.Medium, TextColor3 = Theme.Sub, Size = UDim2.new(1, 0, 0, 20), TextWrapped = false })
		end

		-- ── Streak ───────────────────────────────────────────────────────────
		gap(left, O_STREAK, 8)
		heading(left, O_STREAK + 1, "Streak")
		local sc = box(left, O_STREAK + 2)
		Kit.list(sc, 12)
		Kit.label(`Day {p.Streak.Count}`, 20, { Parent = sc, LayoutOrder = 1, FontFace = Theme.SemiBold, TextWrapped = false, Size = UDim2.new(1, 0, 0, 24) })
		local days = Kit.make("Frame", { Parent = sc, LayoutOrder = 2, BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 38) })
		Kit.list(days, 6, true)
		for d = 1, 7 do
			local got = d <= p.Streak.Count
			local cell = Kit.make("Frame", { Parent = days, LayoutOrder = d, Size = UDim2.new(1 / 7, -6, 1, 0), BorderSizePixel = 0,
				BackgroundColor3 = if got then Theme.OffWhite else Theme.Card2 }, { Kit.corner(6) })
			if got and d < p.Streak.Count then
				Kit.icon("✓", 14, Theme.Graphite, { Parent = cell, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5) })
			else
				Kit.label(tostring(d), 15, { Parent = cell, Size = UDim2.fromScale(1, 1), TextXAlignment = Enum.TextXAlignment.Center, TextWrapped = false,
					TextColor3 = if got then Theme.Graphite else Theme.Mute, FontFace = Theme.Bold })
			end
		end
		if firstTime("Streak") then
			Kit.label("Play once a day. Missing one day is forgiven.", 13, { Parent = sc, LayoutOrder = 3, FontFace = Theme.Medium, TextColor3 = Theme.Mute,
				Size = UDim2.new(1, 0, 0, 18), TextWrapped = false })
		end

		-- ── Daily + weekly ───────────────────────────────────────────────────
		local scale = 1 + QuestConfig.RankRewardScale * (p.Rank - 1)
		local dailyReset = 86400 - (now - QuestConfig.Daily.ResetHourUTC * 3600) % 86400
		local weekStart = Economy.ParseUtcDate("2024-01-01") -- a Monday
		local weeklyReset = 7 * 86400 - (now - weekStart) % (7 * 86400)
		local order = O_QUESTS
		local claimButtons = {}
		for i, list in { { "Daily", p.Quests.Daily, dailyReset }, { "Weekly", p.Quests.Weekly, weeklyReset } } do
			if i > 1 then
				order += 1
				gap(mid, order, 8)
			end
			order += 1
			heading(mid, order, list[1], untilText(list[3]))
			for _, rec in list[2] or {} do
				local q = QUESTS[rec.Id]
				if q then
					order += 1
					local reward = `{Kit.money(math.floor(q.RewardCash * scale))} · {Kit.number(math.floor(q.RewardExp * scale))} EXP`
					local state = if rec.Claimed then "done" elseif rec.Done then "claim" else nil
					local card = questRow(mid, order, q.Title, rec.Progress, q.Target, reward, state, compact)
					if state == "claim" then
						table.insert(claimable, rec.Id)
						local b = Kit.button("CLAIM", true, { Parent = card, AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.fromScale(1, 0.5),
							Size = UDim2.fromOffset(if compact then 96 else 104, if compact then 36 else 38), TextSize = 15 })
						Kit.click(b, function()
							Kit.setEnabled(b, false)
							ctx.fire("ClaimQuest", rec.Id)
						end, "Claim")
						table.insert(claimButtons, b)
						firstButton = firstButton or b
					end
				end
			end
		end

		-- the one glowing button: CLAIM ALL when 2+, else the single CLAIM
		if #claimable >= 2 then
			-- wide: top-right; phone: top-left, clear of the corner
			local all = Kit.button(`CLAIM ALL · {#claimable}`, true, { Parent = page, AnchorPoint = Vector2.new(if compact then 0 else 1, 0),
				Position = if compact then UDim2.fromOffset(16, 12) else UDim2.new(1, -40, 0, 6), AutomaticSize = Enum.AutomaticSize.X,
				Size = UDim2.fromOffset(0, if compact then 40 else 46), TextSize = if compact then 15 else 17, ZIndex = 5 })
			local keyed = not compact and Kit.keyText("Confirm") ~= nil
			Kit.padding(0, if keyed then 72 else 18, 0, 18).Parent = all
			if keyed then
				Kit.keycap("Confirm", { Parent = all, AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, 60, 0.5, 0), TextColor3 = Theme.Graphite,
					BackgroundTransparency = 1, StrokeColor = Theme.Graphite, StrokeT = 0.55 })
			end
			Kit.glow(all)
			Kit.click(all, claimAll, false)
			allButton = all
			firstButton = all
		elseif claimButtons[1] then
			Kit.glow(claimButtons[1])
		end

		-- ── Event ────────────────────────────────────────────────────────────
		local live = ReplicatedStorage:FindFirstChild("LiveOps")
		local eventId = live and live:GetAttribute("EventId")
		local event
		for _, e in LiveOpsConfig.Events do
			if e.Id == eventId then
				event = e
			end
		end
		if compact then
			gap(right, O_EVENT, 8)
		end
		if not event then
			heading(right, O_EVENT + 1, "Event")
			local ec = box(right, O_EVENT + 2)
			Kit.list(ec, 6)
			Kit.label("NO EVENT RIGHT NOW", 24, { Parent = ec, LayoutOrder = 1, FontFace = Theme.Display, TextWrapped = false, Size = UDim2.new(1, 0, 0, 28) })
			Kit.label("Check back soon.", 15, { Parent = ec, LayoutOrder = 2, FontFace = Theme.Medium, TextColor3 = Theme.Sub, Size = UDim2.new(1, 0, 0, 20) })
			return
		end
		local rec = p.Events[event.Id] or { Tokens = 0, Quests = {}, Claimed = {} }
		local ends = Economy.ParseUtcDate(event.StartUtc) + event.Days * 86400
		heading(right, O_EVENT + 1, "Event", untilText(math.max(0, ends - now)))
		local ec = box(right, O_EVENT + 2)
		Kit.list(ec, 10)
		Kit.label(string.upper(event.Name), 28, { Parent = ec, LayoutOrder = 1, FontFace = Theme.Display, TextWrapped = false,
			TextTruncate = Enum.TextTruncate.AtEnd, Size = UDim2.new(1, 0, 0, 32) })

		local v = event.Car and VehicleConfig.Get(event.Car.Id)
		if v then
			local owned = p.Owned[v.Id]
			local hero = Kit.make("Frame", { Parent = ec, LayoutOrder = 2, BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, if compact then 140 else 160),
				ClipsDescendants = true })
			CarStage.new(hero, { AutoSpin = true }):SetCar(v.Id)
			local nameRow = Kit.make("Frame", { Parent = ec, LayoutOrder = 3, BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 22) })
			Kit.label(string.upper(v.DisplayName), 16, { Parent = nameRow, Size = UDim2.new(0.55, 0, 1, 0), FontFace = Theme.Display, TextWrapped = false,
				TextTruncate = Enum.TextTruncate.AtEnd })
			local price = event.Car.TokenPrice
			Kit.label(if owned then "✓ Owned" else `{Kit.number(math.min(rec.Tokens, price))} / {Kit.number(price)} {event.Token}`, 14, { Parent = nameRow,
				AnchorPoint = Vector2.new(1, 0), Position = UDim2.fromScale(1, 0), Size = UDim2.new(0.45, 0, 1, 0), FontFace = Theme.Medium,
				TextColor3 = if owned then Theme.Mint else Theme.Sub, TextXAlignment = Enum.TextXAlignment.Right, TextWrapped = false })
			if not owned then
				Kit.progress(ec, math.clamp(rec.Tokens / math.max(price, 1), 0, 1), { LayoutOrder = 4, Height = 3 })
				local row = Kit.make("Frame", { Parent = ec, LayoutOrder = 5, BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 42) })
				local rl = Kit.list(row, 14, true)
				rl.VerticalAlignment = Enum.VerticalAlignment.Center
				if rec.Tokens >= price then
					local b = Kit.button("GET IT", true, { Parent = row, LayoutOrder = 1, Size = UDim2.fromOffset(150, 42), TextSize = 16 })
					Kit.click(b, function()
						confirmEventCar(event, v, rec)
					end)
					if #claimable == 0 then
						Kit.glow(b)
					end
					firstButton = firstButton or b
				end
				local robux = Kit.make("TextButton", { Parent = row, LayoutOrder = 2, Text = `or R$ {event.Car.Robux}`, TextSize = 15, FontFace = Theme.SemiBold,
					TextColor3 = Theme.PremiumText, BackgroundTransparency = 1, AutoButtonColor = false, AutomaticSize = Enum.AutomaticSize.X,
					Size = UDim2.fromOffset(0, 42), SelectionImageObject = Kit.FocusRing })
				Kit.click(robux, function()
					ctx.fire("PromptProduct", "EventCar_" .. event.Car.Id)
				end)
			end
		else
			Kit.label(`{Kit.number(rec.Tokens)} {event.Token}`, 15, { Parent = ec, LayoutOrder = 2, FontFace = Theme.Medium, TextColor3 = Theme.Sub,
				Size = UDim2.new(1, 0, 0, 20), TextWrapped = false })
		end

		gap(right, O_EVENT + 3, 2)
		for i, q in event.Quests do
			local qr = rec.Quests[q.Id]
			local claimed = rec.Claimed[q.Id] == true
			local prog = if claimed then q.Target else (qr and qr.Progress or 0)
			questRow(right, O_EVENT + 3 + i, q.Title, prog, q.Target, `{q.Tokens} {event.Token}`, if claimed then "done" else nil, compact)
		end
	end

	local extra = {
		OnKey = function(action: string)
			if action == "Confirm" then
				claimAll()
			end
		end,
		Focus = function()
			return firstButton
		end,
	}

	return function(p)
		profile = p
		render()
	end, extra
end
