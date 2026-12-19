--!nonstrict
-- HomeController (ModuleScript) — StarterPlayerScripts/Controllers
-- The home screen, shown on every join (and from the menu's Home button): your car parked on the
-- Surge Hub pad in the live city, filmed like a car advert (slow camera moves, cuts through a short
-- dip to black, shallow depth of field, letterbox bars), the logo and five buttons:
--   PLAY · Garage · Shop · Settings · Credits
-- PLAY: the buttons slide away, the headlights come on with an engine blip, the camera flies to the
-- chase view behind the car, the server puts the real car exactly there (SpawnVehicle "Hub") and seats
-- you. Only this client sees the parked car. Every other HUD is switched off while home is up.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local ContextActionService = game:GetService("ContextActionService")
local GuiService = game:GetService("GuiService")
local Lighting = game:GetService("Lighting")
local Workspace = game:GetService("Workspace")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Remotes = require(ReplicatedStorage.Shared.Remotes)
local Signal = require(ReplicatedStorage.Shared.Signal)
local CarLook = require(ReplicatedStorage.Shared.CarLook)
local VehicleConfig = require(ReplicatedStorage.Config.VehicleConfig)
local RankConfig = require(ReplicatedStorage.Config.RankConfig)
local CarSoundConfig = require(ReplicatedStorage.Config.CarSoundConfig)
local GameConfig = require(ReplicatedStorage.Config.GameConfig)
local UI = script.Parent.Parent.UI
local Theme = require(UI.Theme)
local Kit = require(UI.Kit)
local Sound = require(UI.Sound)
local ProfileController = require(script.Parent.ProfileController)
local VehicleInputController = require(script.Parent.VehicleInputController)

local HomeController = {
	Active = false,
	Changed = Signal.new(), -- (active: boolean)
}

local player = Players.LocalPlayer
local PHONE = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled
local KEEP_GUIS = { SurgeHome = true, SurgeMenu = true } -- every other ScreenGui is off while home is up
local CAM = GameConfig.Camera
local SHOT_SECONDS = 7
local DIP = 0.35 -- seconds of the dip to black between shots
-- Shots in the car's own frame (x right, y up, -z forward): the eye moves from A to B, looking at Aim.
local SHOTS = {
	{ A = Vector3.new(9, 1.6, -13), B = Vector3.new(13.5, 2.2, -6), Aim = Vector3.new(0, 1.4, 0), Fov = 42 },
	{ A = Vector3.new(12, 1.1, -7), B = Vector3.new(12, 1.4, 7), Aim = Vector3.new(0, 1.6, 0), Fov = 38 },
	{ A = Vector3.new(26, 9, 14), B = Vector3.new(26, 11, -8), Aim = Vector3.new(-16, 7, 0), Fov = 50 }, -- the Hub behind the car
	{ A = Vector3.new(5.5, 1.0, -9.5), B = Vector3.new(3.2, 1.3, -10.5), Aim = Vector3.new(1.6, 1.0, -4), Fov = 34 },
}

local gui: ScreenGui
local content: CanvasGroup
local bars = {}
local camConn: RBXScriptConnection? = nil
local charConn: RBXScriptConnection? = nil
local guiConn: RBXScriptConnection? = nil
local switched = {} -- [ScreenGui] = true: guis this screen turned off (and turns back on)
local parked: Model? = nil
local dof: any = nil
local busy = false

local function controls()
	local ok, c = pcall(function()
		return require(player:WaitForChild("PlayerScripts"):WaitForChild("PlayerModule") :: any):GetControls()
	end)
	return if ok then c else nil
end

local function ease(t: number): number
	return t * t * (3 - 2 * t)
end

-- ── Other screens off / on ───────────────────────────────────────────────────
local function hideOther(g: Instance)
	if g:IsA("ScreenGui") and not KEEP_GUIS[g.Name] and g.Enabled then
		switched[g] = true
		g.Enabled = false
	end
end

local function othersOff()
	for _, g in player.PlayerGui:GetChildren() do
		hideOther(g)
	end
	guiConn = player.PlayerGui.ChildAdded:Connect(hideOther)
	local menuGui = player.PlayerGui:FindFirstChild("SurgeMenu")
	local button = menuGui and menuGui:FindFirstChild("MenuButton")
	if button then
		button.Visible = false
	end
end

local function othersOn()
	if guiConn then
		guiConn:Disconnect()
		guiConn = nil
	end
	for g in switched do
		if g.Parent then
			g.Enabled = true
		end
	end
	table.clear(switched)
	local menuGui = player.PlayerGui:FindFirstChild("SurgeMenu")
	local menu = menuGui and menuGui:FindFirstChild("Menu")
	local button = menuGui and menuGui:FindFirstChild("MenuButton")
	if button and not (menu and menu.Visible) then
		button.Visible = true
	end
end

-- ── The parked car ───────────────────────────────────────────────────────────
local function padCFrame(): CFrame?
	local cf = Workspace:GetAttribute("HubPad")
	return if typeof(cf) == "CFrame" then cf * CFrame.new(0, 3.5, 0) else nil -- the same spot VehicleService uses
end

local function equipped(): string
	local p = ProfileController.Profile
	return (p and p.Equipped) or player:GetAttribute("EquippedVehicle") or "starter_sedan"
end

local function park(): Model?
	if parked then
		parked:Destroy()
		parked = nil
	end
	local folder = ReplicatedStorage:WaitForChild("CarPreviews", 20)
	local id = equipped()
	local src = folder and folder:FindFirstChild(id)
	local at = padCFrame()
	if not src or not at then
		return nil
	end
	local m = src:Clone()
	local p = ProfileController.Profile
	pcall(CarLook.Apply, m, id, p and p.Cars and p.Cars[id] and p.Cars[id].Look)
	m:PivotTo(at)
	m.Name = "SR_HomeCar"
	m.Parent = Workspace.CurrentCamera
	-- headlights (off until PLAY) at the front corners of the body
	local cf, size = m:GetBoundingBox()
	for _, side in { -1, 1 } do
		local a = Instance.new("Attachment")
		a.Name = "HomeLight"
		a.Parent = m.PrimaryPart
		a.WorldCFrame = cf * CFrame.new(side * size.X * 0.32, -size.Y * 0.1, -size.Z * 0.5)
		local l = Instance.new("SpotLight")
		l.Face = Enum.NormalId.Front
		l.Angle, l.Range, l.Brightness, l.Color = 60, 40, 0, Color3.fromHex("FFF4E0")
		l.Shadows = true
		l.Parent = a
	end
	parked = m
	return m
end

-- ── Camera ───────────────────────────────────────────────────────────────────
local function startFilming(m: Model, dip: Frame)
	local cam = Workspace.CurrentCamera
	cam.CameraType = Enum.CameraType.Scriptable
	dof = Instance.new("DepthOfFieldEffect")
	dof.Name = "SR_HomeDof"
	dof.FarIntensity, dof.NearIntensity, dof.InFocusRadius = 0.35, 0.1, 10
	dof.Parent = Lighting
	local t0 = os.clock()
	camConn = RunService.RenderStepped:Connect(function()
		if not m.Parent then
			return
		end
		local t = os.clock() - t0
		local i = math.floor(t / SHOT_SECONDS) % #SHOTS + 1
		local s = SHOTS[i]
		local tt = t % SHOT_SECONDS
		local frac = tt / SHOT_SECONDS
		-- fade in from black at the start, then a short dip to black around each cut
		local edge = math.min(tt, SHOT_SECONDS - tt)
		dip.BackgroundTransparency = if t < SHOT_SECONDS / 2 then math.clamp(t / 0.8, 0, 1) else math.clamp(edge / DIP, 0, 1)
		local base = m:GetPivot()
		local eye = base:PointToWorldSpace(s.A:Lerp(s.B, ease(frac)))
		local aim = base:PointToWorldSpace(s.Aim)
		cam.CFrame = CFrame.lookAt(eye, aim)
		cam.FieldOfView = s.Fov
		if dof then
			dof.FocusDistance = (eye - base.Position).Magnitude
		end
	end)
end

local function stopFilming()
	if camConn then
		camConn:Disconnect()
		camConn = nil
	end
	if dof then
		dof:Destroy()
		dof = nil
	end
end

-- ── UI ───────────────────────────────────────────────────────────────────────
local function slide(obj: GuiObject, show: boolean, delay: number)
	local home = obj:GetAttribute("HomeX")
	if home == nil then
		home = obj.Position.X.Offset
		obj:SetAttribute("HomeX", home)
	end
	local y = obj.Position.Y
	task.delay(delay, function()
		local info = TweenInfo.new(if show then 0.45 else 0.25, if show then Enum.EasingStyle.Quint else Enum.EasingStyle.Quad,
			if show then Enum.EasingDirection.Out else Enum.EasingDirection.In)
		TweenService:Create(obj, info, { Position = UDim2.new(obj.Position.X.Scale, if show then home else home - 60, y.Scale, y.Offset) }):Play()
	end)
end

-- A home button: icon + label; it leans right and lights its edge bar on hover, squeezes on press.
local function homeButton(parent: Instance, order: number, icon: string?, text: string, primary: boolean): TextButton
	local h = if primary then 66 else 50
	local b = Kit.make("TextButton", { Parent = parent, LayoutOrder = order, Text = "", AutoButtonColor = false, Size = UDim2.fromOffset(300, h),
		BackgroundColor3 = if primary then Theme.Amber else Theme.Ink, BackgroundTransparency = if primary then 0 else 0.35,
		SelectionImageObject = Kit.FocusRing }, { Kit.corner(if primary then 14 else 12) }) :: TextButton
	local inner = Kit.make("Frame", { Parent = b, BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1) }) :: Frame
	local bar = Kit.make("Frame", { Parent = b, AnchorPoint = Vector2.new(0, 0.5), Position = UDim2.new(0, 0, 0.5, 0), Size = UDim2.new(0, 3, 0, 0),
		BackgroundColor3 = Theme.Amber, BorderSizePixel = 0, Visible = not primary }, { Kit.corner(2) })
	local fg = if primary then Theme.Graphite else Theme.OffWhite
	local x = 18
	if icon then
		Kit.icon(icon, if primary then 26 else 20, fg, { Parent = inner, AnchorPoint = Vector2.new(0, 0.5), Position = UDim2.new(0, 18, 0.5, 0) })
		x = if primary then 56 else 50
	end
	Kit.label(text, if primary then 26 else 18, { Parent = inner, Position = UDim2.fromOffset(x, 0), Size = UDim2.new(1, -x - 16, 1, 0),
		FontFace = if primary then Theme.Display else Theme.SemiBold, TextColor3 = fg, TextWrapped = false })
	if not primary then
		Kit.stroke(b, Theme.Line2T)
	end
	local scale = Kit.make("UIScale", { Parent = b }) :: UIScale
	local fast = TweenInfo.new(0.16, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
	local function hover(on: boolean)
		TweenService:Create(inner, fast, { Position = UDim2.fromOffset(if on then 8 else 0, 0) }):Play()
		TweenService:Create(bar, fast, { Size = UDim2.new(0, 3, if on then 0.6 else 0, 0) }):Play()
		if not primary then
			TweenService:Create(b, fast, { BackgroundTransparency = if on then 0.15 else 0.35 }):Play()
		else
			TweenService:Create(b, fast, { BackgroundColor3 = if on then Theme.AmberHover else Theme.Amber }):Play()
		end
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
		TweenService:Create(scale, TweenInfo.new(0.08), { Scale = 0.96 }):Play()
	end)
	b.InputEnded:Connect(function()
		TweenService:Create(scale, TweenInfo.new(0.2, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = 1 }):Play()
	end)
	return b
