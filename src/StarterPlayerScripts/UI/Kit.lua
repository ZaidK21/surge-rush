--!nonstrict
-- Kit (ModuleScript) — StarterPlayerScripts/UI/Kit
-- The shared building blocks every screen is made from, so the whole game looks like one
-- product (spec: docs/ui/dealership_v2.html):
--   text      label, section (small plain label), eyebrow (spaced capitals, rare), tag
--   surfaces  panel, card, divider
--   controls  button (primary / secondary / card / premium / store) with hover, press and a
--             gamepad focus ring; setEnabled; click (ignores disabled buttons, plays a sound);
--             glow (soft pulse on the ONE main button of a screen); pill (class / filter pills);
--             segmented, slider, toggle (settings rows)
--   data      progress, segments (0-10 stat bar), summary, chip, delta (▲ / ▼ / =)
--   input     keycap + hint rows that follow the last input device (keyboard / gamepad / touch)
--   layout    list, grid, scroll, canvas (one design size that scales to every screen)
--   overlay   modal (dimmed backdrop + card)
--   motion    pop, countTo (numbers count up / down), fadeOut
-- Colours and fonts come from Theme only. Amber is for the main action and the GPS route,
-- nothing else: selection, progress and "you" rows use OffWhite.

local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local Theme = require(script.Parent.Theme)
local Sound = require(script.Parent.Sound)

local Kit = {}

local FAST = TweenInfo.new(0.12, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
local ICONS: { [string]: (Frame, number, Color3) -> () } -- line icons (filled in below)

-- ── Basics ───────────────────────────────────────────────────────────────────
function Kit.make(className: string, props: { [string]: any }, children: { Instance }?): Instance
	local inst = Instance.new(className)
	for k, v in props do
		if k ~= "Parent" then
			inst[k] = v
		end
	end
	for _, c in children or {} do
		c.Parent = inst
	end
	if props.Parent then
		inst.Parent = props.Parent
	end
	return inst
end

function Kit.corner(r: number?): UICorner
	return Kit.make("UICorner", { CornerRadius = UDim.new(0, r or Theme.Radius) }) :: UICorner
end

function Kit.pad(px: number): UIPadding
	local u = UDim.new(0, px)
	return Kit.make("UIPadding", { PaddingTop = u, PaddingBottom = u, PaddingLeft = u, PaddingRight = u }) :: UIPadding
end

-- Padding with different sides (CSS order: top, right, bottom, left).
function Kit.padding(t: number, r: number?, b: number?, l: number?): UIPadding
	return Kit.make("UIPadding", {
		PaddingTop = UDim.new(0, t),
		PaddingRight = UDim.new(0, r or t),
		PaddingBottom = UDim.new(0, b or t),
		PaddingLeft = UDim.new(0, l or r or t),
	}) :: UIPadding
end

-- A hairline border (OffWhite at Theme.LineT unless told otherwise).
function Kit.stroke(parent: Instance?, transparency: number?, color: Color3?, thickness: number?): UIStroke
	return Kit.make("UIStroke", {
		Parent = parent,
		Color = color or Theme.OffWhite,
		Transparency = transparency or Theme.LineT,
		Thickness = thickness or 1,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	}) :: UIStroke
end

function Kit.label(text: string, size: number, props: { [string]: any }?): TextLabel
	local p = {
		BackgroundTransparency = 1,
		Text = text,
		TextSize = size,
		FontFace = Theme.Bold,
		TextColor3 = Theme.OffWhite,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextWrapped = true,
		Size = UDim2.new(1, 0, 0, size + 6),
	}
	for k, v in props or {} do
		p[k] = v
	end
	return Kit.make("TextLabel", p) :: TextLabel
end

-- "Car classes" -> "C A R   C L A S S E S": the spaced small capitals of the spec.
function Kit.spaced(text: string): string
	local words = {}
	for word in string.gmatch(string.upper(text), "%S+") do
		local letters = {}
		for _, code in utf8.codes(word) do
			table.insert(letters, utf8.char(code))
		end
		table.insert(words, table.concat(letters, " "))
	end
	return table.concat(words, "   ")
end

function Kit.eyebrow(text: string, props: { [string]: any }?): TextLabel
	local p = { FontFace = Theme.SemiBold, TextColor3 = Theme.Sub, TextWrapped = false, Size = UDim2.new(1, 0, 0, 16) }
	for k, v in props or {} do
		p[k] = v
	end
	return Kit.label(Kit.spaced(text), 11, p)
end

-- A small plain label for a section that shares its page with others ("Daily", "Weekly").
-- Sentence case, normal letter spacing: quieter than spaced capitals.
function Kit.section(text: string, props: { [string]: any }?): TextLabel
	local p = { FontFace = Theme.SemiBold, TextColor3 = Theme.Sub, TextWrapped = false, Size = UDim2.new(1, 0, 0, 20) }
	for k, v in props or {} do
		p[k] = v
	end
	return Kit.label(text, 15, p)
end

-- Small capital tag: filled (OffWhite) or outlined.
function Kit.tag(text: string, filled: boolean?, props: { [string]: any }?): TextLabel
	local p = {
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, 24),
		BackgroundColor3 = if filled then Theme.OffWhite else Theme.Ink,
		BackgroundTransparency = if filled then 0 else 1,
		TextColor3 = if filled then Theme.Graphite else Theme.Sub,
		TextWrapped = false,
		FontFace = Theme.Bold,
	}
	for k, v in props or {} do
		p[k] = v
	end
	local t = Kit.label(Kit.spaced(text), 11, p)
	Kit.corner(4).Parent = t
	Kit.padding(0, 10).Parent = t
	if not filled then
		Kit.stroke(t, Theme.Line2T)
	end
	return t
end

-- ── Surfaces ─────────────────────────────────────────────────────────────────
-- Dark translucent panel with a hairline border (stats box, perk box, summaries).
function Kit.panel(props: { [string]: any }): Frame
	local p = { BackgroundColor3 = Theme.Ink, BackgroundTransparency = 0.45, BorderSizePixel = 0, Size = UDim2.fromScale(1, 1) }
	for k, v in props do
		p[k] = v
	end
	local f = Kit.make("Frame", p, { Kit.corner() }) :: Frame
	Kit.stroke(f)
	return f
end

-- Solid card (list rows, store items, quest rows).
function Kit.card(props: { [string]: any }): Frame
	local p = { BackgroundColor3 = Theme.Card, BorderSizePixel = 0, Size = UDim2.new(1, -8, 0, 88) }
	for k, v in props do
		p[k] = v
	end
	local f = Kit.make("Frame", p, { Kit.corner(), Kit.pad(14) }) :: Frame
	Kit.stroke(f)
	return f
end

