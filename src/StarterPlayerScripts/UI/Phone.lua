--!nonstrict
-- Phone (ModuleScript) — StarterPlayerScripts/UI/Phone
-- The driver's trip UI, top-right (spec: docs/ui/preview_v3_minimal/01, 02, 03):
--   offer    a small card: passenger type · "180 m away", the fare, "2 riders · 1.4 km trip",
--            Skip [Q] and ACCEPT [E] (the glowing button), an expiry bar along the top edge
--   trip     one pill: icon + "180 m · 2:05". Tap it for "Cancel trip" (press twice). A short
--            line under it only when it matters ("Slow down to pick up", "Picking up…").
--   summary  stars, what you earned, one line of details; gone after a few seconds
-- Pure view: TripController decides what to show and calls :Live() with numbers.

local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Theme = require(script.Parent.Theme)
local Kit = require(script.Parent.Kit)
local Sound = require(script.Parent.Sound)
local LiveOpsConfig = require(ReplicatedStorage.Config.LiveOpsConfig)
local MonetizationConfig = require(ReplicatedStorage.Config.MonetizationConfig)
local GameConfig = require(ReplicatedStorage.Config.GameConfig)
local MathUtil = require(ReplicatedStorage.Shared.MathUtil)
local SettingsController = require(script.Parent.Parent.Controllers.SettingsController)

local SURGE_TEXT = `Surge {LiveOpsConfig.Surge.FareMultiplier}x`
local VIP_TEXT = `VIP +{math.floor(MonetizationConfig.VipCashBonus * 100 + 0.5)}%`
local CARD_W = 340
local BG = Color3.fromHex("15171A")

local Phone = {}
Phone.__index = Phone

