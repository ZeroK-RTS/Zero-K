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
		local ok, result = pcall(listener, self)
		if not ok then
			-- The widget that added it is gone. It shows the button again when it starts.
			Spring.Log("Global Command Bar", LOG.ERROR, "Removed button of " .. tostring(self.owner) .. ": " .. tostring(result))
			self:Hide()
			return
		end
		if result then
			return
		end
	end
end

local function GetButtons()
	WG.GlobalCommandBarCommands = WG.GlobalCommandBarCommands or {}
	return WG.GlobalCommandBarCommands
end

-- The running widget that made a function, and its name. The two versions of a panel have the same name here.
local function GetOwner(func)
	local env = func and getfenv(func)
	local info = env and env.whInfo
	return env, info and (info.replaces or info.name)
end

-- A widget that starts again gets its old button back, known by the image.
local function AddButton(image, tooltip, onClick)
	local buttons = GetButtons()
	local env, owner = GetOwner(onClick)
	local imageKey = image and image:lower()
	local button
	for i = 1, #buttons do
		local old = buttons[i]
		if old.owner == owner and old.imageKey == imageKey and old.env ~= env then
			button = old
			break
		end
	end
	if not button then
		button = setmetatable({owner = owner, image = image, imageKey = imageKey}, GlobalCommandButton)
		buttons[#buttons + 1] = button
	end
	button.env = env
	button.tooltip = tooltip or ""
	button.OnClick = {onClick and function() onClick() end}
	button:Show()
	return button
end

return {
	GetButtons = GetButtons,
	AddButton = AddButton,
}
