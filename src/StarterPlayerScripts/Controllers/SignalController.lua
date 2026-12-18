--!strict
-- SignalController (ModuleScript) — StarterPlayerScripts/Controllers
-- Lights the traffic light heads MapBuilder put at the grid's junctions (tag "SR_Signal",
-- attribute Axis "NS" / "EW", lamp parts "Red", "Amber", "Green"). Timing: Shared/Signals on the
-- server's clock, the same one this client's AI traffic obeys (TrafficController).

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Signals = require(ReplicatedStorage.Shared.Signals)

local SignalController = {}

local LIT: { [string]: Color3 } = {
	Red = Color3.fromRGB(255, 64, 52),
	Amber = Color3.fromRGB(255, 176, 40),
	Green = Color3.fromRGB(70, 230, 120),
}
local OFF = Color3.fromRGB(34, 36, 40)

local state: { [string]: string } = { NS = "", EW = "" }

local function paint(head: Instance)
	local lit = state[head:GetAttribute("Axis") :: string]
	for name, color in LIT do
		local lamp = head:FindFirstChild(name)
		if lamp and lamp:IsA("BasePart") then
			local on = name == lit
			lamp.Color = if on then color else OFF
			lamp.Material = if on then Enum.Material.Neon else Enum.Material.SmoothPlastic
		end
	end
end

function SignalController.Start()
	CollectionService:GetInstanceAddedSignal("SR_Signal"):Connect(paint) -- streamed in
	RunService.Heartbeat:Connect(function()
		local t = Workspace:GetServerTimeNow()
		local ns, ew = Signals.Color("NS", t), Signals.Color("EW", t)
		if ns ~= state.NS or ew ~= state.EW then
			state.NS, state.EW = ns, ew
			for _, head in CollectionService:GetTagged("SR_Signal") do
				paint(head)
			end
		end
	end)
end

return SignalController