end

local refs: any = {}

local function paintInfo()
	local p = ProfileController.Profile
	local v = VehicleConfig.Get(equipped())
	if refs.Car then
		refs.Car.Text = if v then v.DisplayName else ""
		refs.Class.Text = if v then string.upper(VehicleConfig.Classes[v.Class].DisplayName) else ""
	end
	if refs.Cash and p then
		refs.Cash.Text = Kit.money(p.Cash or 0)
		local r = RankConfig.Ranks[p.Rank or 1]
		refs.Rank.Text = if r then `Rank {p.Rank} · {r.Name}` else ""
	end
end

local function build()
	gui = Kit.make("ScreenGui", { Name = "SurgeHome", ResetOnSpawn = false, IgnoreGuiInset = true, DisplayOrder = 6, Enabled = false,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling, Parent = player:WaitForChild("PlayerGui") }) :: ScreenGui
	-- the dip to black between shots and for PLAY's hand-over (under the UI, over the world)
	local dip = Kit.make("Frame", { Name = "Dip", Parent = gui, Size = UDim2.fromScale(1, 1), BackgroundColor3 = Color3.new(0, 0, 0),
		BackgroundTransparency = 0, BorderSizePixel = 0 }) :: Frame
	refs.Dip = dip
	-- letterbox bars
	for _, top in { true, false } do
		local b = Kit.make("Frame", { Parent = gui, AnchorPoint = Vector2.new(0, if top then 0 else 1), Position = UDim2.fromScale(0, if top then 0 else 1),
			Size = UDim2.new(1, 0, 0, 0), BackgroundColor3 = Color3.new(0, 0, 0), BorderSizePixel = 0 }) :: Frame
		table.insert(bars, b)
	end
	content = Kit.make("CanvasGroup", { Parent = gui, Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, GroupTransparency = 1 }) :: CanvasGroup
	-- a soft dark band on the left so the text reads over any sky
	Kit.make("Frame", { Parent = content, Size = UDim2.new(0.55, 0, 1, 0), BackgroundColor3 = Color3.new(0, 0, 0), BackgroundTransparency = 0.2,
		BorderSizePixel = 0 }, { Kit.make("UIGradient", { Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.15), NumberSequenceKeypoint.new(0.6, 0.65), NumberSequenceKeypoint.new(1, 1) }) }) })

	local vp = Workspace.CurrentCamera.ViewportSize
	local col = Kit.make("Frame", { Parent = content, AnchorPoint = Vector2.new(0, 0.5), Position = UDim2.new(0, if PHONE then 36 else 72, 0.5, 0),
		Size = UDim2.fromOffset(340, 640), BackgroundTransparency = 1 }) :: Frame
	Kit.make("UIScale", { Parent = col, Scale = math.clamp((vp.Y - GuiService:GetGuiInset().Y) / 700, 0.55, 1.15) })

	local logo = Kit.label(`SURGE <font color="#F2A33A">RUSH</font>`, 64, { Parent = col, LayoutOrder = 1, RichText = true, FontFace = Theme.Display,
		Size = UDim2.new(1, 40, 0, 70), TextWrapped = false })
	local tag = Kit.label("Drive. Earn. Own the city.", 17, { Parent = col, LayoutOrder = 2, FontFace = Theme.Medium, TextColor3 = Theme.Sub,
		Size = UDim2.new(1, 0, 0, 22) })
	Kit.make("Frame", { Parent = col, LayoutOrder = 3, BackgroundTransparency = 1, Size = UDim2.fromOffset(1, 18) })
	local carBox = Kit.make("Frame", { Parent = col, LayoutOrder = 4, BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 52) }) :: Frame
	refs.Class = Kit.label("", 12, { Parent = carBox, FontFace = Theme.Bold, TextColor3 = Theme.Amber, Size = UDim2.new(1, 0, 0, 16) })
	refs.Car = Kit.label("", 28, { Parent = carBox, Position = UDim2.fromOffset(0, 16), FontFace = Theme.Display, Size = UDim2.new(1, 0, 0, 34),
		TextWrapped = false })
	Kit.make("Frame", { Parent = col, LayoutOrder = 5, BackgroundTransparency = 1, Size = UDim2.fromOffset(1, 8) })

	local play = homeButton(col, 6, "▶", "PLAY", true)
	Kit.glow(play)
	if not PHONE then
		Kit.keycap("Confirm", { Parent = play, AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -16, 0.5, 0), StrokeColor = Theme.Graphite,
			StrokeT = 0.55, TextColor3 = Theme.Graphite, BackgroundTransparency = 1 })
	end
	local garage = homeButton(col, 7, "garage", "Garage", false)
	local shop = homeButton(col, 8, "bag", "Shop", false)
	local settings = homeButton(col, 9, "gear", "Settings", false)
	local credits = homeButton(col, 10, "★", "Credits", false)
	refs.Items = { logo, tag, carBox, play, garage, shop, settings, credits }
	-- stacked by hand (not a UIListLayout) so each item can slide on its own
	local kids = {}
	for _, k in col:GetChildren() do
		if k:IsA("GuiObject") then
			table.insert(kids, k)
		end
	end
	table.sort(kids, function(a, b)
		return a.LayoutOrder < b.LayoutOrder
	end)
	local total = 0
	for _, k in kids do
		total += k.Size.Y.Offset + 10
	end
	local y = (640 - total) / 2
	for _, k in kids do
		k.Position = UDim2.new(k.Position.X.Scale, k.Position.X.Offset, 0, y)
		y += k.Size.Y.Offset + 10
	end

	-- cash + rank, bottom right
	local chips = Kit.make("Frame", { Parent = content, AnchorPoint = Vector2.new(1, 1), Position = UDim2.new(1, -28, 1, -28),
		AutomaticSize = Enum.AutomaticSize.X, Size = UDim2.fromOffset(0, 40), BackgroundColor3 = Theme.Ink, BackgroundTransparency = 0.3 },
		{ Kit.corner(20), Kit.padding(0, 18) }) :: Frame
	Kit.list(chips, 14, true).VerticalAlignment = Enum.VerticalAlignment.Center
	refs.Cash = Kit.label("", 20, { Parent = chips, LayoutOrder = 1, FontFace = Theme.Display, TextColor3 = Theme.Mint, AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, 26), TextWrapped = false })
	refs.Rank = Kit.label("", 15, { Parent = chips, LayoutOrder = 2, FontFace = Theme.SemiBold, TextColor3 = Theme.Sub, AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, 26), TextWrapped = false })
	refs.Chips = chips

	local function menu()
		return require(script.Parent.MenuController)
	end
	Kit.click(play, HomeController.Play, "Claim")
	Kit.click(garage, function()
		menu().Show("Garage")
	end, "Open")
	Kit.click(shop, function()
		menu().Show("Store")
	end, "Open")
	Kit.click(settings, function()
		menu().ShowSettings()
	end, "Open")
	Kit.click(credits, function()
		menu().ShowCredits()
	end, "Open")
	refs.Play = play
	ProfileController.Changed:Connect(function()
		if HomeController.Active then
			paintInfo()
		end
	end)
	-- the menu opened from here covers the home buttons; they come back when it closes
	task.spawn(function()
		local menuGui = player.PlayerGui:WaitForChild("SurgeMenu", 60)
		local m = menuGui and menuGui:WaitForChild("Menu", 10)
		if m then
			m:GetPropertyChangedSignal("Visible"):Connect(function()
				if HomeController.Active then
					content.Visible = not m.Visible
					local button = menuGui:FindFirstChild("MenuButton")
					if button then
						button.Visible = false
					end
					if not m.Visible then
						paintInfo()
						-- a car bought or chosen in the Garage takes the pad
						local id = equipped()
						if parked and parked:GetAttribute("VehicleId") ~= id then
							stopFilming()
							local fresh = park()
							if fresh then
								fresh:SetAttribute("VehicleId", id)
								startFilming(fresh, refs.Dip)
							end
						end
					end
				end
			end)
		end
	end)
