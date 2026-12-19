--!nonstrict
-- OrganicCity (ModuleScript) — ServerScriptService/Services/OrganicCity
-- The city inside the ring road: a straight street grid that bends round the park, the hills and
-- the harbour (about a fifth of the city), every street lined with buildings on both
-- sides, no empty lots and no road running behind a building. MapBuilder calls Build(ctx) after
-- the ring road exists (it links to r_N, r_E, r_S, r_W and the corners).
--
-- How it is made:
--   1. A 13x13 lattice of junctions PITCH apart. Near the park, the hills and the harbour a smooth
--      warp (two sine octaves a side, see bend) pushes it about so those streets meander. Every
--      third line is a 4-lane avenue; the rest are 2-lane streets. A few street links are left
--      out (larger, irregular blocks); the park and the stadium take merged blocks.
--   2. Each link is a curve: 2 graph pieces (what GPS and traffic follow), drawn as 4 road
--      pieces with pavements both sides, round junctions, zebras and lights on the avenues.
--   3. Landmarks go first (1-2 of each kind: bank, mall, hospital, gyms, supermarkets...), then
--      every pavement is lined with the district's buildings, fronts to the street, each one
--      checked against the others and against every road corridor, so none overlaps or turns
--      its back to a road. What is left inside a block becomes back gardens, trees, plazas or
--      yards, by district.
-- Districts (Shared/Districts anchors from Anchors()): Downtown towers in the middle, Neon Market
-- west, Garden park north-west, Highlands hill homes north, Old Town housing east and south-west,
-- Harbor works south-east, the Surge Hub north-east of the centre.

local Workspace = game:GetService("Workspace")

local OrganicCity = {}

local PITCH = 220
local N = 6 -- lattice lines -N..N
local LANE = 14
local SIDEWALK = 12
local SETBACK = 16 -- kerb to building front (TripService KERB_OUT + riders walking off)
local CORRIDOR = SIDEWALK + 2 -- nothing solid this far past a kerb
local CELL = 64

local ctx
local rng = Random.new(20261219)

-- ── Warp: straight grid, bent only round the park and hills and down by the harbour ──
-- 0 = straight grid, 1 = fully bent; smooth over about a block so streets ease from one to the other.
local function ramp(v: number, from: number, to: number): number
	local t = math.clamp((v - from) / (to - from), 0, 1)
	return t * t * (3 - 2 * t)
end

local function bend(x: number, z: number): number
	local bi, bj = x / PITCH, z / PITCH
	local park = ramp(-bi, 1.5, 2.5) * ramp(-bj, 1.5, 2.5) -- north-west: City Park and the garden villas
	local hills = ramp(-bj, 4.5, 5.5) -- the northern edge: Highlands
	local harbour = ramp(bi, 1.5, 2.5) * ramp(bj, 2.5, 3.5) -- south-east: the harbour by the coast
	return math.max(park, hills, harbour)
end

local function warp(x: number, z: number): Vector3
	local w = bend(x, z)
	local dx = 52 * math.sin(z / 170 + 1.3) + 24 * math.sin((x + z) / 120 + 0.4)
	local dz = 52 * math.sin(x / 180 + 2.1) + 24 * math.sin((x - z) / 130 + 2.7)
	return Vector3.new(x + dx * w, 0, z + dz * w)
end

local function isAvenue(k: number): boolean
	return k % 3 == 0
end

-- Which district a base (unwarped) lattice point belongs to.
local function zoneOf(x: number, z: number): string
	local bi, bj = x / PITCH, z / PITCH
	if bi > 0.7 and bi < 2.6 and bj > -3.4 and bj < -1.6 then
		return "surge_hub"
	elseif bi >= -2.5 and bi <= 2.5 and bj >= -3.5 and bj <= 1.5 then
		return "downtown"
	elseif bi < -2.5 and bj < -2.5 then
		return "garden"
	elseif bj < -3.5 then
		return "highlands"
	elseif bi < -2.5 and bj <= 1.5 then
		return "neon_market"
	elseif bi > 0.5 and bj > 1.5 then
		return "harbor"
	end
	return "old_town"
end

-- ── Spatial hashes: road corridors and building footprints ───────────────────
local corridors: { [number]: { any } } = {}
local footprints: { [number]: { any } } = {}

local function key(i: number, j: number): number
	return (i + 1000) * 4096 + (j + 1000)
end

local function addCorridor(a: Vector3, b: Vector3, half: number)
	local seg = { A = Vector3.new(a.X, 0, a.Z), B = Vector3.new(b.X, 0, b.Z), H = half }
	local r = half + CELL
	for i = math.floor((math.min(a.X, b.X) - r) / CELL), math.floor((math.max(a.X, b.X) + r) / CELL) do
		for j = math.floor((math.min(a.Z, b.Z) - r) / CELL), math.floor((math.max(a.Z, b.Z) + r) / CELL) do
			local k = key(i, j)
			corridors[k] = corridors[k] or {}
			table.insert(corridors[k], seg)
		end
	end
end

