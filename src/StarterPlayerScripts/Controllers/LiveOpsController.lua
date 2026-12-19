--!nonstrict
-- LiveOpsController (ModuleScript) — StarterPlayerScripts/Controllers
-- Toasts (Notify), surge (a big banner for 3 s when it changes, then a small pill at the top
-- centre), the Rush Hour pill, the daily streak popup. Same look as the menu (UI/Kit).
-- Multipliers on screen come from LiveOpsConfig, so the HUD never disagrees with the server.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local GuiService = game:GetService("GuiService")
local Workspace = game:GetService("Workspace")

local Remotes = require(ReplicatedStorage.Shared.Remotes)
local DistrictConfig = require(ReplicatedStorage.Config.DistrictConfig)
local LiveOpsConfig = require(ReplicatedStorage.Config.LiveOpsConfig)
local UI = script.Parent.Parent.UI
local Theme = require(UI.Theme)
local Kit = require(UI.Kit)
local Sound = require(UI.Sound)
local SettingsController = require(script.Parent.SettingsController)

local LiveOpsController = {}
local player = Players.LocalPlayer
local gui: ScreenGui
local toastList: Frame
local top: Frame -- top centre column: surge banner / pills, then toasts
local toastOrder = 0

local BANNER_SECONDS = 3
local BG = Color3.fromHex("15171A")

-- Only the colour of the small dot changes; text stays neutral (amber is for main actions).
local TOASTS = {
	Error = { Color = Theme.Red, Title = "Can't do that" },
	Purchase = { Color = Theme.Mint, Title = "Purchased" },
	RankUp = { Color = Theme.OffWhite, Title = "Promotion" },
	PassTier = { Color = Theme.PremiumText, Title = "Driver Pass" },
	Streak = { Color = Theme.Mint, Title = "Daily streak" },
	Trip = { Color = Theme.OffWhite, Title = "Trip" },
	Radio = { Color = Theme.OffWhite, Title = "Radio" },
	Trial = { Color = Theme.Mint, Title = "Rank trial" },
	Mastery = { Color = Theme.OffWhite, Title = "Car mastery" },
	Event = { Color = Theme.OffWhite, Title = "Event" },
	Leaderboard = { Color = Theme.OffWhite, Title = "Leaderboards" },
	Stunt = { Color = Theme.Amber, Title = "Stunt" },
	Coin = { Color = Theme.Amber, Title = "Surge coin" },
}

local function mult(x: number): string
	return (string.gsub(string.format("%.2f", x), "%.?0+$", "")) .. "x"
end

