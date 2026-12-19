--!nonstrict
-- HudButtons (ModuleScript) — StarterPlayerScripts/UI
-- The always-on buttons over the world, in one row so they never overlap:
--   PC:    top-left pills  [≡ MENU M] [car CAR C] [✓ QUESTS] [bag STORE]   (icon, word, key)
--   Phone: round icons under the minimap  (≡) (car) (✓)  — fewer, so the screen stays clear
-- Each has a hover lift, a press squeeze and an optional red count badge.
--   HudButtons.add(name, order, icon, text, keyAction?, onClick, phoneToo) -> TextButton
--   HudButtons.badge(button, n)
--   HudButtons.Row (the Frame), HudButtons.Gui

local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local GuiService = game:GetService("GuiService")
local Theme = require(script.Parent.Theme)
local Kit = require(script.Parent.Kit)

local HudButtons = {}
HudButtons.Row = nil :: Frame?
HudButtons.Gui = nil :: ScreenGui?

local PHONE = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled
HudButtons.Phone = PHONE
HudButtons.MinimapPhone = 0 -- the HUD sets the phone minimap's pixel size; the row sits under it

local function ensure()
	if HudButtons.Row then
		return HudButtons.Row
	end
	local player = Players.LocalPlayer
	local gui = Kit.make("ScreenGui", { Name = "SurgeHudButtons", ResetOnSpawn = false, IgnoreGuiInset = true, DisplayOrder = 4,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling, Parent = player:WaitForChild("PlayerGui") }) :: ScreenGui
	local row = Kit.make("Frame", { Name = "Row", Parent = gui, BackgroundTransparency = 1, AutomaticSize = Enum.AutomaticSize.XY,
		Size = UDim2.fromOffset(0, 0) }) :: Frame
	Kit.list(row, if PHONE then 8 else 8, true).VerticalAlignment = Enum.VerticalAlignment.Center
	HudButtons.Gui, HudButtons.Row = gui, row
	HudButtons.Place()
	return row
end

-- PC: under the Roblox top bar. Phone: under the minimap (top-left).
function HudButtons.Place()
	local row = HudButtons.Row
	if not row then
		return
	end
	local inset = GuiService:GetGuiInset().Y
	row.Position = if PHONE then UDim2.fromOffset(16, inset + 10 + HudButtons.MinimapPhone + 10) else UDim2.fromOffset(16, inset + 10)
end

function HudButtons.add(name: string, order: number, icon: string, text: string, keyAction: string?, onClick: () -> (), phoneToo: boolean): TextButton?
	if PHONE and not phoneToo then
		return nil
	end
	local row = ensure()
	local b = Kit.make("TextButton", { Name = name, Parent = row, LayoutOrder = order, Text = "", AutoButtonColor = false,
		BackgroundColor3 = Theme.Ink, BackgroundTransparency = 0.22, SelectionImageObject = Kit.FocusRing,
		Size = if PHONE then UDim2.fromOffset(46, 46) else UDim2.fromOffset(0, 42), AutomaticSize = if PHONE then Enum.AutomaticSize.None else Enum.AutomaticSize.X },
		{ Kit.corner(if PHONE then 23 else 12) }) :: TextButton
	local stroke = Kit.stroke(b, 0.84, nil, 1.5)
	local inner = Kit.make("Frame", { Parent = b, BackgroundTransparency = 1, Size = UDim2.fromScale(if PHONE then 1 else 0, 1),
		AutomaticSize = if PHONE then Enum.AutomaticSize.None else Enum.AutomaticSize.X }) :: Frame
	if PHONE then
		Kit.icon(icon, 22, Theme.OffWhite, { Parent = inner, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5) })
	else
		Kit.padding(0, 10, 0, 12).Parent = inner
		local l = Kit.list(inner, 8, true)
		l.VerticalAlignment = Enum.VerticalAlignment.Center
		Kit.icon(icon, 18, Theme.OffWhite, { Parent = inner, LayoutOrder = 1 })
		Kit.label(text, 15, { Parent = inner, LayoutOrder = 2, FontFace = Theme.Display, AutomaticSize = Enum.AutomaticSize.X,
			Size = UDim2.fromOffset(0, 20), TextWrapped = false })
		if keyAction then
			Kit.keycap(keyAction, { Parent = inner, LayoutOrder = 3, Size = UDim2.fromOffset(0, 22) })
		end
	end
	local scale = Kit.make("UIScale", { Parent = b }) :: UIScale
	local fast = TweenInfo.new(0.14, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
	local function hover(on: boolean)
		TweenService:Create(b, fast, { BackgroundTransparency = if on then 0.05 else 0.22 }):Play()
		TweenService:Create(stroke, fast, { Color = if on then Theme.Amber else Theme.OffWhite, Transparency = if on then 0.3 else 0.84 }):Play()
		TweenService:Create(scale, fast, { Scale = if on then 1.04 else 1 }):Play()
	end
	b.MouseEnter:Connect(function()
		hover(true)
	end)
	b.MouseLeave:Connect(function()
		hover(false)
	end)
	b.SelectionGained:Connect(function()
		hover(true)
	end)
	b.SelectionLost:Connect(function()
		hover(false)
	end)
	b.MouseButton1Down:Connect(function()
		TweenService:Create(scale, TweenInfo.new(0.07), { Scale = 0.93 }):Play()
	end)
	b.InputEnded:Connect(function()
		TweenService:Create(scale, TweenInfo.new(0.22, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = 1 }):Play()
	end)
	Kit.click(b, onClick, false)
	-- pop in once at start
	scale.Scale = 0.6
	TweenService:Create(scale, TweenInfo.new(0.35, Enum.EasingStyle.Back, Enum.EasingDirection.Out, 0, false, 0.1 + order * 0.05), { Scale = 1 }):Play()
	return b
end

-- Red count bubble on the button's top-right corner (0 hides it); it bounces when the number goes up.
function HudButtons.badge(b: GuiObject?, n: number)
	if not b then
		return
	end
	local dot = b:FindFirstChild("Badge") :: TextLabel?
	if not dot then
		dot = Kit.label("", 12, { Name = "Badge", Parent = b, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(1, -4, 0, 4),
			Size = UDim2.fromOffset(20, 20), BackgroundColor3 = Theme.Red, FontFace = Theme.Bold, TextColor3 = Theme.OffWhite,
			TextXAlignment = Enum.TextXAlignment.Center, TextWrapped = false, ZIndex = 3 })
		Kit.make("UICorner", { Parent = dot, CornerRadius = UDim.new(1, 0) })
		Kit.make("UIScale", { Parent = dot })
	end
	local was = tonumber(dot.Text) or 0
	dot.Visible = n > 0
	dot.Text = tostring(math.min(n, 99))
	if n > was then
		local s = dot:FindFirstChildOfClass("UIScale") :: UIScale
		s.Scale = 1.5
		TweenService:Create(s, TweenInfo.new(0.35, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = 1 }):Play()
	end
end

return HudButtons
