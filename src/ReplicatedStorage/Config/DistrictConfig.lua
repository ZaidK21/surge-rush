--!strict
-- DistrictConfig (ModuleScript) — ReplicatedStorage/Config/DistrictConfig
-- Soft gate: every district is drivable from day one (free exploration, like an
-- open-world racer), but dispatch only sends orders to/from districts the player's
-- rank has unlocked. Each rank-up from 2–10 opens something new.

export type District = {
	Id: string,
	DisplayName: string,
	UnlockRank: number,
	PassengerBias: { [string]: number }?, -- multiplies PassengerConfig.Weight inside this district
	CriminalChanceMultiplier: number?,
	ComingSoon: boolean?, -- not on the map yet: no orders, no surge events (drop the flag once it is built)
	Description: string,
}

local DistrictConfig = {}

DistrictConfig.Districts = {
	{ Id = "surge_hub",   DisplayName = "Surge Hub",       UnlockRank = 1, Description = "Driver base: garage, quest board, spawn." },
	{ Id = "downtown",    DisplayName = "Downtown",        UnlockRank = 1, Description = "Glass towers, skytrain, mall plaza, the bank." },
	{ Id = "old_town",    DisplayName = "Old Town",        UnlockRank = 1, Description = "Brick rowhouses, main-street shops, the canal." },
	{ Id = "expressway",  DisplayName = "Expressway Ring", UnlockRank = 1, Description = "Elevated highway linking every district." },
	{ Id = "neon_market", DisplayName = "Neon Market",     UnlockRank = 2, PassengerBias = { mystery_tipper = 2 }, Description = "Dense signage, tight streets, busy nights." },
	{ Id = "airport",     DisplayName = "Airport",         UnlockRank = 3, PassengerBias = { airport_rush = 4 }, Description = "Terminal loop. Airport Rush orders." },
	{ Id = "garden",      DisplayName = "Garden District", UnlockRank = 4, ComingSoon = true, Description = "Park, lake, red bridges, cherry trees." },
	{ Id = "coast",       DisplayName = "Coast",           UnlockRank = 5, PassengerBias = { vip = 1.5 }, Description = "Beach resorts, palm promenade, pier." },
	{ Id = "highlands",   DisplayName = "Highlands",       UnlockRank = 6, ComingSoon = true, Description = "Rolling hills, long fast mountain roads." },
	{ Id = "harbor",      DisplayName = "Harbor Docks",    UnlockRank = 7, ComingSoon = true, CriminalChanceMultiplier = 2.0, Description = "Shipping yards. Getaway hotspot." },
	{ Id = "skyline",     DisplayName = "Skyline Heights", UnlockRank = 8, ComingSoon = true, PassengerBias = { vip = 3 }, Description = "Penthouses and hotels. Big tippers." },
	{ Id = "summit",      DisplayName = "Summit Pass",     UnlockRank = 9, ComingSoon = true, Description = "Mountain-top expressway. Longest, best-paid runs." },
} :: { District }

-- Surge events (LiveOpsConfig.Surge) are open to every rank: the shared race to a
-- surging district is the game's heartbeat. Rank 10 gives Ascendant Levels instead.
DistrictConfig.SurgeEventsUnlockRank = 1

local byId: { [string]: District } = {}
for _, d in DistrictConfig.Districts do
	assert(byId[d.Id] == nil, "Duplicate district id " .. d.Id)
	byId[d.Id] = d
end

function DistrictConfig.Get(id: string): District?
	return byId[id]
end

function DistrictConfig.Unlocked(rank: number): { District }
	local out = {}
	for _, d in DistrictConfig.Districts do
		if d.UnlockRank <= rank and not d.ComingSoon then
			table.insert(out, d)
		end
	end
	return out
end

return DistrictConfig