local function clock(seconds: number): string
	seconds = math.max(0, math.ceil(seconds))
	return string.format("%d:%02d", seconds // 60, seconds % 60)
end

function LiveOpsController.Toast(kind: string, text: string)
	if not toastList then
		return
	end
	local info = TOASTS[kind] or { Color = Theme.Sub, Title = "" }
	toastOrder += 1
	local t = Kit.make("CanvasGroup", { Parent = toastList, LayoutOrder = toastOrder, AutomaticSize = Enum.AutomaticSize.XY, Size = UDim2.fromOffset(0, 0),
		BackgroundColor3 = BG, BackgroundTransparency = 0.06, BorderSizePixel = 0 }, { Kit.corner(12), Kit.padding(10, 18, 10, 14) }) :: CanvasGroup
	Kit.stroke(t)
	local l = Kit.list(t, 10, true)
	l.VerticalAlignment = Enum.VerticalAlignment.Center
	Kit.icon("dot", 10, info.Color, { Parent = t, LayoutOrder = 1 })
	local text2 = if info.Title ~= "" then `<font color="#8E9398">{info.Title}</font>  {text}` else text
	local msg = Kit.label(text2, 15, { Parent = t, LayoutOrder = 2, RichText = true, FontFace = Theme.SemiBold, AutomaticSize = Enum.AutomaticSize.XY,
		Size = UDim2.fromOffset(0, 20), TextWrapped = true })
	Kit.make("UISizeConstraint", { Parent = msg, MaxSize = Vector2.new(380, math.huge) }) -- long messages wrap instead of running off
	Kit.pop(t)
	if kind == "Error" then
		Sound.play("Error")
	end
	task.delay(4, function()
		if not t.Parent then
			return
		end
		TweenService:Create(t, TweenInfo.new(0.35), { GroupTransparency = 1 }):Play()
		task.wait(0.35)
		t:Destroy()
	end)
end

local function districtName(id: string): string
	for _, d in DistrictConfig.Districts do
		if d.Id == id then
			return d.DisplayName
		end
	end
	return id
end

-- Top centre: the big banner for 3 s when the surge changes phase, otherwise small pills.
local function buildSurge()
	local S = LiveOpsConfig.Surge
	local banner = Kit.make("Frame", { Parent = top, LayoutOrder = 1, AutomaticSize = Enum.AutomaticSize.X, Size = UDim2.fromOffset(0, 84),
		BackgroundColor3 = BG, BackgroundTransparency = 0.06, BorderSizePixel = 0, Visible = false }, { Kit.corner(14), Kit.padding(12, 32) }) :: Frame
	Kit.stroke(banner, Theme.Line2T)
	local bl = Kit.list(banner, 2)
	bl.HorizontalAlignment = Enum.HorizontalAlignment.Center
	local bTitle = Kit.label("", 30, { Parent = banner, LayoutOrder = 1, FontFace = Theme.Display, AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, 36), TextWrapped = false })
	local bSub = Kit.label("", 15, { Parent = banner, LayoutOrder = 2, FontFace = Theme.Medium, TextColor3 = Theme.Sub, AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, 20), TextWrapped = false })

	local pills = Kit.make("Frame", { Parent = top, LayoutOrder = 2, BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 38), Visible = false })
	local pl = Kit.list(pills, 8, true)
	pl.HorizontalAlignment = Enum.HorizontalAlignment.Center
	local function pill(order: number): TextLabel
		local p = Kit.label("", 15, { Parent = pills, LayoutOrder = order, RichText = true, FontFace = Theme.SemiBold, AutomaticSize = Enum.AutomaticSize.X,
			Size = UDim2.fromOffset(0, 38), TextWrapped = false, BackgroundColor3 = BG, BackgroundTransparency = 0.06, Visible = false })
		Kit.make("UICorner", { Parent = p, CornerRadius = UDim.new(1, 0) })
		Kit.padding(0, 16).Parent = p
		Kit.stroke(p)
		return p
	end
	local surgePill = pill(1)
	local rushPill = pill(2)
	rushPill.Text = `Rush hour <font color="#8E9398">+{math.floor((S.RushHour.FareMultiplier - 1) * 100 + 0.5)}% fares</font>`

	local state = ReplicatedStorage:WaitForChild("LiveOps")
	local shownKey, bannerUntil = nil, 0
	task.spawn(function()
		while true do
			local now = Workspace:GetServerTimeNow()
			local d = state:GetAttribute("SurgeDistrict")
			local starts, ends = state:GetAttribute("SurgeStartsAt") or 0, state:GetAttribute("SurgeEndsAt") or 0
			local active = d and d ~= "" and now < ends
			if active then
				local incoming = now < starts
				local name = districtName(d)
				local key = d .. (if incoming then ":soon" else ":on")
				if key ~= shownKey then -- a new phase: the big banner, once
					shownKey, bannerUntil = key, os.clock() + BANNER_SECONDS
					bTitle.Text = if incoming then `SURGE SOON · {string.upper(name)}` else `SURGE · {string.upper(name)}`
					bSub.Text = `{mult(S.FareMultiplier)} fares · {mult(S.ExpMultiplier)} EXP`
					Sound.play("Surge")
				end
				surgePill.Text = if incoming then `{name} {mult(S.FareMultiplier)} <font color="#8E9398">in {clock(starts - now)}</font>`
					else `{name} {mult(S.FareMultiplier)} <font color="#8E9398">· {clock(ends - now)}</font>`
			else
				shownKey = nil
			end
			local big = active and os.clock() < bannerUntil
			if big and not banner.Visible then
				Kit.pop(banner)
			end
			banner.Visible = big
			surgePill.Visible = active and not big
			rushPill.Visible = state:GetAttribute("RushHour") == true
			pills.Visible = surgePill.Visible or rushPill.Visible -- toasts move up when there are none
			task.wait(0.25)
		end
	end)
end

