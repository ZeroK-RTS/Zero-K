--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function widget:GetInfo()
	return {
		name    = "RmlUi Switch",
		desc    = "Swaps Chili panels for their finished RmlUi versions and back.",
		author  = "moss-orbit-9f339e",
		date    = "24 December 2026",
		license = "GNU GPL, v2 or later",
		layer   = 50, -- before HUD Presets
		enabled = true,
		handler = true,
		alwaysStart = true,
	}
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local finishedPorts, views, _, swapAtStart = VFS.Include("LuaUI/Configs/rmlui/finished_ports.lua")

local CHECK_PERIOD = 1

local wantSwitch = true
local checkTime = 0
local waitForStart = {}
local stoppedOriginals = {}
local isPrepared = false

options_path = "Settings/Interface/RmlUi"
options_order = {"useRmlUi"}
options = {
	useRmlUi = {
		name = "Use the RmlUi panels",
		type = "bool",
		value = false,
		desc = "Replaces the panels that have a finished RmlUi version. Settings, hotkeys and positions are shared. "
			.. "Chinese and Japanese characters are missing in these panels.",
		noHotkey = true,
		OnChange = function()
			wantSwitch = true
		end,
	},
}
if not RmlUi then -- the engine can't show them
	options, options_order = nil, nil
end

local function WantsRmlUi()
	return options and options.useRmlUi.value
end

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
	local toPort = finishedPorts[oldName] == newName
	widgetHandler.orderAtNextStart[toPort and newName or oldName] = toPort and 1 or 0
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

local function Replace(chiliName, rmlName, toPort)
	local oldName, newName = toPort and chiliName or rmlName, toPort and rmlName or chiliName
	if not (widgetHandler.knownWidgets[chiliName] and widgetHandler.knownWidgets[rmlName]) then -- not in this kind of game
		return
	end
	if not IsTurnedOn(chiliName) or IsTurnedOn(rmlName) == toPort then -- a panel the player has turned off stays off
		return
	end
	local wasStopped = not toPort and stoppedOriginals[chiliName] -- its replacement had nothing to do, it may have
	if not (IsActive(oldName) or HasFailed(oldName) or wasStopped) then -- it had nothing to do in this game
		ForgetSwapAtStart(oldName, newName)
		SetOrder(rmlName, toPort and 1 or 0)
		return
	end
	if swapAtStart[rmlName] and RmlUi and not HasFailed(oldName) then
		ReplaceAtStart(oldName, newName)
		return
	end
	ForgetSwapAtStart(oldName, newName)
	PrepareSwap()
	stoppedOriginals[chiliName] = toPort and IsActive(chiliName) or nil
	local order = widgetHandler.orderList[chiliName]
	TurnOff(oldName)
	-- They share options and hotkeys, which went with the old one. If both were on, the new one adds them again.
	TurnOff(newName)
	if not TurnOn(newName) then
		Spring.Log(widget:GetInfo().name, LOG.ERROR, "Could not start " .. newName .. ", keeping " .. oldName)
		TurnOff(newName)
		TurnOn(oldName)
	end
	if not IsActive(chiliName) then
		SetOrder(chiliName, order)
	end
	Spring.ForceLayoutUpdate() -- the new one gets a CommandsChanged for the units already selected
end

-- In the order in which the game started them, because a later window is above an earlier one.
-- The widget handler counts them from the last to the first.
local originalsInOrder
local function GetOriginalsInOrder()
	if originalsInOrder then -- the numbers shift with every swap
		return originalsInOrder
	end
	local order = {}
	originalsInOrder = {}
	for chiliName in pairs(finishedPorts) do
		originalsInOrder[#originalsInOrder + 1] = chiliName
		order[chiliName] = widgetHandler.orderList[chiliName] or 0
	end
	table.sort(originalsInOrder, function(a, b)
		if order[a] ~= order[b] then
			return order[a] > order[b]
		end
		return a < b
	end)
	return originalsInOrder
end

local function RestoreFailedPorts()
	for chiliName, rmlName in pairs(finishedPorts) do
		local shouldRun = (IsTurnedOn(rmlName) and not waitForStart[rmlName]) or waitForStart[chiliName]
		if shouldRun and HasFailed(rmlName) then
			Spring.Log(widget:GetInfo().name, LOG.ERROR, rmlName .. " stopped, going back to " .. chiliName)
			ForgetSwapAtStart(chiliName, rmlName)
			widgetHandler:ChangeWidgets(function()
				isPrepared = false
				PrepareSwap()
				TurnOff(rmlName)
				if widgetHandler.knownWidgets[chiliName] then
					TurnOff(chiliName)
					TurnOn(chiliName)
				end
			end)
		end
	end
	for i = 1, #views do
		if IsTurnedOn(views[i]) and HasFailed(views[i]) then
			Spring.Log(widget:GetInfo().name, LOG.ERROR, views[i] .. " stopped")
			TurnOff(views[i])
		end
	end
end

local function ReplaceAll()
	local useRmlUi = WantsRmlUi() or false
	isPrepared = false
	if useRmlUi then
		PrepareSwap()
		for i = 1, #views do -- first, because the menu bar is behind the other panels
			if widgetHandler.knownWidgets[views[i]] and not IsTurnedOn(views[i]) then
				TurnOn(views[i])
			end
		end
	end
	for _, chiliName in ipairs(GetOriginalsInOrder()) do
		Replace(chiliName, finishedPorts[chiliName], useRmlUi)
	end
	if not useRmlUi then
		for i = 1, #views do
			if IsTurnedOn(views[i]) then
				TurnOff(views[i])
			end
		end
	end
end

function widget:Update(dt)
	checkTime = checkTime + dt
	if checkTime > CHECK_PERIOD then
		checkTime = 0
		RestoreFailedPorts()
	end
	if wantSwitch then
		wantSwitch = false
		widgetHandler:ChangeWidgets(ReplaceAll)
	end
end

function widget:GameStart()
	stoppedOriginals["Chili Custom Modoptions Info"] = nil -- it is only shown before the start
end

function widget:Initialize()
	WG.GetActiveWidgetName = function(name)
		local port = finishedPorts[name]
		if not port or IsActive(name) or not widgetHandler.knownWidgets[name] then
			return name
		end
		local usePort = WantsRmlUi() and not HasFailed(port) and not waitForStart[port]
		return (IsActive(port) or usePort or waitForStart[name]) and port or name
	end
end

function widget:Shutdown()
	WG.GetActiveWidgetName = nil
end