local function clock(seconds: number): string
	seconds = math.max(0, math.floor(seconds + 0.5))
	return string.format("%d:%02d", seconds // 60, seconds % 60)
end
Phone.Clock = clock

local function riders(n: number): string
	return if n == 1 then "1 rider" else `{n} riders`
end

function Phone.new(parent: Instance)
	local self = setmetatable({}, Phone)
	-- everything hangs off the top-right corner
	local root = Kit.make("Frame", { Name = "Phone", Parent = parent, AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -40, 0, 30),
		Size = UDim2.fromOffset(CARD_W, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1, Visible = false }) :: Frame
	local l = Kit.list(root, 8)
	l.HorizontalAlignment = Enum.HorizontalAlignment.Right

	-- fit small screens (phones) and big ones
	local scale = Kit.make("UIScale", { Parent = root }) :: UIScale
	local function fit()
		local cam = Workspace.CurrentCamera
		local size = if cam then cam.ViewportSize else Vector2.new(1600, 900)
		scale.Scale = math.clamp(math.min(size.Y / 900, size.X / 1500), 0.62, 1.1)
		root.Position = UDim2.new(1, if size.X < 1000 then -14 else -40, 0, if size.X < 1000 then 12 else 30)
	end
	fit()
	if Workspace.CurrentCamera then
		Workspace.CurrentCamera:GetPropertyChangedSignal("ViewportSize"):Connect(fit)
	end

	self.Root = root
	self.View = nil
	self.Refs = {}
	self.Mode = "Hidden"
	return self
end

function Phone:_newView(mode: string): Frame
	for _, old in self.Root:GetChildren() do
		if old.Name == "View" then
			old:Destroy() -- including one still shrinking away from Hide()
		end
	end
	self.Refs = {}
	self.Mode = mode
	local view = Kit.make("Frame", { Name = "View", Parent = self.Root, BackgroundTransparency = 1, Size = UDim2.fromOffset(CARD_W, 0),
		AutomaticSize = Enum.AutomaticSize.Y }) :: Frame
	local l = Kit.list(view, 8)
	l.HorizontalAlignment = Enum.HorizontalAlignment.Right
	self.View = view
	if not self.Root.Visible then
		self.Root.Visible = true
	end
	Kit.pop(view)
	return view
end

local function card(view: Frame, order: number): Frame
	local c = Kit.make("Frame", { Parent = view, LayoutOrder = order, BackgroundColor3 = BG, BackgroundTransparency = 0.06, BorderSizePixel = 0,
		Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, ClipsDescendants = false }, { Kit.corner(14) }) :: Frame
	Kit.stroke(c, Theme.LineT)
	return c
end

-- ── New order ────────────────────────────────────────────────────────────────
-- offer: the server's OrderOffered table. Keycaps follow the device (nothing on touch).
function Phone:ShowOffer(offer, _keys, onAccept: () -> (), onDecline: () -> ())
	local view = self:_newView("Offer")
	local refs = self.Refs
	local c = card(view, 1)
	-- expiry: a thin bar along the top edge
	local track = Kit.make("Frame", { Parent = c, Position = UDim2.fromOffset(14, 0), Size = UDim2.new(1, -28, 0, 3), BackgroundTransparency = 1,
		ClipsDescendants = true })
	refs.Bar = Kit.make("Frame", { Parent = track, Size = UDim2.fromScale(1, 1), BackgroundColor3 = Theme.OffWhite, BorderSizePixel = 0 }, { Kit.corner(2) })

	local body = Kit.make("Frame", { Parent = c, BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y },
		{ Kit.padding(16, 18, 16, 18) })
	Kit.list(body, 4)
	local top = Kit.make("Frame", { Parent = body, LayoutOrder = 1, BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 22) })
	Kit.label(offer.Name, 16, { Parent = top, Size = UDim2.new(0.64, 0, 1, 0), FontFace = Theme.SemiBold, TextWrapped = false,
		TextTruncate = Enum.TextTruncate.AtEnd, TextColor3 = if offer.Criminal then Theme.Red else Theme.OffWhite })
	refs.Pickup = Kit.label("", 14, { Parent = top, AnchorPoint = Vector2.new(1, 0), Position = UDim2.fromScale(1, 0), Size = UDim2.new(0.36, 0, 1, 0),
		FontFace = Theme.Medium, TextColor3 = Theme.Sub, TextXAlignment = Enum.TextXAlignment.Right, TextWrapped = false })
	Kit.label(Kit.money(offer.EstFare), 42, { Parent = body, LayoutOrder = 2, FontFace = Theme.Display, Size = UDim2.new(1, 0, 0, 50), TextWrapped = false })
	local details = `{riders(offer.Riders)} · {MathUtil.FormatDistance(offer.Km * GameConfig.STUDS_PER_KM, SettingsController.Get("Units"))} trip`
	if type(offer.DropoffDistrict) == "string" then
		details ..= ` to {offer.DropoffDistrict}`
	end
	if offer.Surge then
		details ..= ` · {SURGE_TEXT}`
	end
	Kit.label(details, 14, { Parent = body, LayoutOrder = 3, FontFace = Theme.Medium, TextColor3 = Theme.Sub, Size = UDim2.new(1, 0, 0, 20),
		TextWrapped = false, TextTruncate = Enum.TextTruncate.AtEnd })
	if offer.Criminal then
		Kit.label("The police will chase you.", 14, { Parent = body, LayoutOrder = 4, FontFace = Theme.Medium, TextColor3 = Theme.Red,
			Size = UDim2.new(1, 0, 0, 20), TextWrapped = false })
	elseif type(offer.Mood) == "table" then
		Kit.label(`{offer.Mood.Label} · {offer.Mood.Line}`, 14, { Parent = body, LayoutOrder = 4, FontFace = Theme.SemiBold,
			TextColor3 = Theme.OffWhite, Size = UDim2.new(1, 0, 0, 20), TextWrapped = false, TextTruncate = Enum.TextTruncate.AtEnd })
	end

	Kit.make("Frame", { Parent = body, LayoutOrder = 5, BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 8) })
	local buttons = Kit.make("Frame", { Parent = body, LayoutOrder = 6, BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 48) })
	local function keyed(b: TextButton, action: string, onAmber: boolean)
		local has = Kit.keyText(action) ~= nil
		b.TextXAlignment = if has then Enum.TextXAlignment.Left else Enum.TextXAlignment.Center
		Kit.padding(0, if has then 10 else 12, 0, if has then 20 else 12).Parent = b
		Kit.keycap(action, { Parent = b, AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.fromScale(1, 0.5), Size = UDim2.fromOffset(0, 24),
			TextColor3 = if onAmber then Theme.Graphite else nil, BackgroundTransparency = if onAmber then 1 else nil,
			StrokeColor = if onAmber then Theme.Graphite else nil, StrokeT = if onAmber then 0.55 else nil })
	end
	local decline = Kit.button("Skip", false, { Parent = buttons, Size = UDim2.new(0.36, -5, 1, 0), TextSize = 16 })
	keyed(decline, "Decline", false)
	local accept = Kit.button("ACCEPT", true, { Name = "Accept", Parent = buttons, AnchorPoint = Vector2.new(1, 0), Position = UDim2.fromScale(1, 0),
		Size = UDim2.new(0.64, -5, 1, 0), TextSize = 20 })
	keyed(accept, "Accept", true)
	Kit.glow(accept)
	Kit.click(accept, onAccept)
	Kit.click(decline, onDecline)
	refs.Buttons = { accept, decline }
	Sound.play("Offer")