function Kit.divider(parent: Instance, order: number?): Frame
	return Kit.make("Frame", {
		Parent = parent,
		LayoutOrder = order or 0,
		Size = UDim2.new(1, 0, 0, 1),
		BackgroundColor3 = Theme.OffWhite,
		BackgroundTransparency = Theme.LineT,
		BorderSizePixel = 0,
	}) :: Frame
end

-- ── Gamepad focus ring (one shared template; Roblox draws it on the selected button) ──
local ring = Kit.make("Frame", { Name = "SR_FocusRing", BackgroundTransparency = 1, Size = UDim2.new(1, 8, 1, 8), Position = UDim2.fromOffset(-4, -4) }, {
	Kit.corner(Theme.Radius),
	Kit.make("UIStroke", { Color = Theme.OffWhite, Thickness = 2.5 }),
})
Kit.FocusRing = ring

-- ── Buttons ──────────────────────────────────────────────────────────────────
local VARIANTS = {
	primary = { Bg = Theme.Amber, BgT = 0, Text = Theme.Graphite, Font = Theme.Display, Size = 17 },
	secondary = { Bg = Theme.Card2, BgT = 1, Text = Theme.OffWhite, Font = Theme.SemiBold, Size = 16, Stroke = true },
	card = { Bg = Theme.Card2, BgT = 0, Text = Theme.OffWhite, Font = Theme.SemiBold, Size = 16, Stroke = true },
	premium = { Bg = Theme.Premium, BgT = 0, Text = Theme.OffWhite, Font = Theme.Display, Size = 16 },
	-- Robux items in lists: quiet purple outline, so a page of them isn't a wall of colour
	store = { Bg = Theme.Premium, BgT = 0.84, Text = Color3.fromHex("D9CCFF"), Font = Theme.Display, Size = 16, Stroke = true,
		StrokeColor = Theme.Premium, StrokeT = 0.4 },
}
local looks = setmetatable({}, { __mode = "k" }) -- [button] = { Bg, BgT, Text, Stroke? }

local function hoverLook(b: GuiButton, on: boolean)
	local base = looks[b]
	if not base or b:GetAttribute("Disabled") then
		return
	end
	local goal
	if on then
		goal = if base.BgT >= 0.99
			then { BackgroundColor3 = Theme.Card2, BackgroundTransparency = 0 }
			else { BackgroundColor3 = base.Bg:Lerp(Color3.new(1, 1, 1), 0.12), BackgroundTransparency = base.BgT }
	else
		goal = { BackgroundColor3 = base.Bg, BackgroundTransparency = base.BgT }
	end
	TweenService:Create(b, FAST, goal):Play()
end

-- variant: true / "primary" (amber), false / nil / "secondary" (outlined), "card", "premium".
function Kit.button(text: string, variant: any, props: { [string]: any }?): TextButton
	local name = if variant == true then "primary" elseif variant == false or variant == nil then "secondary" else variant
	local v = VARIANTS[name] or VARIANTS.secondary
	local p = {
		Text = text,
		TextSize = v.Size,
		FontFace = v.Font,
		AutoButtonColor = false,
		BackgroundColor3 = v.Bg,
		BackgroundTransparency = v.BgT,
		TextColor3 = v.Text,
		Size = UDim2.fromOffset(140, 40),
		SelectionImageObject = ring,
		ClipsDescendants = false,
	}
	for k, val in props or {} do
		p[k] = val
	end
	local b = Kit.make("TextButton", p, { Kit.corner(8) }) :: TextButton
	local stroke = if v.Stroke then Kit.stroke(b, v.StrokeT or Theme.Line2T, v.StrokeColor, 1.5) else nil
	looks[b] = { Bg = b.BackgroundColor3, BgT = b.BackgroundTransparency, Text = b.TextColor3, Stroke = stroke, StrokeT = v.StrokeT or Theme.Line2T }
	b.MouseEnter:Connect(function()
		hoverLook(b, true)
	end)
	b.MouseLeave:Connect(function()
		hoverLook(b, false)
	end)
	b.SelectionGained:Connect(function()
		hoverLook(b, true)
	end)
	b.SelectionLost:Connect(function()
		hoverLook(b, false)
	end)
	return b
end

-- Disabled buttons stay readable (they often say why: "Opens at rank 4").
function Kit.setEnabled(b: GuiButton, enabled: boolean, reason: string?)
	b:SetAttribute("Disabled", not enabled)
	b.Active = enabled
	b.Selectable = enabled
	if reason then
		b:SetAttribute("Reason", reason)
	end
	local base = looks[b]
	if base then
		b.BackgroundColor3 = if enabled then base.Bg else Theme.Card2
		b.BackgroundTransparency = if enabled then base.BgT else 0.35
		if b:IsA("TextButton") then
			b.TextColor3 = if enabled then base.Text else Theme.Mute
		end
		if base.Stroke then
			base.Stroke.Transparency = if enabled then base.StrokeT else Theme.LineT
		end
	else
		b.BackgroundTransparency = if enabled then 0 else 0.55
	end
end

-- Connects a click that never fires while the button is disabled. Plays a soft tap (or the
-- named UISoundConfig sound; false = silent). A disabled button answers with a low "no".
function Kit.click(b: GuiButton, fn: () -> (), sound: any?): RBXScriptConnection
	return b.Activated:Connect(function()
		if b:GetAttribute("Disabled") then
			if sound ~= false then
				Sound.play("Error")
			end
			return
		end
		if sound ~= false then
			Sound.play(if type(sound) == "string" then sound else "Tap")
		end
		fn()
	end)
end

-- The soft pulse around the ONE most important button on a screen (buy, claim, accept).
-- Drawn as a wide amber stroke outside the button, so it never disturbs layouts.
function Kit.glow(b: GuiObject): UIStroke
	local old = b:FindFirstChild("SR_Glow")
	if old then
		old:Destroy()
	end
	local base = looks[b]
	if base and base.Stroke then
		base.Stroke.Enabled = false -- one stroke per object: the glow takes its place
	end
	local g = Kit.make("UIStroke", { Name = "SR_Glow", Parent = b, Color = Theme.Amber, Thickness = 4, Transparency = 0.86,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border, LineJoinMode = Enum.LineJoinMode.Round }) :: UIStroke
	TweenService:Create(g, TweenInfo.new(1.1, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true),
		{ Thickness = 8, Transparency = 0.72 }):Play()
	local function sync()
		g.Enabled = not b:GetAttribute("Disabled")
	end
	b:GetAttributeChangedSignal("Disabled"):Connect(sync)
	sync()
	return g
end

