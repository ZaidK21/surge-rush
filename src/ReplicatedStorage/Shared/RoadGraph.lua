--!nonstrict
-- RoadGraph (ModuleScript) — ReplicatedStorage/Shared/RoadGraph
-- Road network used by GPS, minimap and spawning. Lives in ReplicatedStorage.RoadGraph
-- (NOT Workspace) so streaming never hides far-away roads from the client.
-- Each child is a Vector3Value: Name = node id, Value = road-surface position,
-- attributes: Links = "id,id,...", Width = road width in studs, OneWay = true (this node's
-- Links lead out only: roundabouts run one way).
-- Curved roads are just chains of nodes a few degrees apart.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local RoadGraph = {}
RoadGraph.__index = RoadGraph

function RoadGraph.FromFolder(folder: Folder)
	local self = setmetatable({ Nodes = {}, NodeList = {}, Edges = {} }, RoadGraph)
	for _, v in folder:GetChildren() do
		if v:IsA("Vector3Value") then
			local node = { Id = v.Name, Position = v.Value, Width = v:GetAttribute("Width") or 28, Links = {}, OneWay = v:GetAttribute("OneWay") == true }
			self.Nodes[v.Name] = node
			table.insert(self.NodeList, node)
		end
	end
	local seen = {}
	for _, v in folder:GetChildren() do
		local node = self.Nodes[v.Name]
		local links = v:GetAttribute("Links")
		local oneWay = v:GetAttribute("OneWay") == true
		if node and typeof(links) == "string" then
			for id in string.gmatch(links, "[^,]+") do
				local other = self.Nodes[id]
				if other and other ~= node then
					if not table.find(node.Links, other) then
						table.insert(node.Links, other)
					end
					if not oneWay and not table.find(other.Links, node) then
						table.insert(other.Links, node)
					end
					local key = if node.Id < id then node.Id .. "|" .. id else id .. "|" .. node.Id
					if not seen[key] then
						seen[key] = true
						table.insert(self.Edges, { A = node, B = other, Width = math.min(node.Width, other.Width) })
					end
				end
			end
		end
	end
	return self
end

-- Yields until the server has published the graph.
function RoadGraph.Wait(timeout: number?)
	local folder = ReplicatedStorage:WaitForChild("RoadGraph", timeout or 60)
	if not folder then
		warn("[RoadGraph] RoadGraph folder never appeared")
		return nil
	end
	if not folder:GetAttribute("Ready") then
		folder:GetAttributeChangedSignal("Ready"):Wait()
	end
	return RoadGraph.FromFolder(folder)
end

local function flatDist(a: Vector3, b: Vector3): number
	return Vector3.new(a.X - b.X, 0, a.Z - b.Z).Magnitude
end

function RoadGraph:NearestNodes(pos: Vector3, count: number)
	local list = {}
	for _, n in self.NodeList do
		table.insert(list, { Node = n, D = flatDist(n.Position, pos) })
	end
	table.sort(list, function(a, b)
		return a.D < b.D
	end)
	local out = {}
	for i = 1, math.min(count, #list) do
		table.insert(out, list[i].Node)
	end
	return out
end

function RoadGraph:Nearest(pos: Vector3)
	return self:NearestNodes(pos, 1)[1]
end

-- A* between two nodes. Returns { node, ... } and total length, or nil.
function RoadGraph:FindPath(start, goal)
	if start == goal then
		return { start }, 0
	end
	local open = { start }
	local inOpen = { [start] = true }
	local came = {}
	local g = { [start] = 0 }
	local f = { [start] = (start.Position - goal.Position).Magnitude }
	while #open > 0 do
		local bestI, best = 1, open[1]
		for i = 2, #open do
			if f[open[i]] < f[best] then
				bestI, best = i, open[i]
			end
		end
		if best == goal then
			local path = { goal }
			local cur = goal
			while came[cur] do
				cur = came[cur]
				table.insert(path, 1, cur)
			end
			return path, g[goal]
		end
		table.remove(open, bestI)
		inOpen[best] = nil
		for _, nb in best.Links do
			local tentative = g[best] + (best.Position - nb.Position).Magnitude
			if g[nb] == nil or tentative < g[nb] then
				came[nb] = best
				g[nb] = tentative
				f[nb] = tentative + (nb.Position - goal.Position).Magnitude
				if not inOpen[nb] then
					inOpen[nb] = true
					table.insert(open, nb)
				end
			end
		end
	end
	return nil
end

-- Best route from an arbitrary position to an arbitrary position. Tries the 3 nearest
-- start nodes and 2 nearest goal nodes so the route doesn't U-turn back to a node behind you.
-- heading (optional, flat unit vector of travel): start nodes behind the car cost a U-turn,
-- so a re-route prefers continuing forward, like real satnavs.
local UTURN_COST = 250
function RoadGraph:FindBestPath(fromPos: Vector3, toPos: Vector3, heading: Vector3?)
	local bestPath, bestCost = nil, math.huge
	for _, s in self:NearestNodes(fromPos, 4) do
		local behind = 0
		if heading then
			local to = s.Position - fromPos
			local flat = Vector3.new(to.X, 0, to.Z)
			if flat.Magnitude > 1 and flat.Unit:Dot(heading) < -0.2 then
				behind = UTURN_COST
			end
		end
		for _, e in self:NearestNodes(toPos, 2) do
			local path, len = self:FindPath(s, e)
			if path then
				local cost = flatDist(fromPos, s.Position) + len + flatDist(e.Position, toPos) + behind
				if cost < bestCost then
					bestPath, bestCost = path, cost
				end
			end
		end
	end
	return bestPath
end

return RoadGraph