end

local function showUi(show: boolean)
	local info = TweenInfo.new(0.5, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)
	for _, b in bars do
		TweenService:Create(b, info, { Size = UDim2.new(1, 0, if show then 0.07 else 0, 0) }):Play()
	end
	TweenService:Create(content, TweenInfo.new(if show then 0.4 else 0.25), { GroupTransparency = if show then 0 else 1 }):Play()
	for i, item in refs.Items do
		slide(item, show, if show then 0.15 + i * 0.05 else (i - 1) * 0.03)
	end
end

-- ── Show / Play ──────────────────────────────────────────────────────────────
function HomeController.Show()
	if HomeController.Active or busy then
		return
	end
	local ok, trip = pcall(require, script.Parent.TripController)
	if ok and trip.Phase ~= "Idle" then
		return -- a rider is in the car
	end
	HomeController.Active = true
	HomeController.Changed:Fire(true)
	-- out of the car, controls off, your avatar hidden from this camera
	local hum = player.Character and player.Character:FindFirstChildOfClass("Humanoid")
	if hum and hum.SeatPart then
		hum.Sit = false
		hum.Jump = true
	end
	local c = controls()
	if c then
		c:Disable()
	end
	charConn = RunService.Heartbeat:Connect(function()
		local ch = player.Character
		if ch then
			for _, d in ch:GetDescendants() do
				if d:IsA("BasePart") then
					d.LocalTransparencyModifier = 1
				end
			end
		end
	end)
	othersOff()
	gui.Enabled = true
	content.Visible = true
	refs.Dip.BackgroundTransparency = 0
	paintInfo()
	task.spawn(function()
		local m = park()
		if not HomeController.Active then
			return
		end
		if m then
			m:SetAttribute("VehicleId", equipped())
			startFilming(m, refs.Dip) -- it fades in from black itself
		else
			TweenService:Create(refs.Dip, TweenInfo.new(0.8), { BackgroundTransparency = 1 }):Play()
		end
		showUi(true)
		ContextActionService:BindActionAtPriority("SR_HomePlay", function(_, state)
			if state == Enum.UserInputState.Begin and content.Visible then
				HomeController.Play()
			end
			return Enum.ContextActionResult.Pass
		end, false, Enum.ContextActionPriority.High.Value, Enum.KeyCode.Return, Enum.KeyCode.ButtonA)
		if Kit.Mode == "Gamepad" then
			GuiService.SelectedObject = refs.Play
		end
	end)