-- One bright flash on a button (the purchase moment), then back to normal.
function Kit.flash(b: GuiObject)
	local f = Kit.make("Frame", { Parent = b, Name = "SR_Flash", Size = UDim2.fromScale(1, 1), BackgroundColor3 = Color3.new(1, 1, 1),
		BackgroundTransparency = 0.35, BorderSizePixel = 0, ZIndex = (b.ZIndex or 1) + 5 }, { Kit.corner(8) })
	TweenService:Create(f, TweenInfo.new(0.45, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { BackgroundTransparency = 1 }):Play()
	task.delay(0.5, function()
		f:Destroy()
	end)
end

-- Makes any frame-like GuiButton (rows, tiles) light up on hover / focus. `active` = keep lit.
function Kit.hoverable(b: GuiButton, idleT: number?, hoverT: number?)
	local i, h = idleT or 1, hoverT or 0
	b.AutoButtonColor = false
	b.SelectionImageObject = ring
	local function set(on: boolean)
		if not b:GetAttribute("Active") then
			TweenService:Create(b, FAST, { BackgroundTransparency = if on then h else i }):Play()
		end
	end
	b.MouseEnter:Connect(function()
		set(true)
	end)
	b.MouseLeave:Connect(function()
		set(false)
	end)
	b.SelectionGained:Connect(function()
		set(true)
	end)
	b.SelectionLost:Connect(function()
		set(false)
	end)
end

-- ── Data ─────────────────────────────────────────────────────────────────────
-- Track + fill. Returns the track and the fill (resize the fill to update).
function Kit.progress(parent: Instance, frac: number, props: { [string]: any }?): (Frame, Frame)
	local p = props or {}
	local h = p.Height or 5
	local track = Kit.make("Frame", {
		Parent = parent,
		LayoutOrder = p.LayoutOrder or 0,
		Position = p.Position or UDim2.new(),
		AnchorPoint = p.AnchorPoint or Vector2.zero,
		Size = p.Size or UDim2.new(1, 0, 0, h),
		BackgroundColor3 = Theme.OffWhite,
		BackgroundTransparency = 0.86,
		BorderSizePixel = 0,
		ClipsDescendants = true,
	}, { Kit.corner(math.ceil(h / 2)) }) :: Frame
	local fill = Kit.make("Frame", {
		Parent = track,
		Size = UDim2.fromScale(math.clamp(frac, 0, 1), 1),
		BackgroundColor3 = p.Color or Theme.OffWhite,
		BorderSizePixel = 0,
	}, { Kit.corner(math.ceil(h / 2)) }) :: Frame
	return track, fill
end

-- A 0-10 stat as ten segments (the spec's performance bars).
function Kit.segments(parent: Instance, value: number, props: { [string]: any }?): Frame
	local p = props or {}
	local row = Kit.make("Frame", {
		Parent = parent,
		LayoutOrder = p.LayoutOrder or 0,
		Position = p.Position or UDim2.new(),
		Size = p.Size or UDim2.new(1, 0, 0, 10),
		BackgroundTransparency = 1,
	}) :: Frame
	Kit.make("UIListLayout", { Parent = row, FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 4),
		SortOrder = Enum.SortOrder.LayoutOrder, VerticalAlignment = Enum.VerticalAlignment.Center })
	for i = 1, 10 do
		local cell = Kit.make("Frame", {
			Parent = row,
			LayoutOrder = i,
			Size = UDim2.new(0.1, -4, 1, 0),
			BackgroundColor3 = Theme.OffWhite,
			BackgroundTransparency = 0.88,
			BorderSizePixel = 0,
			ClipsDescendants = true,
		}, { Kit.corner(2) })
		local f = math.clamp(value - (i - 1), 0, 1)
		if f > 0 then
			Kit.make("Frame", { Parent = cell, Size = UDim2.fromScale(f, 1), BackgroundColor3 = p.Color or Theme.OffWhite, BorderSizePixel = 0 })
		end
	end
	return row
end

-- ▲ 0.3 / ▼ 0.9 / = : a change against what you have now. Shape + colour, so it reads
-- without colour too.
function Kit.delta(parent: Instance, d: number, props: { [string]: any }?): TextLabel
	local p = { Parent = parent, FontFace = Theme.SemiBold, TextWrapped = false, TextXAlignment = Enum.TextXAlignment.Right,
		TextColor3 = if d > 0 then Theme.Mint elseif d < 0 then Theme.Red else Theme.Mute, Size = UDim2.fromOffset(60, 20) }
	for k, v in props or {} do
		p[k] = v
	end
	local text = if d > 0 then string.format("▲ %.1f", d) elseif d < 0 then string.format("▼ %.1f", -d) else "="
	return Kit.label(text, p.TextSize or 15, p)
end

-- Price / Your cash / After purchase: equal columns with dividers.
-- items = { { Label = "Price", Value = "$57,000", Color = Theme.Mint? }, ... }
function Kit.summary(parent: Instance, items: { any }, props: { [string]: any }?): Frame
	local p = props or {}
	local box = Kit.make("Frame", {
		Parent = parent,
		LayoutOrder = p.LayoutOrder or 0,
		Size = p.Size or UDim2.new(1, 0, 0, 68),
		BackgroundColor3 = Theme.Ink,
		BackgroundTransparency = 0.45,
		BorderSizePixel = 0,
		ClipsDescendants = true,
	}, { Kit.corner() }) :: Frame
	Kit.stroke(box)
	local n = #items
	for i, it in items do
		local cell = Kit.make("Frame", {
			Parent = box,
			Position = UDim2.fromScale((i - 1) / n, 0),
			Size = UDim2.fromScale(1 / n, 1),
			BackgroundTransparency = 1,
		}, { Kit.padding(12, 16) })
		Kit.label(it.Label, 13, { Parent = cell, FontFace = Theme.Medium, TextColor3 = Theme.Sub, Size = UDim2.new(1, 0, 0, 18) })
		Kit.label(it.Value, 21, { Parent = cell, FontFace = Theme.Bold, TextColor3 = it.Color or Theme.OffWhite, Position = UDim2.fromOffset(0, 20),
			Size = UDim2.new(1, 0, 0, 26), TextWrapped = false, TextScaled = false, TextTruncate = Enum.TextTruncate.AtEnd })
		if i > 1 then
			Kit.make("Frame", { Parent = box, Position = UDim2.fromScale((i - 1) / n, 0), Size = UDim2.new(0, 1, 1, 0),
				BackgroundColor3 = Theme.OffWhite, BackgroundTransparency = Theme.LineT, BorderSizePixel = 0 })
		end
	end
	return box
end

-- ── Icons (drawn from frames: crisp at any scale, no image assets) ──────────
-- Line icons share one stroke weight so a row of them (the phone tab bar) looks like a set.
local function outline(parent: Instance, c: Color3, t: number, props: { [string]: any }, radius: UDim?): Frame
	local p = { Parent = parent, BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 0.5) }
	for k, v in props do
		p[k] = v
	end
	return Kit.make("Frame", p, {
		Kit.make("UICorner", { CornerRadius = radius or UDim.new(0, math.max(2, t * 1.5)) }),
		Kit.make("UIStroke", { Color = c, Thickness = t, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }),
	}) :: Frame