end

-- After Accept / Skip: grey the buttons until the server answers.
function Phone:SetPending()
	for _, b in self.Refs.Buttons or {} do
		Kit.setEnabled(b, false)
	end
end

-- ── Trip in progress ─────────────────────────────────────────────────────────
-- phase: "ToPickup" | "ToDropoff". onCancel is called on the SECOND press (confirm).
function Phone:ShowTrip(info, phase: string, onCancel: () -> ())
	local pickup = phase == "ToPickup"
	local view = self:_newView(phase)
	local refs = self.Refs

	local pill = Kit.make("TextButton", { Parent = view, LayoutOrder = 1, Text = "", AutoButtonColor = false, BackgroundColor3 = BG,
		BackgroundTransparency = 0.06, AutomaticSize = Enum.AutomaticSize.X, Size = UDim2.fromOffset(0, 40), Selectable = false },
		{ Kit.make("UICorner", { CornerRadius = UDim.new(1, 0) }), Kit.padding(0, 18, 0, 16) }) :: TextButton
	refs.Stroke = Kit.stroke(pill, Theme.LineT)
	local pl = Kit.list(pill, 9, true)
	pl.VerticalAlignment = Enum.VerticalAlignment.Center
	Kit.icon(if pickup then "person" else "flag", 15, if info.Criminal then Theme.Red else Theme.OffWhite, { Parent = pill, LayoutOrder = 1 })
	refs.Distance = Kit.label("", 17, { Parent = pill, LayoutOrder = 2, FontFace = Theme.SemiBold, AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, 22), TextWrapped = false })
	Kit.label("·", 17, { Parent = pill, LayoutOrder = 3, FontFace = Theme.SemiBold, TextColor3 = Theme.Mute, AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, 22), TextWrapped = false })
	refs.Timer = Kit.label("", 17, { Parent = pill, LayoutOrder = 4, FontFace = Theme.SemiBold, AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, 22), TextWrapped = false, TextColor3 = Theme.Sub })
	refs.Bumps = Kit.label("", 15, { Parent = pill, LayoutOrder = 5, FontFace = Theme.SemiBold, AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, 22), TextWrapped = false, TextColor3 = Theme.Red, Visible = false })

	refs.Hint = Kit.label("", 14, { Parent = view, LayoutOrder = 2, FontFace = Theme.SemiBold, AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, 18), TextWrapped = false, TextXAlignment = Enum.TextXAlignment.Right, TextStrokeTransparency = 0.6, Visible = false })

	-- tap the pill: Cancel trip (press twice to confirm)
	local cancel = Kit.button("Cancel trip", false, { Parent = view, LayoutOrder = 3, AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, 34), TextSize = 14, Visible = false })
	Kit.padding(0, 16).Parent = cancel
	local armedUntil = 0
	local function reset()
		cancel.Text = "Cancel trip"
		cancel.TextColor3 = Theme.OffWhite
	end
	Kit.click(pill, function()
		cancel.Visible = not cancel.Visible
		reset()
	end)
	Kit.click(cancel, function()
		if os.clock() < armedUntil then
			Kit.setEnabled(cancel, false)
			onCancel()
			task.delay(2, function()
				if cancel.Parent then -- the server didn't end the trip (request dropped): allow a retry
					Kit.setEnabled(cancel, true)
				end
			end)
			return
		end
		armedUntil = os.clock() + 3
		cancel.Text = if pickup then "Press again to cancel" else "Press again · rider rates 1★"
		cancel.TextColor3 = Theme.Red
		task.delay(3, function()
			if cancel.Parent and os.clock() >= armedUntil then
				reset()
				cancel.Visible = false
			end
		end)
	end, false)
