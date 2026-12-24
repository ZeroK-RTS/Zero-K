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

local finishedPorts, views = VFS.Include("LuaUI/Configs/rmlui/finished_ports.lua")
views = views or {}

local CHECK_PERIOD = 1

local wantSwitch = true
local checkTime = 0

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

-- Turned on, but it could not start or was removed because of an error.
local function HasFailed(name)
	return widgetHandler.knownWidgets[name] and not IsActive(name) and (widgetHandler.orderList[name] or 0) > 0
end

local function TurnOff(name)
	widgetHandler:DisableWidget(name)
	widgetHandler.orderList[name] = 0
	widgetHandler:SaveOrderList()
end

local function TurnOn(name)
	local ok, err = pcall(widgetHandler.EnableWidget, widgetHandler, name)
	if not ok then
		Spring.Log(widget:GetInfo().name, LOG.ERROR, "Error while starting " .. name .. ": " .. tostring(err))
	end
	return IsActive(name)
end

-- A panel the player has turned off stays off.
local function Replace(oldName, newName)
	if not (widgetHandler.knownWidgets[newName] and (IsActive(oldName) or HasFailed(oldName))) then
		return
	end
	TurnOff(oldName)
	-- They share options and hotkeys, which went with the old one. If both were on, the new one adds them again.
	TurnOff(newName)
	if not TurnOn(newName) then
		Spring.Log(widget:GetInfo().name, LOG.ERROR, "Could not start " .. newName .. ", keeping " .. oldName)
		TurnOff(newName)
		TurnOn(oldName)
	end
end

local function RestoreFailedPorts()
	for chiliName, rmlName in pairs(finishedPorts) do
		if HasFailed(rmlName) then
			Spring.Log(widget:GetInfo().name, LOG.ERROR, rmlName .. " stopped, going back to " .. chiliName)
			TurnOff(rmlName)
			TurnOff(chiliName)
			TurnOn(chiliName)
		end
	end
	for i = 1, #views do
		if HasFailed(views[i]) then
			Spring.Log(widget:GetInfo().name, LOG.ERROR, views[i] .. " stopped")
			TurnOff(views[i])
		end
	end
end

function widget:Update(dt)
	checkTime = checkTime + dt
	if checkTime > CHECK_PERIOD then
		checkTime = 0
		RestoreFailedPorts()
	end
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
	for i = 1, #views do
		if not useRmlUi then
			TurnOff(views[i])
		elseif not IsActive(views[i]) then
			TurnOn(views[i])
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
