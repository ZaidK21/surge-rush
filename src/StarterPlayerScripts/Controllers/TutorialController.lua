--!nonstrict
-- TutorialController (ModuleScript) — StarterPlayerScripts/Controllers
-- The guided first trip: one short line at each step while the player attribute FirstTrip is
-- true (the server sets it from profile.Stats.Trips == 0 and makes that order easy; TripService).
--   on foot -> get your car;  to pickup -> follow the arrows, stop in the ring;
--   to drop-off -> stop in the ring there;  paid -> spend it in the menu (then never again).
-- The phone card already says "accept", so the order itself gets no line.

local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Remotes = require(ReplicatedStorage.Shared.Remotes)
local Theme = require(script.Parent.Parent.UI.Theme)
local Kit = require(script.Parent.Parent.UI.Kit)

local TutorialController = {}

local TIPS = {
	GetCar = "Get your car at the Surge Garage",
	ToPickup = "Follow the arrows, then stop in the ring",
	ToDropoff = "Drive them to the drop-off and slow down in the ring",
	Paid = "First fare earned. Spend it in the menu",
}
local PAID_SECONDS = 8

local player = Players.LocalPlayer

function TutorialController.Start()
	local gui = Kit.make("ScreenGui", { Name = "SurgeTutorial", ResetOnSpawn = false, IgnoreGuiInset = true,
		DisplayOrder = 5, Parent = player:WaitForChild("PlayerGui") })
	local pill = Kit.make("CanvasGroup", { Parent = gui, AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.fromScale(0.5, 0.2),
		AutomaticSize = Enum.AutomaticSize.X, Size = UDim2.fromOffset(0, 44), BackgroundColor3 = Theme.Ink,
		BackgroundTransparency = 0.15, GroupTransparency = 1, Visible = false }) :: CanvasGroup
	Kit.corner(22).Parent = pill
	Kit.padding(0, 20).Parent = pill
	Kit.stroke(pill, Theme.Line2T)
	local row = Kit.list(pill, 10, true)
	row.VerticalAlignment = Enum.VerticalAlignment.Center
	local text = Kit.label("", 18, { Parent = pill, LayoutOrder = 1, FontFace = Theme.Medium, AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, 24), TextWrapped = false })
	-- Kit repaints keycaps on a device change, so the holder decides when it shows (hidden on touch by Kit)
	local menuKey = Kit.make("Frame", { Parent = pill, LayoutOrder = 2, BackgroundTransparency = 1,
		AutomaticSize = Enum.AutomaticSize.X, Size = UDim2.fromOffset(0, 26) })
	Kit.keycap("Menu", { Parent = menuKey })

	local phase = "Idle"
	local paidUntil = 0
	local shown = nil

	local function seated(): boolean
		local hum = player.Character and player.Character:FindFirstChildOfClass("Humanoid")
		local seat = hum and hum.SeatPart
		return seat ~= nil and seat.Name == "DriverSeat"
	end

	local function tipNow(): string?
		if os.clock() < paidUntil then
			return "Paid"
		elseif player:GetAttribute("FirstTrip") ~= true then
			return nil
		elseif phase == "ToPickup" or phase == "ToDropoff" then
			return phase
		elseif not seated() then
			return "GetCar"
		end
		return nil
	end

	local function refresh()
		local key = tipNow()
		if key == shown then
			return
		end
		shown = key
		local info = TweenInfo.new(0.25)
		if not key then
			local t = TweenService:Create(pill, info, { GroupTransparency = 1 })
			t.Completed:Once(function()
				pill.Visible = shown ~= nil
			end)
			t:Play()
			return
		end
		text.Text = TIPS[key]
		menuKey.Visible = key == "Paid"
		pill.Visible = true
		pill.GroupTransparency = 1
		TweenService:Create(pill, info, { GroupTransparency = 0 }):Play()
	end

	Remotes.Get("TripStateChanged").OnClientEvent:Connect(function(state)
		if state ~= "Crash" then
			phase = state
			refresh()
		end
	end)
	Remotes.Get("TripCompleted").OnClientEvent:Connect(function(summary)
		if type(summary) == "table" and summary.FirstTrip then
			paidUntil = os.clock() + PAID_SECONDS
			refresh()
			task.delay(PAID_SECONDS, refresh)
		end
	end)
	player:GetAttributeChangedSignal("FirstTrip"):Connect(refresh)
	local function watch(char)
		local hum = char:WaitForChild("Humanoid", 10)
		if hum then
			hum:GetPropertyChangedSignal("SeatPart"):Connect(refresh)
		end
		refresh()
	end
	player.CharacterAdded:Connect(watch)
	if player.Character then
		task.spawn(watch, player.Character)
	end
	refresh()
end

return TutorialController
