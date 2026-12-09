--!nonstrict
-- Leaderboards page (spec: docs/ui/preview_v3_minimal/11_leaderboards.png).
--   one line   "Resets in 4d 9h" on the left, the prizes on the right
--   boards     the top 10 of each board; your row is filled OffWhite and reads "You".
--              Outside the top 10 your row sits under the list, with your place if the
--              server sent it, otherwise "–".
-- Phone: one board at a time, picked with pills.
-- The server caches the boards for 60 s; this page asks at most once a minute. Boards reset
-- Monday 00:00 UTC; rewards are paid on your next join.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")
local Remotes = require(ReplicatedStorage.Shared.Remotes)
local LiveOpsConfig = require(ReplicatedStorage.Config.LiveOpsConfig)
local Economy = require(ReplicatedStorage.Shared.Economy)
local Theme = require(script.Parent.Parent.Theme)
local Kit = require(script.Parent.Parent.Kit)

local ME = Players.LocalPlayer.UserId
local SHOW = 10

local function fmt(boardId: string, value: number): string
	if boardId == "cash" then
		return Kit.money(value)
	end
	return Kit.number(value)
end

local function prizesText(): string
	local parts = {}
	for _, r in LiveOpsConfig.LeaderboardRewards do
		table.insert(parts, `{if r.MaxPlace == 1 then "1st" else `Top {r.MaxPlace}`} {Kit.money(r.Cash)}`)
	end
	return "Prizes: " .. table.concat(parts, " · ")
end