end
local function bar(parent: Instance, c: Color3, x: number, y: number, len: number, t: number, rot: number, size: number)
	Kit.make("Frame", { Parent = parent, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(x, y),
		Size = UDim2.fromOffset(len * size, t), Rotation = rot, BackgroundColor3 = c, BorderSizePixel = 0 }, { Kit.corner(math.ceil(t / 2)) })
end
local function disc(parent: Instance, c: Color3, x: number, y: number, d: number)
	Kit.make("Frame", { Parent = parent, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(x, y), Size = UDim2.fromScale(d, d),
		BackgroundColor3 = c, BorderSizePixel = 0 }, { Kit.make("UICorner", { CornerRadius = UDim.new(1, 0) }) })
end
ICONS = {
	car = function(f, s, c)
		local t = math.max(1.5, s / 13)
		local cabin = Kit.make("Frame", { Parent = f, BackgroundTransparency = 1, ClipsDescendants = true, Position = UDim2.fromScale(0.21, 0.1),
			Size = UDim2.fromScale(0.58, 0.34) })
		outline(cabin, c, t, { Position = UDim2.fromScale(0.5, 0.85), Size = UDim2.fromScale(0.78, 1.3) }, UDim.new(0, s * 0.16))
		outline(f, c, t, { Position = UDim2.fromScale(0.5, 0.58), Size = UDim2.fromScale(0.9, 0.3) }, UDim.new(0, s * 0.1))
		disc(f, c, 0.28, 0.78, 0.2)
		disc(f, c, 0.72, 0.78, 0.2)
	end,
	garage = function(f, s, c)
		local t = math.max(1.5, s / 13)
		bar(f, c, 0.29, 0.3, 0.56, t, -40, s)
		bar(f, c, 0.71, 0.3, 0.56, t, 40, s)
		outline(f, c, t, { Position = UDim2.fromScale(0.5, 0.68), Size = UDim2.fromScale(0.68, 0.46) }, UDim.new(0, 2))
		outline(f, c, t, { Position = UDim2.fromScale(0.5, 0.78), Size = UDim2.fromScale(0.34, 0.26) }, UDim.new(0, 1))
	end,
	ticket = function(f, s, c)
		local t = math.max(1.5, s / 13)
		outline(f, c, t, { Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.fromScale(0.9, 0.58) }, UDim.new(0, s * 0.08))
		bar(f, c, 0.36, 0.5, 0.36, t, 90, s)
	end,
	checkbox = function(f, s, c)
		local t = math.max(1.5, s / 13)
		outline(f, c, t, { Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.fromScale(0.78, 0.78) }, UDim.new(0, s * 0.14))
		bar(f, c, 0.4, 0.56, 0.22, t, 45, s)
		bar(f, c, 0.58, 0.48, 0.38, t, -50, s)
	end,
	trophy = function(f, s, c)
		local t = math.max(1.5, s / 13)
		bar(f, c, 0.5, 0.12, 0.62, t, 0, s)
		local cup = Kit.make("Frame", { Parent = f, BackgroundTransparency = 1, ClipsDescendants = true, Position = UDim2.fromScale(0.19, 0.12),
			Size = UDim2.fromScale(0.62, 0.48) })
		outline(cup, c, t, { Position = UDim2.fromScale(0.5, 0.25), Size = UDim2.fromScale(0.78, 1.4) }, UDim.new(1, 0))
		bar(f, c, 0.5, 0.68, 0.16, t, 90, s)
		bar(f, c, 0.5, 0.86, 0.42, t, 0, s)
	end,
	bag = function(f, s, c)
		local t = math.max(1.5, s / 13)
		outline(f, c, t, { Position = UDim2.fromScale(0.5, 0.62), Size = UDim2.fromScale(0.74, 0.6) }, UDim.new(0, s * 0.08))
		local clip = Kit.make("Frame", { Parent = f, BackgroundTransparency = 1, ClipsDescendants = true, Position = UDim2.fromScale(0.25, 0.04),
			Size = UDim2.fromScale(0.5, 0.28) })
		outline(clip, c, t, { Position = UDim2.fromScale(0.5, 0.9), Size = UDim2.new(0.72, 0, 1.4, 0) }, UDim.new(1, 0))
	end,
	gear = function(f, s, c)
		local t = math.max(1.5, s / 11)
		for i = 0, 7 do
			local a = math.rad(i * 45)
			Kit.make("Frame", { Parent = f, AnchorPoint = Vector2.new(0.5, 0.5), Rotation = i * 45, BorderSizePixel = 0, BackgroundColor3 = c,
				Position = UDim2.fromScale(0.5 + math.sin(a) * 0.36, 0.5 - math.cos(a) * 0.36), Size = UDim2.fromScale(0.16, 0.2) },
				{ Kit.corner(1) })
		end
		outline(f, c, t * 1.6, { Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.fromScale(0.5, 0.5) }, UDim.new(1, 0))
	end,
	menu = function(f, s, c)
		local t = math.max(2, s / 10)
		for _, y in { 0.25, 0.5, 0.75 } do
			bar(f, c, 0.5, y, 0.8, t, 0, s)
		end
	end,
	close = function(f, s, c)
		local t = math.max(2, s / 10)
		bar(f, c, 0.5, 0.5, 0.95, t, 45, s)
		bar(f, c, 0.5, 0.5, 0.95, t, -45, s)
	end,
	home = function(f, s, c)
		local t = math.max(1.5, s / 13)
		bar(f, c, 0.3, 0.3, 0.5, t, -42, s)
		bar(f, c, 0.7, 0.3, 0.5, t, 42, s)
		outline(f, c, t, { Position = UDim2.fromScale(0.5, 0.68), Size = UDim2.fromScale(0.62, 0.46) }, UDim.new(0, 2))
		bar(f, c, 0.5, 0.78, 0.22, t, 90, s)
	end,
	flag = function(f, s, c)
		local t = math.max(1.5, s / 12)
		bar(f, c, 0.24, 0.5, 0.86, t, 90, s)
		Kit.make("Frame", { Parent = f, Position = UDim2.fromScale(0.26, 0.1), Size = UDim2.fromScale(0.56, 0.4), BackgroundColor3 = c,
			BorderSizePixel = 0 }, { Kit.corner(2) })
	end,
}
function Kit.icon(kind: string, size: number, color: Color3?, props: { [string]: any }?): Frame
	local c = color or Theme.Sub
	local p = { BackgroundTransparency = 1, Size = UDim2.fromOffset(size, size) }
	for k, v in props or {} do
		p[k] = v
	end
	local f = Kit.make("Frame", p) :: Frame
	if kind == "lock" then
		Kit.make("Frame", { Parent = f, AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.fromScale(0.5, 0.05), Size = UDim2.fromScale(0.56, 0.6),
			BackgroundTransparency = 1 }, { Kit.make("UICorner", { CornerRadius = UDim.new(0.5, 0) }), Kit.make("UIStroke", { Color = c, Thickness = math.max(1.5, size / 9) }) })
		Kit.make("Frame", { Parent = f, AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.fromScale(0.5, 1), Size = UDim2.fromScale(0.8, 0.55),
			BackgroundColor3 = c, BorderSizePixel = 0 }, { Kit.corner(math.max(2, size // 7)) })
	elseif kind == "person" then
		Kit.make("Frame", { Parent = f, AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.fromScale(0.5, 0.02), Size = UDim2.fromScale(0.42, 0.42),
			BackgroundTransparency = 1 }, { Kit.make("UICorner", { CornerRadius = UDim.new(1, 0) }), Kit.make("UIStroke", { Color = c, Thickness = 1.5 }) })
		Kit.make("Frame", { Parent = f, AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.fromScale(0.5, 1), Size = UDim2.fromScale(0.86, 0.4),
			BackgroundTransparency = 1 }, { Kit.make("UICorner", { CornerRadius = UDim.new(0.5, 0) }), Kit.make("UIStroke", { Color = c, Thickness = 1.5 }) })
	elseif kind == "dot" then
		Kit.make("Frame", { Parent = f, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.fromScale(0.5, 0.5),
			BackgroundColor3 = c, BorderSizePixel = 0 }, { Kit.make("UICorner", { CornerRadius = UDim.new(1, 0) }) })
	elseif ICONS[kind] then
		ICONS[kind](f, size, c)
	else -- glyph icons ("★", "✓"): drawn with the display font
		Kit.label(kind, size, { Parent = f, Size = UDim2.fromScale(1, 1), TextColor3 = c, FontFace = Theme.SemiBold,
			TextXAlignment = Enum.TextXAlignment.Center, TextWrapped = false })
	end
	return f
end

-- Icon + text in a rounded box ("3 passengers", "+9% chance of a tip").
function Kit.chip(parent: Instance, icon: string?, text: string, props: { [string]: any }?): Frame
	local p = props or {}
	local chip = Kit.make("Frame", {
		Parent = parent,
		LayoutOrder = p.LayoutOrder or 0,
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, 34),
		BackgroundColor3 = Theme.Ink,
		BackgroundTransparency = 0.45,
		BorderSizePixel = 0,
	}, { Kit.corner(8), Kit.padding(0, 12) }) :: Frame
	Kit.stroke(chip)
	Kit.make("UIListLayout", { Parent = chip, FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 8),
		VerticalAlignment = Enum.VerticalAlignment.Center, SortOrder = Enum.SortOrder.LayoutOrder })
	if icon then
		Kit.icon(icon, 15, p.IconColor or Theme.OffWhite, { LayoutOrder = 1 }).Parent = chip
	end
	Kit.label(text, 14, { Parent = chip, LayoutOrder = 2, FontFace = Theme.Medium, AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, 20), TextWrapped = false, TextColor3 = p.TextColor or Theme.OffWhite })
	return chip
end

-- ── Pills and settings controls ─────────────────────────────────────────────
-- A rounded pill (class row, filters). on = OffWhite fill; locked adds a small lock.
function Kit.pill(parent: Instance, text: string, on: boolean, locked: boolean?, props: { [string]: any }?): TextButton
	local p = {
		Parent = parent,
		Text = "",
		AutoButtonColor = false,
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, 38),
		BackgroundColor3 = if on then Theme.OffWhite else Theme.Ink,
		BackgroundTransparency = if on then 0 else 0.6,
		SelectionImageObject = ring,
	}
	for k, v in props or {} do
		p[k] = v
	end
	local b = Kit.make("TextButton", p, { Kit.make("UICorner", { CornerRadius = UDim.new(1, 0) }), Kit.padding(0, 16) }) :: TextButton
	local stroke = Kit.stroke(b, if on then 1 else Theme.LineT)
	local l = Kit.list(b, 6, true)
	l.VerticalAlignment = Enum.VerticalAlignment.Center
	local t = Kit.label(text, 16, { Parent = b, LayoutOrder = 1, FontFace = Theme.SemiBold, AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, 22), TextWrapped = false, TextColor3 = if on then Theme.Graphite elseif locked then Theme.Mute else Theme.Sub })
	if locked then
		Kit.icon("lock", 11, if on then Theme.Graphite else Theme.Mute, { Parent = b, LayoutOrder = 2 })
	end
	if not on then
		local function set(hover: boolean)
			t.TextColor3 = if hover then Theme.OffWhite elseif locked then Theme.Mute else Theme.Sub
			stroke.Transparency = if hover then Theme.Line2T else Theme.LineT
		end
		b.MouseEnter:Connect(function()
			set(true)
		end)
		b.MouseLeave:Connect(function()
			set(false)
		end)
		b.SelectionGained:Connect(function()
			set(true)
		end)
		b.SelectionLost:Connect(function()
			set(false)
		end)
	end
	return b
