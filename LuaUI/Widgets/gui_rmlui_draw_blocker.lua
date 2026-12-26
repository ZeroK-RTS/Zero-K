function widget:GetInfo()
	return {
		name     = "RmlUi Map Draw Blocker",
		desc     = "Blocks map drawings from spammers (RmlUi version of Map Draw Blocker).",
		author   = "SirMaverick, Sparkezel",
		date     = "2010",
		license  = "GNU GPL, v2 or later",
		layer    = 0,
		enabled  = false,
		replaces = "Map Draw Blocker",
	}
end

local RmlWindow = VFS.Include("LuaUI/Headers/rmlui/window.lua")

local GetPlayerList = Spring.GetPlayerList
local GetPlayerInfo = Spring.GetPlayerInfo

-- drawCmds[playerid] = {counters = {point = {}, line = {}, erase = {}}, blocked = false}
local drawCmds = {}
local drawTypes = { "point", "line", "erase" }
local counterNum = 10
local currentCounter = 1
local timeFrame = 1
local timerCmd = 0
local blocklimit = 5

local action_unblock = "mapdrawunblock"
local action_block = "mapdrawblock"
local action_gui = "mapdrawgui"
local action_list = "mapdrawlistblocked"

local window
local rows = {} -- [playerid] = true

local ROW_RML = [[
<div class="cell name-cell"><div class="name" id="ID-name"></div></div>
<div class="cell"><div class="rate" id="ID-point"></div></div>
<div class="cell"><div class="rate" id="ID-line"></div></div>
<div class="cell"><div class="rate" id="ID-erase"></div></div>
]]

-- helper functions
local function SetupDrawCounter(p)
	drawCmds[p] = {
		blocked = false,
		counters = {},
	}
	for _, s in ipairs(drawTypes) do
		drawCmds[p].counters[s] = {}
		for k = 1, counterNum do
			drawCmds[p].counters[s][k] = 0
		end
	end
end

-- New players draw before they are in GetPlayerList().
local function GetDrawCmds(p)
	if not drawCmds[p] then
		SetupDrawCounter(p)
	end
	return drawCmds[p]
end

local function ClearCurrentBuffer()
	for _, p in ipairs(GetPlayerList()) do
		for _, s in ipairs(drawTypes) do
			GetDrawCmds(p).counters[s][currentCounter] = 0
		end
	end
end

local function AddRow(p)
	local id = "player" .. p
	window:AddElement("rows", id, "row", (ROW_RML:gsub("ID", id)))
	rows[p] = true
end

local function UpdateName(p)
	local name, _, _, teamid = GetPlayerInfo(p, false)
	window:SetText("player" .. p .. "-name", name or "")
	window:SetStyle("player" .. p .. "-name", "color", RmlWindow.ToColor({Spring.GetTeamColor(teamid or 0)}))
end

local function SetRate(p, s, text)
	if not rows[p] then
		AddRow(p)
		UpdateName(p)
	end
	window:SetText("player" .. p .. "-" .. s, text)
end

local function UpdateRates()
	local showRates = window and window.visible
	for _, p in ipairs(GetPlayerList()) do
		local data = GetDrawCmds(p)
		for _, s in ipairs(drawTypes) do
			local sum = 0
			for i = 1, counterNum do
				sum = sum + data.counters[s][i]
			end
			sum = sum / counterNum / timeFrame
			if showRates then
				SetRate(p, s, string.format("%.2f", sum))
			end
			if sum > blocklimit and s ~= "erase" and not data.blocked then
				data.blocked = true
				Spring.Echo("Blocking map draw for " .. (GetPlayerInfo(p, false) or "") .. "(" .. p .. ")")
			end
		end
		if showRates then
			window:SetClass("player" .. p, "blocked", data.blocked)
		end
	end
end

local function ActionUnBlock(_, _, parms)
	local p = tonumber(parms[1])
	if not p then return end
	local name = GetPlayerInfo(p, false)
	if name then
		SetupDrawCounter(p) -- old marks would block the player again
		Spring.Echo("unblocking map draw for " .. name)
	end
end

local function ActionBlock(_, _, parms)
	local p = tonumber(parms[1])
	if not p then return end
	local name = GetPlayerInfo(p, false)
	if name then
		GetDrawCmds(p).blocked = true
		Spring.Echo("blocking map draw for " .. name)
	end
end

local function ActionGUI()
	if not window then
		return
	end
	if window.visible then
		window:Hide()
		return
	end
	local playerlist = GetPlayerList()
	for _, p in ipairs(playerlist) do
		for _, s in ipairs(drawTypes) do
			SetRate(p, s, "0")
		end
		UpdateName(p)
		window:SetClass("player" .. p, "blocked", GetDrawCmds(p).blocked)
	end
	window:SetPos(500, 300, 500, 100 + 50*(#playerlist))
	window:Show()
end

local function ActionList()
	for _, p in ipairs(GetPlayerList()) do
		if GetDrawCmds(p).blocked then
			local name = GetPlayerInfo(p, false)
			if name then
				Spring.Echo(name .. " (" .. p .. ")")
			end
		end
	end
end

-- callins

function widget:Initialize()
	-- Blocking works without the window.
	window = RmlWindow.New(widget, {
		name = "map_draw_activity",
		document = "LuaUI/Widgets/rmlui/draw_blocker.rml",
		x = 500,
		y = 300,
		width = 500,
		height = 150,
		minWidth = 500,
		minHeight = 150,
		draggable = true,
		resizable = true,
		dockable = false,
	})

	widgetHandler:AddAction(action_unblock, ActionUnBlock, nil, "t")
	widgetHandler:AddAction(action_block, ActionBlock, nil, "t")
	widgetHandler:AddAction(action_gui, ActionGUI, nil, "t")
	widgetHandler:AddAction(action_list, ActionList, nil, "t")
end

function widget:Shutdown()
	widgetHandler:RemoveAction(action_unblock)
	widgetHandler:RemoveAction(action_block)
	widgetHandler:RemoveAction(action_gui)
	widgetHandler:RemoveAction(action_list)
end

function widget:Update(dt)
	timerCmd = timerCmd + dt
	if timerCmd > timeFrame then
		timerCmd = 0
		-- flip buffer
		currentCounter = currentCounter%counterNum + 1
		ClearCurrentBuffer()
		UpdateRates()
	end
end

--[[
point x y z str
line x y z x y z
erase: x y z r
]]
function widget:MapDrawCmd(playerID, cmdType, a, b, c, d, e, f)
	local data = GetDrawCmds(playerID)
	local counter = data.counters[cmdType]
	if counter then
		counter[currentCounter] = counter[currentCounter] + 1
	end
	return data.blocked
end
