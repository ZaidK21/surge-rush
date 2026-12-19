--!nonstrict
-- HudController (ModuleScript) — StarterPlayerScripts/Controllers
-- Minimal HUD: minimap (always), turn card (with a route), speedometer (in car), the district name for 2 s when you
-- enter one, and a controls hint that fades out (first 2 sessions, Settings can turn it on/off).
-- PC: minimap bottom-left, speedometer bottom-right. Phone: minimap top-left (the drive pad
-- owns the bottom corners), speedometer bottom centre. Same look as the menu (UI/Kit).

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local ContextActionService = game:GetService("ContextActionService")
local CollectionService = game:GetService("CollectionService")
local GuiService = game:GetService("GuiService")
local Workspace = game:GetService("Workspace")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local GameConfig = require(ReplicatedStorage.Config.GameConfig)
local MathUtil = require(ReplicatedStorage.Shared.MathUtil)
local Districts = require(ReplicatedStorage.Shared.Districts)
local DistrictConfig = require(ReplicatedStorage.Config.DistrictConfig)
local UI = script.Parent.Parent.UI
local Theme = require(UI.Theme)
local Kit = require(UI.Kit)
local Sound = require(UI.Sound)
local HudButtons = require(UI.HudButtons)
local Minimap = require(UI.Minimap)
local Speedometer = require(UI.Speedometer)
local VehicleInputController = require(script.Parent.VehicleInputController)
local GPSController = require(script.Parent.GPSController)
local CockpitController = require(script.Parent.CockpitController)
local SettingsController = require(script.Parent.SettingsController)

local HudController = {}

local player = Players.LocalPlayer

-- Controls hint (bottom centre, fades after a while): keycaps like the menu's. Keyboard and
-- gamepad each get their own row; touch players have the drive pad instead. Accept / Skip
-- keys live on the job card itself.
local KEYBOARD_HINTS = { { "C", "car" }, { "V", "camera" }, { "Space", "drift" }, { "F", "exit" }, { "R", "reset" } }
local GAMEPAD_HINTS = { { "X", "drift" }, { "Y", "camera" }, { "B", "exit" } }
if not GameConfig.Camera.FirstPerson then -- no camera toggle at launch
	table.remove(KEYBOARD_HINTS, 2)
	table.remove(GAMEPAD_HINTS, 2)
end
local PHONE = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled

local DISTRICT_NAMES = {}
for _, d in DistrictConfig.Districts do
	DISTRICT_NAMES[d.Id] = d.DisplayName
end

-- "OLD TOWN" in the upper middle for ~2 s whenever you cross into another district.
local function districtWatcher(gui: ScreenGui): (Vector3) -> ()
	local label = Kit.label("", 34, { Name = "District", Parent = gui, AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.fromScale(0.5, 0.2),
		Size = UDim2.fromOffset(600, 40), FontFace = Theme.Display, TextXAlignment = Enum.TextXAlignment.Center, TextWrapped = false,
		TextStrokeTransparency = 0.7, TextTransparency = 1 })
	local anchors, refreshedAt, current, nextCheck = {}, -math.huge, nil, 0
	local token = 0
	return function(pos: Vector3)
		local now = os.clock()
		if now < nextCheck then
			return
		end
		nextCheck = now + 0.5
		if #anchors == 0 or now - refreshedAt > 15 then -- anchors stream in; re-read now and then
			anchors, refreshedAt = Districts.Collect(CollectionService:GetTagged("DistrictAnchor")), now
		end
		if #anchors == 0 then
			return
		end
		local id = Districts.At(pos, anchors)
		if id == current then
			return
		end
		current = id
		token += 1
		local mine = token
		label.Text = string.upper(DISTRICT_NAMES[id] or id)
		TweenService:Create(label, TweenInfo.new(0.3), { TextTransparency = 0, TextStrokeTransparency = 0.7 }):Play()
		task.delay(2, function()
			if token == mine then
				TweenService:Create(label, TweenInfo.new(0.6), { TextTransparency = 1, TextStrokeTransparency = 1 }):Play()
			end
		end)
	end
end