end

-- Two or three choices in one rounded box (km/h | mph). Returns the box and set(value).
-- options = { { Value = "kmh", Text = "km/h" }, ... }
function Kit.segmented(parent: Instance, options: { any }, value: any, onChange: (any) -> (), props: { [string]: any }?): (Frame, (any) -> ())
	local p = props or {}
	local box = Kit.make("Frame", { Parent = parent, LayoutOrder = p.LayoutOrder or 0, AnchorPoint = p.AnchorPoint or Vector2.zero,
		Position = p.Position or UDim2.new(), Size = p.Size or UDim2.fromOffset(90 * #options + 8, 40), BackgroundColor3 = Theme.Ink,
		BackgroundTransparency = 0.4, BorderSizePixel = 0 }, { Kit.corner(8), Kit.pad(4) }) :: Frame
	Kit.stroke(box)
	Kit.list(box, 0, true)
	local buttons = {}
	local current = value
	local function paint()
		for v, b in buttons do
			local on = v == current
			b.BackgroundTransparency = if on then 0 else 1
			b.TextColor3 = if on then Theme.Graphite else Theme.Sub
			b:SetAttribute("Active", on)
		end
	end
	for i, o in options do
		local b = Kit.make("TextButton", { Parent = box, LayoutOrder = i, Text = o.Text, TextSize = 15, FontFace = Theme.SemiBold,
			AutoButtonColor = false, BackgroundColor3 = Theme.OffWhite, BackgroundTransparency = 1, TextColor3 = Theme.Sub,
			Size = UDim2.fromScale(1 / #options, 1), SelectionImageObject = ring }, { Kit.corner(6) }) :: TextButton
		buttons[o.Value] = b
		b.MouseEnter:Connect(function()
			if current ~= o.Value then
				b.TextColor3 = Theme.OffWhite
			end
		end)
		b.MouseLeave:Connect(function()
			if current ~= o.Value then
				b.TextColor3 = Theme.Sub
			end
		end)
		Kit.click(b, function()
			if current ~= o.Value then
				current = o.Value
				paint()
				onChange(o.Value)
			end
		end, "Toggle")
	end
	paint()
	return box, function(v)
		current = v
		paint()
	end
end

-- 0..1 slider with a percentage. Drag or click; gamepad / keys step by 10 % with Left / Right
-- while it has the focus ring. onChange fires while dragging (cheap) — the caller debounces.
function Kit.slider(parent: Instance, value: number, onChange: (number) -> (), props: { [string]: any }?): Frame
	local p = props or {}
	local row = Kit.make("Frame", { Parent = parent, LayoutOrder = p.LayoutOrder or 0, AnchorPoint = p.AnchorPoint or Vector2.zero,
		Position = p.Position or UDim2.new(), Size = p.Size or UDim2.fromOffset(250, 40), BackgroundTransparency = 1 }) :: Frame
	local hit = Kit.make("TextButton", { Parent = row, Text = "", AutoButtonColor = false, BackgroundTransparency = 1,
		Size = UDim2.new(1, -60, 1, 0), SelectionImageObject = ring }) :: TextButton
	local track = Kit.make("Frame", { Parent = hit, AnchorPoint = Vector2.new(0, 0.5), Position = UDim2.fromScale(0, 0.5),
		Size = UDim2.new(1, 0, 0, 4), BackgroundColor3 = Theme.OffWhite, BackgroundTransparency = 0.86, BorderSizePixel = 0 },
		{ Kit.corner(2) }) :: Frame
	local fill = Kit.make("Frame", { Parent = track, BackgroundColor3 = Theme.OffWhite, BorderSizePixel = 0 }, { Kit.corner(2) }) :: Frame
	local knob = Kit.make("Frame", { Parent = track, AnchorPoint = Vector2.new(0.5, 0.5), Size = UDim2.fromOffset(18, 18),
		BackgroundColor3 = Theme.OffWhite, BorderSizePixel = 0 }, { Kit.make("UICorner", { CornerRadius = UDim.new(1, 0) }) }) :: Frame
	local pctLabel = Kit.label("", 15, { Parent = row, AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.fromScale(1, 0.5),
		Size = UDim2.fromOffset(50, 20), FontFace = Theme.SemiBold, TextXAlignment = Enum.TextXAlignment.Right, TextWrapped = false })
	local v = math.clamp(value, 0, 1)
	local function paint()
		fill.Size = UDim2.fromScale(v, 1)
		knob.Position = UDim2.fromScale(v, 0.5)
		pctLabel.Text = `{math.floor(v * 100 + 0.5)}%`
	end
	local function setFromX(x: number)
		local w = track.AbsoluteSize.X
		if w <= 0 then
			return
		end
		local nv = math.floor(math.clamp((x - track.AbsolutePosition.X) / w, 0, 1) * 20 + 0.5) / 20 -- 5 % steps
		if nv ~= v then
			v = nv
			paint()
			onChange(v)
		end
	end
	local dragging = false
	hit.InputBegan:Connect(function(input)
		local t = input.UserInputType
		if t == Enum.UserInputType.MouseButton1 or t == Enum.UserInputType.Touch then
			dragging = true
			setFromX(input.Position.X)
		end
	end)
	hit.InputEnded:Connect(function(input)
		local t = input.UserInputType
		if t == Enum.UserInputType.MouseButton1 or t == Enum.UserInputType.Touch then
			dragging = false
			Sound.play("Toggle")
		end
	end)
	local moved = UserInputService.InputChanged:Connect(function(input)
		if dragging and row.Parent and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
			setFromX(input.Position.X)
		end
	end)
	local ended = UserInputService.InputEnded:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragging = false
		end
	end)
	row.Destroying:Connect(function()
		moved:Disconnect()
		ended:Disconnect()
	end)
	-- gamepad / keys: while the focus ring is on it, the menu sets SR_Step to -1 / 1 (Kit.step)
	hit:SetAttribute("SR_Step", 0)
	hit:GetAttributeChangedSignal("SR_Step"):Connect(function()
		local dir = hit:GetAttribute("SR_Step")
		if dir == 0 then
			return
		end
		hit:SetAttribute("SR_Step", 0)
		v = math.clamp(math.floor((v + dir * 0.1) * 10 + 0.5) / 10, 0, 1)
		paint()
		onChange(v)
		Sound.play("Toggle")
	end)
	paint()
	return row
end

-- Left / Right on a focused slider (gamepad): returns true if it was a slider.
function Kit.step(obj: Instance?, dir: number): boolean
	if obj and obj:GetAttribute("SR_Step") ~= nil then
		obj:SetAttribute("SR_Step", dir)
		return true
	end
	return false
end

-- On / off switch. Returns the button and set(on).
function Kit.toggle(parent: Instance, on: boolean, onChange: (boolean) -> (), props: { [string]: any }?): (TextButton, (boolean) -> ())
	local p = props or {}
	local b = Kit.make("TextButton", { Parent = parent, LayoutOrder = p.LayoutOrder or 0, AnchorPoint = p.AnchorPoint or Vector2.zero,
		Position = p.Position or UDim2.new(), Size = UDim2.fromOffset(46, 26), Text = "", AutoButtonColor = false, BorderSizePixel = 0,
		SelectionImageObject = ring }, { Kit.make("UICorner", { CornerRadius = UDim.new(1, 0) }) }) :: TextButton
	local knob = Kit.make("Frame", { Parent = b, AnchorPoint = Vector2.new(0, 0.5), Size = UDim2.fromOffset(20, 20), BorderSizePixel = 0 },
		{ Kit.make("UICorner", { CornerRadius = UDim.new(1, 0) }) }) :: Frame
	local state = on
	local function paint(animate: boolean)
		local goalB = { BackgroundColor3 = if state then Theme.OffWhite else Theme.Raised }
		local goalK = { Position = if state then UDim2.new(1, -23, 0.5, 0) else UDim2.new(0, 3, 0.5, 0),
			BackgroundColor3 = if state then Theme.Graphite else Theme.Mute }
		if animate then
			TweenService:Create(b, FAST, goalB):Play()
			TweenService:Create(knob, FAST, goalK):Play()
		else
			for k, v in goalB do
				b[k] = v
			end
			for k, v in goalK do
				knob[k] = v
			end
		end
	end
	Kit.click(b, function()
		state = not state
		paint(true)
		onChange(state)
	end, "Toggle")
	paint(false)
	return b, function(v)
		state = v
		paint(true)
	end
end

-- ── Input devices: keycaps that always show the right key ───────────────────
-- Actions shared by every screen. A device without a key for an action hides its keycap.
Kit.Keys = {
	Confirm = { Keyboard = "Enter", Gamepad = "A" },
	Back = { Keyboard = "M", Gamepad = "B" },
	TabPrev = { Keyboard = "Q", Gamepad = "LB" },
	TabNext = { Keyboard = "E", Gamepad = "RB" },
	Left = { Keyboard = "A" },
	Right = { Keyboard = "D" },
	Up = { Keyboard = "W" },
	Down = { Keyboard = "S" },
	Accept = { Keyboard = "E", Gamepad = "▶" },
	Decline = { Keyboard = "Q", Gamepad = "◀" },
	Menu = { Keyboard = "M", Gamepad = "Select" },
	CallCar = { Keyboard = "C", Gamepad = "▲" },
}

local function modeOf(t: Enum.UserInputType): string?
	if t == Enum.UserInputType.Touch then
		return "Touch"
	elseif string.find(t.Name, "Gamepad") then
		return "Gamepad"
	elseif t == Enum.UserInputType.Keyboard or string.find(t.Name, "Mouse") then
		return "Keyboard"
	end
	return nil
end

Kit.Mode = modeOf(UserInputService:GetLastInputType())
	or (if UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled then "Touch" else "Keyboard")

local keycaps = setmetatable({}, { __mode = "k" }) -- [TextLabel] = action or literal text
local modeListeners = {}

-- The key text for an action on the current device (nil = no key on this device).
function Kit.keyText(action: string): string?
	if Kit.Mode == "Touch" then
		return nil
	end
	local k = Kit.Keys[action]
	if not k then
		return action -- a literal key ("6", "G")
	end
	return k[Kit.Mode]
end

local function paintKeycap(cap: TextLabel, action: string)
	local text = Kit.keyText(action)
	cap.Visible = text ~= nil
	cap.Text = text or ""
end

-- A small framed key. `action` is a Kit.Keys name or a literal key ("6").
function Kit.keycap(action: string, props: { [string]: any }?): TextLabel
	local p = {
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, 26),
		BackgroundColor3 = Theme.Ink,
		BackgroundTransparency = 0.5,
		TextColor3 = Theme.Sub,
		FontFace = Theme.SemiBold,
		TextXAlignment = Enum.TextXAlignment.Center,
		TextWrapped = false,
	}
	local strokeT, strokeColor = Theme.Line2T, nil
	for k, v in props or {} do
		if k == "StrokeT" then
			strokeT = v
		elseif k == "StrokeColor" then
			strokeColor = v
		else
			p[k] = v
		end
	end
	local cap = Kit.label("", 13, p)
	Kit.corner(6).Parent = cap
	Kit.padding(0, 8).Parent = cap
	Kit.make("UISizeConstraint", { Parent = cap, MinSize = Vector2.new(26, 0) })
	Kit.stroke(cap, strokeT, strokeColor, 1.5)
	keycaps[cap] = action
	paintKeycap(cap, action)
	return cap
end

-- "Click a car or [A] [D]": a row that hides itself when the device has none of its keys.
function Kit.hint(parent: Instance, actions: { string }, text: string, props: { [string]: any }?): Frame
	local p = props or {}
	local row = Kit.make("Frame", {
		Parent = parent,
		LayoutOrder = p.LayoutOrder or 0,
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, 26),
		BackgroundTransparency = 1,
		AnchorPoint = p.AnchorPoint or Vector2.zero,
		Position = p.Position or UDim2.new(),
	}) :: Frame
	Kit.make("UIListLayout", { Parent = row, FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 6),
		VerticalAlignment = Enum.VerticalAlignment.Center, SortOrder = Enum.SortOrder.LayoutOrder })
	local before = p.KeysFirst ~= false
	Kit.label(text, 14, { Parent = row, LayoutOrder = if before then 99 else 0, FontFace = Theme.Medium, TextColor3 = Theme.Sub,
		AutomaticSize = Enum.AutomaticSize.X, Size = UDim2.fromOffset(0, 20), TextWrapped = false })
	local caps = {}
	for i, a in actions do
		table.insert(caps, Kit.keycap(a, { Parent = row, LayoutOrder = i }))
	end
	local function refresh()
		local any = false
		for _, c in caps do
			any = any or c.Visible
		end
		row.Visible = any
	end
	refresh()
	for i = #modeListeners, 1, -1 do -- forget rows of screens that were rebuilt
		local e = modeListeners[i]
		if e.row and not e.row.Parent then
			table.remove(modeListeners, i)
		end
	end
	table.insert(modeListeners, { fn = refresh, row = row })
	return row