return function(page: Frame, ctx)
	local compact = ctx.compact
	local cache, fetchedAt, fetching = nil, -math.huge, false
	local shown = 1 -- phone: which board

	local render
	local function fetch()
		if fetching then
			return
		end
		fetching = true
		task.spawn(function()
			local ok, data = pcall(function()
				return Remotes.Get("GetLeaderboards"):InvokeServer()
			end)
			fetching = false
			if ok and type(data) == "table" then
				cache = data
			end
			fetchedAt = os.clock() -- also after a failure: don't hammer the server
			if page.Visible and render then
				render(ctx.profile())
			end
		end)
	end

	-- one line of a board
	local function line(parent: Instance, order: number, place: string, name: string, value: string, isMe: boolean, podium: boolean, h: number)
		local row = Kit.make("Frame", { Parent = parent, LayoutOrder = order, Size = UDim2.new(1, 0, 0, h), BorderSizePixel = 0,
			BackgroundColor3 = Theme.OffWhite, BackgroundTransparency = if isMe then 0 else 1 }, { Kit.corner(8), Kit.padding(0, 14) })
		local ink = if isMe then Theme.Graphite else Theme.OffWhite
		Kit.label(place, 15, { Parent = row, Size = UDim2.new(0, 34, 1, 0), TextWrapped = false,
			FontFace = if podium then Theme.Display else Theme.Medium, TextColor3 = if isMe then Theme.Graphite elseif podium then Theme.OffWhite else Theme.Mute })
		Kit.label(name, 15, { Parent = row, Position = UDim2.fromOffset(34, 0), Size = UDim2.new(0.64, -34, 1, 0), TextWrapped = false,
			TextTruncate = Enum.TextTruncate.AtEnd, FontFace = if isMe then Theme.SemiBold else Theme.Medium, TextColor3 = ink })
		Kit.label(value, 15, { Parent = row, Position = UDim2.fromScale(0.64, 0), Size = UDim2.new(0.36, 0, 1, 0), TextXAlignment = Enum.TextXAlignment.Right,
			FontFace = Theme.SemiBold, TextWrapped = false, TextColor3 = ink })
	end

	local function board(parent: Instance, order: number, b, p, size: UDim2)
		local rowH = if compact then 32 else 44
		local card = Kit.make("Frame", { Parent = parent, LayoutOrder = order, BackgroundColor3 = Theme.Card, BorderSizePixel = 0, Size = size,
			AutomaticSize = if compact then Enum.AutomaticSize.None else Enum.AutomaticSize.Y }, { Kit.corner(12), Kit.padding(18, 14, 14, 14) }) :: Frame
		Kit.stroke(card)
		local body: Instance = card
		if compact then
			body = Kit.scroll({ Parent = card, Size = UDim2.fromScale(1, 1), ScrollBarThickness = 3 })
		end
		Kit.list(body, 0)
		if not compact then
			local title = Kit.label(string.upper(b.DisplayName), 20, { Parent = body, LayoutOrder = 0, FontFace = Theme.Display, Size = UDim2.new(1, 0, 0, 34),
				TextWrapped = false, TextTruncate = Enum.TextTruncate.AtEnd, TextYAlignment = Enum.TextYAlignment.Top })
			Kit.padding(0, 0, 0, 7).Parent = title
		end

		local data = cache and cache[b.Id]
		local mine = p.Weekly and p.Weekly[b.Stat] or 0
		if not data then
			Kit.label(if fetching or not cache then "Loading…" else "Not available right now.", 15, { Parent = body, LayoutOrder = 1, FontFace = Theme.Medium,
				TextColor3 = Theme.Sub, Size = UDim2.new(1, 0, 0, rowH), TextWrapped = false })
			return
		end
		if #data.Rows == 0 then
			Kit.label("No drivers yet this week.", 15, { Parent = body, LayoutOrder = 1, FontFace = Theme.Medium, TextColor3 = Theme.Sub,
				Size = UDim2.new(1, 0, 0, rowH), TextWrapped = false })
		end
		local myRow = nil
		for _, r in data.Rows do
			if r.UserId == ME then
				myRow = r
			end
			if r.Place <= SHOW then
				line(body, r.Place, tostring(r.Place), if r.UserId == ME then "You" else r.Name, fmt(b.Id, r.Value), r.UserId == ME, r.Place <= 3, rowH)
			end
		end
		if not myRow or myRow.Place > SHOW then
			Kit.make("Frame", { Parent = body, LayoutOrder = SHOW + 1, BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 6) })
			line(body, SHOW + 2, if myRow then tostring(myRow.Place) else "–", "You", fmt(b.Id, if myRow then myRow.Value else mine), true, false, rowH)
		end
	end

	render = function(p)
		if not p then
			return
		end
		if os.clock() - fetchedAt > 60 then
			fetch()
		end
		page:ClearAllChildren()
		local boards = LiveOpsConfig.Leaderboards
		local weekStart = Economy.ParseUtcDate("2024-01-01") -- a Monday
		local left = 7 * 86400 - (Workspace:GetServerTimeNow() - weekStart) % (7 * 86400)
		local resets = `Resets in {math.floor(left / 86400)}d {math.floor(left % 86400 / 3600)}h`

		if compact then
			-- pills for the boards, then one board
			local pills = Kit.scroll({ Parent = page, Position = UDim2.fromOffset(16, 13), Size = UDim2.new(1, -16 - ctx.cornerWidth, 0, 40),
				ScrollingDirection = Enum.ScrollingDirection.X, AutomaticCanvasSize = Enum.AutomaticSize.X, ScrollBarThickness = 0 })
			Kit.list(pills, 8, true)
			for i, b in boards do
				local pill = Kit.pill(pills, b.DisplayName, i == shown, false, { LayoutOrder = i })
				Kit.click(pill, function()
					shown = i
					render(ctx.profile())
				end, "Tab")
			end
			Kit.label(`{resets} · {prizesText()}`, 13, { Parent = page, Position = UDim2.fromOffset(16, 62), Size = UDim2.new(1, -32, 0, 18),
				FontFace = Theme.Medium, TextColor3 = Theme.Sub, TextWrapped = false, TextTruncate = Enum.TextTruncate.AtEnd })
			local b = boards[shown] or boards[1]
			if b then
				local holder = Kit.make("Frame", { Parent = page, BackgroundTransparency = 1, Position = UDim2.fromOffset(16, 88), Size = UDim2.new(1, -32, 1, -100) })
				board(holder, 1, b, p, UDim2.fromScale(1, 1))
			end
			return
		end

		Kit.label(resets, 15, { Parent = page, Position = UDim2.fromOffset(40, 22), Size = UDim2.fromOffset(400, 20), FontFace = Theme.Medium,
			TextColor3 = Theme.Sub, TextWrapped = false })
		Kit.label(prizesText(), 15, { Parent = page, AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -40, 0, 22), Size = UDim2.new(1, -520, 0, 20),
			FontFace = Theme.Medium, TextColor3 = Theme.Sub, TextXAlignment = Enum.TextXAlignment.Right, TextWrapped = false })
		local row = Kit.make("Frame", { Parent = page, BackgroundTransparency = 1, Position = UDim2.fromOffset(40, 74), Size = UDim2.new(1, -80, 1, -90) })
		local n = math.max(#boards, 1)
		local rl = Kit.list(row, 16, true)
		rl.VerticalAlignment = Enum.VerticalAlignment.Top
		for i, b in boards do
			board(row, i, b, p, UDim2.new(1 / n, -16 * (n - 1) / n, 0, 0))
		end
	end

	local extra = {
		OnKey = function(action: string)
			if compact and (action == "Left" or action == "Right") and #LiveOpsConfig.Leaderboards > 0 then
				local n = #LiveOpsConfig.Leaderboards
				shown = (shown - 1 + (if action == "Right" then 1 else -1)) % n + 1
				ctx.sound("Tab")
				render(ctx.profile())
			end
		end,
	}
	return render, extra
end
