--!nonstrict
-- RewardPopup (ModuleScript) — StarterPlayerScripts/UI
-- The welcome-bonus moment after the first ride: a gift box drops in, shakes, the lid pops off,
-- light rays turn behind it, the cash counts up in mint, then two buttons.
--   RewardPopup.show(gui, amount, title, sub, primaryText, onPrimary)  -> close()
-- Everything is frames (no images to upload), so it looks the same on every device.

local TweenService = game:GetService("TweenService")
local RunService = game:GetService("RunService")
local Theme = require(script.Parent.Theme)
local Kit = require(script.Parent.Kit)
local Sound = require(script.Parent.Sound)

local RewardPopup = {}

local BOX = Color3.fromHex("2C3136")
local RIBBON = Theme.Amber

local function tween(obj, t, goal, style, dir)
	local tw = TweenService:Create(obj, TweenInfo.new(t, style or Enum.EasingStyle.Quad, dir or Enum.EasingDirection.Out), goal)
	tw:Play()
	return tw
end

function RewardPopup.show(gui: ScreenGui, amount: number, title: string, sub: string, primaryText: string, onPrimary: (() -> ())?): () -> ()
	local dim = Kit.make("TextButton", { Name = "Reward", Parent = gui, Text = "", AutoButtonColor = false, Selectable = false, ZIndex = 60,
		Size = UDim2.fromScale(1, 1), BackgroundColor3 = Color3.fromHex("08090B"), BackgroundTransparency = 1 }) :: TextButton
	local root = Kit.make("CanvasGroup", { Parent = dim, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(420, 470), BackgroundTransparency = 1, GroupTransparency = 1, ZIndex = 61 }) :: CanvasGroup
	local fit = Kit.make("UIScale", { Parent = root, Scale = 1 }) :: UIScale
	local vp = workspace.CurrentCamera.ViewportSize
	fit.Scale = math.min(1, (vp.Y - 40) / 470, (vp.X - 24) / 420)

	-- light rays: 12 thin wedges turning slowly behind the box
	local rays = Kit.make("Frame", { Parent = root, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromOffset(210, 150),
		Size = UDim2.fromOffset(380, 380), BackgroundTransparency = 1, ZIndex = 61 }) :: Frame
	for i = 0, 11 do
		Kit.make("Frame", { Parent = rays, AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.new(0, 22, 0.5, 0),
			Rotation = i * 30, BackgroundColor3 = Theme.Amber, BackgroundTransparency = 1, BorderSizePixel = 0, ZIndex = 61 }, {
			Kit.make("UIGradient", { Rotation = 90, Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(0.5, 0.75), NumberSequenceKeypoint.new(1, 0.55) }) }),
		})
	end
	-- the rays rotate about their shared bottom point, so the holder turns
	local glow = Kit.make("Frame", { Parent = root, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromOffset(210, 150),
		Size = UDim2.fromOffset(170, 170), BackgroundColor3 = Theme.Amber, BackgroundTransparency = 1, BorderSizePixel = 0, ZIndex = 61 },
		{ Kit.make("UICorner", { CornerRadius = UDim.new(1, 0) }) })

	-- the gift box: body, lid, ribbon cross, bow
	local box = Kit.make("Frame", { Parent = root, AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.fromOffset(210, -40),
		Size = UDim2.fromOffset(120, 96), BackgroundTransparency = 1, ZIndex = 62 }) :: Frame
	Kit.make("Frame", { Parent = box, AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.fromScale(0.5, 1), Size = UDim2.fromOffset(110, 74),
		BackgroundColor3 = BOX, BorderSizePixel = 0, ZIndex = 62 }, {
		Kit.corner(8),
		Kit.make("UIStroke", { Color = Theme.OffWhite, Transparency = 0.8, Thickness = 1.5 }),
		Kit.make("Frame", { AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.fromScale(0.5, 0), Size = UDim2.new(0, 16, 1, 0),
			BackgroundColor3 = RIBBON, BorderSizePixel = 0, ZIndex = 63 }),
	})
	local lid = Kit.make("Frame", { Parent = box, AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.new(0.5, 0, 1, -72), Size = UDim2.fromOffset(124, 26),
		BackgroundColor3 = BOX:Lerp(Color3.new(1, 1, 1), 0.08), BorderSizePixel = 0, ZIndex = 64 }, {
		Kit.corner(6),
		Kit.make("UIStroke", { Color = Theme.OffWhite, Transparency = 0.8, Thickness = 1.5 }),
		Kit.make("Frame", { AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.fromScale(0.5, 0), Size = UDim2.new(0, 16, 1, 0),
			BackgroundColor3 = RIBBON, BorderSizePixel = 0, ZIndex = 65 }),
	}) :: Frame
	for _, side in { -1, 1 } do -- bow loops
		Kit.make("Frame", { Parent = lid, AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.new(0.5, side * 14, 0, 4), Size = UDim2.fromOffset(26, 18),
			Rotation = side * 28, BackgroundTransparency = 1, ZIndex = 65 }, {
			Kit.make("UICorner", { CornerRadius = UDim.new(1, 0) }),
			Kit.make("UIStroke", { Color = RIBBON, Thickness = 5 }),
		})
	end

	-- text + buttons (hidden until the box opens)
	local info = Kit.make("CanvasGroup", { Parent = root, Position = UDim2.fromOffset(0, 250), Size = UDim2.fromOffset(420, 220),
		BackgroundTransparency = 1, GroupTransparency = 1, ZIndex = 66 }) :: CanvasGroup
	Kit.list(info, 6).HorizontalAlignment = Enum.HorizontalAlignment.Center
	local cash = Kit.label("+$0", 52, { Parent = info, LayoutOrder = 1, FontFace = Theme.Display, TextColor3 = Theme.Mint, ZIndex = 66,
		Size = UDim2.new(1, 0, 0, 58), TextXAlignment = Enum.TextXAlignment.Center, TextWrapped = false })
	Kit.label(title, 22, { Parent = info, LayoutOrder = 2, FontFace = Theme.Bold, ZIndex = 66, Size = UDim2.new(1, 0, 0, 28),
		TextXAlignment = Enum.TextXAlignment.Center })
	Kit.label(sub, 16, { Parent = info, LayoutOrder = 3, FontFace = Theme.Medium, TextColor3 = Theme.Sub, ZIndex = 66, Size = UDim2.new(1, -40, 0, 22),
		TextXAlignment = Enum.TextXAlignment.Center })
	local row = Kit.make("Frame", { Parent = info, LayoutOrder = 4, BackgroundTransparency = 1, Size = UDim2.fromOffset(360, 66), ZIndex = 66 })
	Kit.list(row, 10, true).VerticalAlignment = Enum.VerticalAlignment.Bottom
	local later = Kit.button("Later", false, { Parent = row, LayoutOrder = 1, Size = UDim2.fromOffset(110, 50), ZIndex = 66 })
	Kit.corner(12).Parent = later
	local go = Kit.button(primaryText, true, { Parent = row, LayoutOrder = 2, Size = UDim2.fromOffset(240, 50), TextSize = 19, ZIndex = 66 })
	Kit.corner(12).Parent = go

	local closed = false
	local spin: RBXScriptConnection? = nil
	local function close()
		if closed then
			return
		end
		closed = true
		tween(dim, 0.2, { BackgroundTransparency = 1 })
		tween(root, 0.2, { GroupTransparency = 1 })
		tween(fit, 0.2, { Scale = fit.Scale * 0.92 })
		task.delay(0.22, function()
			if spin then
				spin:Disconnect()
			end
			dim:Destroy()
		end)
	end
	Kit.click(later, close)
	Kit.click(go, function()
		close()
		if onPrimary then
			onPrimary()
		end
	end, "Claim")

	-- the sequence
	tween(dim, 0.25, { BackgroundTransparency = 0.35 })
	tween(root, 0.2, { GroupTransparency = 0 })
	tween(box, 0.55, { Position = UDim2.fromOffset(210, 200) }, Enum.EasingStyle.Bounce)
	Sound.play("Open")
	task.delay(0.65, function()
		for i = 1, 6 do -- shake
			if closed then
				return
			end
			box.Rotation = if i % 2 == 0 then -7 else 7
			task.wait(0.06)
		end
		box.Rotation = 0
		if closed then
			return
		end
		-- pop: lid flies up and spins away, glow flashes, rays fade in and keep turning
		tween(lid, 0.5, { Position = UDim2.new(0.5, 70, 1, -190), Rotation = 40 }, Enum.EasingStyle.Quad)
		task.delay(0.25, function()
			tween(lid, 0.3, { BackgroundTransparency = 1 })
			for _, d in lid:GetDescendants() do
				if d:IsA("Frame") then
					tween(d, 0.3, { BackgroundTransparency = 1 })
				elseif d:IsA("UIStroke") then
					tween(d, 0.3, { Transparency = 1 })
				end
			end
		end)
		glow.BackgroundTransparency = 0.3
		glow.Size = UDim2.fromOffset(60, 60)
		tween(glow, 0.6, { Size = UDim2.fromOffset(260, 260), BackgroundTransparency = 0.88 })
		for _, r in rays:GetChildren() do
			tween(r, 0.5, { BackgroundTransparency = 0 })
		end
		spin = RunService.RenderStepped:Connect(function(dt)
			rays.Rotation = (rays.Rotation + dt * 18) % 360
		end)
		Sound.play("Claim")
		tween(info, 0.3, { GroupTransparency = 0 })
		Kit.countTo(cash, 0, amount, 0.9, function(n)
			return "+" .. Kit.money(n)
		end)
		Kit.glow(go)
		task.delay(0.2, function()
			tween(box, 0.4, { Position = UDim2.fromOffset(210, 236), Size = UDim2.fromOffset(96, 77) }, Enum.EasingStyle.Back)
		end)
	end)
	return close
end

return RewardPopup