end

-- Called with the new mode ("Keyboard" | "Gamepad" | "Touch") whenever the device changes.
function Kit.onModeChanged(fn: (string) -> ()): () -> ()
	local entry = { fn = fn }
	table.insert(modeListeners, entry)
	return function()
		local i = table.find(modeListeners, entry)
		if i then
			table.remove(modeListeners, i)
		end
	end
end

UserInputService.LastInputTypeChanged:Connect(function(t)
	local m = modeOf(t)
	if not m or m == Kit.Mode then
		return
	end
	Kit.Mode = m
	for cap, action in keycaps do
		if cap.Parent then
			paintKeycap(cap, action)
		end
	end
	for i = #modeListeners, 1, -1 do
		local e = modeListeners[i]
		if e.row and not e.row.Parent then
			table.remove(modeListeners, i)
		else
			task.spawn(e.fn, m)
		end
	end
end)

-- ── Layout ───────────────────────────────────────────────────────────────────
function Kit.list(parent: Instance, padding: number, horizontal: boolean?): UIListLayout
	return Kit.make("UIListLayout", {
		Parent = parent,
		Padding = UDim.new(0, padding),
		FillDirection = if horizontal then Enum.FillDirection.Horizontal else Enum.FillDirection.Vertical,
		SortOrder = Enum.SortOrder.LayoutOrder,
	}) :: UIListLayout
