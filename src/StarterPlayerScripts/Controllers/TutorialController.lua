--!nonstrict
-- TutorialController (ModuleScript) — StarterPlayerScripts/Controllers
-- The guided first steps, one at a time. A step shows a short line at the top, a pulsing amber ring
-- around the button to press, and while driving a floating 3D arrow over the car that points along
-- the GPS route. The next step only shows once this one is done:
--   Welcome card -> GET A CAR (CAR button) -> PICK (SPAWN) -> WAIT for an order -> ACCEPT it
--   -> drive to the rider -> stop in the ring -> drive to the drop-off -> stop -> welcome bonus
--   (RewardPopup) -> open MENU to upgrade -> done.
-- Runs for a player with no completed trip (server attribute FirstTrip, which also makes that order
-- easy; TripService) until finished or skipped (Settings.Seen.Tutorial). Settings > Tutorial > Replay
-- runs it again. Hidden while the home screen is up (HomeController.Active).

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local GuiService = game:GetService("GuiService")
local Workspace = game:GetService("Workspace")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Remotes = require(ReplicatedStorage.Shared.Remotes)
local UI = script.Parent.Parent.UI
local Theme = require(UI.Theme)
local Kit = require(UI.Kit)
local Sound = require(UI.Sound)
local RewardPopup = require(UI.RewardPopup)
local SettingsController = require(script.Parent.SettingsController)
local VehicleInputController = require(script.Parent.VehicleInputController)
local GPSController = require(script.Parent.GPSController)

local TutorialController = {}

local PHONE = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled
local TAP = if PHONE then "Tap" else "Click"
local NEAR_STUDS = 70 -- "stop in the ring" once this close to the pickup / drop-off
local ARROW_AHEAD = 40 -- the 3D arrow aims at the route point this far ahead
local STEPS = { -- [key] = { text, step number } (numbers count the steps a player sees)
	GetCar = { `{TAP} CAR to get your car`, 1 },
	Pick = { "Pick a car and press SPAWN", 1 },
	Wait = { "Drive around. Ride requests pop up on your phone", 2 },
	Accept = { `A ride request! {TAP} ACCEPT`, 2 },
	ToPickup = { "Follow the arrow to your rider", 3 },
	StopPickup = { "Slow down and stop in the ring", 3 },
	ToDropoff = { "Drive your rider to the drop-off", 4 },
	StopDropoff = { "Stop in the ring to finish the ride", 4 },
	Upgrade = { "Open MENU and upgrade your car in the Garage", 5 },
}
local TOTAL = 5

local player = Players.LocalPlayer
local replaying = false
local stage = "Steps" -- "Steps" | "Reward" | "Upgrade"
local welcomed = false

local function lazy(name: string)
	local ok, m = pcall(require, script.Parent:FindFirstChild(name))
	return if ok then m else nil
end

local function active(): boolean
	if not SettingsController.Loaded then
		return false
	end
	return replaying or (player:GetAttribute("FirstTrip") == true and not SettingsController.Seen("Tutorial"))
end

local function onHome(): boolean
	local home = lazy("HomeController")
	return home ~= nil and home.Active == true
end

local function finish()
	replaying = false
	stage = "Steps"
	SettingsController.MarkSeen("Tutorial")
end

function TutorialController.Replay()
	replaying = true
	welcomed = false
	stage = "Steps"
end

