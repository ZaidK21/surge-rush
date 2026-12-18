--!strict
-- SkytrainController (ModuleScript) — StarterPlayerScripts/Controllers
-- Runs the Downtown skytrain (tag "SR_Skytrain", placed by MapBuilder at its station) up and down
-- the viaduct: station -> north terminal -> station -> south terminal, a dwell at each stop. Only
-- this client's copy moves (the server's stays parked), timed on the server's clock so every
-- player sees it in the same place.

local CollectionService = game:GetService("CollectionService")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local SkytrainController = {}

local SPEED = 40 -- studs/s on average over a run
local DWELL = 10 -- seconds at each stop
local EASE = 3 -- seconds added to each run for pulling away and braking

type Run = { From: number, To: number, Time: number }

-- The timetable for stops in order (a loop), each run eased in and out. Pure: see Position.
local function timetable(stops: { number }): ({ Run }, number)
	local runs, total = {}, 0
	for i, z in stops do
		local nextZ = stops[i % #stops + 1]
		local t = math.abs(nextZ - z) / SPEED + EASE
		table.insert(runs, { From = z, To = nextZ, Time = t })
		total += DWELL + t
	end
	return runs, total
end

function SkytrainController.Position(stops: { number }, t: number): number
	local runs, total = timetable(stops)
	t %= total
	for _, r in runs do
		if t < DWELL then
			return r.From
		end
		t -= DWELL
		if t < r.Time then
			local u = t / r.Time
			return r.From + (r.To - r.From) * u * u * (3 - 2 * u)
		end
		t -= r.Time
	end
	return stops[1]
end

local trains: { [Model]: CFrame } = {} -- each train's pivot as the server placed it (at the station)

local function add(m: Instance)
	if m:IsA("Model") and m:GetAttribute("ZStation") then
		trains[m] = m:GetPivot()
	end
end

function SkytrainController.Start()
	for _, m in CollectionService:GetTagged("SR_Skytrain") do
		add(m)
	end
	CollectionService:GetInstanceAddedSignal("SR_Skytrain"):Connect(add) -- streamed in again
	CollectionService:GetInstanceRemovedSignal("SR_Skytrain"):Connect(function(m)
		trains[m :: Model] = nil
	end)
	RunService.Heartbeat:Connect(function()
		local now = Workspace:GetServerTimeNow()
		for m, home in trains do
			if not m.Parent then
				trains[m] = nil
				continue
			end
			local station = m:GetAttribute("ZStation") :: number
			local stops = { station, m:GetAttribute("ZMin") :: number, station, m:GetAttribute("ZMax") :: number }
			m:PivotTo(home + Vector3.new(0, 0, SkytrainController.Position(stops, now) - station))
		end
	end)
end

return SkytrainController
