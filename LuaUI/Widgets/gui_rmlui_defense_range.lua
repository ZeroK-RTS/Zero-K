function widget:GetInfo()
	return {
		name      = "RmlUi Defense Range",
		desc      = "Window for the options of Defense Range Zero-K, which stays on and draws the ranges.",
		author    = "very_bad_soldier / versus666, moss-orbit-9f339e",
		date      = "24 December 2026",
		license   = "GNU GPL v2",
		layer     = 1, -- after Defense Range Zero-K
		enabled   = false,
		handler   = true,
	}
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local RmlWindow = VFS.Include("LuaUI/Headers/rmlui/window.lua")

local ORIGINAL = "Defense Range Zero-K"
local WINDOW_NAME = "DefenseRangesWindow"
local BUTTON_IMAGE = "LuaUI/Images/defense_ranges/defense_colors.png"
local KEYS = {
	"allyground", "enemyground", "specground",
	"allyair", "enemyair", "specair",
	"allynuke", "enemynuke", "specnuke",
	"enemyshield",
	"enemyradar",
}

local window
local checked = {}
local original
local wasActive = false
local button, originalOnClick

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local function UpdateCheckboxes()
	for _, key in ipairs(KEYS) do
		local value = original.options[key].value
		if checked[key] ~= value then
			checked[key] = value
			local box = window:GetElement(key .. "-box")
			if value then
				box:SetAttribute("checked", "")
			else
				box:RemoveAttribute("checked")
			end
		end
	end
end

-- Not WG.SetWidgetOption: the menu does not know enemyradar.
local function Toggle(key)
	local option = original.options[key]
	local value = not option.value
	local menuCheckbox = option.epic_reference
	if menuCheckbox then
		menuCheckbox.checked = value
		menuCheckbox.state.checked = value
		menuCheckbox:Invalidate()
	end
	option.value = value
	option.OnChange({key = key, checked = value, value = value})
end

local onButtonClick = {
	function()
		window:SetVisibility(not window.visible)
	end
}

-- The original has started: its button opens this window instead of its own.
local function Attach()
	local originalWindow = WG.Chili.Screen0:GetChildByName(WINDOW_NAME)
	if originalWindow then
		originalWindow:Hide()
	end
	for _, key in ipairs(KEYS) do
		window:SetTooltip(key, original.options[key].name)
	end
	for _, command in ipairs(WG.GlobalCommandBarCommands or {}) do
		if command.image == BUTTON_IMAGE then
			button = command
			originalOnClick = button.OnClick
			button.OnClick = onButtonClick
		end
	end
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function widget:Update()
	local known = widgetHandler.knownWidgets[ORIGINAL]
	local isActive = (known and known.active) or false
	if isActive ~= wasActive then
		wasActive = isActive
		original = widgetHandler:FindWidget(ORIGINAL)
		if original then
			Attach()
		else
			window:Hide()
		end
	end
	if window.visible then
		UpdateCheckboxes()
	end
end

function widget:Initialize()
	window = RmlWindow.New(widget, {
		name      = WINDOW_NAME,
		document  = "LuaUI/Widgets/rmlui/defense_range.rml",
		x         =  50,
		y         = 150,
		width     = 130,
		height    = 168,
		dockable  = true,
		dockableSavePositionOnly = true,
		draggable = true,
	})
	if not window then
		widgetHandler:RemoveWidget(widget)
		return
	end
	for _, key in ipairs(KEYS) do
		window:OnClick(key, function()
			Toggle(key)
		end)
	end
end

function widget:Shutdown()
	if button and button.OnClick == onButtonClick then
		button.OnClick = originalOnClick
	end
end
