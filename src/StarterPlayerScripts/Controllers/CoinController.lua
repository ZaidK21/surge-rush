--!nonstrict
-- CoinController (ModuleScript) — StarterPlayerScripts/Controllers
-- Surge coins on this client: spins the ones near the camera and hides the ones this player has
-- already found (ProfileController's Coins). Finding one is the server's call (StuntService).

local Workspace = game:GetService("Workspace")
local RunService = game:GetService("RunService")
local CollectionService = game:GetService("CollectionService")

local ProfileController = require(script.Parent.ProfileController)

local CoinController = {}

local SPIN = 1.2 -- half-turns a second
local NEAR = 400 -- studs from the camera: farther coins are left still

function CoinController.Start()
	local coins: { [BasePart]: CFrame } = {}
	local found = {}
	local function refresh(profile)
		found = (profile and profile.Coins) or {}
		for c in coins do
			c.LocalTransparencyModifier = if found[c:GetAttribute("CoinId")] then 1 else 0
		end
	end
	local function add(c: Instance)
		if c:IsA("BasePart") then
			coins[c] = c.CFrame
			c.LocalTransparencyModifier = if found[c:GetAttribute("CoinId")] then 1 else 0
		end
	end
	for _, c in CollectionService:GetTagged("SR_Coin") do
		add(c)
	end
	CollectionService:GetInstanceAddedSignal("SR_Coin"):Connect(add) -- streamed in
	CollectionService:GetInstanceRemovedSignal("SR_Coin"):Connect(function(c)
		coins[c] = nil
	end)
	ProfileController.Changed:Connect(refresh)
	refresh(ProfileController.Profile)
	RunService.RenderStepped:Connect(function()
		local cam = Workspace.CurrentCamera.CFrame.Position
		local spin = CFrame.Angles(0, os.clock() * SPIN * math.pi, 0)
		for c, home in coins do
			if c.LocalTransparencyModifier < 1 and (home.Position - cam).Magnitude < NEAR then
				c.CFrame = CFrame.new(home.Position) * spin * (home - home.Position) -- local only: the server's coin never moves
			end
		end
	end)
end

return CoinController