local function showStreak(dayIndex: number, reward)
	local parts = {}
	if reward.Cash then
		table.insert(parts, Kit.money(reward.Cash))
	end
	if reward.PassXp then
		table.insert(parts, `{reward.PassXp} Pass XP`)
	end
	if reward.Cosmetic then
		table.insert(parts, "a new paint")
	end
	local old = gui:FindFirstChild("StreakPopup")
	if old then
		old:Destroy()
	end
	local panel = Kit.make("Frame", { Name = "StreakPopup", Parent = gui, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.45),
		Size = UDim2.fromOffset(420, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundColor3 = Theme.Modal, BorderSizePixel = 0 },
		{ Kit.corner(16), Kit.padding(22, 24, 22, 24) }) :: Frame
	Kit.stroke(panel, Theme.Line2T)
	Kit.list(panel, 14)
	Kit.label(`Day {dayIndex}`, 30, { Parent = panel, LayoutOrder = 1, FontFace = Theme.Display, TextWrapped = false, Size = UDim2.new(1, 0, 0, 34) })
	local pips = Kit.make("Frame", { Parent = panel, LayoutOrder = 2, BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 40) })
	Kit.list(pips, 6, true)
	for i = 1, 7 do
		local got = i <= dayIndex
		local cell = Kit.make("Frame", { Parent = pips, LayoutOrder = i, Size = UDim2.new(1 / 7, -6, 1, 0), BorderSizePixel = 0,
			BackgroundColor3 = if got then Theme.OffWhite else Theme.Card2 }, { Kit.corner(6) })
		if i < dayIndex then
			Kit.icon("✓", 14, Theme.Graphite, { Parent = cell, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5) })
		else
			Kit.label(tostring(i), 15, { Parent = cell, Size = UDim2.fromScale(1, 1), TextXAlignment = Enum.TextXAlignment.Center, TextWrapped = false,
				TextColor3 = if got then Theme.Graphite else Theme.Mute, FontFace = Theme.Bold })
		end
	end
	Kit.label(`Today: {if #parts > 0 then table.concat(parts, " + ") else "a reward"}`, 17, { Parent = panel, LayoutOrder = 3, FontFace = Theme.SemiBold,
		Size = UDim2.new(1, 0, 0, 22) })
	if not SettingsController.Seen("Streak") then
		Kit.label("Play once a day. Missing one day is forgiven.", 14, { Parent = panel, LayoutOrder = 4, FontFace = Theme.Medium, TextColor3 = Theme.Mute,
			Size = UDim2.new(1, 0, 0, 18) })
		SettingsController.MarkSeen("Streak")
	end
	local claim = Kit.button("CLAIM", true, { Parent = panel, LayoutOrder = 5, Size = UDim2.new(1, 0, 0, 52), TextSize = 19 })
	Kit.glow(claim)
	Kit.pop(panel)
	local done = false
	Kit.click(claim, function()
		if done then
			return
		end
		done = true
		Remotes.Get("ClaimStreak"):FireServer()
		panel:Destroy()
	end, "Claim")
	if Kit.Mode == "Gamepad" then
		GuiService.SelectedObject = claim
	end
end

function LiveOpsController.Start()
	gui = Kit.make("ScreenGui", { Name = "SurgeLiveOps", ResetOnSpawn = false, IgnoreGuiInset = true, DisplayOrder = 20,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling, Parent = player:WaitForChild("PlayerGui") }) :: ScreenGui
	-- top centre: surge, then toasts under it (the trip card owns the top-right)
	top = Kit.make("Frame", { Name = "TopCentre", Parent = gui, AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0, 30),
		Size = UDim2.fromOffset(600, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1 }) :: Frame
	local tl = Kit.list(top, 8)
	tl.HorizontalAlignment = Enum.HorizontalAlignment.Center
	toastList = Kit.make("Frame", { Parent = top, LayoutOrder = 3, Size = UDim2.fromOffset(440, 0), AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundTransparency = 1 }) :: Frame
	local l = Kit.list(toastList, 8)
	l.HorizontalAlignment = Enum.HorizontalAlignment.Center

	Remotes.Get("Notify").OnClientEvent:Connect(LiveOpsController.Toast)
	Remotes.Get("StreakOffered").OnClientEvent:Connect(showStreak)
	Remotes.Get("TierReached").OnClientEvent:Connect(function(_rank, tier, cash)
		LiveOpsController.Toast("RankUp", `Tier {tier} reached · +{Kit.money(cash)}`)
	end)
	Remotes.Get("TrialUpdated").OnClientEvent:Connect(function(title, progress, target)
		LiveOpsController.Toast("Trial", `{title}: {math.min(progress, target)}/{target}`)
	end)
	task.spawn(buildSurge)
end

return LiveOpsController
