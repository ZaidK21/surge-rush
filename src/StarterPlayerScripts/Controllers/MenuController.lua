--!nonstrict
-- MenuController (ModuleScript) — StarterPlayerScripts/Controllers
-- The full-screen menu (spec: docs/ui/preview_v3_minimal). One page at a time: Dealership,
-- Garage, Driver Pass, Quests, Leaderboards, Store. Pages live in UI/Menu/*; each is
--   function(page: Frame, ctx) -> refresh(profile)   (optionally returns a second value:
--   { OnKey = function(action) -> handled?, Focus = function() -> GuiObject? })
-- Only the visible page is rebuilt when the profile changes. Every button only sends a request:
-- the server re-checks everything (prices, ranks, ownership).
--
-- Two layouts, picked from the screen size (rebuilt if the window crosses the line):
--   wide     top bar: brand, [Q] tabs [E], rank badge + thin EXP bar, cash, gear, close
--   compact  (phones, small tablets) cash, gear, close top-right; icon tab bar at the bottom.
--            Pages get ctx.compact = true and keep their top row clear of the right corner
--            (ctx.cornerWidth design px).
-- The rank name and EXP numbers appear on hover (tap on touch). Cash counts up and down when
-- it changes while the menu is open; a spend shows a red ▼ amount under it for a moment.
--
-- Controls
--   open / close    MENU button (top-left), M, gamepad View (Select). B or M closes / goes back.
--   tabs            Q / E, gamepad LB / RB
--   page keys       W A S D / arrows, Enter (the page decides), gamepad: D-pad / stick moves the
--                   focus ring, A presses.
-- While the menu is open, driving keys are held by the menu, so the car coasts instead of
-- steering. A new order still pops up on the phone (it sits above the menu) with E / Q.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ContextActionService = game:GetService("ContextActionService")
local GuiService = game:GetService("GuiService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Remotes = require(ReplicatedStorage.Shared.Remotes)
local RankConfig = require(ReplicatedStorage.Config.RankConfig)
local GameConfig = require(ReplicatedStorage.Config.GameConfig)
local DriverPassConfig = require(ReplicatedStorage.Config.DriverPassConfig)
local SettingsSchema = require(ReplicatedStorage.Shared.SettingsSchema)
local UI = script.Parent.Parent.UI
local Theme = require(UI.Theme)
local HudButtons = require(UI.HudButtons)
local Kit = require(UI.Kit)
local Sound = require(UI.Sound)
local ProfileController = require(script.Parent.ProfileController)
local SettingsController = require(script.Parent.SettingsController)

local MenuController = {}
local player = Players.LocalPlayer

local PAGES = {
	{ Id = "Dealership", Title = "Dealership", Short = "Cars", Icon = "car", Module = "Dealership" },
	{ Id = "Garage", Title = "Garage", Short = "Garage", Icon = "garage", Module = "Garage" },
	{ Id = "Pass", Title = "Driver Pass", Short = "Pass", Icon = "ticket", Module = "Pass" },
	{ Id = "Quests", Title = "Quests", Short = "Quests", Icon = "checkbox", Module = "Quests" },
	{ Id = "Leaderboards", Title = "Leaderboards", Short = "Ranks", Icon = "trophy", Module = "Leaderboards" },
	{ Id = "Store", Title = "Store", Short = "Store", Icon = "bag", Module = "Store" },
}
local ROMAN = { "I", "II", "III", "IV", "V", "VI", "VII", "VIII" }
local ACTION_OPEN = "SR_MenuToggle"
local ACTION_KEYS = "SR_MenuKeys"
local KEY_PRIORITY = Enum.ContextActionPriority.High.Value + 10 -- above driving; below a live order (TripController)

-- Design sizes (Kit.canvas scales them to the screen).
local WIDE_W, WIDE_H = 1680, 910
local COMPACT_W, COMPACT_H = 900, 420
local COMPACT_BELOW = 0.72 -- the wide layout would be drawn smaller than this: use compact
local TAB_BAR_H = 60

-- Keys the open menu owns (driving keys included, so the car doesn't steer behind the menu).
local KEYMAP = {
	[Enum.KeyCode.Q] = "TabPrev", [Enum.KeyCode.ButtonL1] = "TabPrev",
	[Enum.KeyCode.E] = "TabNext", [Enum.KeyCode.ButtonR1] = "TabNext",
	[Enum.KeyCode.M] = "Back", [Enum.KeyCode.ButtonB] = "Back", [Enum.KeyCode.ButtonSelect] = "Back",
	[Enum.KeyCode.A] = "Left", [Enum.KeyCode.Left] = "Left",
	[Enum.KeyCode.D] = "Right", [Enum.KeyCode.Right] = "Right",
	[Enum.KeyCode.DPadLeft] = "Left", [Enum.KeyCode.DPadRight] = "Right", -- sliders only (see onKey)
	[Enum.KeyCode.W] = "Up", [Enum.KeyCode.Up] = "Up",
	[Enum.KeyCode.S] = "Down", [Enum.KeyCode.Down] = "Down",
	[Enum.KeyCode.Return] = "Confirm", [Enum.KeyCode.KeypadEnter] = "Confirm",
	[Enum.KeyCode.ButtonR2] = "Hold", [Enum.KeyCode.ButtonL2] = "Hold", -- gamepad throttle / brake
}

local gui: ScreenGui
local root: Frame
local holder: Frame
local closing = false -- Hide() is animating out
local canvas: Frame
local openButton: GuiButton
local hudQuests: GuiButton? = nil
local hudStore: GuiButton? = nil
local header
local pages: { [string]: any } = {}
local current = "Dealership"
local compact = false
local modalClose: (() -> ())? = nil
local modalConfirm: (() -> ())? = nil
local settings -- { frame, panel, open: boolean }
local shownCash: number? = nil -- what the cash label shows (for the count)

-- ── Page context ─────────────────────────────────────────────────────────────
local ctx = { compact = false, cornerWidth = 0 }
function ctx.fire(remote: string, ...)
	Remotes.Get(remote):FireServer(...)
end
function ctx.ownsPass(key: string): boolean
	return player:GetAttribute("Pass_" .. key) == true
end
function ctx.profile()
	return ProfileController.Profile
end
function ctx.open(pageId: string)
	MenuController.Show(pageId)
end
function ctx.toast(kind: string, text: string)
	require(script.Parent.LiveOpsController).Toast(kind, text)
end
function ctx.refresh()
	MenuController.Refresh()
end
function ctx.sound(name: string)
	Sound.play(name)
end
-- Helper texts that show the first time only (SettingsSchema.SeenKeys).
function ctx.seen(key: string): boolean
	return SettingsController.Seen(key)
end
function ctx.markSeen(key: string)
	SettingsController.MarkSeen(key)
end
-- Close the menu and get into this car (calls it to the road unless a trip is running).
function ctx.drive(vehicleId: string)
	MenuController.Hide()
	local okT, TripController = pcall(require, script.Parent.TripController)
	if okT and TripController.Phase ~= "Idle" then
		ctx.toast("Trip", "Your new car is ready after this trip.")
		return
	end
	local okV, VehicleInputController = pcall(require, script.Parent.VehicleInputController)
	local car = okV and VehicleInputController.Car
	if car and car:GetAttribute("VehicleId") == vehicleId then
		return
	end
	Remotes.Get("SpawnVehicle"):FireServer(vehicleId)
end
-- A dimmed confirm card over the whole menu. Back (M / B) cancels, Confirm (Enter) runs onConfirm.
function ctx.modal(width: number, onConfirm: (() -> ())?): (Frame, () -> ())
	if modalClose then
		modalClose()
	end
	local card, close = Kit.modal(canvas, width, function()
		modalClose, modalConfirm = nil, nil
	end)
	modalClose, modalConfirm = close, onConfirm
	return card, close
end
function ctx.select(obj: GuiObject?)
	if obj and Kit.Mode == "Gamepad" and root.Visible then
		GuiService.SelectedObject = obj
	end
end

-- ── Header ───────────────────────────────────────────────────────────────────
local function counts(p)
	local quests = 0
	for _, list in { p.Quests and p.Quests.Daily or {}, p.Quests and p.Quests.Weekly or {} } do
		for _, rec in list do
			if rec.Done and not rec.Claimed then
				quests += 1
			end
		end
	end
	local pass = 0
	local season
	for _, s in DriverPassConfig.Seasons do
		if s.Id == p.Pass.Season then
			season = s
		end
	end
	if season then
		for n = 1, DriverPassConfig.TierFor(p.Pass.Xp) do
			for _, track in { "Free", "Premium" } do
				if (track == "Free" or p.Pass.Premium) and not p.Pass.Claimed[track][tostring(n)]
					and DriverPassConfig.RewardFor(season, track, n) then
					pass += 1
				end
			end
		end
	end
	return { Pass = pass, Quests = quests }
end

local function setCash(p, animate: boolean)
	local cash = p.Cash
	if shownCash == nil or not animate then
		header.cash.Text = Kit.money(cash)
	elseif cash ~= shownCash then
		Kit.countTo(header.cash, shownCash, cash, 0.7)
		if cash < shownCash then
			header.drop.Text = `▼ {Kit.money(shownCash - cash)}`
			Kit.fadeOut(header.drop, 1.6, 0.6)
		end
	end
	shownCash = cash
end

local function refreshHeader(p, animate: boolean)
	local r = RankConfig.Ranks[p.Rank]
	if not r then
		return
	end
	setCash(p, animate)
	local c = counts(p)
	for id, pg in pages do
		local n = c[id]
		pg.badge.Visible = n ~= nil and n > 0
		pg.badge.Text = if n then tostring(math.min(n, 99)) else ""
	end
	if not header.badge then
		return -- compact: no rank cluster
	end
	header.badge.Text = tostring(p.Rank)
	if r.ExpToNext > 0 then
		local tier = RankConfig.TierFor(p.Rank, p.Exp)
		header.title.Text = `{r.Name}` .. (if r.Tiers > 1 then ` · Tier {ROMAN[tier] or tier}` else "")
		header.exp.Text = `{Kit.number(p.Exp)} / {Kit.number(r.ExpToNext)} EXP`
			.. (if (p.BankedExp or 0) > 0 then `  ·  +{Kit.number(p.BankedExp)} banked` else "")
		header.fill.Size = UDim2.fromScale(math.clamp(p.Exp / r.ExpToNext, 0, 1), 1)
	else
		local span = GameConfig.Progression.AscendantLevelExp
		header.title.Text = `Ascendant · Level {p.AscLevel or 0}`
		header.exp.Text = `{Kit.number(p.AscExp or 0)} / {Kit.number(span)} EXP`
		header.fill.Size = UDim2.fromScale(math.clamp((p.AscExp or 0) / span, 0, 1), 1)
	end
end

local function paintTabs()
	for id, pg in pages do
		local on = id == current
		pg.tab:SetAttribute("Active", on)
		if compact then
			local c = if on then Theme.OffWhite else Theme.Mute
			pg.title.TextColor3 = c
			for _, d in pg.icon:GetDescendants() do
				if d:IsA("UIStroke") then
					d.Color = c
				elseif d:IsA("Frame") and d.BackgroundTransparency < 1 then
					d.BackgroundColor3 = c
				end
			end
		else
			pg.tab.BackgroundTransparency = if on then 0 else 1
			pg.title.TextColor3 = if on then Theme.Graphite else Theme.Sub
		end
	end
end

-- ── Settings panel ───────────────────────────────────────────────────────────
local creditsClose: (() -> ())? = nil -- the Credits card, opened from Settings
local function closeSettings()
	if creditsClose then
		creditsClose()
	end
	if settings and settings.open then
		settings.open = false
		local s = settings
		Kit.vanish(s.panel, function()
			if not s.open then
				s.frame.Visible = false
			end
		end)
		Sound.play("Tab")
	end
end

local function fillSettings(panel: Frame): GuiObject?
	for _, c in panel:GetChildren() do
		if not c:IsA("UICorner") and not c:IsA("UIStroke") and not c:IsA("UIPadding") then
			c:Destroy()
		end
	end
	Kit.list(panel, 0)
	Kit.label("SETTINGS", 30, { Parent = panel, LayoutOrder = 0, FontFace = Theme.Display, Size = UDim2.new(1, 0, 0, 46), TextWrapped = false })
	local first: GuiObject? = nil
	for i, row in SettingsSchema.Rows do
		local f = SettingsSchema.Fields[row.Key]
		if row.Key == "Steering" and not UserInputService.TouchEnabled then
			continue -- a phone-only choice
		end
		local line = Kit.make("Frame", { Parent = panel, LayoutOrder = i, BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 54) })
		Kit.make("Frame", { Parent = line, Size = UDim2.new(1, 0, 0, 1), BackgroundColor3 = Theme.OffWhite, BackgroundTransparency = Theme.LineT,
			BorderSizePixel = 0 })
		Kit.label(row.Label, 17, { Parent = line, FontFace = Theme.Medium, Size = UDim2.new(0.45, 0, 1, 0), TextWrapped = false })
		local right = { AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, 0, 0.5, 0) }
		local control
		if row.Toggle then
			control = Kit.toggle(line, SettingsController.DriveHintsOn(), function(on)
				SettingsController.Set(row.Key, if on then "On" else "Off")
			end, right)
		elseif f.Kind == "choice" then
			local opts = {}
			for _, o in f.Options do
				table.insert(opts, { Value = o, Text = row.Labels and row.Labels[o] or o })
			end
			right.Size = UDim2.fromOffset(if #opts == 2 then 220 else 260, 40)
			control = Kit.segmented(line, opts, SettingsController.Get(row.Key), function(v)
				SettingsController.Set(row.Key, v)
			end, right)
		elseif f.Kind == "number" then
			right.Size = UDim2.fromOffset(270, 40)
			control = Kit.slider(line, SettingsController.Get(row.Key), function(v)
				SettingsController.Set(row.Key, v)
			end, right)
		elseif f.Kind == "bool" then
			control = Kit.toggle(line, SettingsController.Get(row.Key) == true, function(on)
				SettingsController.Set(row.Key, on)
			end, right)
		end
		first = first or control
	end
	-- Tutorial: run the guided steps again from the start
	local tline = Kit.make("Frame", { Parent = panel, LayoutOrder = #SettingsSchema.Rows + 1, BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 54) })
	Kit.make("Frame", { Parent = tline, Size = UDim2.new(1, 0, 0, 1), BackgroundColor3 = Theme.OffWhite, BackgroundTransparency = Theme.LineT,
		BorderSizePixel = 0 })
	Kit.label("Tutorial", 17, { Parent = tline, FontFace = Theme.Medium, Size = UDim2.new(0.45, 0, 1, 0), TextWrapped = false })
	local replay = Kit.button("Replay", false, { Parent = tline, AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, 0, 0.5, 0),
		Size = UDim2.fromOffset(110, 40) })
	Kit.click(replay, function()
		MenuController.Hide()
		require(script.Parent.TutorialController).Replay()
	end, "Tab")
	local line = Kit.make("Frame", { Parent = panel, LayoutOrder = #SettingsSchema.Rows + 2, BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 54) })
	Kit.make("Frame", { Parent = line, Size = UDim2.new(1, 0, 0, 1), BackgroundColor3 = Theme.OffWhite, BackgroundTransparency = Theme.LineT,
		BorderSizePixel = 0 })
	Kit.label("Credits", 17, { Parent = line, FontFace = Theme.Medium, Size = UDim2.new(0.45, 0, 1, 0), TextWrapped = false })
	local view = Kit.button("View", false, { Parent = line, AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, 0, 0.5, 0),
		Size = UDim2.fromOffset(110, 40) })
	Kit.click(view, function()
		if creditsClose then
			return
		end
		creditsClose = require(UI.Menu.Credits)(canvas, compact, function()
			creditsClose = nil
			if Kit.Mode == "Gamepad" and view.Parent then
				GuiService.SelectedObject = view
			end
		end)
	end, "Tab")
	return first or view
end

local function openSettings()
	if not settings then
		return
	end
	if settings.open then
		closeSettings()
		return
	end
	settings.open = true
	local first = fillSettings(settings.panel)
	settings.frame.Visible = true
	Kit.pop(settings.panel)
	Sound.play("Tab")
	if first and Kit.Mode == "Gamepad" then
		GuiService.SelectedObject = if first:IsA("GuiButton") then first else first:FindFirstChildWhichIsA("GuiButton", true)
	end
end

local function buildSettings()
	local dim = Kit.make("TextButton", { Name = "Settings", Parent = canvas, Text = "", AutoButtonColor = false, Selectable = false,
		Visible = false, ZIndex = 40, Size = UDim2.fromScale(1, 1), BackgroundColor3 = Color3.fromHex("08090B"),
		BackgroundTransparency = 0.35 }) :: TextButton
	dim.Activated:Connect(closeSettings)
	local panel
	if compact then
		local sc = Kit.scroll({ Parent = dim, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.new(0, 560, 1, -24), BackgroundColor3 = Theme.Modal, BackgroundTransparency = 0, ScrollBarThickness = 3 })
		Kit.corner(14).Parent = sc
		Kit.stroke(sc, Theme.Line2T)
		local blocker = Kit.make("TextButton", { Parent = sc, Text = "", AutoButtonColor = false, Selectable = false, BackgroundTransparency = 1,
			Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y }) -- taps inside the card don't close it
		panel = Kit.make("Frame", { Parent = blocker, BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y },
			{ Kit.padding(18, 24, 10, 24) }) :: Frame
	else
		panel = Kit.make("TextButton", { Parent = dim, Text = "", AutoButtonColor = false, Selectable = false, AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, -40, 0, 98), Size = UDim2.fromOffset(540, 0), AutomaticSize = Enum.AutomaticSize.Y,
			BackgroundColor3 = Theme.Modal }, { Kit.corner(14), Kit.padding(20, 26, 8, 26) }) :: Frame
		Kit.stroke(panel, Theme.Line2T)
	end
	settings = { frame = dim, panel = panel, open = false }
end

-- ── Show / hide ──────────────────────────────────────────────────────────────
local function focusPage()
	if Kit.Mode ~= "Gamepad" or not root.Visible then
		return
	end
	local page = pages[current]
	local target = page and page.extra and page.extra.Focus and page.extra.Focus()
	GuiService.SelectedObject = target or (page and page.tab)
end

local function refresh(animate: boolean)
	local p = ProfileController.Profile
	if not p or not root or not root.Visible then
		return
	end
	refreshHeader(p, animate)
	local page = pages[current]
	if page then
		local ok, err = pcall(page.refresh, p)
		if not ok then
			warn("[Menu] " .. current .. ": " .. tostring(err))
		end
	end
	-- pages rebuild their buttons: if the gamepad focus went with them, put it back
	local sel = GuiService.SelectedObject
	if Kit.Mode == "Gamepad" and not (settings and settings.open) and (not sel or not sel:IsDescendantOf(root)) then
		focusPage()
	end
end

function MenuController.Refresh()
	refresh(true)
end

local function onKey(_, state, input)
	if state ~= Enum.UserInputState.Begin then
		return Enum.ContextActionResult.Sink
	end
	local action = KEYMAP[input.KeyCode]
	if (action == "Left" or action == "Right") and Kit.step(GuiService.SelectedObject, if action == "Right" then 1 else -1) then
		return Enum.ContextActionResult.Sink -- a focused slider took it
	end
	if input.KeyCode == Enum.KeyCode.DPadLeft or input.KeyCode == Enum.KeyCode.DPadRight then
		return Enum.ContextActionResult.Pass -- not on a slider: normal gamepad navigation
	end
	if settings and settings.open then
		if action == "Back" then
			if creditsClose then
				creditsClose()
			else
				closeSettings()
				focusPage()
			end
		end
		return Enum.ContextActionResult.Sink
	end
	if action == "Back" then
		if modalClose then
			modalClose()
		else
			MenuController.Hide()
		end
	elseif action == "TabPrev" or action == "TabNext" then
		if modalClose then
			return Enum.ContextActionResult.Sink
		end
		local i = 1
		for k, def in PAGES do
			if def.Id == current then
				i = k
			end
		end
		i = (i - 1 + (if action == "TabNext" then 1 else -1)) % #PAGES + 1
		MenuController.Show(PAGES[i].Id)
	elseif action == "Confirm" and modalConfirm then
		local fn = modalConfirm
		if modalClose then
			modalClose()
		end
		fn()
	elseif action and action ~= "Hold" and not modalClose then
		local page = pages[current]
		if page and page.extra and page.extra.OnKey then
			local ok, err = pcall(page.extra.OnKey, action)
			if not ok then
				warn("[Menu] key: " .. tostring(err))
			end
		end
	end
	return Enum.ContextActionResult.Sink
end

local function bindKeys(on: boolean)
	if on then
		local keys = {}
		for k in KEYMAP do
			table.insert(keys, k)
		end
		ContextActionService:BindActionAtPriority(ACTION_KEYS, onKey, false, KEY_PRIORITY, table.unpack(keys))
	else
		ContextActionService:UnbindAction(ACTION_KEYS)
	end
end

function MenuController.Show(pageId: string?)
	if modalClose then
		modalClose()
	end
	closeSettings()
	local changed = pageId ~= nil and pages[pageId] ~= nil and pageId ~= current
	if pageId and pages[pageId] then
		current = pageId
	end
	for id, pg in pages do
		pg.frame.Visible = id == current
	end
	paintTabs()
	local wasOpen = root.Visible and not closing
	closing = false
	root.Visible = true
	openButton.Visible = false
	if not wasOpen then
		root.BackgroundTransparency = 1
		TweenService:Create(root, TweenInfo.new(0.2), { BackgroundTransparency = 0 }):Play()
		Kit.pop(holder)
		bindKeys(true)
		Sound.play("Open")
	elseif changed then
		Sound.play("Tab")
	end
	refresh(wasOpen) -- no count-up for changes that happened while the menu was closed
	focusPage()
end

function MenuController.Hide()
	if modalClose then
		modalClose()
	end
	closeSettings()
	if not root.Visible or closing then
		return
	end
	closing = true
	TweenService:Create(root, TweenInfo.new(0.15), { BackgroundTransparency = 1 }):Play()
	Kit.vanish(holder, function()
		if closing then
			closing = false
			root.Visible = false
		end
	end)
	openButton.Visible = true
	if header and header.tip then
		header.tip.Visible = false
	end
	bindKeys(false)
	GuiService.SelectedObject = nil
end

-- The home screen's Settings and Credits buttons open these straight away.
function MenuController.ShowSettings()
	MenuController.Show()
	if settings and not settings.open then
		openSettings()
	end
end

function MenuController.ShowCredits()
	MenuController.Show()
	if not creditsClose then
		creditsClose = require(UI.Menu.Credits)(canvas, compact, function()
			creditsClose = nil
		end)
	end
end

function MenuController.Toggle()
	if root.Visible and not closing then
		MenuController.Hide()
	else
		MenuController.Show()
	end
end

function MenuController.IsOpen(): boolean
	return root ~= nil and root.Visible and not closing
end

-- ── Build ────────────────────────────────────────────────────────────────────
-- Back to the cinematic home screen (not mid-trip: the order would be lost).
local function goHome()
	local okT, TripController = pcall(require, script.Parent.TripController)
	if okT and TripController.Phase ~= "Idle" then
		ctx.toast("Trip", "Finish your trip first.")
		return
	end
	MenuController.Hide()
	local home: any = (require :: any)(script.Parent.HomeController) -- lazy: HomeController requires this module
	home.Show()
end

local function iconButton(parent: Instance, icon: string, order: number, size: number): TextButton
	local b = Kit.button("", false, { Parent = parent, LayoutOrder = order, Size = UDim2.fromOffset(size, size) })
	Kit.icon(icon, math.floor(size * 0.42), Theme.OffWhite, { Parent = b, AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5) })
	return b
end

local function makePage(def, i: number, body: Frame, tab: GuiButton, title: TextLabel, count: TextLabel, icon: Frame?)
	tab.Activated:Connect(function()
		MenuController.Show(def.Id)
	end)
	local frame = Kit.make("Frame", { Parent = body, BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), Visible = false })
	local ok, refreshFn, extra = pcall(function()
		return require(UI.Menu:WaitForChild(def.Module))(frame, ctx)
	end)
	if not ok then
		warn("[Menu] page " .. def.Module .. " failed: " .. tostring(refreshFn))
		refreshFn, extra = function() end, nil
	end
	pages[def.Id] = { frame = frame, refresh = refreshFn, extra = extra, tab = tab, title = title, badge = count, icon = icon, order = i }
end

local function countBadge(parent: Instance, props: { [string]: any }?): TextLabel
	local p = { Parent = parent, Visible = false, FontFace = Theme.Bold, TextColor3 = Color3.new(1, 1, 1), BackgroundColor3 = Theme.Red,
		BackgroundTransparency = 0, TextXAlignment = Enum.TextXAlignment.Center, AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(20, 20), TextWrapped = false }
	for k, v in props or {} do
		p[k] = v
	end
	local count = Kit.label("", 12, p)
	Kit.make("UICorner", { Parent = count, CornerRadius = UDim.new(1, 0) })
	Kit.padding(0, 6).Parent = count
	Kit.make("UISizeConstraint", { Parent = count, MinSize = Vector2.new(20, 20) })
	return count
end

local function buildWideBar(body: Frame)
	local top = Kit.make("Frame", { Parent = canvas, ZIndex = 5, BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 76) }, { Kit.padding(0, 40) })
	local left = Kit.make("Frame", { Parent = top, BackgroundTransparency = 1, Size = UDim2.new(1, -420, 1, 0) })
	local row = Kit.list(left, 6, true)
	row.VerticalAlignment = Enum.VerticalAlignment.Center
	local brand = Kit.label(`SURGE <font color="#F2A33A">RUSH</font>`, 22, { Parent = left, LayoutOrder = 1, RichText = true, FontFace = Theme.Display,
		AutomaticSize = Enum.AutomaticSize.X, Size = UDim2.fromOffset(0, 28), TextWrapped = false })
	Kit.make("Frame", { Parent = left, LayoutOrder = 2, BackgroundTransparency = 1, Size = UDim2.fromOffset(22, 1) })
	Kit.keycap("TabPrev", { Parent = left, LayoutOrder = 3 })
	local tabs = Kit.make("Frame", { Parent = left, LayoutOrder = 4, BackgroundTransparency = 1, AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, 44) })
	local tl = Kit.list(tabs, 2, true)
	tl.VerticalAlignment = Enum.VerticalAlignment.Center
	Kit.keycap("TabNext", { Parent = left, LayoutOrder = 5 })

	local right = Kit.make("Frame", { Parent = top, BackgroundTransparency = 1, AnchorPoint = Vector2.new(1, 0), Position = UDim2.fromScale(1, 0),
		Size = UDim2.new(0, 420, 1, 0) })
	local rl = Kit.list(right, 14, true)
	rl.VerticalAlignment = Enum.VerticalAlignment.Center
	rl.HorizontalAlignment = Enum.HorizontalAlignment.Right

	-- rank: badge + thin bar; details on hover / tap
	local rank = Kit.make("TextButton", { Parent = right, LayoutOrder = 1, Text = "", AutoButtonColor = false, Selectable = false,
		BackgroundTransparency = 1, Size = UDim2.fromOffset(132, 44) }) :: TextButton
	local badge = Kit.label("1", 17, { Parent = rank, FontFace = Theme.Display, TextColor3 = Theme.Graphite, BackgroundColor3 = Theme.OffWhite,
		BackgroundTransparency = 0, AnchorPoint = Vector2.new(0, 0.5), Position = UDim2.fromScale(0, 0.5), Size = UDim2.fromOffset(36, 36),
		TextXAlignment = Enum.TextXAlignment.Center, TextWrapped = false })
	Kit.corner(10).Parent = badge
	local _, fill = Kit.progress(rank, 0, { AnchorPoint = Vector2.new(0, 0.5), Position = UDim2.new(0, 46, 0.5, 0), Size = UDim2.fromOffset(84, 4) })
	local tip = Kit.make("Frame", { Parent = rank, Visible = false, ZIndex = 30, Position = UDim2.new(0, -8, 1, 8),
		Size = UDim2.fromOffset(0, 0), AutomaticSize = Enum.AutomaticSize.XY, BackgroundColor3 = Theme.Modal, BorderSizePixel = 0 },
		{ Kit.corner(10), Kit.padding(10, 14) }) :: Frame
	Kit.stroke(tip, Theme.Line2T)
	Kit.list(tip, 2)
	local title = Kit.label("", 15, { Parent = tip, LayoutOrder = 1, FontFace = Theme.SemiBold, AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, 20), TextWrapped = false, ZIndex = 31 })
	local exp = Kit.label("", 13, { Parent = tip, LayoutOrder = 2, FontFace = Theme.Medium, TextColor3 = Theme.Sub, AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, 18), TextWrapped = false, ZIndex = 31 })
	rank.MouseEnter:Connect(function()
		tip.Visible = true
	end)
	rank.MouseLeave:Connect(function()
		tip.Visible = false
	end)
	rank.Activated:Connect(function()
		tip.Visible = not tip.Visible
	end)

	local cash = Kit.label("$0", 30, { Parent = right, LayoutOrder = 2, FontFace = Theme.Heavy, AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, 38), TextWrapped = false })
	local drop = Kit.label("", 14, { Parent = cash, Visible = false, AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, 0, 1, -2),
		Size = UDim2.fromOffset(160, 18), FontFace = Theme.SemiBold, TextColor3 = Theme.Red, TextXAlignment = Enum.TextXAlignment.Right,
		TextWrapped = false })
	Kit.make("Frame", { Parent = right, LayoutOrder = 3, BackgroundTransparency = 1, Size = UDim2.fromOffset(4, 1) })
	Kit.click(iconButton(right, "home", 3, 40), goHome)
	local gear = iconButton(right, "gear", 4, 40)
	Kit.click(gear, openSettings, false)
	local close = iconButton(right, "close", 5, 40)
	Kit.click(close, MenuController.Hide)
	header = { badge = badge, title = title, fill = fill, exp = exp, cash = cash, drop = drop, tip = tip }

	for i, def in PAGES do
		local tab = Kit.make("TextButton", { Parent = tabs, LayoutOrder = i, Text = "", AutoButtonColor = false, BackgroundColor3 = Theme.OffWhite,
			BackgroundTransparency = 1, AutomaticSize = Enum.AutomaticSize.X, Size = UDim2.fromOffset(0, 40), SelectionImageObject = Kit.FocusRing },
			{ Kit.corner(6), Kit.padding(0, 14) }) :: TextButton
		local inner = Kit.list(tab, 8, true)
		inner.VerticalAlignment = Enum.VerticalAlignment.Center
		local t = Kit.label(def.Title, 18, { Parent = tab, LayoutOrder = 1, FontFace = Theme.SemiBold, TextColor3 = Theme.Sub,
			AutomaticSize = Enum.AutomaticSize.X, Size = UDim2.fromOffset(0, 24), TextWrapped = false })
		local count = countBadge(tab, { LayoutOrder = 2 })
		tab.MouseEnter:Connect(function()
			if current ~= def.Id then
				t.TextColor3 = Theme.OffWhite
			end
		end)
		tab.MouseLeave:Connect(function()
			if current ~= def.Id then
				t.TextColor3 = Theme.Sub
			end
		end)
		makePage(def, i, body, tab, t, count, nil)
	end

	-- Narrower screens: drop the brand so all six tabs fit.
	local function fitBar()
		local w = canvas.AbsoluteSize.X / math.max(Kit.totalScale(canvas), 0.01)
		brand.Visible = w >= 1640
	end
	canvas:GetPropertyChangedSignal("AbsoluteSize"):Connect(fitBar)
	fitBar()
end

local function buildCompactBar(body: Frame)
	-- top-right corner: cash, gear, close
	local corner = Kit.make("Frame", { Parent = canvas, ZIndex = 5, BackgroundTransparency = 1, AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -16, 0, 10), Size = UDim2.fromOffset(300, 44) }) :: Frame
	local cl = Kit.list(corner, 10, true)
	cl.HorizontalAlignment = Enum.HorizontalAlignment.Right
	cl.VerticalAlignment = Enum.VerticalAlignment.Center
	local cash = Kit.label("$0", 24, { Parent = corner, LayoutOrder = 1, FontFace = Theme.Heavy, AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, 30), TextWrapped = false })
	local drop = Kit.label("", 13, { Parent = cash, Visible = false, AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, 0, 1, -2),
		Size = UDim2.fromOffset(140, 16), FontFace = Theme.SemiBold, TextColor3 = Theme.Red, TextXAlignment = Enum.TextXAlignment.Right,
		TextWrapped = false })
	Kit.click(iconButton(corner, "home", 2, 44), goHome)
	local gear = iconButton(corner, "gear", 2, 44)
	Kit.click(gear, openSettings, false)
	local close = iconButton(corner, "close", 3, 44)
	Kit.click(close, MenuController.Hide)
	header = { cash = cash, drop = drop }
	ctx.cornerWidth = 260

	-- bottom tab bar: icon + short name
	local bar = Kit.make("Frame", { Parent = canvas, ZIndex = 5, AnchorPoint = Vector2.new(0, 1), Position = UDim2.fromScale(0, 1),
		Size = UDim2.new(1, 0, 0, TAB_BAR_H), BackgroundColor3 = Color3.fromHex("121417"), BorderSizePixel = 0 }) :: Frame
	Kit.make("Frame", { Parent = bar, Size = UDim2.new(1, 0, 0, 1), BackgroundColor3 = Theme.OffWhite, BackgroundTransparency = Theme.LineT,
		BorderSizePixel = 0 })
	local list = Kit.list(bar, 0, true)
	list.HorizontalAlignment = Enum.HorizontalAlignment.Center
	for i, def in PAGES do
		local tab = Kit.make("TextButton", { Parent = bar, LayoutOrder = i, Text = "", AutoButtonColor = false, BackgroundTransparency = 1,
			Size = UDim2.new(1 / #PAGES, 0, 1, 0), SelectionImageObject = Kit.FocusRing }) :: TextButton
		local icon = Kit.icon(def.Icon, 22, Theme.Mute, { Parent = tab, AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0, 9) })
		local t = Kit.label(def.Short, 13, { Parent = tab, AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0, 35),
			Size = UDim2.fromOffset(100, 16), FontFace = Theme.SemiBold, TextColor3 = Theme.Mute, TextXAlignment = Enum.TextXAlignment.Center,
			TextWrapped = false })
		local count = countBadge(tab, { Position = UDim2.new(0.5, 6, 0, 2), Size = UDim2.fromOffset(18, 18), ZIndex = 2 })
		makePage(def, i, body, tab, t, count, icon)
	end
end

local function wantCompact(): boolean
	local cam = Workspace.CurrentCamera
	local v = if cam then cam.ViewportSize else Vector2.new(WIDE_W, WIDE_H)
	if v.X < 2 or v.Y < 2 then
		return false
	end
	local h = v.Y - GuiService:GetGuiInset().Y
	return math.min(v.X / WIDE_W, h / WIDE_H) < COMPACT_BELOW
end

local function buildLayout()
	local wasOpen = root.Visible
	if canvas then
		if modalClose then
			modalClose()
		end
		canvas.Parent:Destroy() -- the old canvas and its host
	end
	table.clear(pages)
	settings = nil
	shownCash = nil
	compact = wantCompact()
	ctx.compact = compact
	ctx.cornerWidth = 0

	local host = Kit.make("Frame", { Parent = holder, BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1) }) :: Frame
	canvas = Kit.canvas(host, if compact then COMPACT_W else WIDE_W, if compact then COMPACT_H else WIDE_H)
	local body = Kit.make("Frame", { Parent = canvas, BackgroundTransparency = 1,
		Position = UDim2.fromOffset(0, if compact then 0 else 84), Size = UDim2.new(1, 0, 1, if compact then -TAB_BAR_H else -84) }) :: Frame
	if compact then
		buildCompactBar(body)
	else
		buildWideBar(body)
	end
	buildSettings()
	for id, pg in pages do
		pg.frame.Visible = id == current
	end
	paintTabs()
	if wasOpen then
		refresh(false)
	end
end

local function build()
	gui = Kit.make("ScreenGui", { Name = "SurgeMenu", ResetOnSpawn = false, IgnoreGuiInset = true, DisplayOrder = 10,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling, Parent = player:WaitForChild("PlayerGui") }) :: ScreenGui

	local inset = GuiService:GetGuiInset()
	-- HUD buttons (UI/HudButtons row): MENU, and QUESTS / STORE with a red count when something is waiting
	openButton = HudButtons.add("MenuButton", 1, "menu", "MENU", "Menu", MenuController.Toggle, true) :: any
	hudQuests = HudButtons.add("QuestsButton", 3, "checkbox", "QUESTS", nil, function()
		MenuController.Show("Quests")
	end, true)
	hudStore = HudButtons.add("StoreButton", 4, "bag", "STORE", nil, function()
		MenuController.Show("Store")
	end, false)

	-- Backdrop (covers the world: the menu is a place, not a popup)
	root = Kit.make("Frame", { Name = "Menu", Parent = gui, Visible = false, Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Theme.Ink, BorderSizePixel = 0, Active = true }) :: Frame
	Kit.make("UIGradient", { Parent = root, Rotation = 90, Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, Color3.fromHex("1C1F23")),
		ColorSequenceKeypoint.new(0.55, Color3.fromHex("16181B")),
		ColorSequenceKeypoint.new(1, Theme.Ink),
	}) })
	-- a faint warm floor light behind the stage (very low, so it reads as light, not colour)
	Kit.make("Frame", { Parent = root, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.34, 0.62), Size = UDim2.fromScale(0.5, 0.3),
		BackgroundColor3 = Theme.Amber, BackgroundTransparency = 0.965, BorderSizePixel = 0 }, { Kit.make("UICorner", { CornerRadius = UDim.new(1, 0) }) })

	holder = Kit.make("Frame", { Parent = root, BackgroundTransparency = 1, Position = UDim2.fromOffset(0, inset.Y),
		Size = UDim2.new(1, 0, 1, -inset.Y) }) :: Frame
	buildLayout()

	-- Rebuild when the window crosses between the wide and compact layouts.
	local pendingCheck = false
	local watched: Camera? = nil
	local function watchCamera(cam: Camera?)
		if not cam or cam == watched then
			return
		end
		watched = cam
		cam:GetPropertyChangedSignal("ViewportSize"):Connect(function()
			if pendingCheck or cam ~= Workspace.CurrentCamera then
				return
			end
			pendingCheck = true
			task.delay(0.4, function()
				pendingCheck = false
				if wantCompact() ~= compact then
					buildLayout()
				end
			end)
		end)
	end
	watchCamera(Workspace.CurrentCamera)
	Workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
		watchCamera(Workspace.CurrentCamera)
	end)
end

function MenuController.Start()
	GuiService.AutoSelectGuiEnabled = false -- View/Select opens our menu instead of free UI navigation
	build()
	-- a click that rebuilds its page (class pills, garage items, board pills) destroys the focused
	-- button; without this the D-pad goes dead until the next refresh
	GuiService:GetPropertyChangedSignal("SelectedObject"):Connect(function()
		if GuiService.SelectedObject == nil and root.Visible and Kit.Mode == "Gamepad" then
			task.defer(function()
				if GuiService.SelectedObject == nil and root.Visible and not (settings and settings.open) then
					focusPage()
				end
			end)
		end
	end)
	ProfileController.Changed:Connect(MenuController.Refresh)
	ProfileController.Changed:Connect(function(p)
		local c = counts(p)
		HudButtons.badge(hudQuests, c.Quests or 0)
		HudButtons.badge(hudStore, c.Store or 0)
	end)
	-- Pass ownership arrives as attributes: refresh the open page when one changes.
	player.AttributeChanged:Connect(function(name)
		if string.sub(name, 1, 5) == "Pass_" then
			MenuController.Refresh()
		end
	end)
	Kit.onModeChanged(function(mode)
		if mode == "Gamepad" then
			focusPage()
		elseif root.Visible then
			GuiService.SelectedObject = nil
		end
	end)
	ContextActionService:BindAction(ACTION_OPEN, function(_, state)
		if state == Enum.UserInputState.Begin then
			MenuController.Toggle()
		end
		return Enum.ContextActionResult.Sink
	end, false, Enum.KeyCode.M, Enum.KeyCode.ButtonSelect)
end

return MenuController