-- ── Pieces ───────────────────────────────────────────────────────────────────
local function makePill(gui: ScreenGui)
	local pill = Kit.make("CanvasGroup", { Name = "Step", Parent = gui, AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, GuiService:GetGuiInset().Y + (if PHONE then 8 else 64)), AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, 52), BackgroundColor3 = Theme.Ink, BackgroundTransparency = 0.08, GroupTransparency = 1, Visible = false }) :: CanvasGroup
	Kit.corner(26).Parent = pill
	Kit.padding(0, 8, 0, 8).Parent = pill
	Kit.stroke(pill, 0.55, Theme.Amber, 1.5)
	local row = Kit.list(pill, 12, true)
	row.VerticalAlignment = Enum.VerticalAlignment.Center
	local num = Kit.label("1", 18, { Parent = pill, LayoutOrder = 1, Size = UDim2.fromOffset(36, 36), BackgroundColor3 = Theme.Amber,
		TextColor3 = Theme.Graphite, FontFace = Theme.Display, TextXAlignment = Enum.TextXAlignment.Center, TextWrapped = false })
	Kit.make("UICorner", { Parent = num, CornerRadius = UDim.new(1, 0) })
	local text = Kit.label("", if PHONE then 16 else 18, { Parent = pill, LayoutOrder = 2, FontFace = Theme.SemiBold, AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, 24), TextWrapped = false })
	local count = Kit.label("", 13, { Parent = pill, LayoutOrder = 3, FontFace = Theme.Medium, TextColor3 = Theme.Mute, AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, 20), TextWrapped = false })
	local skip = Kit.button("Skip", false, { Parent = pill, LayoutOrder = 4, Size = UDim2.fromOffset(64, 34), TextSize = 14 })
	Kit.corner(17).Parent = skip
	Kit.click(skip, finish)
	local scale = Kit.make("UIScale", { Parent = pill, Scale = 1 }) :: UIScale
	local shown = nil
	return function(key: string?)
		if key == shown then
			return
		end
		shown = key
		if not key then
			local t = TweenService:Create(pill, TweenInfo.new(0.2), { GroupTransparency = 1 })
			t.Completed:Once(function()
				pill.Visible = shown ~= nil
			end)
			t:Play()
			return
		end
		local s = STEPS[key]
		text.Text = s[1]
		num.Text = tostring(s[2])
		count.Text = `{s[2]}/{TOTAL}`
		pill.Visible = true
		pill.GroupTransparency = 1
		scale.Scale = 0.9
		TweenService:Create(pill, TweenInfo.new(0.2), { GroupTransparency = 0 }):Play()
		TweenService:Create(scale, TweenInfo.new(0.25, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = 1 }):Play()
		Sound.play("Tab")
	end
end

-- A pulsing amber ring that sits on top of whatever button it is pointed at, wherever that button is.
local function makeRing(gui: ScreenGui)
	local ring = Kit.make("Frame", { Name = "Ring", Parent = gui, BackgroundTransparency = 1, Visible = false, ZIndex = 50 }) :: Frame
	local corner = Kit.make("UICorner", { Parent = ring, CornerRadius = UDim.new(0, 14) }) :: UICorner
	local stroke = Kit.make("UIStroke", { Parent = ring, Color = Theme.Amber, Thickness = 3 }) :: UIStroke
	local outer = Kit.make("UIStroke", { Name = "Outer", Parent = Kit.make("Frame", { Parent = ring, BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1), ZIndex = 50 }, { Kit.make("UICorner", { CornerRadius = UDim.new(0, 14) }) }), Color = Theme.Amber, Thickness = 3 }) :: UIStroke
	local finger = Kit.label("▼", 26, { Parent = ring, AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.new(0.5, 0, 0, -6), Size = UDim2.fromOffset(30, 30),
		TextColor3 = Theme.Amber, FontFace = Theme.Bold, TextXAlignment = Enum.TextXAlignment.Center, ZIndex = 51 })
	local target: GuiObject? = nil
	local t0 = os.clock()
	local function set(obj: GuiObject?)
		target = obj
		ring.Visible = obj ~= nil
		t0 = os.clock()
	end
	local function update()
		local obj = target
		if not obj or not obj.Parent or not obj:IsDescendantOf(player.PlayerGui) or not obj.Visible then
			ring.Visible = false
			return
		end
		local sg = obj:FindFirstAncestorOfClass("ScreenGui")
		if sg and not sg.Enabled then
			ring.Visible = false
			return
		end
		ring.Visible = true
		-- AbsolutePosition is measured below the top bar unless that gui ignores the inset
		local off = if sg and sg.IgnoreGuiInset then Vector2.zero else GuiService:GetGuiInset()
		local pad = 6
		ring.Position = UDim2.fromOffset(obj.AbsolutePosition.X + off.X - pad, obj.AbsolutePosition.Y + off.Y - pad)
		ring.Size = UDim2.fromOffset(obj.AbsoluteSize.X + pad * 2, obj.AbsoluteSize.Y + pad * 2)
		local r = math.min(obj.AbsoluteSize.X, obj.AbsoluteSize.Y) / 2 + pad
		corner.CornerRadius = UDim.new(0, math.min(r, 18))
		;(outer.Parent :: any).UICorner.CornerRadius = corner.CornerRadius
		local a = ((os.clock() - t0) % 1.1) / 1.1
		stroke.Transparency = 0.1 + 0.25 * math.sin(a * math.pi * 2) ^ 2
		-- an expanding echo ring + a bobbing pointer above the button
		local grow = a * 14
		local holder = outer.Parent :: Frame
		holder.Position = UDim2.fromOffset(-grow, -grow)
		holder.Size = UDim2.new(1, grow * 2, 1, grow * 2)
		outer.Transparency = a
		finger.Position = UDim2.new(0.5, 0, 0, -4 - math.abs(math.sin(os.clock() * 5)) * 8)
		-- point up from below when the button is near the top of the screen
		local low = obj.AbsolutePosition.Y < 80
		finger.Text = if low then "▲" else "▼"
		finger.AnchorPoint = if low then Vector2.new(0.5, 0) else Vector2.new(0.5, 1)
		if low then
			finger.Position = UDim2.new(0.5, 0, 1, 4 + math.abs(math.sin(os.clock() * 5)) * 8)
		end
	end
	return set, update
