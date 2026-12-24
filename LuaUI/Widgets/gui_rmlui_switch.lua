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
local waitForStart = {}
local isPrepared = false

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

local function IsTurnedOn(name)
	return (widgetHandler.orderList[name] or 0) > 0
end

-- Stopped by an error. A widget that removed itself has nothing to do in this game.
local function HasFailed(name)
	local known = widgetHandler.knownWidgets[name]
	return not known or known.failed or (WG.RmlUiFailed and WG.RmlUiFailed[name])
end

local function SetOrder(name, order)
	widgetHandler.orderList[name] = order
	widgetHandler:SaveOrderList()
end

local function TurnOff(name)
	widgetHandler:DisableWidget(name)
	SetOrder(name, 0)
end

local function TurnOn(name)
	if WG.RmlUiFailed then
		WG.RmlUiFailed[name] = nil
	end
	local ok, result = pcall(widgetHandler.EnableWidget, widgetHandler, name)
	if not ok then
		Spring.Log(widget:GetInfo().name, LOG.ERROR, "Error while starting " .. name .. ": " .. tostring(result))
	end
	return ok and result and not HasFailed(name)
end

-- A widget which can't be stopped during a game is only swapped for the next one.
local function ReplaceAtStart(oldName, newName)
	waitForStart[oldName] = nil
	waitForStart[newName] = not IsActive(newName) or nil
	widgetHandler.orderAtNextStart[oldName] = 0
	widgetHandler.orderAtNextStart[newName] = 1
	widgetHandler:SaveOrderList()
end

local function ForgetSwapAtStart(oldName, newName)
	for _, name in ipairs({oldName, newName}) do
		waitForStart[name] = nil
		widgetHandler.orderAtNextStart[name] = nil
	end
end

-- Both versions of a window have the same saved position.
local function PrepareSwap()
	if not isPrepared and WG.Docking_PrepareSwap then
		WG.Docking_PrepareSwap()
	end
	isPrepared = true
end

local function Replace(oldName, newName)
	local known, oldKnown = widgetHandler.knownWidgets[newName], widgetHandler.knownWidgets[oldName]
	if not (known and IsTurnedOn(oldName)) then -- a panel the player has turned off stays off
		return
	end
	if not (IsActive(oldName) or HasFailed(oldName)) then -- it had nothing to do in this game
		ForgetSwapAtStart(oldName, newName)
		SetOrder(oldName, 0)
		SetOrder(newName, 1)
		return
	end
	local swapAtStart = known.swapAtStart or (oldKnown and oldKnown.swapAtStart)
	if swapAtStart and RmlUi and not HasFailed(oldName) then
		ReplaceAtStart(oldName, newName)
		return
	end
	ForgetSwapAtStart(oldName, newName)
	PrepareSwap()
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
		local shouldRun = (IsTurnedOn(rmlName) and not waitForStart[rmlName]) or waitForStart[chiliName]
		if shouldRun and HasFailed(rmlName) then
			Spring.Log(widget:GetInfo().name, LOG.ERROR, rmlName .. " stopped, going back to " .. chiliName)
			ForgetSwapAtStart(chiliName, rmlName)
			isPrepared = false
			PrepareSwap()
			TurnOff(rmlName)
			TurnOff(chiliName)
			TurnOn(chiliName)
		end
	end
	for i = 1, #views do
		if IsTurnedOn(views[i]) and HasFailed(views[i]) then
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
	isPrepared = false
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
		elseif widgetHandler.knownWidgets[views[i]] and not IsTurnedOn(views[i]) then
			TurnOn(views[i])
		end
	end
end

function widget:Initialize()
	WG.GetActiveWidgetName = function(name)
		local port = finishedPorts[name]
		if not port or IsActive(name) then
			return name
		end
		local usePort = options.useRmlUi.value and RmlUi and not HasFailed(port) and not waitForStart[port]
		return (IsActive(port) or usePort or waitForStart[name]) and port or name
	end
end

function widget:Shutdown()
	WG.GetActiveWidgetName = nil
end