-- Next turn: an arrow + distance, nothing else. "Re-routing…" for a moment after you leave the route.
local function turnCard(gui: ScreenGui, minimap)
	local card = Kit.make("Frame", { Name = "TurnCard", Parent = gui, BackgroundColor3 = Theme.Card, BackgroundTransparency = 0.1,
		Size = UDim2.fromOffset(0, 56), AutomaticSize = Enum.AutomaticSize.X, Visible = false }, { Kit.corner(14), Kit.padding(0, 18, 0, 12) })
	if PHONE then -- right of the minimap
		card.Position = UDim2.fromOffset(16 + HudButtons.MinimapPhone + 10, GuiService:GetGuiInset().Y + 10)
	else -- above the minimap
		card.AnchorPoint = Vector2.new(0, 1)
		card.Position = UDim2.new(0, 32, 1, -32 - minimap.Root.Size.Y.Offset - 12)
	end
	Kit.list(card, 10, true).VerticalAlignment = Enum.VerticalAlignment.Center
	-- arrow from frames: a shaft and a two-bar head, pointing up; rotated per turn
	local arrow = Kit.make("Frame", { Parent = card, LayoutOrder = 1, BackgroundTransparency = 1, Size = UDim2.fromOffset(32, 32) })
	local function bar(size, pos, rot)
		Kit.make("Frame", { Parent = arrow, AnchorPoint = Vector2.new(0.5, 0.5), Position = pos, Size = size, Rotation = rot,
			BackgroundColor3 = Theme.Amber, BorderSizePixel = 0 }, { Kit.corner(2) })
	end
	bar(UDim2.fromOffset(5, 24), UDim2.fromOffset(16, 19), 0)
	bar(UDim2.fromOffset(5, 15), UDim2.fromOffset(11, 9), -45)
	bar(UDim2.fromOffset(5, 15), UDim2.fromOffset(21, 9), 45)
	local dist = Kit.label("", 26, { Parent = card, LayoutOrder = 2, FontFace = Theme.Display, Size = UDim2.fromOffset(0, 56),
		AutomaticSize = Enum.AutomaticSize.X, TextWrapped = false })
	local rerouteUntil = 0
	GPSController.Rerouted:Connect(function()
		rerouteUntil = os.clock() + 1.5
	end)
	return function()
		local st = GPSController.State
		card.Visible = st.Active and not st.Arrived and #st.Points >= 2
		if not card.Visible then
			return
		end
		local rerouting = os.clock() < rerouteUntil
		if arrow.Visible == rerouting then -- switching between "Re-routing…" and a turn
			arrow.Visible = not rerouting
			dist.TextSize = if rerouting then 18 else 26
			dist.FontFace = if rerouting then Theme.Medium else Theme.Display
		end
		local dir = st.TurnDirection
		local rot = if dir == 1 then 90 elseif dir == -1 then -90 elseif dir == 2 then 180 else 0
		local text = if rerouting then "Re-routing…" else MathUtil.FormatDistance(st.TurnDistance, SettingsController.Get("Units"))
		if arrow.Rotation ~= rot then
			arrow.Rotation = rot
		end
		if dist.Text ~= text then
			dist.Text = text
		end
	end
end

