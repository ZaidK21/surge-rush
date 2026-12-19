--!nonstrict
-- SettingsController (ModuleScript) — StarterPlayerScripts/Controllers
-- The player's settings on this machine. Screens read SettingsController.Get(key) and listen
-- to SettingsController.Changed(key, value). A change applies at once and is sent to the
-- server a moment later (one send per burst of changes, e.g. while dragging a slider).
-- The saved copy arrives with the first profile; until then the defaults are used.
-- Only changed keys are sent: the server fills the rest from the saved copy, so an early edit
-- (e.g. the streak popup marking its helper text seen before the profile arrives) can never
-- overwrite saved settings with defaults.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Remotes = require(ReplicatedStorage.Shared.Remotes)
local Signal = require(ReplicatedStorage.Shared.Signal)
local SettingsSchema = require(ReplicatedStorage.Shared.SettingsSchema)

local SettingsController = {}
SettingsController.Changed = Signal.new() -- (key: string, value: any)
SettingsController.Loaded = false

local current = SettingsSchema.Defaults()
local sessions = 0
local dirty = {} -- keys edited here and not yet confirmed (an older snapshot must not undo them)
local sendToken = 0

local SEND_DELAY = 0.8

local function scheduleSend(key: string)
	dirty[key] = true
	sendToken += 1
	local token = sendToken
	task.delay(SEND_DELAY, function()
		if token ~= sendToken then
			return -- a newer change will send
		end
		local out = { Seen = current.Seen } -- seen flags only ever turn on, so sending all is safe
		for k in dirty do
			out[k] = current[k]
		end
		Remotes.Get("SaveSettings"):FireServer(out)
		-- keep the keys dirty a little longer: a snapshot built before the server stored this
		-- may still be on its way
		task.delay(1.5, function()
			if token == sendToken then
				table.clear(dirty)
			end
		end)
	end)
end

function SettingsController.Get(key: string): any
	return current[key]
end

function SettingsController.Set(key: string, value: any)
	local f = SettingsSchema.Fields[key]
	if not f or current[key] == value then
		return
	end
	local clean = SettingsSchema.Sanitize({ [key] = value }, current)
	if clean[key] == current[key] then
		return -- not a valid value
	end
	current[key] = clean[key]
	scheduleSend(key)
	SettingsController.Changed:Fire(key, current[key])
end

-- Helper texts that show the first time only.
function SettingsController.Seen(key: string): boolean
	return current.Seen[key] == true
end

function SettingsController.MarkSeen(key: string)
	if current.Seen[key] or not table.find(SettingsSchema.SeenKeys, key) then
		return
	end
	current.Seen[key] = true
	scheduleSend("Seen")
	SettingsController.Changed:Fire("Seen", key)
end

function SettingsController.DriveHintsOn(): boolean
	return SettingsSchema.DriveHintsOn(current, sessions)
end

-- 0..1 volume for menu sounds (UI/Sound reads it)
function SettingsController.MenuVolume(): number
	return current.MenuSounds or 0.7
end

-- 0..1 volume for the city's background sounds (AmbientController reads it)
function SettingsController.CityVolume(): number
	return current.CitySounds or 0.7
end

-- 0..1 volume for engine, tyre and crash sounds (CarSoundController reads it)
function SettingsController.CarVolume(): number
	return current.CarSounds or 0.8
end

-- 0..1 volume for the Car Radio (RadioController reads it)
function SettingsController.RadioVolume(): number
	return current.Radio or 0.6
end

-- Steering response multiplier for ArcadeChassis (0.7..1.3)
function SettingsController.SteerFactor(): number
	return 0.7 + 0.6 * (current.SteerResponse or 0.5)
end

-- The "Saver" graphics setting is on
function SettingsController.Saver(): boolean
	return current.Graphics == "Saver"
end

local function adopt(profile)
	if type(profile) ~= "table" then
		return
	end
	sessions = tonumber(profile.Sessions) or sessions
	if type(profile.Settings) ~= "table" then
		return
	end
	local fresh = SettingsSchema.Sanitize(profile.Settings, nil)
	local first = not SettingsController.Loaded
	SettingsController.Loaded = true
	for key in SettingsSchema.Fields do
		if not dirty[key] and fresh[key] ~= current[key] then
			current[key] = fresh[key]
			SettingsController.Changed:Fire(key, fresh[key])
		end
	end
	for k in fresh.Seen do
		current.Seen[k] = true
	end
	if first then
		SettingsController.Changed:Fire("Loaded", true)
	end
end

function SettingsController.Start()
	local ProfileController = require(script.Parent.ProfileController)
	ProfileController.Changed:Connect(adopt)
	if ProfileController.Profile then
		adopt(ProfileController.Profile)
	end
end

return SettingsController