local function segDist(p: Vector3, a: Vector3, b: Vector3): number
	local ab = b - a
	local l2 = ab:Dot(ab)
	local t = if l2 > 0 then math.clamp((p - a):Dot(ab) / l2, 0, 1) else 0
	return (p - (a + ab * t)).Magnitude
end

-- How far p (flat) is inside the nearest road corridor (> 0: on a road or its pavement).
local function onRoad(p: Vector3, margin: number): boolean
	local list = corridors[key(math.floor(p.X / CELL), math.floor(p.Z / CELL))]
	if list then
		for _, s in list do
			if segDist(p, s.A, s.B) < s.H + margin then
				return true
			end
		end
	end
	return false
end

-- Oriented rectangle: centre c (flat), unit axis u (width), half sizes hw (along u), hd (across)
local function corners(c: Vector3, u: Vector3, hw: number, hd: number): { Vector3 }
	local v = Vector3.new(-u.Z, 0, u.X)
	return { c + u * hw + v * hd, c - u * hw + v * hd, c - u * hw - v * hd, c + u * hw - v * hd }
end

local function overlaps(a, b): boolean
	for _, axis in { a.U, Vector3.new(-a.U.Z, 0, a.U.X), b.U, Vector3.new(-b.U.Z, 0, b.U.X) } do
		local amin, amax, bmin, bmax = math.huge, -math.huge, math.huge, -math.huge
		for _, p in a.P do
			local d = p:Dot(axis)
			amin, amax = math.min(amin, d), math.max(amax, d)
		end
		for _, p in b.P do
			local d = p:Dot(axis)
			bmin, bmax = math.min(bmin, d), math.max(bmax, d)
		end
		if amax <= bmin or bmax <= amin then
			return false
		end
	end
	return true
end

local function rect(c: Vector3, u: Vector3, w: number, d: number, pad: number)
	return { C = c, U = u, HW = w / 2 + pad, HD = d / 2 + pad, P = corners(c, u, w / 2 + pad, d / 2 + pad) }
end

local function cellsOf(r): { number }
	local out = {}
	local lo, hi = Vector3.one * math.huge, -Vector3.one * math.huge
	for _, p in r.P do
		lo, hi = lo:Min(p), hi:Max(p)
	end
	for i = math.floor(lo.X / CELL), math.floor(hi.X / CELL) do
		for j = math.floor(lo.Z / CELL), math.floor(hi.Z / CELL) do
			table.insert(out, key(i, j))
		end
	end
	return out
end

local function free(r): boolean
	for _, k in cellsOf(r) do
		for _, o in footprints[k] or {} do
			if overlaps(r, o) then
				return false
			end
		end
	end
	-- the road corridors: sample the rectangle (corners, edges, middle)
	local v = Vector3.new(-r.U.Z, 0, r.U.X)
	for _, s in { -1, -0.5, 0, 0.5, 1 } do
		for _, t in { -1, 0, 1 } do
			if onRoad(r.C + r.U * (r.HW * s) + v * (r.HD * t), -2) then
				return false
			end
		end
	end
	return true
end

local function take(r)
	for _, k in cellsOf(r) do
		footprints[k] = footprints[k] or {}
		table.insert(footprints[k], r)
	end
end

local function inFootprint(p: Vector3, pad: number): boolean
	for _, o in footprints[key(math.floor(p.X / CELL), math.floor(p.Z / CELL))] or {} do
		local d = p - o.C
		local v = Vector3.new(-o.U.Z, 0, o.U.X)
		if math.abs(d:Dot(o.U)) < o.HW + pad and math.abs(d:Dot(v)) < o.HD + pad then
			return true
		end
	end
	return false
end

-- ── The lattice ───────────────────────────────────────────────────────────────
local nodes = {} -- [i][j] = { Pos, Id, Arms = {} } or nil (removed)
local links = {} -- { A = node, B = node, Avenue = bool, Pts = {Vector3} (visual curve), Half = number }

local function nodeAt(i: number, j: number)
	return nodes[i] and nodes[i][j]
end

-- Parts of the lattice the park and the stadium take (base cell ranges, inclusive)
local PARK = { I0 = -5, I1 = -4, J0 = -5, J1 = -4 } -- cells (i,j) .. (i+1,j+1)
local STADIUM = { I0 = 3, I1 = 4, J0 = -1, J1 = 0 }

local function cellIn(area, ci: number, cj: number): boolean
	return ci >= area.I0 and ci <= area.I1 and cj >= area.J0 and cj <= area.J1
end

-- A link between lattice points (i,j)-(i2,j2) is interior to an area when both cells beside it are in it.
local function linkInside(area, i: number, j: number, i2: number, j2: number): boolean
	if i == i2 then -- runs along z at x line i: cells (i-1, j) and (i, j)
		local cj = math.min(j, j2)
		return cellIn(area, i - 1, cj) and cellIn(area, i, cj)
	end
	local ci = math.min(i, i2)
	return cellIn(area, ci, j - 1) and cellIn(area, ci, j)
end