end

function Kit.scroll(props: { [string]: any }): ScrollingFrame
	local p = {
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 4,
		ScrollBarImageColor3 = Theme.Mute,
		ScrollBarImageTransparency = 0.3,
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		CanvasSize = UDim2.new(),
		Size = UDim2.fromScale(1, 1),
		VerticalScrollBarInset = Enum.ScrollBarInset.ScrollBar,
		ScrollingDirection = Enum.ScrollingDirection.Y,
		SelectionImageObject = ring,
	}
	for k, v in props do
		p[k] = v
	end
	return Kit.make("ScrollingFrame", p) :: ScrollingFrame
end

-- Product of every UIScale from `inst` up to its ScreenGui (screen px per design px).
function Kit.totalScale(inst: Instance): number
	local s, node = 1, inst
	while node and not node:IsA("LayerCollector") do
		local u = node:FindFirstChildOfClass("UIScale")
		if u then
			s *= u.Scale
		end
		node = node.Parent
	end
	return s
end

-- Responsive grid: as many columns of at least `minWidth` px as fit.
function Kit.grid(parent: GuiObject, minWidth: number, cellHeight: number, gap: number?): UIGridLayout
	local g = gap or 12
	local layout = Kit.make("UIGridLayout", { Parent = parent, CellPadding = UDim2.fromOffset(g, g), SortOrder = Enum.SortOrder.LayoutOrder }) :: UIGridLayout
	local function fit()
		local w = parent.AbsoluteSize.X / math.max(Kit.totalScale(parent), 0.01) -- design pixels, not screen pixels
		local cols = math.max(1, math.floor((w + g) / (minWidth + g)))
		layout.CellSize = UDim2.new(1 / cols, -g * (cols - 1) / cols, 0, cellHeight)
	end
	parent:GetPropertyChangedSignal("AbsoluteSize"):Connect(fit)
	fit()
	return layout
