function widget:GetInfo()
	return {
		name      = "RmlUi AI Set Start",
		desc      = "UI for setting AI start position (RmlUi version of Chili AI Set Start).",
		author    = "GoogleFrog, Sparkezel",
		date      = "1 July 2017",
		license   = "GNU GPL, v2 or later",
		layer     = 0,
		handler   = true,
		enabled   = false,
		replaces  = "Chili AI Set Start",
	}
end

VFS.Include("LuaRules/Configs/customcmds.h.lua")

local RmlWindow = VFS.Include("LuaUI/Headers/rmlui/window.lua")

-------------------------------------------------------------------------------------
-------------------------------------------------------------------------------------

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

local activePlacementTeamID
local aiPositionWindow

-------------------------------------------------------------------------------------
-------------------------------------------------------------------------------------

local function SelectAiPlacement(teamID)
	activePlacementTeamID = teamID
	local index = Spring.GetCmdDescIndex(CMD_SET_AI_START)
	Spring.SetActiveCommand(index, 1)
end

local function AddAiButton(window, teamData)
	local tooltip = "Set start position for AI " .. teamData.teamID ..
		".\nName: " .. teamData.name ..
		"\nOwner: " .. teamData.playerName ..
		"\nAlly: " .. teamData.allyTeamID
	
	local id = "team" .. teamData.teamID
	local r, g, b = Spring.GetTeamColor(teamData.teamID)
	
	window:AddElement("teams", id, "zk-button zk-outline")
	window:SetText(id, teamData.name .. "\nAI: " .. teamData.teamID .. ", Ally: " .. teamData.allyTeamID)
	window:SetStyle(id, "color", RmlWindow.ToColor({r, g, b}))
	window:SetTooltip(id, tooltip)
	window:OnClick(id, function()
		SelectAiPlacement(teamData.teamID)
	end)
end

local function InitializeControls(aiTeams)
	local window = RmlWindow.New(widget, {
		name = "AiStartPosWindow",
		document = "LuaUI/Widgets/rmlui/ai_start_pos.rml",
		x = 50,
		y = 150,
		width = 250,
		height = 250,
		minWidth = 250,
		minHeight = 150,
		dockable = true,
		dockableSavePositionOnly = true,
		draggable = true,
		resizable = true,
		tweakDraggable = true,
		tweakResizable = true,
	})
	if not window then
		return
	end
	
	for i = 1, #aiTeams do
		AddAiButton(window, aiTeams[i])
	end
	window:Show()
	return window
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

function widget:GameFrame()
	widgetHandler:RemoveWidget(widget)
end

local function SpawnDisabled()
	local setSpawns = Spring.GetModOptions().setaispawns
	return (not setSpawns) or (setSpawns == 0) or (setSpawns == "0")
end

function widget:Initialize()
	if SpawnDisabled() or (Spring.GetGameFrame() > 0) then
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
			aiTeams[#aiTeams + 1] = {
				teamID = teamID,
				allyTeamID = allyTeamID,
				name = name or "unknown",
				playerName = playerName or "unknown",
			}
		end
	end
	
	if #aiTeams > 0 then
		aiPositionWindow = InitializeControls(aiTeams)
	end
	if not aiPositionWindow then
		widgetHandler:RemoveWidget(widget)
	end
end
