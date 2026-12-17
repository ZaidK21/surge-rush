--!nonstrict
-- Credits screen: the CC BY models the game uses, one line each (title, author, licence, what we
-- changed). Opened from Settings → Credits. The lines come from Config/CreditsConfig, which
-- tools/make_credits.py generates together with CREDITS.md.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local GuiService = game:GetService("GuiService")
local CreditsConfig = require(ReplicatedStorage.Config.CreditsConfig)
local Theme = require(script.Parent.Parent.Theme)
local Kit = require(script.Parent.Parent.Kit)

return function(host: GuiObject, compact: boolean, onClose: (() -> ())?)
	local card, close = Kit.modal(host, if compact then 520 else 760, onClose)
	Kit.padding(20, 26, 18, 26).Parent = card
	Kit.list(card, 10)
	Kit.label("CREDITS", 30, { Parent = card, LayoutOrder = 0, FontFace = Theme.Display, Size = UDim2.new(1, 0, 0, 40), TextWrapped = false })
	Kit.label("3D models used under Creative Commons Attribution licences.", 15, { Parent = card, LayoutOrder = 1, FontFace = Theme.Medium,
		TextColor3 = Theme.Sub, Size = UDim2.new(1, 0, 0, 20), TextWrapped = false })

	local list = Kit.scroll({ Parent = card, LayoutOrder = 2, Size = UDim2.new(1, 0, 0, if compact then 220 else 420), ScrollBarThickness = 3,
		AutomaticCanvasSize = Enum.AutomaticSize.Y, Selectable = true })
	Kit.list(list, 6)
	local order = 0
	local function add(text: string, size: number, color: Color3, font)
		order += 1
		Kit.label(text, size, { Parent = list, LayoutOrder = order, FontFace = font, TextColor3 = color, Size = UDim2.new(1, -10, 0, 0),
			AutomaticSize = Enum.AutomaticSize.Y, TextWrapped = true })
	end
	for _, group in { { "Cars", CreditsConfig.Cars }, { "City", CreditsConfig.City } } do
		if #group[2] > 0 then
			add(string.upper(group[1]), 15, Theme.Mute, Theme.SemiBold)
			for _, line in group[2] do
				add(line, 14, Theme.OffWhite, Theme.Medium)
			end
		end
	end

	local done = Kit.button("Close", false, { Parent = card, LayoutOrder = 3 })
	Kit.click(done, close, "Tab")
	if Kit.Mode == "Gamepad" then
		GuiService.SelectedObject = done
	end
	return close
end
