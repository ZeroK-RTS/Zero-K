--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function widget:GetInfo()
	return {
		name    = "RmlUi Switch",
		desc    = "Swaps Chili panels for their finished RmlUi versions and back.",
		author  = "moss-orbit",
		date    = "24 December 2026",
		license = "GNU GPL, v2 or later",
		layer   = 50, -- before HUD Presets
		enabled = true,
		handler = true,
	}
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local finishedPorts = VFS.Include("LuaUI/Configs/rmlui/finished_ports.lua")

local wantSwitch = true

options_path = "Settings/Interface/RmlUi"
options_order = {"useRmlUi"}
options = {
	useRmlUi = {
		name = "Use the RmlUi panels",
		type = "bool",
		value = false,
		desc = "Replaces the panels that have a finished RmlUi version. Settings, hotkeys and positions are shared.",
		noHotkey = true,
		OnChange = function()
			wantSwitch = true
		end,
	},
}

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local function IsActive(name)
	local known = widgetHandler.knownWidgets[name]
	return known and known.active
end

-- A panel the player has turned off stays off.
local function Replace(oldName, newName)
	if not (IsActive(oldName) and widgetHandler.knownWidgets[newName]) then
		return
	end
	widgetHandler:DisableWidget(oldName)
	widgetHandler:EnableWidget(newName)
	if not IsActive(newName) then
		Spring.Log(widget:GetInfo().name, LOG.ERROR, "Could not start " .. newName .. ", keeping " .. oldName)
		widgetHandler:EnableWidget(oldName)
	end
end

function widget:Update()
	if not wantSwitch then
		return
	end
	wantSwitch = false
	local useRmlUi = options.useRmlUi.value and RmlUi
	for chiliName, rmlName in pairs(finishedPorts) do
		if useRmlUi then
			Replace(chiliName, rmlName)
		else
			Replace(rmlName, chiliName)
		end
	end
end

function widget:Initialize()
	WG.GetActiveWidgetName = function(name)
		return (options.useRmlUi.value and RmlUi and finishedPorts[name]) or name
	end
end

function widget:Shutdown()
	WG.GetActiveWidgetName = nil
end