local function showHint(gui: ScreenGui): () -> ()
	-- bottom centre: between the minimap and the speedometer, clear of toasts and the surge banner
	local group = Kit.make("CanvasGroup", { Name = "ControlsHint", Parent = gui, AnchorPoint = Vector2.new(0.5, 1), BackgroundTransparency = 1,
		Position = UDim2.new(0.5, 0, 1, -24), Size = UDim2.fromOffset(900, 30) }) :: CanvasGroup
	local rows = {}
	for mode, list in { Keyboard = KEYBOARD_HINTS, Gamepad = GAMEPAD_HINTS } do
		local row = Kit.make("Frame", { Parent = group, BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1) }) :: Frame
		local l = Kit.list(row, 14, true)
		l.HorizontalAlignment = Enum.HorizontalAlignment.Center
		l.VerticalAlignment = Enum.VerticalAlignment.Center
		for i, h in list do
			local item = Kit.make("Frame", { Parent = row, LayoutOrder = i, BackgroundTransparency = 1, AutomaticSize = Enum.AutomaticSize.X,
				Size = UDim2.fromOffset(0, 26) }) :: Frame
			local il = Kit.list(item, 6, true)
			il.VerticalAlignment = Enum.VerticalAlignment.Center
			local cap = Kit.label(h[1], 13, { Parent = item, LayoutOrder = 1, AutomaticSize = Enum.AutomaticSize.X, Size = UDim2.fromOffset(0, 24),
				BackgroundColor3 = Theme.Ink, BackgroundTransparency = 0.35, FontFace = Theme.SemiBold, TextColor3 = Theme.OffWhite,
				TextXAlignment = Enum.TextXAlignment.Center, TextWrapped = false })
			Kit.corner(6).Parent = cap
			Kit.padding(0, 8).Parent = cap
			Kit.make("UISizeConstraint", { Parent = cap, MinSize = Vector2.new(24, 0) })
			Kit.stroke(cap, Theme.Line2T, nil, 1.5)
			Kit.label(h[2], 14, { Parent = item, LayoutOrder = 2, AutomaticSize = Enum.AutomaticSize.X, Size = UDim2.fromOffset(0, 20),
				FontFace = Theme.Medium, TextColor3 = Theme.OffWhite, TextStrokeTransparency = 0.75, TextWrapped = false })
		end
		rows[mode] = row
	end
	local function paint(mode: string)
		for m, row in rows do
			row.Visible = m == mode
		end
	end
	paint(Kit.Mode)
	local stop = Kit.onModeChanged(paint)
	-- stays for good (Settings › Driving hints turns it off), dimmed once you've had a look
	group.GroupTransparency = 1
	TweenService:Create(group, TweenInfo.new(0.3), { GroupTransparency = 0 }):Play()
	task.delay(15, function()
		if group.Parent then
			TweenService:Create(group, TweenInfo.new(2), { GroupTransparency = 0.45 }):Play()
		end
	end)
	return function()
		stop()
		TweenService:Create(group, TweenInfo.new(0.2), { GroupTransparency = 1 }):Play()
		task.delay(0.2, group.Destroy, group)
	end
end

