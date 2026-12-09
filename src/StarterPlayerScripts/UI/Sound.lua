--!nonstrict
-- Sound (ModuleScript) — StarterPlayerScripts/UI/Sound
-- Plays the short UI sounds from Config/UISoundConfig: Sound.play("Tap").
-- Menu sounds follow the "Menu sounds" slider; the GPS chime follows the "GPS chime" toggle.
-- One Sound instance per name, reused, so a fast clicker never piles up instances.

local SoundService = game:GetService("SoundService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UISoundConfig = require(ReplicatedStorage.Config.UISoundConfig)

local Sound = {}

local folder: Folder? = nil
local cache: { [string]: Sound } = {}
local lastPlayed: { [string]: number } = {}

local function settings()
	local ok, sc = pcall(function()
		return require(script.Parent.Parent.Controllers.SettingsController)
	end)
	return if ok then sc else nil
end

local function get(name: string): Sound?
	local def = UISoundConfig[name]
	if not def then
		return nil
	end
	local s = cache[name]
	if s and s.Parent then
		return s
	end
	if not folder or not folder.Parent then
		folder = Instance.new("Folder")
		folder.Name = "SR_UISounds"
		folder.Parent = SoundService
	end
	s = Instance.new("Sound")
	s.Name = name
	s.SoundId = def.Id
	s.PlaybackSpeed = def.Speed or 1
	s.Parent = folder
	cache[name] = s
	return s
end

function Sound.play(name: string)
	local def = UISoundConfig[name]
	local s = get(name)
	if not def or not s then
		return
	end
	local now = os.clock()
	if lastPlayed[name] and now - lastPlayed[name] < 0.05 then
		return -- the same sound twice in one frame (e.g. hover + click) sounds like a glitch
	end
	lastPlayed[name] = now
	local sc = settings()
	local scale = 1
	if name == "Chime" then
		scale = if sc and sc.Get("GpsChime") == false then 0 else 1
	else
		scale = if sc then sc.MenuVolume() else 0.7
	end
	if scale <= 0 then
		return
	end
	s.Volume = def.Volume * scale
	s.TimePosition = 0
	s:Play()
end

return Sound
