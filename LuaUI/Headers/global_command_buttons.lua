-- The buttons that widgets add to the global command bar. They are kept in WG and outlive
-- the bar, so a bar that starts later, Chili or RmlUi, shows them as their owners left them.
-- The fields tooltip and OnClick may be changed at any time; the bar reads them every frame.

local GlobalCommandButton = {}
GlobalCommandButton.__index = GlobalCommandButton

function GlobalCommandButton:SetVisibility(visible)
	self.visible = (visible and true) or false
end

function GlobalCommandButton:Show()
	self:SetVisibility(true)
end

function GlobalCommandButton:Hide()
	self:SetVisibility(false)
end

function GlobalCommandButton:Invalidate()
end

function GlobalCommandButton:Click()
	for _, listener in ipairs(self.OnClick) do
		if listener(self) then
			return
		end
	end
end

local function GetButtons()
	WG.GlobalCommandBarCommands = WG.GlobalCommandBarCommands or {}
	return WG.GlobalCommandBarCommands
end

-- A widget that starts again gets its old button back, known by the image.
local function AddButton(image, tooltip, onClick)
	local buttons = GetButtons()
	local button
	for i = 1, #buttons do
		if buttons[i].image == image then
			button = buttons[i]
		end
	end
	if not button then
		button = setmetatable({image = image}, GlobalCommandButton)
		buttons[#buttons + 1] = button
	end
	button.tooltip = tooltip or ""
	button.OnClick = {onClick and function() onClick() end}
	button:Show()
	return button
end

return {
	GetButtons = GetButtons,
	AddButton = AddButton,
}