end

-- A big glowing chevron floating over the car, pointing along the route. Only this client sees it.
local function makeArrow()
	local model = Instance.new("Model")
	model.Name = "SR_TutorialArrow"
	local parts = {}
	for _, side in { -1, 1 } do
		local p = Instance.new("Part")
		p.Anchored, p.CanCollide, p.CanQuery, p.CanTouch, p.CastShadow = true, false, false, false, false
		p.Material = Enum.Material.Neon
		p.Color = Theme.Amber
		p.Size = Vector3.new(0.9, 0.5, 4.2)
		p:SetAttribute("Side", side)
		p.Parent = model
		table.insert(parts, p)
	end
	local light = Instance.new("PointLight")
	light.Color, light.Range, light.Brightness = Theme.Amber, 12, 1.2
	light.Parent = parts[1]
	local function place(at: CFrame?)
		if not at then
			model.Parent = nil
			return
		end
		model.Parent = Workspace.CurrentCamera
		for _, p in parts do
			local side = p:GetAttribute("Side")
			-- the tip is at the front; each arm runs back and out at 38 degrees
			p.CFrame = at * CFrame.new(0, 0, -2) * CFrame.Angles(0, side * math.rad(38), 0) * CFrame.new(0, 0, 2.1)
		end
	end
	return place
end

