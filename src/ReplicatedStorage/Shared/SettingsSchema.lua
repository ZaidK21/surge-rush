--!strict
-- SettingsSchema (ModuleScript) — ReplicatedStorage/Shared/SettingsSchema
-- The player's settings (the gear in the menu top bar) and the "seen once" flags for helper
-- texts that only show the first time. Saved in the profile as profile.Settings.
-- The server runs Sanitize on everything the client sends: unknown keys are dropped, every
-- value is checked against its type and its allowed choices, so a bad client can only ever
-- store a valid settings table.

local SettingsSchema = {}

-- Each field: Kind = "choice" (one of Options), "number" (Min..Max), "bool".
SettingsSchema.Fields = {
	Units = { Kind = "choice", Options = { "kmh", "mph" }, Default = "kmh" },
	Steering = { Kind = "choice", Options = { "Buttons", "Joystick" }, Default = "Buttons" },
	PadSize = { Kind = "number", Min = 0, Max = 1, Default = 0.5 }, -- 0..1 -> 0.8..1.25x phone driving buttons
	SteerResponse = { Kind = "number", Min = 0, Max = 1, Default = 0.5 }, -- 0..1 -> 0.7..1.3x how fast the wheel turns
	-- "Saver": about half the traffic and pedestrians, no tyre smoke or skid marks, no speed FOV kick
	Graphics = { Kind = "choice", Options = { "Normal", "Saver" }, Default = "Normal" },
	CamShake = { Kind = "number", Min = 0, Max = 1, Default = 0.6 },
	MenuSounds = { Kind = "number", Min = 0, Max = 1, Default = 0.7 },
	CitySounds = { Kind = "number", Min = 0, Max = 1, Default = 0.7 },
	CarSounds = { Kind = "number", Min = 0, Max = 1, Default = 0.8 },
	Radio = { Kind = "number", Min = 0, Max = 1, Default = 0.6 }, -- Car Radio pass
	GpsChime = { Kind = "bool", Default = true },
	MinimapZoom = { Kind = "choice", Options = { "Auto", "Close", "Far" }, Default = "Auto" },
	-- "Auto"/"On" = the PC key strip shows (dimmed after 15 s); "Off" hides it. Phones use the drive pad instead.
	DriveHints = { Kind = "choice", Options = { "Auto", "On", "Off" }, Default = "Auto" },
}

-- Order of the rows in the Settings panel, with their labels.
SettingsSchema.Rows = {
	{ Key = "Units", Label = "Speed units", Labels = { kmh = "km/h", mph = "mph" } },
	{ Key = "Steering", Label = "Phone steering" },
	{ Key = "PadSize", Label = "Button size" },
	{ Key = "SteerResponse", Label = "Steering response" },
	{ Key = "Graphics", Label = "Graphics" },
	{ Key = "CamShake", Label = "Camera shake" },
	{ Key = "MenuSounds", Label = "Menu sounds" },
	{ Key = "CitySounds", Label = "City sounds" },
	{ Key = "CarSounds", Label = "Car sounds" },
	{ Key = "Radio", Label = "Radio" },
	{ Key = "GpsChime", Label = "GPS chime" },
	{ Key = "MinimapZoom", Label = "Minimap zoom" },
	{ Key = "DriveHints", Label = "Driving key hints", Toggle = true },
}

-- Helper texts shown once, then remembered (Settings.Seen[key] = true).
SettingsSchema.SeenKeys = {
	"DealerRotate", -- "Drag to rotate" under the dealership car
	"GarageTune", -- "Paint and tune it in the Garage"
	"PassXp", -- how Driver Pass XP is earned
	"Streak", -- how the login streak works
	"Trial", -- what a rank trial is
	"Tutorial", -- the guided first steps were finished or skipped (Settings > Tutorial replays them)
}

SettingsSchema.DRIVE_HINT_SESSIONS = 2

function SettingsSchema.Defaults(): { [string]: any }
	local out: { [string]: any } = { Seen = {} }
	for key, f in SettingsSchema.Fields do
		out[key] = f.Default
	end
	return out
end

local function valid(f: any, v: any): boolean
	if f.Kind == "choice" then
		return type(v) == "string" and table.find(f.Options, v) ~= nil
	elseif f.Kind == "number" then
		return type(v) == "number" and v == v and v >= f.Min and v <= f.Max -- v == v rejects NaN
	elseif f.Kind == "bool" then
		return type(v) == "boolean"
	end
	return false
end

-- Returns a clean settings table. `raw` may be anything (it comes from the client);
-- `base` (the current saved settings) fills whatever raw leaves out or gets wrong.
function SettingsSchema.Sanitize(raw: any, base: any?): { [string]: any }
	local out = SettingsSchema.Defaults()
	local b = if type(base) == "table" then base else {}
	local r = if type(raw) == "table" then raw else {}
	for key, f in SettingsSchema.Fields do
		if valid(f, r[key]) then
			out[key] = r[key]
		elseif valid(f, b[key]) then
			out[key] = b[key]
		end
		if f.Kind == "number" then
			out[key] = math.floor(out[key] * 100 + 0.5) / 100
		end
	end
	-- Seen flags only ever go from false to true, and only for known keys.
	for _, key in SettingsSchema.SeenKeys do
		local was = type(b.Seen) == "table" and b.Seen[key] == true
		local now = type(r.Seen) == "table" and r.Seen[key] == true
		if was or now then
			out.Seen[key] = true
		end
	end
	return out
end

-- Are the driving key hints showing for this player? (sessions = profile.Sessions)
function SettingsSchema.DriveHintsOn(settings: any, sessions: number?): boolean
	local mode = type(settings) == "table" and settings.DriveHints or "Auto"
	if mode == "On" then
		return true
	elseif mode == "Off" then
		return false
	end
	return true -- "Auto": PC players always see the key strip (it dims after a few seconds)
end

return SettingsSchema