end

-- A crash: flash the pill's edge red.
function Phone:Flash()
	local stroke = self.Refs.Stroke
	if not stroke then
		return
	end
	stroke.Color = Theme.Red
	stroke.Transparency = 0
	TweenService:Create(stroke, TweenInfo.new(0.8), { Transparency = Theme.LineT }):Play()
	task.delay(0.8, function()
		if stroke.Parent then
			stroke.Color = Theme.OffWhite
		end
	end)
end

-- ── Summary ──────────────────────────────────────────────────────────────────
function Phone:ShowSummary(s)
	local view = self:_newView("Summary")
	local c = card(view, 1)
	local body = Kit.make("Frame", { Parent = c, BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y },
		{ Kit.padding(16, 18, 16, 18) })
	Kit.list(body, 4)
	if s.Rated == false then
		Kit.label(if s.Criminal then "Got away" else "No rating", 16, { Parent = body, LayoutOrder = 1, FontFace = Theme.SemiBold,
			TextColor3 = if s.Criminal then Theme.Red else Theme.Sub, Size = UDim2.new(1, 0, 0, 22) })
	else
		Kit.label(`{string.rep("★", s.Stars)}<font color="#5A5F66">{string.rep("★", 5 - s.Stars)}</font>`, 22, { Parent = body, LayoutOrder = 1,
			RichText = true, FontFace = Theme.Bold, Size = UDim2.new(1, 0, 0, 26), TextWrapped = false })
	end
	Kit.label("+" .. Kit.money(s.Fare + (s.Tip or 0)), 40, { Parent = body, LayoutOrder = 2, FontFace = Theme.Display, Size = UDim2.new(1, 0, 0, 48),
		TextWrapped = false })
	local parts = {}
	if s.Tip > 0 then
		table.insert(parts, `Tip {Kit.money(s.Tip)}`)
	end
	table.insert(parts, `+{s.Exp} EXP`)
	table.insert(parts, if s.OnTime then "On time" else "Late")
	if s.Crashes > 0 then
		table.insert(parts, if s.Crashes == 1 then "1 bump" else `{s.Crashes} bumps`)
	end
	if s.Surge then
		table.insert(parts, SURGE_TEXT)
	end
	if s.RushHour then
		table.insert(parts, "Rush hour")
	end
	if s.Vip then
		table.insert(parts, VIP_TEXT)
	end
	Kit.label(table.concat(parts, " · "), 14, { Parent = body, LayoutOrder = 3, FontFace = Theme.Medium, TextColor3 = Theme.Sub,
		Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y })
	Sound.play("Claim")
end

function Phone:Hide()
	local view = self.View
	self.View = nil
	self.Refs = {}
	self.Mode = "Hidden"
	if view then
		Kit.vanish(view, function()
			view:Destroy()
			if not self.View then
				self.Root.Visible = false
			end
		end)
	else
		self.Root.Visible = false
	end
end

-- Per-frame numbers from TripController. Fields are optional; only present labels change.
--   Timer: string, TimerColor: Color3, Bar: 0..1, Pickup: "180 m", Distance: string,
--   Hint: string ("" hides it), Bumps: number
function Phone:Live(v)
	local refs = self.Refs
	if refs.Timer and v.Timer then
		refs.Timer.Text = v.Timer
		refs.Timer.TextColor3 = v.TimerColor or Theme.Sub
	end
	if refs.Bar and v.Bar then
		refs.Bar.Size = UDim2.fromScale(math.clamp(v.Bar, 0, 1), 1)
		refs.Bar.BackgroundColor3 = if v.Bar < 0.25 then Theme.Red else Theme.OffWhite
	end
	if refs.Pickup and v.Pickup then
		refs.Pickup.Text = if v.Pickup ~= "" then `{v.Pickup} away` else ""
	end
	if refs.Distance and v.Distance then
		refs.Distance.Text = v.Distance
	end
	if refs.Hint and v.Hint then
		refs.Hint.Text = v.Hint
		refs.Hint.Visible = v.Hint ~= ""
	end
	if refs.Bumps and v.Bumps then
		refs.Bumps.Visible = v.Bumps > 0
		refs.Bumps.Text = `· {v.Bumps} bump{if v.Bumps == 1 then "" else "s"}`
	end
end

return Phone