local function buildLattice()
	for i = -N, N do
		nodes[i] = {}
		for j = -N, N do
			local p = warp(i * PITCH, j * PITCH)
			local signal = isAvenue(i) and isAvenue(j) and math.abs(i) < N and math.abs(j) < N
			nodes[i][j] = { Pos = Vector3.new(p.X, ctx.ROAD_Y, p.Z), Base = Vector3.new(i * PITCH, 0, j * PITCH),
				Id = string.format(if signal then "g_%d_%d" else "j_%d_%d", i + N, j + N), I = i, J = j, Links = {} }
		end
	end
	-- candidate links, then leave some local ones out
	local cand = {}
	for i = -N, N do
		for j = -N, N do
			for _, d in { { 1, 0 }, { 0, 1 } } do
				local i2, j2 = i + d[1], j + d[2]
				if i2 <= N and j2 <= N then
					local avenue = if d[1] == 1 then isAvenue(j) else isAvenue(i)
					if not linkInside(PARK, i, j, i2, j2) and not linkInside(STADIUM, i, j, i2, j2) then
						table.insert(cand, { A = nodes[i][j], B = nodes[i2][j2], Avenue = avenue })
					end
				end
			end
		end
	end
	for _, l in cand do
		table.insert(l.A.Links, l)
		table.insert(l.B.Links, l)
	end
	-- nodes inside the park / stadium lose all links
	local function degree(n)
		return #n.Links
	end
	local function drop(l)
		table.remove(l.A.Links, table.find(l.A.Links, l))
		table.remove(l.B.Links, table.find(l.B.Links, l))
	end
	local order = table.clone(cand)
	for k = #order, 2, -1 do -- shuffle
		local m = rng:NextInteger(1, k)
		order[k], order[m] = order[m], order[k]
	end
	local dropped = {}
	local budget = math.floor(#cand * 0.12)
	for _, l in order do
		if budget <= 0 then
			break
		end
		local edgeOfMap = math.abs(l.A.I) == N and l.A.I == l.B.I or math.abs(l.A.J) == N and l.A.J == l.B.J
		if not l.Avenue and not edgeOfMap and degree(l.A) >= 4 and degree(l.B) >= 4 then
			drop(l)
			dropped[l] = true
			budget -= 1
		end
	end
	for _, l in cand do
		if not dropped[l] then
			table.insert(links, l)
		end
	end
	for i = -N, N do
		for j = -N, N do
			if #nodes[i][j].Links == 0 then
				nodes[i][j] = nil
			end
		end
	end
end

-- The visual curve of a link: the warp applied along the straight base line.
local function curve(a, b, pieces: number): { Vector3 }
	local pts = {}
	for k = 0, pieces do
		local t = k / pieces
		local base = a.Base:Lerp(b.Base, t)
		local p = if k == 0 then a.Pos elseif k == pieces then b.Pos else warp(base.X, base.Z)
		table.insert(pts, Vector3.new(p.X, ctx.ROAD_Y, p.Z))
	end
	return pts
end

-- ── Roads, pavements, junctions ───────────────────────────────────────────────
local function flatUnit(v: Vector3): Vector3
	local f = Vector3.new(v.X, 0, v.Z)
	return if f.Magnitude > 1e-4 then f.Unit else Vector3.new(0, 0, -1)
end

local function rightOf(d: Vector3): Vector3
	return Vector3.new(-d.Z, 0, d.X)
end

local function junctionSize(n): number
	local w = 0
	for _, l in n.Links do
		w = math.max(w, if l.Avenue then 4 * LANE else 2 * LANE)
	end
	return w + 6
end

-- Pavement strip along a->b on one side (side = +1 right of a->b), top at WALK_Y.
local function pavement(a: Vector3, b: Vector3, half: number, side: number)
	local r = rightOf(flatUnit(b - a)) * side * (half + SIDEWALK / 2)
	local p = ctx.slab(ctx.folders.Blocks, a + r + Vector3.new(0, ctx.WALK_Y - ctx.ROAD_Y, 0), b + r + Vector3.new(0, ctx.WALK_Y - ctx.ROAD_Y, 0),
		SIDEWALK, 1.4, ctx.C.sidewalk, 0, Enum.Material.Concrete)
	return p
end

local function pavementJoint(p: Vector3)
	ctx.part(ctx.folders.Blocks, { Shape = Enum.PartType.Cylinder, Size = Vector3.new(1.4, SIDEWALK, SIDEWALK),
		CFrame = CFrame.new(p.X, ctx.WALK_Y - 0.7, p.Z) * CFrame.Angles(0, 0, math.pi / 2), Color = ctx.C.sidewalk, Material = Enum.Material.Concrete })
end

local function drawLink(l)
	local lanes = if l.Avenue then 2 else 1
	local half = lanes * LANE
	l.Half = half
	local pts = curve(l.A, l.B, 4)
	l.Pts = pts
	-- graph: A - mid - B (the mid node is the curve's middle point)
	local midId = l.A.Id .. "_" .. l.B.Id
	ctx.addNode(l.A.Id, l.A.Pos, junctionSize(l.A)).Walk = true
	ctx.addNode(l.B.Id, l.B.Pos, junctionSize(l.B)).Walk = true
	ctx.addNode(midId, pts[3], half * 2).Walk = true
	-- where the curve bends hard (where the bend fades in or out), the straight graph piece would leave
	-- the road: put a node on the curve there too
	local function via(from: string, to: string, p: Vector3, a: Vector3, b: Vector3, suffix: string)
		local ab = Vector3.new(b.X - a.X, 0, b.Z - a.Z)
		local ap = Vector3.new(p.X - a.X, 0, p.Z - a.Z)
		local dev = math.abs(ab.Unit:Cross(ap).Y)
		if dev > 2.5 then
			local id = midId .. suffix
			ctx.addNode(id, p, half * 2).Walk = true
			ctx.link(from, id)
			ctx.link(id, to)
		else
			ctx.link(from, to)
		end
	end
	via(l.A.Id, midId, pts[2], pts[1], pts[3], "_a")
	via(midId, l.B.Id, pts[4], pts[3], pts[5], "_b")
	-- road pieces, trimmed at the junction discs
	local trimA, trimB = junctionSize(l.A) / 2 - 2, junctionSize(l.B) / 2 - 2
	local n = #pts
	for k = 1, n - 1 do
		local a, b = pts[k], pts[k + 1]
		local d = flatUnit(b - a)
		local a2 = if k == 1 then a + d * trimA else a
		local b2 = if k == n - 1 then b - d * trimB else b
		ctx.road(a2, b2, lanes)
		addCorridor(a, b, half + CORRIDOR)
		for _, side in { -1, 1 } do
			local pa = if k == 1 then a + d * (trimA + 4) else a
			local pb = if k == n - 1 then b - d * (trimB + 4) else b
			pavement(pa, pb, half, side)
			if k > 1 then
				pavementJoint(a + rightOf(d) * side * (half + SIDEWALK / 2))
			end
		end
		if k > 1 then
			ctx.disc(a, half * 2)
		end
	end
end

local function drawJunction(n)
	local size = junctionSize(n)
	-- the arms' road pieces stop at size/2 - 2: the disc must reach their outer corners (the extra hides under the pavements)
	local maxHalf = 0
	for _, l in n.Links do
		maxHalf = math.max(maxHalf, if l.Avenue then 2 * LANE else LANE)
	end
	ctx.disc(n.Pos, 2 * math.sqrt((size / 2 - 2) ^ 2 + maxHalf ^ 2) + 1)
	addCorridor(n.Pos, n.Pos, size / 2 + CORRIDOR)
	-- pavement corners between neighbouring arms
	local arms = {}
	for _, l in n.Links do
		local other = if l.A == n then l.B else l.A
		local pts = l.Pts
		local toward = if l.A == n then pts[2] else pts[#pts - 1]
		table.insert(arms, { D = flatUnit(toward - n.Pos), Half = l.Half, Avenue = l.Avenue, Other = other })
	end
	table.sort(arms, function(a, b)
		return math.atan2(a.D.Z, a.D.X) < math.atan2(b.D.Z, b.D.X)
	end)
	for k, arm in arms do
		local nxt = arms[k % #arms + 1]
		-- the corner between arm and nxt (counter-clockwise neighbours)
		local mid = flatUnit(arm.D + nxt.D)
		if #arms == 2 and arm.D:Dot(nxt.D) < -0.5 then
			mid = rightOf(arm.D) -- straight through: no corner on this side
		end
		local reach = size / 2 + SIDEWALK / 2
		pavementJoint(n.Pos + mid * reach)
		pavementJoint(n.Pos + flatUnit(mid + arm.D) * reach)
		pavementJoint(n.Pos + flatUnit(mid + nxt.D) * reach)
	end
	-- zebras and lights on avenue junctions
	if string.sub(n.Id, 1, 2) == "g_" then
		for _, arm in arms do
			ctx.zebra(n.Pos + arm.D * (size / 2 + 4), arm.D)
			ctx.signalHead(n.Pos, arm.D, size)
		end
	end
	return arms
end

-- ── Buildings ─────────────────────────────────────────────────────────────────
local SETS = {
	towerCore = { "Tower_A", "Tower_B", "Tower_C", "Tower_D", "Tower_E", "Office_M", "Office_N", "Office_L" },
	downtown = { "Office_I", "Office_J", "Office_L", "Office_M", "Office_N", "Carto_Hotel_A", "Carto_Hotel_B", "Carto_Hotel_C",
		"Carto_Hotel_D", "Carto_Hotel_E", "Tower_A", "Shop_K", "Shop_E" },
	neon_market = { "Shop_A", "Shop_B", "Shop_C", "Shop_D", "Shop_E", "Shop_F", "Shop_G", "Shop_H", "Shop_K", "Carto_Bakery",
		"Carto_Market", "Row_C", "Row_D", "Carto_Apt_B", "Carto_Apt_C" },
	old_town = { "Row_A", "Row_B", "Row_C", "Row_D", "Row_E", "Row_F", "Row_G", "Row_H", "Carto_Apt_A", "Carto_Apt_B", "Carto_Apt_C",
		"Carto_Apt_D", "Carto_Apt_E", "Carto_Apt_F", "Carto_House_A", "Carto_House_B", "Carto_House_C", "Carto_House_D", "Carto_House_G",
		"Carto_House_I" },
	oldTownAvenue = { "Shop_A", "Shop_B", "Shop_D", "Shop_F", "Shop_G", "Shop_H", "Row_C", "Row_D", "Row_E", "Carto_Bakery", "Carto_Market" },
	garden = { "Villa_A", "Villa_C", "Villa_E", "Villa_H", "Villa_I", "Villa_J", "Villa_K", "Villa_L", "Villa_O", "Villa_P", "Villa_Q",
		"Villa_R", "Carto_House_A", "Carto_House_B", "Carto_House_C", "Carto_House_E", "Carto_House_F", "Carto_House_H" },
	highlands = { "Villa_B", "Villa_D", "Villa_F", "Villa_G", "Villa_M", "Villa_N", "Villa_S", "Villa_T", "Villa_U", "Villa_K", "Villa_L",
		"Carto_House_I", "Carto_House_G" },
	harbor = { "Works_A", "Works_B", "Works_C", "Works_E", "Works_F", "Works_H", "Works_K", "Works_L", "Works_M", "Works_N", "Works_O",
		"Works_P", "Works_Q", "Works_R", "Works_S", "Works_T" },
}
local PALETTE = { downtown = "downtown", surge_hub = "downtown", neon_market = "neon_market", old_town = "old_town",
	garden = "suburbs", highlands = "suburbs", harbor = "industry" }

local function setFor(zone: string, base: Vector3, avenue: boolean): { string }
	if zone == "downtown" or zone == "surge_hub" then
		return if base.Magnitude < 330 then SETS.towerCore else SETS.downtown
	elseif zone == "old_town" and avenue then
		return SETS.oldTownAvenue
	end
	return SETS[zone] or SETS.old_town
end

-- Frontages: one per side of every link, plus the inner side of the ring road.
local frontages = {} -- { Pts = {Vector3}, Side = ±1, Half = number, Avenue = bool, Zone = string }

local function pointAt(pts: { Vector3 }, u: number): (Vector3, Vector3)
	for k = 1, #pts - 1 do
		local a, b = pts[k], pts[k + 1]
		local len = (b - a).Magnitude
		if u <= len or k == #pts - 1 then
			return a:Lerp(b, math.clamp(u / len, 0, 1)), flatUnit(b - a)
		end
		u -= len
	end
	return pts[#pts], flatUnit(pts[#pts] - pts[#pts - 1])
end

local function lengthOf(pts: { Vector3 }): number
	local t = 0
	for k = 2, #pts do
		t += (pts[k] - pts[k - 1]).Magnitude
	end
	return t
end

-- Try model `name` with its front centre at arc position u (centre of its width) of frontage f.
-- Returns the width used, or nil if it does not fit there.
local function tryPlace(f, name: string, u: number, palette: string, extraSetback: number?)
	local t = ctx.template(name)
	if not t then
		return nil
	end
	local w, d = t.Hi.X - t.Lo.X, t.Hi.Z - t.Lo.Z
	local p, dir = pointAt(f.Pts, u)
	local into = rightOf(dir) * f.Side -- from the road into the block
	local front = Vector3.new(p.X, ctx.WALK_Y, p.Z) + into * (f.Half + SETBACK + (extraSetback or 0))
	local mt = t.MassHi - t.MassLo
	local mw = math.max(mt.X, 4)
	local r = rect(front + into * (d / 2), dir, math.max(w, mw), d, 1.5)
	if not free(r) then
		return nil
	end
	local m = ctx.placeModel(name, palette, front, -into)
	if not m then
		return nil
	end
	take(r)
	return w, m, front, -into
end

-- Small shop models win too often on short gaps: cap them so streets stay varied.
local CAPS = { Carto_Bakery = 6, Carto_Market = 6 }
local placedCount: { [string]: number } = {}

local function fillFrontage(f)
	local len = lengthOf(f.Pts)
	local u = f.Start or 0
	local stop = len - (f.Stop or 0)
	local set = setFor(f.Zone, f.Base, f.Avenue)
	local palette = PALETTE[f.Zone] or "suburbs"
	local last = nil
	local gap = if f.Zone == "garden" or f.Zone == "highlands" then 6 elseif f.Zone == "harbor" then 8 else 1.5
	while u < stop do
		local placed = false
		for _ = 1, 6 do
			local name = set[rng:NextInteger(1, #set)]
			if name ~= last and (placedCount[name] or 0) < (CAPS[name] or math.huge) then
				local t = ctx.template(name)
				local w = if t then t.Hi.X - t.Lo.X else 30
				if u + w <= stop then
					local used = tryPlace(f, name, u + w / 2, palette)
					if used then
						u += used + gap
						last = name
						placedCount[name] = (placedCount[name] or 0) + 1
						placed = true
						break
					end
				end
			end
		end
		if not placed then
			u += 6
		end
	end
end

-- ── Landmarks (1-2 of each kind) ──────────────────────────────────────────────
local LANDMARKS = {
	{ Model = "Bank", At = Vector2.new(-120, -300), Sign = "SURGE CITY BANK", Place = "Surge City Bank" },
	{ Model = "Mall", At = Vector2.new(180, 120), Sign = nil, Place = "Surge Mall", Palette = "downtown" },
	{ Model = "PoliceStation", At = Vector2.new(-300, 240), Sign = "POLICE", Place = "Police Station" },
	{ Model = "Hospital", At = Vector2.new(820, -420), Sign = "CITY HOSPITAL", Place = "City Hospital" },
	{ Model = "FireStation", At = Vector2.new(-620, 640), Sign = "FIRE STATION", Place = "Fire Station" },
	{ Model = "School", At = Vector2.new(-940, 980), Sign = "SURGE CITY SCHOOL", Place = "Surge City School", Palette = "school" },
	{ Model = "School", At = Vector2.new(980, -880), Sign = "NORTHSIDE SCHOOL", Place = "Northside School", Palette = "school" },
	{ Model = "Carto_Gym", At = Vector2.new(-860, -120), Place = "Iron Gym" },
	{ Model = "Carto_Gym", At = Vector2.new(700, 620), Place = "Dockside Gym" },
	{ Model = "Carto_Supermarket", At = Vector2.new(-420, 940), Place = "FreshMart" },
	{ Model = "Carto_Supermarket", At = Vector2.new(1000, 160), Place = "FreshMart East" },
	{ Model = "ClockTower", At = Vector2.new(-560, 380), Place = "Old Town Clock", Palette = "clock" },
	{ Model = "Hangout_Donut", At = Vector2.new(-1000, 300), Place = "Donut Stop" },
	{ Model = "Hangout_Court", At = Vector2.new(360, 980), Place = "Harbor Courts" },
	{ Model = "WaterTower", At = Vector2.new(1040, 1060), Palette = "industry" },
	{ Model = "Chimney", At = Vector2.new(660, 1180), Palette = "industry" },
}

local function placeLandmarks()
	for _, lm in LANDMARKS do
		local target = Vector3.new(lm.At.X, 0, lm.At.Y)
		-- frontages ranked by distance from the target to their middle
		local ranked = {}
		for _, f in frontages do
			local len = lengthOf(f.Pts)
			local mid = pointAt(f.Pts, len / 2)
			table.insert(ranked, { F = f, D = (Vector3.new(mid.X, 0, mid.Z) - target).Magnitude, Len = len })
		end
		table.sort(ranked, function(a, b)
			return a.D < b.D
		end)
		for k = 1, math.min(8, #ranked) do
			local f, len = ranked[k].F, ranked[k].Len
			local w, m, front, facing = tryPlace(f, lm.Model, len / 2, lm.Palette or PALETTE[f.Zone] or "downtown", 2)
			if w then
				if lm.Sign then
					ctx.signBand(m, lm.Sign)
				end
				if lm.Place then
					ctx.landmarkAnchor(front + facing * 4, lm.Place)
				end
				break
			end
		end
	end
end

-- ── The Surge Hub ─────────────────────────────────────────────────────────────
local function placeHub()
	-- the longest frontage in the hub zone, its middle: model at the back, forecourt and pad in front
	local best, bestLen = nil, 0
	for _, f in frontages do
		local len = lengthOf(f.Pts)
		if f.Zone == "surge_hub" and len > bestLen and not f.Avenue then
			best, bestLen = f, len
		end
	end
	if not best then
		return
	end
	local p, dir = pointAt(best.Pts, bestLen / 2)
	local into = rightOf(dir) * best.Side
	local kerb = Vector3.new(p.X, ctx.WALK_Y, p.Z) + into * best.Half
	-- MapBuilder.buildHub: forecourt 150 wide, the model's front 58 back from the kerb
	local t = ctx.template("SurgeHub")
	local w = if t then math.max(150, t.Hi.X - t.Lo.X) else 150
	local depth = 58 + (if t then t.Hi.Z - t.Lo.Z else 80) + 4
	take(rect(kerb + into * (depth / 2), dir, w + 8, depth, 0))
	ctx.buildHub(CFrame.lookAt(kerb, kerb - into)) -- faces the street
end

-- ── Inside the blocks: gardens, plazas, yards ─────────────────────────────────
local function fillInterior()
	local gen = Random.new(7)
	local lim = N * PITCH + 90
	for x = -lim, lim, 22 do
		for z = -lim, lim, 22 do
			local p = Vector3.new(x + gen:NextNumber(-7, 7), 0, z + gen:NextNumber(-7, 7))
			if onRoad(p, 4) or inFootprint(p, 4) then
				continue
			end
			local zone = ctx.district(p)
			local roll = gen:NextNumber()
			local ground = Vector3.new(p.X, 0, p.Z)
			if zone == "garden" or zone == "highlands" or zone == "old_town" then
				if roll < 0.32 then
					ctx.tree(ground, gen)
				elseif roll < 0.5 then
					ctx.bush(ground, gen)
				end
			elseif zone == "harbor" then
				if roll < 0.18 then
					ctx.placeProp(if roll < 0.09 then "Container_A" else "Container_B", "industry", ground, 1, gen)
				elseif roll < 0.3 then
					ctx.tree(ground, gen)
				end
			else -- downtown, neon market, hub: courtyard trees
				if roll < 0.2 then
					ctx.tree(ground, gen)
				elseif roll < 0.28 then
					ctx.bush(ground, gen)
				end
			end
		end
	end
end

-- ── Street furniture ──────────────────────────────────────────────────────────
local function dressFrontage(f, gen: Random)
	local len = lengthOf(f.Pts)
	local spacing = if f.Avenue then 58 else 72
	local u = (f.Start or 0) + gen:NextNumber(8, 30)
	local k = 0
	while u < len - (f.Stop or 0) - 8 do
		local p, dir = pointAt(f.Pts, u)
		local out = rightOf(dir) * f.Side
		local kerb = Vector3.new(p.X, ctx.WALK_Y, p.Z) + out * (f.Half + 2.5)
		k += 1
		if k % 2 == (if f.Side > 0 then 0 else 1) then
			ctx.streetLamp(kerb, -out)
		elseif f.Zone == "garden" or f.Zone == "highlands" or f.Zone == "old_town" then
			ctx.tree(kerb + out * 1.5, gen)
		elseif gen:NextNumber() < 0.5 then
			ctx.kerbside(kerb, -out, gen:NextNumber() < 0.4, gen)
		end
		u += spacing
	end
end

-- ── The park (Garden) ─────────────────────────────────────────────────────────
local function buildPark()
	local c0 = warp((PARK.I0 + PARK.I1 + 1) / 2 * PITCH, (PARK.J0 + PARK.J1 + 1) / 2 * PITCH)
	local terrain = Workspace.Terrain
	-- a pond with a hill beside it, paths, trees round the edge
	local pond = c0 + Vector3.new(-50, 0, 40)
	terrain:FillBlock(CFrame.new(pond.X, -3, pond.Z), Vector3.new(150, 6, 110), Enum.Material.Water)
	terrain:FillBlock(CFrame.new(pond.X, -0.5, pond.Z), Vector3.new(158, 1, 118), Enum.Material.Sand)
	terrain:FillBlock(CFrame.new(pond.X, -3, pond.Z), Vector3.new(150, 6, 110), Enum.Material.Water)
	ctx.shape("Water", pond, 150, 110)
	local hill = c0 + Vector3.new(90, 0, -90)
	terrain:FillBall(Vector3.new(hill.X, -60, hill.Z), 95, Enum.Material.Grass)
	take(rect(pond, Vector3.new(1, 0, 0), 170, 130, 0))
	take(rect(hill, Vector3.new(1, 0, 0), 150, 150, 0))
	ctx.shape("Park", c0, 2 * PITCH - 60, 2 * PITCH - 60)
	local carousel = ctx.placeModel("Carousel", "neon_market", c0 + Vector3.new(80, ctx.WALK_Y, 90), Vector3.new(0, 0, 1))
	if carousel then
		take(rect(c0 + Vector3.new(80, 0, 68), Vector3.new(1, 0, 0), 50, 50, 2))
		ctx.landmarkAnchor(c0 + Vector3.new(80, ctx.WALK_Y, 100), "City Park")
	end
	-- paths: a loop round the pond and the hill
	local gen = Random.new(11)
	local ring = {}
	for k = 0, 23 do
		local a = k / 24 * 2 * math.pi
		table.insert(ring, c0 + Vector3.new(math.cos(a) * 150, ctx.WALK_Y - 0.4, math.sin(a) * 130))
	end
	for k = 1, #ring do
		local a, b = ring[k], ring[k % #ring + 1]
		ctx.slab(ctx.folders.Blocks, a, b, 8, 0.6, ctx.C.sidewalk, 0, Enum.Material.Pavement)
		if k % 4 == 0 then
			ctx.benchModel(CFrame.lookAt(a + Vector3.new(0, 0.4, 0), a + (c0 - a).Unit + Vector3.new(0, 0.4, 0)) * CFrame.new(0, 0, -6), gen)
		end
	end
end

-- ── Ring road frontage and links ──────────────────────────────────────────────
local RING_LINKS = { r_N = { 0, -N }, r_S = { 0, N }, r_E = { N, 0 }, r_W = { -N, 0 }, r_NE = { N, -N }, r_SE = { N, N }, r_SW = { -N, N }, r_NW = { -N, -N } }

local function linkRing()
	for rid, ij in RING_LINKS do
		local n = nodeAt(ij[1], ij[2])
		local rn = ctx.graphNodes[rid]
		if n and rn then
			local a, b = n.Pos, rn.Pos
			local d = flatUnit(b - a)
			local trimA = junctionSize(n) / 2 - 2
			local trimB = ctx.half(rid)
			local mid = a:Lerp(b, 0.5)
			local midId = n.Id .. "_" .. rid
			ctx.addNode(midId, Vector3.new(mid.X, ctx.ROAD_Y, mid.Z), 4 * LANE)
			ctx.link(n.Id, midId)
			ctx.link(midId, rid)
			ctx.road(a + d * trimA, b - d * trimB, 2)
			addCorridor(a, b, 2 * LANE + CORRIDOR)
			table.insert(n.Links, { A = n, B = { Pos = b }, Avenue = true, Half = 2 * LANE, Pts = { a, b }, Ring = true })
			for _, side in { -1, 1 } do
				pavement(a + d * (trimA + 4), b - d * (trimB + 4), 2 * LANE, side)
			end
		end
	end
	-- the ring road's own corridor, so nothing is built on it
	local order = { "r_N", "r_NE", "r_E", "r_SE", "r_S", "r_SW", "r_W", "r_NW" }
	for k, id in order do
		local a, b = ctx.graphNodes[id].Pos, ctx.graphNodes[order[k % #order + 1]].Pos
		addCorridor(a, b, 42 + CORRIDOR)
		table.insert(frontages, { Pts = { a, b }, Side = 1, Half = 42, Avenue = true, Base = (a + b) / 2,
			Start = 120, Stop = 120 })
		local f = frontages[#frontages]
		local m = (a + b) / 2 * 0.85 -- a little inside the ring
		f.Zone = zoneOf(m.X, m.Z)
	end
	for _, id in order do
		local r = ctx.graphNodes[id].Pos
		addCorridor(r, r, 110)
	end
end

-- ── Build ─────────────────────────────────────────────────────────────────────
function OrganicCity.Build(c)
	ctx = c
	buildLattice()
	for _, l in links do
		drawLink(l)
	end
	linkRing()
	for i = -N, N do
		for j = -N, N do
			local n = nodeAt(i, j)
			if n then
				drawJunction(n)
			end
		end
	end
	-- frontages: both sides of every link, starting clear of the junction corners
	for _, l in links do
		for _, side in { -1, 1 } do
			local base = (l.A.Base + l.B.Base) / 2
			table.insert(frontages, { Pts = l.Pts, Side = side, Half = l.Half, Avenue = l.Avenue, Base = base,
				Zone = zoneOf(base.X + rightOf(flatUnit(l.B.Base - l.A.Base)).X * side * 60, base.Z + rightOf(flatUnit(l.B.Base - l.A.Base)).Z * side * 60),
				Start = junctionSize(l.A) / 2 + 4, Stop = junctionSize(l.B) / 2 + 4 })
		end
	end
	buildPark()
	placeHub()
	placeLandmarks()
	-- the stadium on its merged block
	do
		local cx, cz = (STADIUM.I0 + STADIUM.I1 + 1) / 2 * PITCH, (STADIUM.J0 + STADIUM.J1 + 1) / 2 * PITCH
		local c0 = warp(cx, cz)
		-- the merged block is long north-south: the stadium's long side runs along it, facing north
		-- the warp bends the block's edges, so search near the centre for the first spot that is clear
		local placed = false
		for _, dz in { 0, -30, 30, -60, 60, -90, 90 } do
			for _, dx in { 0, -15, 15, -30, 30 } do
				local c1 = c0 + Vector3.new(dx, 0, dz)
				local r = rect(c1, Vector3.new(1, 0, 0), 140, 176, 2)
				if not placed and free(r) then
					local front = Vector3.new(c1.X, ctx.WALK_Y, c1.Z - 88)
					if ctx.placeModel("Stadium", "downtown", front, Vector3.new(0, 0, -1)) then
						take(r)
						ctx.landmarkAnchor(front + Vector3.new(0, 0, -6), "Surge Stadium")
						placed = true
						-- a paved forecourt to the north and car parks either side, where they fit
						ctx.part(ctx.folders.Blocks, { Size = Vector3.new(170, 0.3, 50), CFrame = CFrame.new(c1.X, ctx.WALK_Y + 0.05, c1.Z - 115),
							Color = ctx.C.sidewalk, Material = Enum.Material.Pavement })
						take(rect(c1 + Vector3.new(0, 0, -115), Vector3.new(1, 0, 0), 170, 50, 0))
						local gen = Random.new(9)
						for _, side in { -1, 1 } do
							for _, off in { 112, 150 } do
								local pc = c1 + Vector3.new(side * off, 0, 0)
								local pr = rect(pc, Vector3.new(0, 0, 1), 156, 66, 1)
								if free(pr) then
									ctx.parkingStrip(pc, Vector3.new(0, 0, 1), 150, ctx.WALK_Y + 0.25, 7, gen)
									take(pr)
									break
								end
							end
						end
					end
				end
			end
		end
		if not placed then
			warn("[OrganicCity] no room for the stadium")
		end
	end
	local gen = Random.new(5)
	for _, f in frontages do
		fillFrontage(f)
	end
	for _, f in frontages do
		dressFrontage(f, gen)
	end
	fillInterior()
end

-- District anchors for Shared/Districts (MapBuilder publishes them with the rest).
function OrganicCity.Anchors(): { any }
	local function at(x: number, z: number): Vector3
		local p = warp(x, z)
		return Vector3.new(p.X, 0.3, p.Z)
	end
	return {
		{ Id = "downtown", Position = at(0, -220) },
		{ Id = "neon_market", Position = at(-900, -100) },
		{ Id = "garden", Position = at(-900, -900) },
		{ Id = "highlands", Position = at(300, -1080) },
		{ Id = "old_town", Position = at(950, -380) },
		{ Id = "old_town", Position = at(-650, 820) },
		{ Id = "harbor", Position = at(850, 900) },
	}
end

OrganicCity.Warp = warp
OrganicCity.ZoneOf = zoneOf

return OrganicCity