-- The direction to drive: the route point ARROW_AHEAD studs along the GPS line (or the destination).
local function routeAim(from: Vector3): Vector3?
	local st = GPSController.State
	if not st.Active then
		return nil
	end
	local pts = st.Points
	local walked = 0
	for i = 2, #pts do
		walked += (pts[i] - pts[i - 1]).Magnitude
		if walked >= ARROW_AHEAD then
			return pts[i]
		end
	end
	return st.Destination or pts[#pts]
end

-- ── Welcome card ─────────────────────────────────────────────────────────────
local function welcomeCard(gui: ScreenGui, onGo: () -> ())
	local card, close = Kit.modal(gui :: any, if PHONE then 340 else 420, nil)
	local body = Kit.make("Frame", { Parent = card, BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y,
		ZIndex = 52 }, { Kit.padding(26, 26, 24, 26) })
	Kit.list(body, 10).HorizontalAlignment = Enum.HorizontalAlignment.Center
	Kit.icon("car", 54, Theme.Amber, { Parent = body, LayoutOrder = 1, ZIndex = 52 })
	Kit.label("Welcome, driver!", 30, { Parent = body, LayoutOrder = 2, FontFace = Theme.Display, Size = UDim2.new(1, 0, 0, 38), ZIndex = 52,
		TextXAlignment = Enum.TextXAlignment.Center })
	Kit.label("Pick up riders, drive them across the city and get paid. Your first ride comes with a welcome bonus.", 16,
		{ Parent = body, LayoutOrder = 3, FontFace = Theme.Medium, TextColor3 = Theme.Sub, Size = UDim2.new(1, 0, 0, 0), ZIndex = 52,
			AutomaticSize = Enum.AutomaticSize.Y, TextXAlignment = Enum.TextXAlignment.Center })
	Kit.make("Frame", { Parent = body, LayoutOrder = 4, BackgroundTransparency = 1, Size = UDim2.fromOffset(1, 6) })
	local go = Kit.button("LET'S DRIVE", true, { Parent = body, LayoutOrder = 5, Size = UDim2.new(1, 0, 0, 52), TextSize = 20, ZIndex = 52 })
	Kit.corner(12).Parent = go
	Kit.glow(go)
	local skip = Kit.button("Skip tutorial", false, { Parent = body, LayoutOrder = 6, Size = UDim2.new(1, 0, 0, 40), TextSize = 15, ZIndex = 52,
		BackgroundTransparency = 1 })
	Kit.click(go, function()
		close()
		onGo()
	end, "Claim")
	Kit.click(skip, function()
		close()
		finish()
	end)
end

-- ── Main ─────────────────────────────────────────────────────────────────────
function TutorialController.Start()
	local gui = Kit.make("ScreenGui", { Name = "SurgeTutorial", ResetOnSpawn = false, IgnoreGuiInset = true,
		DisplayOrder = 20, ZIndexBehavior = Enum.ZIndexBehavior.Sibling, Parent = player:WaitForChild("PlayerGui") }) :: ScreenGui
	local showStep = makePill(gui)
	local point, updateRing = makeRing(gui)
	local placeArrow = makeArrow()
	local phase = "Idle"
	local welcomeOpen = false

	local function seated(): boolean
		return VehicleInputController.Car ~= nil
	end

	local function find(name: string): GuiObject?
		return player.PlayerGui:FindFirstChild(name, true) :: GuiObject?
	end

	-- which step is showing now (nil = nothing), and the button it points at
	local function current(): (string?, GuiObject?)
		if stage == "Reward" then
			return nil, nil
		elseif stage == "Upgrade" then
			return "Upgrade", find("MenuButton")
		end
		local picker = lazy("CarPickerController")
		if phase == "ToPickup" or phase == "ToDropoff" then
			local car = VehicleInputController.Car
			local dest = GPSController.State.Destination
			local near = car and car.PrimaryPart and dest and (car.PrimaryPart.Position - dest).Magnitude < NEAR_STUDS
			if phase == "ToPickup" then
				return if near then "StopPickup" else "ToPickup", nil
			end
			return if near then "StopDropoff" else "ToDropoff", nil
		elseif not seated() then
			if picker and picker.IsOpen then
				return "Pick", picker.SpawnButton
			end
			return "GetCar", picker and picker.Button
		end
		local trip = lazy("TripController")
		if trip and trip.Offer then
			return "Accept", find("Accept")
		end
		return "Wait", nil
	end

	local nextTick = 0
	RunService.RenderStepped:Connect(function()
		local on = active() and not onHome()
		if on and not welcomed and not welcomeOpen then
			welcomeOpen = true
			welcomeCard(gui, function()
				welcomeOpen = false
				welcomed = true
			end)
			-- a skip from the card calls finish(); then the card is closed and active() is false
			task.spawn(function()
				while welcomeOpen and active() do
					task.wait(0.2)
				end
				welcomeOpen = false
				welcomed = true
			end)
		end
		local key, target = nil, nil
		if on and welcomed then
			key, target = current()
		end
		local now = os.clock()
		if now >= nextTick then -- the line and the ring target change at most 5 times a second
			nextTick = now + 0.2
			showStep(key)
			point(target)
		end
		updateRing()
		-- the 3D arrow while driving to the rider or the drop-off
		local car = VehicleInputController.Car
		local body = car and car.PrimaryPart
		if key == "ToPickup" or key == "ToDropoff" then
			local aim = body and routeAim(body.Position)
			if body and aim then
				local flat = (aim - body.Position) * Vector3.new(1, 0, 1)
				if flat.Magnitude > 1 then
					local _, size = car:GetBoundingBox()
					local pos = body.Position + Vector3.new(0, size.Y / 2 + 4 + math.sin(now * 3) * 0.4, 0)
					placeArrow(CFrame.lookAt(pos, pos + flat.Unit))
					return
				end
			end
		end
		placeArrow(nil)
	end)

	Remotes.Get("TripStateChanged").OnClientEvent:Connect(function(state)
		if state ~= "Crash" then
			phase = state
		end
	end)
	Remotes.Get("TripCompleted").OnClientEvent:Connect(function(summary)
		-- the bonus popup shows even after a skip (the cash is paid either way); the MENU step only while active
		if type(summary) ~= "table" or not (summary.FirstTrip or (replaying and active())) then
			return
		end
		stage = "Reward"
		local bonus = tonumber(summary.Bonus) or 0
		task.delay(1.2, function() -- let the phone's fare card land first
			local function toUpgrade()
				if active() then
					stage = "Upgrade"
				end
			end
			if bonus > 0 then
				RewardPopup.show(gui, bonus, "Welcome bonus", "Enough for your first upgrade", "UPGRADE MY CAR", function()
					local menu = lazy("MenuController")
					if menu then
						menu.Show("Garage")
					end
					finish()
				end)
				-- "Later" leaves the popup without opening the menu: point at MENU instead
				task.spawn(function()
					while gui:FindFirstChild("Reward") do
						task.wait(0.2)
					end
					toUpgrade()
				end)
			else
				toUpgrade()
			end
		end)
	end)
	-- the upgrade step ends when the menu opens
	task.spawn(function()
		local menuGui = player.PlayerGui:WaitForChild("SurgeMenu", 60)
		local menu = menuGui and menuGui:WaitForChild("Menu", 10)
		if menu then
			menu:GetPropertyChangedSignal("Visible"):Connect(function()
				if menu.Visible and stage == "Upgrade" then
					finish()
				end
			end)
		end
	end)
end

return TutorialController