end

local function leave()
	stopFilming()
	if parked then
		parked:Destroy()
		parked = nil
	end
	if charConn then
		charConn:Disconnect()
		charConn = nil
		local ch = player.Character
		if ch then
			for _, d in ch:GetDescendants() do
				if d:IsA("BasePart") then
					d.LocalTransparencyModifier = 0
				end
			end
		end
	end
	local c = controls()
	if c then
		c:Enable()
	end
	gui.Enabled = false
	othersOn()
	HomeController.Active = false
	busy = false
	HomeController.Changed:Fire(false)
end

function HomeController.Play()
	if not HomeController.Active or busy then
		return
	end
	busy = true
	ContextActionService:UnbindAction("SR_HomePlay")
	GuiService.SelectedObject = nil
	showUi(false)
	local cam = Workspace.CurrentCamera
	local m = parked
	if not m then -- no car to film (previews still loading): just go
		Remotes.Get("SpawnVehicle"):FireServer(equipped(), "Hub")
		leave()
		return
	end
	stopFilming()
	TweenService:Create(refs.Dip, TweenInfo.new(0.2), { BackgroundTransparency = 1 }):Play() -- in case PLAY came mid-cut
	cam.CameraType = Enum.CameraType.Scriptable
	-- headlights + an engine blip
	for _, l in m:GetDescendants() do
		if l:IsA("SpotLight") then
			TweenService:Create(l, TweenInfo.new(0.35), { Brightness = 5 }):Play()
		end
	end
	local engine = Instance.new("Sound")
	engine.SoundId = CarSoundConfig.Engine.Id
	engine.Volume = CarSoundConfig.Engine.Volume
	engine.PlaybackSpeed = 0.6
	engine.Looped = true
	engine.Parent = m.PrimaryPart
	engine:Play()
	TweenService:Create(engine, TweenInfo.new(0.5, Enum.EasingStyle.Quad, Enum.EasingDirection.Out, 0, true), { PlaybackSpeed = 1.15 }):Play()
	-- fly to the chase camera's spot behind the car (CameraController's numbers)
	local base = m:GetPivot()
	local dir = base.LookVector * Vector3.new(1, 0, 1)
	dir = if dir.Magnitude > 0.01 then dir.Unit else Vector3.new(0, 0, -1)
	local goal = CFrame.lookAt(base.Position - dir * CAM.ChaseDistance + Vector3.new(0, CAM.ChaseHeight, 0), base.Position + dir * CAM.LookAhead)
	local fromCF, fromFov = cam.CFrame, cam.FieldOfView
	local t0, dur = os.clock(), 1.6
	local fly = RunService.RenderStepped:Connect(function()
		local a = math.clamp((os.clock() - t0) / dur, 0, 1)
		local e = if a < 0.5 then 16 * a ^ 5 else 1 - (-2 * a + 2) ^ 5 / 2 -- quint in-out
		cam.CFrame = fromCF:Lerp(goal, e)
		cam.FieldOfView = fromFov + (CAM.FovBase - fromFov) * e
	end)
	task.delay(dur * 0.55, function()
		Remotes.Get("SpawnVehicle"):FireServer(equipped(), "Hub")
	end)
	-- hand over once you sit in the real car (or give up after a few seconds)
	local seated = false
	local conn = VehicleInputController.CarChanged:Connect(function(car)
		if car then
			seated = true
		end
	end)
	local deadline = os.clock() + dur + 5
	while (os.clock() - t0 < dur or not seated) and os.clock() < deadline do
		task.wait()
	end
	conn:Disconnect()
	fly:Disconnect()
	engine:Destroy()
	if not seated then
		cam.CameraType = Enum.CameraType.Custom
	end
	leave()
	Sound.play("Open")
end

function HomeController.Start()
	build()
	task.spawn(function()
		-- wait for the pad and your saved car (the profile names it) before the first shot
		local t = os.clock()
		while (not padCFrame() or not ProfileController.Profile) and os.clock() - t < 15 do
			task.wait(0.2)
		end
		HomeController.Show()
	end)
	-- covers the world until the first shot is ready
	gui.Enabled = true
end

return HomeController