end

-- A design canvas: lay out in `refW` x `refH` design pixels; it scales to fill `parent` on any
-- screen (UIScale) and grows in the long direction, so nothing is stretched or cut.
function Kit.canvas(parent: GuiObject, refW: number, refH: number, minScale: number?, maxScale: number?): (Frame, UIScale)
	local frame = Kit.make("Frame", { Name = "Canvas", Parent = parent, BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1) }) :: Frame
	local scale = Kit.make("UIScale", { Parent = frame }) :: UIScale
	local function fit()
		local size = parent.AbsoluteSize
		if size.X < 1 or size.Y < 1 then
			return -- not laid out yet (hidden); AbsoluteSize changes once it is
		end
		local s = math.clamp(math.min(size.X / refW, size.Y / refH), minScale or 0.6, maxScale or 1.6)
		scale.Scale = s
		frame.Size = UDim2.fromScale(1 / s, 1 / s)
	end
	parent:GetPropertyChangedSignal("AbsoluteSize"):Connect(fit)
	fit()
	return frame, scale
end

-- ── Overlay ──────────────────────────────────────────────────────────────────
-- A dimmed backdrop over `host` with a centred card. Returns the card and close().
function Kit.modal(host: GuiObject, width: number, onClose: (() -> ())?): (GuiObject, () -> ())
	local dim = Kit.make("TextButton", {
		Name = "SR_Modal",
		Parent = host,
		Text = "",
		AutoButtonColor = false,
		Selectable = false,
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Color3.fromHex("08090B"),
		BackgroundTransparency = 0.28,
		ZIndex = 50,
	}) :: TextButton
	local card = Kit.make("TextButton", { -- a button with no text: taps on the card don't reach the backdrop
		Parent = dim,
		Text = "",
		AutoButtonColor = false,
		Selectable = false,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(width, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundColor3 = Theme.Modal,
		ClipsDescendants = true,
		ZIndex = 51,
	}, { Kit.corner(14) }) :: any
	Kit.stroke(card, Theme.Line2T)
	Kit.pop(card)
	dim.BackgroundTransparency = 1
	TweenService:Create(dim, TweenInfo.new(0.2), { BackgroundTransparency = 0.28 }):Play()
	local closed = false
	local function close()
		if closed then
			return
		end
		closed = true
		dim.Active = false
		TweenService:Create(dim, TweenInfo.new(0.16), { BackgroundTransparency = 1 }):Play()
		Kit.vanish(card, function()
			dim:Destroy()
		end)
		if onClose then
			onClose()
		end
	end
	dim.Activated:Connect(close) -- clicking the backdrop cancels
	return card, close
end

-- ── Formatting + motion ──────────────────────────────────────────────────────
function Kit.number(n: number): string
	local s = tostring(math.floor(math.abs(n)))
	local out = s:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")
	return (if n < 0 then "-" else "") .. out
end

function Kit.money(n: number): string
	return (if n < 0 then "-$" else "$") .. Kit.number(math.abs(n))
end

-- Counts a label from one number to another (cash after a purchase). fmt turns the number
-- into text (default Kit.money). A newer count on the same label replaces an older one.
local counting = setmetatable({}, { __mode = "k" })
function Kit.countTo(label: TextLabel, from: number, to: number, duration: number?, fmt: ((number) -> string)?)
	local f = fmt or Kit.money
	local token = (counting[label] or 0) + 1
	counting[label] = token
	local d = duration or 0.6
	local t0 = os.clock()
	task.spawn(function()
		while label.Parent and counting[label] == token do
			local a = math.clamp((os.clock() - t0) / d, 0, 1)
			local e = 1 - (1 - a) ^ 3 -- ease out
			label.Text = f(math.floor(from + (to - from) * e + 0.5))
			if a >= 1 then
				break
			end
			task.wait()
		end
	end)
end

-- Shows a small label for a moment, then fades it (the red ▼$68,000 under the cash).
function Kit.fadeOut(label: TextLabel, hold: number?, fade: number?)
	label.Visible = true
	label.TextTransparency = 0
	local token = (counting[label] or 0) + 1
	counting[label] = token
	task.delay(hold or 1.4, function()
		if counting[label] ~= token or not label.Parent then
			return
		end
		local tw = TweenService:Create(label, TweenInfo.new(fade or 0.6), { TextTransparency = 1 })
		tw.Completed:Connect(function()
			if counting[label] == token then
				label.Visible = false
			end
		end)
		tw:Play()
	end)
end

-- A short "pop in" with its own UIScale. Skipped on objects that already scale to the screen.

-- Puts a scroll position back after a rebuild. An automatic canvas has no size until the next
-- layout, and a position set before that is clamped to 0, so set it again once the size lands.
function Kit.restoreScroll(s: ScrollingFrame, pos: Vector2)
	s.CanvasPosition = pos
	local conn = s:GetPropertyChangedSignal("AbsoluteCanvasSize"):Connect(function()
		s.CanvasPosition = pos
	end)
	task.delay(0.5, function()
		conn:Disconnect()
	end)
end

function Kit.pop(gui: GuiObject)
	if not gui:FindFirstChild("SR_Pop") and gui:FindFirstChildOfClass("UIScale") then
		return -- it already has a UIScale (fit to screen); a second one would fight it
	end
	local scale = gui:FindFirstChild("SR_Pop") or Kit.make("UIScale", { Name = "SR_Pop", Parent = gui })
	scale.Scale = 0.94
	TweenService:Create(scale, TweenInfo.new(0.18, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = 1 }):Play()
	if gui:IsA("CanvasGroup") then
		gui.GroupTransparency = 1
		TweenService:Create(gui, TweenInfo.new(0.18), { GroupTransparency = 0 }):Play()
	end
end

-- The way out of Kit.pop: shrink (and fade a CanvasGroup), then onDone (destroy or hide it there).
function Kit.vanish(gui: GuiObject, onDone: (() -> ())?)
	local scale = gui:FindFirstChild("SR_Pop") or (not gui:FindFirstChildOfClass("UIScale") and Kit.make("UIScale", { Name = "SR_Pop", Parent = gui }))
	local info = TweenInfo.new(0.15, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
	if scale then
		TweenService:Create(scale, info, { Scale = 0.92 }):Play()
	end
	if gui:IsA("CanvasGroup") then
		TweenService:Create(gui, info, { GroupTransparency = 1 }):Play()
	end
	if onDone then
		task.delay(0.15, onDone)
	end
end

return Kit
