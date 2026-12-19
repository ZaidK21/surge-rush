--!nonstrict
-- CarPickerController (ModuleScript) — StarterPlayerScripts/Controllers
-- The on-screen CAR button (always there, C / D-pad up on PC and pad) and the picker it opens:
-- every car you own as a tile (live 3D picture, name, class), the one you drive is preselected,
-- SPAWN calls it to the nearest road and seats you (VehicleService.Spawn). Opens with a pop + fade.
-- TutorialController points at Button and SpawnButton.

local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local GuiService = game:GetService("GuiService")
local ContextActionService = game:GetService("ContextActionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Remotes = require(ReplicatedStorage.Shared.Remotes)
local Signal = require(ReplicatedStorage.Shared.Signal)
local VehicleConfig = require(ReplicatedStorage.Config.VehicleConfig)
local UI = script.Parent.Parent.UI
local Theme = require(UI.Theme)
local Kit = require(UI.Kit)
local Sound = require(UI.Sound)
local CarStage = require(UI.CarStage)
local ProfileController = require(script.Parent.ProfileController)
local VehicleInputController = require(script.Parent.VehicleInputController)

local CarPickerController = {
	Button = nil :: GuiButton?, -- the HUD's CAR button
	SpawnButton = nil :: GuiButton?, -- SPAWN inside the open picker (nil while closed)
	Opened = Signal.new(), -- (open: boolean)
	IsOpen = false,
}

local player = Players.LocalPlayer
local PHONE = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled
local TILE_W, TILE_H = 168, 150
local OPEN = TweenInfo.new(0.22, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
local FADE = TweenInfo.new(0.18)

local gui: ScreenGui
local dim: TextButton? = nil
local stages = {}

local function owned(): { any }
	local p = ProfileController.Profile
	local list = {}
	for id in (p and p.Owned) or { [player:GetAttribute("EquippedVehicle") or "starter_sedan"] = true } do
		local v = VehicleConfig.Get(id)
		if v then
			table.insert(list, v)
		end
	end
	table.sort(list, function(a, b)
		local ca, cb = VehicleConfig.Classes[a.Class].Order, VehicleConfig.Classes[b.Class].Order
		if ca ~= cb then
			return ca < cb
		end
		return a.Price < b.Price
	end)
	return list
end

-- A trip in progress keeps the car you have (a rider is in it); with no car at all you can always call one.
local function blockedReason(): string?
	local ok, TripController = pcall(require, script.Parent.TripController)
	if ok and TripController.Phase ~= "Idle" and VehicleInputController.Car then
		return "Finish your trip first"
	end
	return nil
end

function CarPickerController.Close()
	local d = dim
	if not d then
		return
	end
	dim = nil
	ContextActionService:UnbindAction("SR_CarPicker")
	CarPickerController.IsOpen = false
	CarPickerController.SpawnButton = nil
	for _, s in stages do
		s:Destroy()
	end
	table.clear(stages)
	local card = d:FindFirstChild("Card") :: CanvasGroup
	TweenService:Create(d, FADE, { BackgroundTransparency = 1 }):Play()
	if card then
		TweenService:Create(card, FADE, { GroupTransparency = 1 }):Play()
		TweenService:Create(card.Pop, FADE, { Scale = 0.92 }):Play()
	end
	task.delay(FADE.Time, function()
		d:Destroy()
	end)
	CarPickerController.Opened:Fire(false)
end

function CarPickerController.Open()
	if dim then
		return
	end
	local cars = owned()
	local p = ProfileController.Profile
	local current = VehicleInputController.Car and VehicleInputController.Car:GetAttribute("VehicleId")
	local selected = (p and p.Equipped) or player:GetAttribute("EquippedVehicle") or (cars[1] and cars[1].Id)

	local d = Kit.make("TextButton", { Name = "CarPicker", Parent = gui, Text = "", AutoButtonColor = false, Selectable = false,
		Size = UDim2.fromScale(1, 1), BackgroundColor3 = Color3.fromHex("08090B"), BackgroundTransparency = 1 }) :: TextButton
	dim = d
	CarPickerController.IsOpen = true
	d.Activated:Connect(CarPickerController.Close)
	local cols = math.clamp(#cars, 1, if PHONE then 3 else 4)
	local width = cols * TILE_W + (cols - 1) * 10 + 40
	local card = Kit.make("CanvasGroup", { Name = "Card", Parent = d, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(width, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundColor3 = Theme.Modal, GroupTransparency = 1,
		Active = true }, { Kit.corner(18), Kit.padding(18, 20, 20, 20) }) :: CanvasGroup
	Kit.stroke(card, Theme.Line2T)
	local pop = Kit.make("UIScale", { Name = "Pop", Parent = card, Scale = 0.9 }) :: UIScale
	-- small screens: never taller than the window
	local vp = workspace.CurrentCamera.ViewportSize
	Kit.make("UISizeConstraint", { Parent = card, MaxSize = Vector2.new(vp.X - 24, vp.Y - GuiService:GetGuiInset().Y - 24) })
	Kit.list(card, 14)

	local head = Kit.make("Frame", { Parent = card, LayoutOrder = 1, BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 30) })
	Kit.label("Your cars", 24, { Parent = head, FontFace = Theme.Display, Size = UDim2.fromScale(1, 1), TextWrapped = false })
	local x = Kit.button("", "secondary", { Parent = head, AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.fromScale(1, 0.5),
		Size = UDim2.fromOffset(34, 34) })
	Kit.corner(17).Parent = x
	Kit.icon("close", 14, Theme.Sub, { Parent = x, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5) })
	Kit.click(x, CarPickerController.Close, false)

	local rows = math.ceil(#cars / cols)
	local listH = math.min(rows, if PHONE then 1 else 2) * (TILE_H + 10)
	local scroll = Kit.scroll({ Parent = card, LayoutOrder = 2, Size = UDim2.new(1, 0, 0, listH), AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollingDirection = Enum.ScrollingDirection.Y })
	Kit.grid(scroll, TILE_W, TILE_H, 10)

	local strokes = {}
	local spawn: TextButton
	local function paint()
		for id, s in strokes do
			s.Color = if id == selected then Theme.Amber else Theme.OffWhite
			s.Transparency = if id == selected then 0 else Theme.Line2T
			s.Thickness = if id == selected then 2 else 1
		end
		local why = blockedReason()
		local same = selected == current
		spawn.Text = if why then why elseif same then "CALL IT HERE" else "SPAWN"
		Kit.setEnabled(spawn, why == nil)
	end
	for i, v in cars do
		local tile = Kit.make("TextButton", { Parent = scroll, LayoutOrder = i, Text = "", AutoButtonColor = false, BackgroundColor3 = Theme.Card,
			SelectionImageObject = Kit.FocusRing }, { Kit.corner(12) }) :: TextButton
		strokes[v.Id] = Kit.stroke(tile)
		local thumb = Kit.make("Frame", { Parent = tile, BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 96), ClipsDescendants = true })
		local stage = CarStage.new(thumb, {})
		stage:SetCar(v.Id, p and p.Cars and p.Cars[v.Id] and p.Cars[v.Id].Look)
		table.insert(stages, stage)
		Kit.label(v.DisplayName, 16, { Parent = tile, Position = UDim2.fromOffset(12, 98), Size = UDim2.new(1, -24, 0, 22), FontFace = Theme.SemiBold,
			TextWrapped = false, TextTruncate = Enum.TextTruncate.AtEnd })
		Kit.label(VehicleConfig.Classes[v.Class].DisplayName, 13, { Parent = tile, Position = UDim2.fromOffset(12, 120), Size = UDim2.new(1, -24, 0, 18),
			FontFace = Theme.Medium, TextColor3 = Theme.Mute, TextWrapped = false })
		if v.Id == current then
			Kit.tag("Driving", false, { Parent = tile, Position = UDim2.fromOffset(8, 8) })
		end
		Kit.click(tile, function()
			selected = v.Id
			paint()
		end)
	end

	spawn = Kit.button("SPAWN", true, { Parent = card, LayoutOrder = 3, Size = UDim2.new(1, 0, 0, 50), TextSize = 20 })
	Kit.corner(12).Parent = spawn
	if not PHONE then
		Kit.keycap("Confirm", { Parent = spawn, AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -14, 0.5, 0) })
	end
	CarPickerController.SpawnButton = spawn
	local function doSpawn()
		if spawn:GetAttribute("Disabled") or not selected then
			Sound.play("Error")
			return
		end
		Sound.play("Claim")
		Remotes.Get("SpawnVehicle"):FireServer(selected)
		CarPickerController.Close()
	end
	spawn.Activated:Connect(doSpawn)
	paint()
	-- Enter / A spawns, Escape / B closes (C toggles through VehicleInputController.CallCar)
	ContextActionService:BindActionAtPriority("SR_CarPicker", function(_, state, input)
		if state == Enum.UserInputState.Begin then
			if input.KeyCode == Enum.KeyCode.Return or input.KeyCode == Enum.KeyCode.ButtonA then
				doSpawn()
			else
				CarPickerController.Close()
			end
		end
		return Enum.ContextActionResult.Sink
	end, false, Enum.ContextActionPriority.High.Value, Enum.KeyCode.Return, Enum.KeyCode.ButtonA, Enum.KeyCode.Escape, Enum.KeyCode.ButtonB)

	TweenService:Create(d, FADE, { BackgroundTransparency = 0.45 }):Play()
	TweenService:Create(card, FADE, { GroupTransparency = 0 }):Play()
	TweenService:Create(pop, OPEN, { Scale = 1 }):Play()
	Sound.play("Open")
	if Kit.Mode == "Gamepad" then
		GuiService.SelectedObject = spawn
	end
	CarPickerController.Opened:Fire(true)
end

function CarPickerController.Toggle()
	if dim then
		CarPickerController.Close()
	else
		CarPickerController.Open()
	end
end

function CarPickerController.Start()
	gui = Kit.make("ScreenGui", { Name = "SurgeCarPicker", ResetOnSpawn = false, IgnoreGuiInset = true, DisplayOrder = 9,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling, Parent = player:WaitForChild("PlayerGui") }) :: ScreenGui
	-- the CAR button sits beside MENU (PC) or under it (phone); MenuController uses the same numbers
	local inset = GuiService:GetGuiInset()
	local b
	if PHONE then
		b = Kit.button("", "card", { Parent = gui, Position = UDim2.fromOffset(16, inset.Y + 10 + 161 + 10 + 46 + 8), Size = UDim2.fromOffset(46, 46),
			BackgroundColor3 = Theme.Graphite, BackgroundTransparency = 0.15 })
		Kit.corner(14).Parent = b
		Kit.icon("car", 24, Theme.OffWhite, { Parent = b, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5) })
	else
		b = Kit.button("", "card", { Parent = gui, Position = UDim2.fromOffset(16 + 96 + 8, inset.Y + 10), Size = UDim2.fromOffset(104, 38),
			BackgroundColor3 = Theme.Graphite, BackgroundTransparency = 0.08 })
		Kit.icon("car", 20, Theme.OffWhite, { Parent = b, AnchorPoint = Vector2.new(0, 0.5), Position = UDim2.new(0, 10, 0.5, 0) })
		Kit.label("CAR", 15, { Parent = b, Position = UDim2.fromOffset(36, 0), Size = UDim2.new(0, 34, 1, 0), FontFace = Theme.Display,
			TextWrapped = false })
		Kit.keycap("CallCar", { Parent = b, AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -8, 0.5, 0) })
	end
	CarPickerController.Button = b
	Kit.click(b, CarPickerController.Toggle, false)
	VehicleInputController.CallCar:Connect(CarPickerController.Toggle)
	-- the menu covers the world: hide the CAR button with it (MenuController starts after this one)
	task.spawn(function()
		local menuGui = player.PlayerGui:WaitForChild("SurgeMenu", 60)
		local menu = menuGui and menuGui:WaitForChild("Menu", 10)
		if menu then
			menu:GetPropertyChangedSignal("Visible"):Connect(function()
				b.Visible = not menu.Visible
				if menu.Visible then
					CarPickerController.Close()
				end
			end)
		end
	end)
end

return CarPickerController
