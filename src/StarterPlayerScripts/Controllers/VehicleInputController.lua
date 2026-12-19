--!nonstrict
-- VehicleInputController (ModuleScript) — StarterPlayerScripts/Controllers
-- Detects when the local player sits in THEIR car, runs ArcadeChassis on this machine,
-- and owns the driving keybinds.
--   W/S or arrows (or gamepad/mobile stick): throttle + steer (via VehicleSeat)
--   Space / X: handbrake (drift)   F / B: exit car   R / D-pad down: reset upright
--   C: open the car picker (choose an owned car, it is called to the nearest road)
-- Phones: Settings > Phone steering. "Buttons" (default) draws ‹ › and GAS / BRAKE and turns off
-- Roblox's stick while driving; "Joystick" keeps the stick (read through the VehicleSeat).

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ContextActionService = game:GetService("ContextActionService")
local UserInputService = game:GetService("UserInputService")
local TweenService = game:GetService("TweenService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local ArcadeChassis = require(ReplicatedStorage.Shared.ArcadeChassis)
local Signal = require(ReplicatedStorage.Shared.Signal)
local SettingsController = require(script.Parent.SettingsController)
local Theme = require(script.Parent.Parent.UI.Theme)
local Kit = require(script.Parent.Parent.UI.Kit)

local VehicleInputController = {
	Car = nil,
	Chassis = nil,
	Seat = nil,
	CarChanged = Signal.new(), -- (car: Model?)
	PadOn = false, -- the phone drive pad is up (CameraController then skips its own touch button)
	ToggleCamera = Signal.new(), -- the pad's VIEW button
	NextStation = Signal.new(), -- N, right-stick click or the pad's FM button (RadioController)
	CallCar = Signal.new(), -- C / D-pad up: open the car picker
}

local player = Players.LocalPlayer
local connections = {}
local handbrake = false
local pad: ScreenGui? = nil -- the touch buttons, while driving in "Buttons" mode
local padConns = {}
local held = {} -- button name -> the touch holding it
local EXIT_HOLD = 0.6 -- seconds EXIT must be held while the car moves faster than EXIT_FREE_SPEED
local EXIT_FREE_SPEED = 5

local function playerControls()
	local ok, controls = pcall(function()
		return require(player:WaitForChild("PlayerScripts"):WaitForChild("PlayerModule") :: any):GetControls()
	end)
	return if ok then controls else nil
end

local function exitCar()
	local hum = player.Character and player.Character:FindFirstChildOfClass("Humanoid")
	if hum then
		hum.Jump = true
	end
end

-- On: draw the pad and hide Roblox's stick. Off: remove it and give the stick back.
local function setPad(on: boolean)
	if pad then
		pad:Destroy()
		pad = nil
	end
	for _, c in padConns do
		c:Disconnect()
	end
	table.clear(padConns)
	table.clear(held)
	local controls = playerControls()
	if controls then
		if on then
			controls:Disable()
		else
			controls:Enable()
		end
	end
	if not on then
		return
	end
	local gui = Kit.make("ScreenGui", { Name = "SR_DrivePad", ResetOnSpawn = false, IgnoreGuiInset = true, DisplayOrder = 5,
		Parent = player:WaitForChild("PlayerGui") }) :: ScreenGui
	-- Sizes are for a ~400 px tall phone screen; smaller phones and tablets scale them, and so does Settings › Button size.
	local view = workspace.CurrentCamera and workspace.CurrentCamera.ViewportSize or Vector2.new(800, 400)
	local k = math.clamp(math.min(view.X, view.Y) / 400, 0.85, 1.3) * (0.8 + 0.45 * (SettingsController.Get("PadSize") or 0.5))
	local function px(v: number): number
		return math.floor(v * k + 0.5)
	end
	-- tap: runs once on press. Otherwise the button is "held" while a finger is on it.
	-- style: "Arrow" | "Round" | "Gas" | "Pedal". A pressed button sinks, brightens and gets an amber rim.
	local function key(name: string, text: string, w: number, h: number, anchor: Vector2, pos: UDim2, style: string, tap: (() -> ())?)
		local gas = style == "Gas"
		local pedal = gas or style == "Pedal"
		local idle = if gas then 0.06 elseif pedal then 0.25 else 0.4
		local b = Kit.make("TextButton", { Name = name, Parent = gui, Text = "", AutoButtonColor = false, Active = true, AnchorPoint = anchor,
			Position = UDim2.new(pos.X.Scale, px(pos.X.Offset), pos.Y.Scale, px(pos.Y.Offset)), Size = UDim2.fromOffset(px(w), px(h)),
			BackgroundColor3 = if gas then Theme.Amber else Theme.Ink, BackgroundTransparency = idle },
			{ Kit.make("UICorner", { CornerRadius = if pedal then UDim.new(0, px(18)) else UDim.new(1, 0) }) }) :: TextButton
		local stroke = Kit.stroke(b, Theme.Line2T)
		local scale = Kit.make("UIScale", { Parent = b }) :: UIScale
		local glyph = utf8.len(text) == 1
		Kit.label(text, if glyph then px(36) elseif w < 70 then px(12) else px(15), { Parent = b, AnchorPoint = Vector2.new(0, 1),
			Position = UDim2.fromScale(0, if pedal then 0.92 else 1), Size = UDim2.fromScale(1, if pedal then 0.4 else 1),
			FontFace = if glyph then Theme.Bold else Theme.Display, TextColor3 = if gas then Theme.Graphite else Theme.OffWhite,
			TextXAlignment = Enum.TextXAlignment.Center, TextWrapped = false })
		if pedal then -- grip ribs, like a real pedal
			for i = 0, 2 do
				Kit.make("Frame", { Parent = b, AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.fromScale(0.5, 0.14 + i * 0.11),
					Size = UDim2.new(0.5, 0, 0, math.max(2, px(3))), BorderSizePixel = 0, BackgroundColor3 = if gas then Theme.Graphite else Theme.OffWhite,
					BackgroundTransparency = 0.75 }, { Kit.make("UICorner", { CornerRadius = UDim.new(1, 0) }) })
			end
		end
		local function press(on: boolean)
			b.BackgroundTransparency = if on then idle * 0.4 else idle
			stroke.Color = if on then Theme.Amber else Theme.OffWhite
			stroke.Transparency = if on then 0 else Theme.Line2T
			TweenService:Create(scale, TweenInfo.new(0.08), { Scale = if on then 0.93 else 1 }):Play()
		end
		b.InputBegan:Connect(function(input)
			if input.UserInputType ~= Enum.UserInputType.Touch then
				return
			end
			if tap then
				press(true)
				task.delay(0.12, press, false)
				tap()
				return
			end
			held[name] = input
			press(true)
		end)
		-- release on the global TouchEnded: a finger that slides off the button still lets go
		table.insert(padConns, UserInputService.TouchEnded:Connect(function(input)
			if held[name] == input then
				held[name] = nil
				press(false)
			end
		end))
	end
	-- left thumb: two big arrow keys; right thumb: a tall GAS pedal with BRAKE beside it
	key("Left", "‹", 92, 92, Vector2.new(0, 1), UDim2.new(0, 22, 1, -26), "Arrow")
	key("Right", "›", 92, 92, Vector2.new(0, 1), UDim2.new(0, 126, 1, -26), "Arrow")
	key("Gas", "GAS", 84, 150, Vector2.new(1, 1), UDim2.new(1, -22, 1, -22), "Gas")
	key("Brake", "BRAKE", 76, 112, Vector2.new(1, 1), UDim2.new(1, -118, 1, -22), "Pedal")
	key("Drift", "DRIFT", 68, 68, Vector2.new(1, 1), UDim2.new(1, -126, 1, -146), "Round")
	key("View", "VIEW", 56, 56, Vector2.new(1, 1), UDim2.new(1, -36, 1, -186), "Round", function()
		VehicleInputController.ToggleCamera:Fire()
	end)
	-- EXIT sits above VIEW, away from DRIFT, and needs a hold while moving (see PreSimulation)
	key("Exit", "EXIT", 56, 56, Vector2.new(1, 1), UDim2.new(1, -36, 1, -252), "Round")
	if player:GetAttribute("Pass_CarRadio") == true then
		key("Radio", "FM", 46, 46, Vector2.new(1, 1), UDim2.new(1, -106, 1, -232), "Round", function()
			VehicleInputController.NextStation:Fire()
		end)
	end
	pad = gui
end

local function wantPad(): boolean
	return UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled and SettingsController.Get("Steering") ~= "Joystick"
end

-- C / D-pad up opens the car picker (CarPickerController draws its own on-screen CAR button)
local function bindCallCar(_touchButton: boolean)
	ContextActionService:BindAction("SR_CallCar", function(_, state)
		if state == Enum.UserInputState.Begin then
			VehicleInputController.CallCar:Fire()
		end
		return Enum.ContextActionResult.Pass
	end, false, Enum.KeyCode.C, Enum.KeyCode.DPadUp)
end

local function disconnectAll()
	for _, c in connections do
		c:Disconnect()
	end
	table.clear(connections)
end

local function unbind()
	ContextActionService:UnbindAction("SR_Handbrake")
	ContextActionService:UnbindAction("SR_ExitCar")
	ContextActionService:UnbindAction("SR_ResetCar")
	ContextActionService:UnbindAction("SR_Radio")
end

local function leave()
	if not VehicleInputController.Car then
		return
	end
	disconnectAll()
	unbind()
	setPad(false)
	if VehicleInputController.PadOn then
		bindCallCar(true)
	end
	VehicleInputController.PadOn = false
	handbrake = false
	VehicleInputController.Car = nil
	VehicleInputController.Chassis = nil
	VehicleInputController.Seat = nil
	VehicleInputController.CarChanged:Fire(nil)
end

local function enter(car: Model, seat: VehicleSeat)
	leave()
	local chassis = ArcadeChassis.new(car, { car, player.Character })
	VehicleInputController.Car = car
	VehicleInputController.Chassis = chassis
	VehicleInputController.Seat = seat
	local usePad = wantPad() -- the pad draws its own Drift / Exit / View, so no Roblox touch buttons
	VehicleInputController.PadOn = usePad
	if usePad then
		bindCallCar(false)
	end

	ContextActionService:BindActionAtPriority("SR_Handbrake", function(_, state)
		handbrake = state == Enum.UserInputState.Begin
		return Enum.ContextActionResult.Sink -- also blocks Space = jump (which would exit)
	end, not usePad, Enum.ContextActionPriority.High.Value, Enum.KeyCode.Space, Enum.KeyCode.ButtonX)
	ContextActionService:SetTitle("SR_Handbrake", "Drift")

	ContextActionService:BindAction("SR_ExitCar", function(_, state)
		if state == Enum.UserInputState.Begin then
			exitCar()
		end
		return Enum.ContextActionResult.Sink
	end, not usePad, Enum.KeyCode.F, Enum.KeyCode.ButtonB)
	ContextActionService:SetTitle("SR_ExitCar", "Exit")

	ContextActionService:BindAction("SR_ResetCar", function(_, state)
		if state == Enum.UserInputState.Begin and VehicleInputController.Chassis then
			VehicleInputController.Chassis:ResetUpright()
		end
		return Enum.ContextActionResult.Sink
	end, false, Enum.KeyCode.R, Enum.KeyCode.DPadDown)

	ContextActionService:BindAction("SR_Radio", function(_, state)
		if state == Enum.UserInputState.Begin then
			VehicleInputController.NextStation:Fire()
		end
		return Enum.ContextActionResult.Pass
	end, false, Enum.KeyCode.N, Enum.KeyCode.ButtonR3) -- not Y: that is the first-person camera toggle

	-- Touch players have no R key: a reset button shows only when the car is stuck or tipped.
	local resetGui: ScreenGui? = nil
	local resetBtn: TextButton? = nil
	if UserInputService.TouchEnabled then
		resetGui = Kit.make("ScreenGui", { Name = "SR_ResetPad", ResetOnSpawn = false, IgnoreGuiInset = true, DisplayOrder = 5,
			Parent = player:WaitForChild("PlayerGui") }) :: ScreenGui
		local b = Kit.make("TextButton", { Name = "Reset", Parent = resetGui, Text = "↻", AutoButtonColor = false, Active = true,
			AnchorPoint = Vector2.new(0, 0.5), Position = UDim2.new(0, 24, 0.5, 0), Size = UDim2.fromOffset(64, 64), Visible = false,
			FontFace = Theme.Bold, TextSize = 30, TextColor3 = Theme.OffWhite, BackgroundColor3 = Theme.Ink, BackgroundTransparency = 0.2 },
			{ Kit.make("UICorner", { CornerRadius = UDim.new(1, 0) }) }) :: TextButton
		Kit.stroke(b, Theme.Line2T)
		b.Activated:Connect(function()
			chassis:ResetUpright()
			b.Visible = false
		end)
		resetBtn = b
		table.insert(connections, { Disconnect = function() (resetGui :: ScreenGui):Destroy() end } :: any)
	end
	local stuckFor, streamAt, exitFor = 0, 0, 0
	table.insert(connections, RunService.PreSimulation:Connect(function(dt)
		if not car.Parent then
			leave()
			return
		end
		if car:GetAttribute("Frozen") then
			return -- server has temporarily taken the car back
		end
		chassis.Handbrake = handbrake or held.Drift ~= nil
		chassis.SteerFactor = SettingsController.SteerFactor()
		if pad then
			local function on(n: string): number
				return if held[n] then 1 else 0
			end
			chassis:Step(dt, on("Gas") - on("Brake"), on("Right") - on("Left"))
		else
			chassis:Step(dt, seat.ThrottleFloat, seat.SteerFloat)
		end
		local body = car.PrimaryPart
		if body then
			local speed = body.AssemblyLinearVelocity.Magnitude
			if pad then
				-- EXIT: a tap when nearly stopped, a 0.6 s hold when moving
				local exitBtn = pad:FindFirstChild("Exit") :: TextButton?
				if held.Exit then
					exitFor += dt
					if speed <= EXIT_FREE_SPEED or exitFor >= EXIT_HOLD then
						held.Exit = nil
						exitFor = 0
						exitCar()
					elseif exitBtn then
						exitBtn.Text = "HOLD"
					end
				else
					exitFor = 0
					if exitBtn and exitBtn.Text ~= "EXIT" then
						exitBtn.Text = "EXIT"
					end
				end
			end
			if resetBtn then
				-- stuck = pressing gas and going nowhere for 2 s; tipped = leaning past ~35 degrees
				stuckFor = if speed < 3 and math.abs(chassis.Throttle) > 0.05 then stuckFor + dt else 0
				resetBtn.Visible = speed < 8 and (stuckFor > 2 or body.CFrame.UpVector.Y < 0.82)
			end
			-- flat out, ask for the road ahead before the car gets there (StreamingEnabled)
			streamAt -= dt
			if speed > 80 and streamAt <= 0 then
				streamAt = 0.5
				local ahead = body.Position + body.AssemblyLinearVelocity * 2
				task.spawn(function()
					pcall(player.RequestStreamAroundAsync, player, ahead, 2)
				end)
			end
		end
	end))
	table.insert(connections, RunService.RenderStepped:Connect(function(dt)
		chassis:UpdateVisuals(dt)
	end))
	setPad(usePad)
	VehicleInputController.CarChanged:Fire(car)
end

local function onCharacter(character: Model)
	leave()
	local hum = character:WaitForChild("Humanoid")
	hum.Seated:Connect(function(active, seatPart)
		if active and seatPart and seatPart:IsA("VehicleSeat") then
			local car = seatPart.Parent
			if car and car:IsA("Model") and car:GetAttribute("OwnerUserId") == player.UserId then
				enter(car, seatPart)
				return
			end
		end
		leave()
	end)
end

function VehicleInputController.Start()
	player.CharacterAdded:Connect(onCharacter)
	if player.Character then
		task.spawn(onCharacter, player.Character)
	end
	player.CharacterRemoving:Connect(leave)
	-- Phone steering changed while driving: sit back in with the new controls
	SettingsController.Changed:Connect(function(key)
		local car, seat = VehicleInputController.Car, VehicleInputController.Seat
		if car and seat and (((key == "Steering" or key == "Loaded") and VehicleInputController.PadOn ~= wantPad()) or (key == "PadSize" and VehicleInputController.PadOn)) then
			enter(car, seat)
		end
	end)

	bindCallCar(true) -- C: call your car to the nearest road (on foot or in the car)
end

return VehicleInputController