function HudController.Start()
	local gui = Instance.new("ScreenGui")
	gui.Name = "SurgeHUD"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.Parent = player:WaitForChild("PlayerGui")

	local minimap = Minimap.new(gui)
	local speedo = Speedometer.new(gui)
	speedo.Root.Visible = false
	if PHONE then
		-- the menu button sits under the map (MenuController uses the same numbers)
		minimap.Root.AnchorPoint = Vector2.new(0, 0)
		minimap.Root.Position = UDim2.fromOffset(16, GuiService:GetGuiInset().Y + 10)
		-- about a quarter of the screen height: big enough to read a turn, small enough to keep the road in view
		local px = math.clamp(Workspace.CurrentCamera.ViewportSize.Y * 0.24, 88, 150)
		Kit.make("UIScale", { Parent = minimap.Root, Scale = px / minimap.Root.Size.X.Offset })
		HudButtons.MinimapPhone = px
		HudButtons.Place()
		speedo.Root.AnchorPoint = Vector2.new(0.5, 1)
		speedo.Root.Position = UDim2.new(0.5, 0, 1, -6)
		Kit.make("UIScale", { Parent = speedo.Root, Scale = 0.75 })
	end
	speedo:SetUnits(SettingsController.Get("Units"))
	minimap.ZoomMode = SettingsController.Get("MinimapZoom")
	local hideHint: (() -> ())? = nil
	local function maybeHint()
		local want = not PHONE and SettingsController.Loaded and SettingsController.DriveHintsOn()
		if want and not hideHint then
			hideHint = showHint(gui)
		elseif not want and hideHint then
			hideHint()
			hideHint = nil
		end
	end
	SettingsController.Changed:Connect(function(key, value)
		if key == "Units" then
			speedo:SetUnits(value)
		elseif key == "MinimapZoom" then
			minimap.ZoomMode = value
		elseif key == "Loaded" or key == "DriveHints" then
			maybeHint()
		end
	end)
	maybeHint()
	local watchDistrict = districtWatcher(gui)
	local updateTurn = turnCard(gui, minimap)

	-- the big map: tap the minimap (or G) for the whole city, north up; tap again (or G / Esc) to close
	local bigHolder = Kit.make("CanvasGroup", { Name = "BigMap", Parent = gui, Size = UDim2.fromScale(1, 1), BackgroundColor3 = Color3.fromHex("08090B"),
		BackgroundTransparency = 0.35, GroupTransparency = 1, Visible = false, ZIndex = 20 }) :: CanvasGroup
	local vp = Workspace.CurrentCamera.ViewportSize
	local bigMap = Minimap.new(bigHolder, math.floor(math.min(vp.X, vp.Y) * 0.82), true)
	bigMap.ZoomMode = "Far"
	bigMap.Root.AnchorPoint = Vector2.new(0.5, 0.5)
	bigMap.Root.Position = UDim2.fromScale(0.5, 0.5)
	local bigScale = Kit.make("UIScale", { Parent = bigMap.Root, Scale = 0.9 }) :: UIScale
	local closeTap = Kit.make("TextButton", { Parent = bigHolder, Text = "", BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), ZIndex = 30 })
	local bigOpen = false
	local function setBig(open: boolean)
		if open == bigOpen then
			return
		end
		bigOpen = open
		Sound.play(if open then "Open" else "Tab")
		local info = TweenInfo.new(0.22, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
		if open then
			bigHolder.Visible = true
			bigScale.Scale = 0.9
			TweenService:Create(bigScale, TweenInfo.new(0.25, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = 1 }):Play()
		end
		local t = TweenService:Create(bigHolder, info, { GroupTransparency = if open then 0 else 1 })
		t.Completed:Once(function()
			bigHolder.Visible = bigOpen
		end)
		t:Play()
	end
	closeTap.Activated:Connect(function()
		setBig(false)
	end)
	local openTap = Kit.make("TextButton", { Name = "Open", Parent = minimap.Root, Text = "", BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), ZIndex = 9 })
	openTap.Activated:Connect(function()
		setBig(true)
	end)
	if not PHONE then
		Kit.keycap("G", { Parent = minimap.Root, AnchorPoint = Vector2.new(1, 1), Position = UDim2.new(1, 0, 1, 0), ZIndex = 9 })
	end
	ContextActionService:BindAction("SR_BigMap", function(_, state, input)
		if state == Enum.UserInputState.Begin then
			if input.KeyCode == Enum.KeyCode.G then
				setBig(not bigOpen)
			elseif bigOpen then
				setBig(false)
				return Enum.ContextActionResult.Sink
			end
		end
		return Enum.ContextActionResult.Pass
	end, false, Enum.KeyCode.G, Enum.KeyCode.Escape)

	task.spawn(function()
		while not GPSController.Graph do
			task.wait(0.2)
		end
		minimap:DrawRoads(GPSController.Graph)
		bigMap:DrawRoads(GPSController.Graph)
		local shapes = ReplicatedStorage:WaitForChild("MapShapes", 10) -- published just before the graph
		if shapes then
			minimap:DrawShapes(shapes)
			bigMap:DrawShapes(shapes)
		end
	end)
	GPSController.RouteChanged:Connect(function(points)
		minimap:SetRoute(points)
		bigMap:SetRoute(points)
	end)
	-- in first person the cockpit's own gauges take over
	local function showSpeedo()
		speedo.Root.Visible = VehicleInputController.Car ~= nil and not CockpitController.Active
	end
	VehicleInputController.CarChanged:Connect(showSpeedo)
	CockpitController.Changed:Connect(showSpeedo)

	local kmh = GameConfig.Hud.SpeedoKmhPerStudPerSec
	RunService.RenderStepped:Connect(function(dt)
		local car = VehicleInputController.Car
		local chassis = VehicleInputController.Chassis
		local pos, look, speed01
		if car and car.PrimaryPart then
			local body = car.PrimaryPart
			pos, look = body.Position, body.CFrame.LookVector
			local top = car:GetAttribute("TopSpeed") or 100
			local fs = if chassis then chassis.ForwardSpeed else body.AssemblyLinearVelocity.Magnitude
			speed01 = math.clamp(math.abs(fs) / top, 0, 1)
			speedo:Update(fs, top, kmh, if chassis then chassis.Throttle else 0)
		else
			local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart")
			if not root then
				return
			end
			pos, look, speed01 = root.Position, Workspace.CurrentCamera.CFrame.LookVector, 0
		end
		local st = GPSController.State
		local live = ReplicatedStorage:FindFirstChild("LiveOps")
		local surgeCenter = live and live:GetAttribute("SurgeDistrict") ~= "" and live:GetAttribute("SurgeCenter") or nil
		minimap:Update(dt, pos, MathUtil.FlatUnit(look), speed01, if st.Active then st.Destination else nil, surgeCenter)
		if bigOpen then
			bigMap:Update(dt, pos, MathUtil.FlatUnit(look), 0, if st.Active then st.Destination else nil, surgeCenter)
		end
		watchDistrict(pos)
		updateTurn()
	end)
end

return HudController
