--------------------------------------------------------------------------------
-- RmlUi Map Draw Blocker
--
-- RmlUi port of map_draw_blocker.lua. Tracks per-player map draw rates in a
-- ring buffer and returns "blocked" from MapDrawCmd for spammers. The debug
-- GUI (mapdrawgui action) shows live per-player draw rates.
--------------------------------------------------------------------------------

function widget:GetInfo()
	return {
		name    = "RmlUi Map Draw Blocker",
		desc    = "Blocks map drawings from spammers (RmlUi port)",
		author  = "SirMaverick",
		date    = "2010",
		license = "GNU GPL, v2 or later",
		layer   = 0,
		enabled = false,
	}
end

local GetPlayerList = Spring.GetPlayerList
local GetPlayerInfo = Spring.GetPlayerInfo

-- see rts/System/BaseNetProtocol.h for message ids
local traffic = {
	NETMSG_MAPDRAW = {
		id = 31,
		playerdata = {},
	},
}

-- drawCmds[playerid] = {counters = {point = {}, line = {}, erase = {}}, labels = {...}, blocked = false}
local drawCmds = {}
local drawTypes = { "point", "line", "erase" }
local validTypes = {}
local counterNum = 10
local currentCounter = 1
local timeFrame = 1
local timerCmd = 0
local timer = 0
local blocklimit = 5

local action_unblock = "mapdrawunblock"
local action_block = "mapdrawblock"
local action_gui = "mapdrawgui"
local action_list = "mapdrawlistblocked"

local MODEL_NAME = "zk_draw_blocker"

local rmlContext, document, dm
local guiShown = false

local model = {
	visible = false,
	rows = {},
}

--------------------------------------------------------------------------------
-- Counters
--------------------------------------------------------------------------------

local function SetupDrawCounter(p)
	drawCmds[p] = {}
	drawCmds[p].blocked = false
	drawCmds[p].counters = {}
	for j, s in ipairs(drawTypes) do
		drawCmds[p].counters[s] = {}
		for k = 1, counterNum do
			drawCmds[p].counters[s][k] = 0
		end
	end
end

local function SetupDrawCounters()
	for j, s in ipairs(drawTypes) do
		validTypes[s] = true
	end
	local playerlist = GetPlayerList()
	for i, p in ipairs(playerlist) do
		SetupDrawCounter(p)
	end
end

local function ClearCurrentBuffer()
	local playerlist = GetPlayerList()
	for i, p in ipairs(playerlist) do
		if not drawCmds[p] then SetupDrawCounter(p) end
		for j, s in ipairs(drawTypes) do
			drawCmds[p].counters[s][currentCounter] = 0
		end
	end
end

local function RefreshModel()
	local t = dm:__GetTable()
	local rows = {}
	local playerlist = GetPlayerList()
	for i, p in ipairs(playerlist) do
		local data = drawCmds[p]
		if data then
			local rates = {}
			for j, s in ipairs(drawTypes) do
				local sum = 0
				for k = 1, counterNum do
					sum = sum + data.counters[s][k]
				end
				rates[s] = string.format("%.2f", sum / counterNum / timeFrame)
			end
			rows[#rows + 1] = {
				name = (GetPlayerInfo(p, false) or ("Player " .. p)),
				player_id = p,
				point = rates.point,
				line = rates.line,
				erase = rates.erase,
				blocked = data.blocked or false,
			}
		end
	end
	t.rows = rows
	dm:__SetDirty("rows")
end

local function UpdateLabels()
	local playerlist = GetPlayerList()
	for i, p in ipairs(playerlist) do
		local data = drawCmds[p]
		if data then
			for j, s in ipairs(drawTypes) do
				local sum = 0
				for k = 1, counterNum do
					sum = sum + data.counters[s][k]
				end
				sum = sum / counterNum / timeFrame
				if sum > blocklimit and s ~= "erase" and not data.blocked then
					data.blocked = true
					local name = GetPlayerInfo(p, false)
					Spring.Echo("Blocking map draw for " .. (name or p) .. "(" .. p .. ")")
				end
			end
		end
	end
	if guiShown then
		RefreshModel()
	end
end

--------------------------------------------------------------------------------
-- Actions
--------------------------------------------------------------------------------

local function ActionUnBlock(_, _, parms)
	local p = tonumber(parms and parms[1])
	if not p then return end
	if drawCmds[p] then
		drawCmds[p].blocked = false
		Spring.Echo("unblocking map draw for " .. (GetPlayerInfo(p, false) or p))
	end
end

local function ActionBlock(_, _, parms)
	local p = tonumber(parms and parms[1])
	if not p then return end
	if drawCmds[p] then
		drawCmds[p].blocked = true
		Spring.Echo("blocking map draw for " .. (GetPlayerInfo(p, false) or p))
	end
end

local function ActionGUI()
	guiShown = not guiShown
	model.visible = guiShown
	if dm then dm:__SetDirty("visible") end
	if guiShown then
		RefreshModel()
		if document then document:Show() end
	elseif document then
		document:Hide()
	end
end

local function ActionList()
	local playerlist = GetPlayerList()
	for i, p in ipairs(playerlist) do
		if drawCmds[p] and drawCmds[p].blocked then
			local name = GetPlayerInfo(p, false)
			Spring.Echo((name or p) .. " (" .. p .. ")")
		end
	end
end

--------------------------------------------------------------------------------
-- Callins
--------------------------------------------------------------------------------

function widget:Initialize()
	if not RmlUi then
		widgetHandler:RemoveWidget(self)
		return
	end
	rmlContext = RmlUi.GetContext("shared")
	dm = rmlContext:OpenDataModel(MODEL_NAME, model)
	if not dm then
		widgetHandler:RemoveWidget(self)
		return
	end
	document = rmlContext:LoadDocument("LuaUI/Widgets/rmlui/draw_blocker.rml", self)
	if document then
		document:Hide()
	end

	SetupDrawCounters()

	widgetHandler:AddAction(action_unblock, ActionUnBlock, nil, "t")
	widgetHandler:AddAction(action_block, ActionBlock, nil, "t")
	widgetHandler:AddAction(action_gui, ActionGUI, nil, "t")
	widgetHandler:AddAction(action_list, ActionList, nil, "t")
end

function widget:Shutdown()
	if rmlContext and dm then
		rmlContext:RemoveDataModel(MODEL_NAME)
		dm = nil
	end
	if document then
		document:Close()
		document = nil
	end
	widgetHandler:RemoveAction(action_unblock)
	widgetHandler:RemoveAction(action_block)
	widgetHandler:RemoveAction(action_gui)
	widgetHandler:RemoveAction(action_list)
end

function widget:Update(dt)
	timer = timer + dt
	if timer > 1 then
		timer = 0
		-- traffic window updates dropped (window0 was disabled in the original)
	end

	timerCmd = timerCmd + dt
	if timerCmd > timeFrame then
		timerCmd = 0
		currentCounter = currentCounter % counterNum + 1
		ClearCurrentBuffer()
		UpdateLabels()
	end
end

function widget:MapDrawCmd(playerID, cmdType, a, b, c, d, e, f)
	local data = drawCmds[playerID]
	if data and validTypes[cmdType] then
		local val = data.counters[cmdType][currentCounter]
		data.counters[cmdType][currentCounter] = val + 1
	end
	return data and data.blocked
end
