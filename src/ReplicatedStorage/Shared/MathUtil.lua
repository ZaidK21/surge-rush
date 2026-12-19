--!strict
-- MathUtil (ModuleScript) — ReplicatedStorage/Shared/MathUtil

local GameConfig = require(script.Parent.Parent.Config.GameConfig)

local MathUtil = {}

-- Display distance. With STUDS_PER_KM = 1000, 1 stud shows as 1 m. units "mph" shows ft / mi.
function MathUtil.FormatDistance(studs: number, units: string?): string
	local meters = studs * 1000 / GameConfig.STUDS_PER_KM
	if units == "mph" then
		local feet = meters * 3.28084
		if feet < 1000 then
			return string.format("%d ft", math.floor(feet / 50 + 0.5) * 50)
		end
		return string.format("%.1f mi", meters / 1609.344)
	end
	if meters < 1000 then
		return string.format("%d m", math.floor(meters / 10 + 0.5) * 10)
	end
	return string.format("%.1f km", meters / 1000)
end

function MathUtil.StudsToKm(studs: number): number
	return studs / GameConfig.STUDS_PER_KM
end

function MathUtil.FormatEta(seconds: number): string
	if seconds < 60 then
		return "< 1 min"
	end
	return string.format("%d min", math.floor(seconds / 60 + 0.5))
end

-- Frame-rate independent smoothing toward a target.
function MathUtil.Damp(a: number, b: number, rate: number, dt: number): number
	return a + (b - a) * (1 - math.exp(-rate * dt))
end

-- Shortest signed difference between two angles (radians).
function MathUtil.AngleDelta(a: number, b: number): number
	local d = (b - a) % (2 * math.pi)
	if d > math.pi then
		d -= 2 * math.pi
	end
	return d
end

function MathUtil.FlatUnit(v: Vector3): Vector3
	local f = Vector3.new(v.X, 0, v.Z)
	if f.Magnitude < 1e-4 then
		return Vector3.new(0, 0, -1)
	end
	return f.Unit
end

function MathUtil.FlatDistance(a: Vector3, b: Vector3): number
	return Vector3.new(a.X - b.X, 0, a.Z - b.Z).Magnitude
end

function MathUtil.DistanceToSegment(p: Vector3, a: Vector3, b: Vector3): number
	local ab = Vector3.new(b.X - a.X, 0, b.Z - a.Z)
	local ap = Vector3.new(p.X - a.X, 0, p.Z - a.Z)
	local len2 = ab:Dot(ab)
	if len2 < 1e-6 then
		return ap.Magnitude
	end
	local t = math.clamp(ap:Dot(ab) / len2, 0, 1)
	return (ap - ab * t).Magnitude
end

-- Engine note for a speed: climbs through `gears` fake gears, idle..top in the first, low..top after.
-- The fake gearbox: equal speed bands. Returns the gear (1..gears) and how far through it (0..1).
function MathUtil.EngineGear(speed: number, topSpeed: number, gears: number): (number, number)
	local size = math.max(topSpeed, 1) / gears
	local s = math.clamp(math.abs(speed), 0, topSpeed)
	local g = math.min(math.floor(s / size), gears - 1)
	return g + 1, math.clamp((s - g * size) / size, 0, 1)
end

function MathUtil.EnginePitch(speed: number, topSpeed: number, gears: number, idle: number, low: number, top: number): number
	local gear, frac = MathUtil.EngineGear(speed, topSpeed, gears)
	local from = if gear == 1 then idle else low
	return from + (top - from) * frac
end

return MathUtil
