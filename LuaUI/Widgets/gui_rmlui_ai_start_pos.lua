function widget:GetInfo()
	return {
		name      = "RmlUi AI Set Start",
		desc      = "UI for setting AI start position. (RmlUi port of Chili AI Set Start)",
		author    = "GoogleFrog",
		date      = "1 July 2017",
		license   = "GNU GPL, v2 or later",
		layer     = 0,
		handler   = true,
		enabled   = false,
	}
end

VFS.Include("LuaRules/Configs/customcmds.h.lua")

-------------------------------------------------------------------------------------
-------------------------------------------------------------------------------------

local BUTTON_HEIGHT = 48

local setAiPosCommand = {
	id      = CMD_SET_AI_START,
	type    = CMDTYPE.ICON_MAP,
	tooltip = 'Set AI start position.',
	cursor  = 'Attack',
	action  = 'setaistart',
	params  = {},
	texture = 'LuaUI/Images/commands/Bold/attack.png',
	pos = {124},
}

-------------------------------------------------------------------------------------
-------------------------------------------------------------------------------------
-- Variables

local MODEL_NAME = "zk_ai_start"

local rmlContext, document, dm
local activePlacementTeamID

-------------------------------------------------------------------------------------
-------------------------------------------------------------------------------------

local function SelectAiPlacement(teamID)
	activePlacementTeamID = teamID
	local index = Spring.GetCmdDescIndex(CMD_SET_AI_START)
	Spring.SetActiveCommand(index, 1)
end

-------------------------------------------------------------------------------------
-------------------------------------------------------------------------------------
-- Command Handling

function widget:CommandNotify(cmdID, cmdParams, cmdOptions)
	if cmdID == CMD_SET_AI_START and activePlacementTeamID then
		local x, y, z = cmdParams[1], cmdParams[2], cmdParams[3]
		Spring.SendLuaRulesMsg('ai_start_pos:' .. activePlacementTeamID.. ':' .. x .. ':' .. z)
		return true
	end
end

function widget:CommandsChanged()
	local customCommands = widgetHandler.customCommands
	table.insert(customCommands, setAiPosCommand)
end

-------------------------------------------------------------------------------------
-------------------------------------------------------------------------------------
-- Initialization and removal

function widget:Shutdown()
	if document then
		document:Close()
		document = nil
	end
	if rmlContext and dm then
		rmlContext:RemoveDataModel(MODEL_NAME)
		dm = nil
	end
end

function widget:GameFrame()
	self:Shutdown()
	widgetHandler:RemoveWidget(widget)
end

local function SpawnDisabled()
	local setSpawns = Spring.GetModOptions().setaispawns
	return (not setSpawns) or (setSpawns == 0) or (setSpawns == "0")
end

function widget:Initialize()
	if not RmlUi or SpawnDisabled() or (Spring.GetGameFrame() > 0) then
		widgetHandler:RemoveWidget(widget)
		return
	end

	local aiTeams = {}
	local teamList = Spring.GetTeamList()
	for i = 1, #teamList do
		local teamID = teamList[i]
		local _,_,_,isAI,_,allyTeamID = Spring.GetTeamInfo(teamID, false)
		if isAI then
			local skirmishAIID, name, hostingPlayerID, shortName, version, options = Spring.GetAIInfo(teamID)
			local playerName = Spring.GetPlayerInfo(hostingPlayerID, false)
			local r, g, b = Spring.GetTeamColor(teamID)
			aiTeams[#aiTeams + 1] = {
				teamID = teamID,
				allyTeamID = allyTeamID,
				name = name or "unknown",
				playerName = playerName or "unknown",
				color = string.format("rgba(%i, %i, %i, 255)", math.floor(r*255), math.floor(g*255), math.floor(b*255)),
			}
		end
	end

	if #aiTeams == 0 then
		widgetHandler:RemoveWidget(widget)
		return
	end

	rmlContext = RmlUi.GetContext("shared")
	dm = rmlContext:OpenDataModel(MODEL_NAME, {
		teams = aiTeams,
		select = function(ev, teamID)
			SelectAiPlacement(teamID)
		end,
	})
	if not dm then
		Spring.Log(widget:GetInfo().name, LOG.ERROR, "failed to open data model")
		widgetHandler:RemoveWidget(widget)
		return
	end
	document = rmlContext:LoadDocument("LuaUI/Widgets/rmlui/ai_start_pos.rml", widget)
	if not document then
		Spring.Log(widget:GetInfo().name, LOG.ERROR, "failed to load document")
		widgetHandler:RemoveWidget(widget)
		return
	end
	document:Show()
end
