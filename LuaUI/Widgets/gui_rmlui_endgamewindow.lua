--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function widget:GetInfo()
  return {
    name      = "RmlUi EndGame Window",
    desc      = "Awards, statistics and APM after the game (RmlUi version of Chili EndGame Window).",
    author    = "CarRepairer, Funkencool, Sparkezel",
    date      = "2013-09-05",
    license   = "GNU GPL, v2 or later",
    layer     = 0,
    enabled   = false,
    replaces  = "Chili EndGame Window",
  }
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local RmlWindow = VFS.Include("LuaUI/Headers/rmlui/window.lua")
local StatsGraph = VFS.Include("LuaUI/Headers/rmlui/stats_graph.lua")

local window
local global_command_button

-- Flags and timers
local spec
local myAllyTeamID
local showingTab = 'stats'
local endgame_caption
local endgame_fontcolor
local showEndgameWindowTimer

-- Constants and parameters
local endgameWindowDelay = 2
local STATS_TOP = 16
local STATS_TOP_BELOW_TABS = 56

local awardNames = VFS.Include("LuaRules/Configs/award_names.lua")
local awardDescs = VFS.Include("LuaRules/Configs/award_descs.lua")

local teamNames = {}
local teamColors = {}
local hasApmRow = {}

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
--options

options_path = 'Settings/HUD Panels/Stats Graph'
options_order = {'togglestatsgraph'}
options = {
	togglestatsgraph = { type = 'button',
		name = 'Toggle stats graph',
		desc = 'Shows and hides the statistics graph.',
		action = 'togglestatsgraph',
		dontRegisterAction = true,
	},
}
--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
--utilities

local function SetTeamNamesAndColors()
	for _,teamID in ipairs(Spring.GetTeamList()) do
		local _,leader,_,isAI = Spring.GetTeamInfo(teamID, false)
		if isAI then
			teamNames[teamID] = select(2, Spring.GetAIInfo(teamID))
		else
			teamNames[teamID] = Spring.GetPlayerInfo(leader, false)
		end
		teamColors[teamID] = RmlWindow.ToColor({Spring.GetTeamColor(teamID)})
	end
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
--awards

local AWARD_RML = [[
<div class="award zk-panel" tooltip="%s">
	<texture src="LuaRules/Images/awards/trophy_%s.png"/>
	<div class="award-title" style="font-size: %ddp;">%s</div>
	<div class="award-record">%s</div>
</div>
]]

local function MakeAwardPanel(awardType, record)
	local name = awardNames[awardType]
	local fontsize = name:len() > 25 and 12 or 16
	return AWARD_RML:format(RmlWindow.Escape(awardDescs[awardType]), awardType, fontsize, RmlWindow.ToRml(name), RmlWindow.ToRml(record))
end

local function SetupAwardsPanel()
	local rml = {}
	for teamID, awards in pairs(WG.awardList) do
		if next(awards) then
			rml[#rml + 1] = ('<div class="award-team"><div class="award-name" style="color: %s;"><div>%s</div></div>'):format(
				teamColors[teamID], RmlWindow.ToRml(teamNames[teamID]))
			for awardType, record in pairs(awards) do
				rml[#rml + 1] = MakeAwardPanel(awardType, record)
			end
			rml[#rml + 1] = '</div><div class="row-line zk-line"></div>'
		end
	end
	window:SetRml("awards", table.concat(rml))
end

function SetAwardList(awardList)
	-- Registered as a global
	-- Called from awards.lua gadget
	WG.awardList = awardList
	SetupAwardsPanel()
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
--APM Window

local APM_ROW_RML = [[
<div class="apm-row">
	<div class="apm-cell" id="ID-name"></div>
	<div class="apm-cell" id="ID-mps"></div>
	<div class="apm-cell" id="ID-mcm"></div>
	<div class="apm-cell" id="ID-kpm"></div>
	<div class="apm-cell" id="ID-apm"></div>
</div>
<div class="row-line zk-line"></div>
]]

local function AddPlayerStatsToPanel(stats)
	if not (stats and window) then
		return
	end
	local teamID = stats.teamID
	if not teamNames[teamID] then
		return
	end
	local id = "apm-" .. teamID
	if not hasApmRow[teamID] then
		hasApmRow[teamID] = true
		window:AddElement("apm", id, "", (APM_ROW_RML:gsub("ID", id)))
		window:SetStyle(id, "color", teamColors[teamID])
		window:SetText(id .. "-name", teamNames[teamID])
	end
	window:SetText(id .. "-mps", stats.MPS)
	window:SetText(id .. "-mcm", stats.MCM)
	window:SetText(id .. "-kpm", stats.KPM)
	window:SetText(id .. "-apm", stats.APM)
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
--show, hide, and toggle

local function ToggleStatsGraph(wantedState)
	local currentState = window.visible
	if wantedState == nil then
		wantedState = not currentState
	end

	if currentState == wantedState then
		return
	end

	if currentState == true then
		window:Hide()
		widgetHandler:RemoveCallIn("GameFrame")
	else
		StatsGraph.Refresh()
		window:Show()
		widgetHandler:UpdateCallIn("GameFrame")
	end
end

local function ShowTab(tab)
	if tab == 'stats' then
		StatsGraph.Refresh()
	end
	showingTab = tab
	window:Set("tab", tab)
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
--setup

local function SetupControls()
	window = RmlWindow.New(widget, {
		name = "GameOver",
		document = "LuaUI/Widgets/rmlui/endgame_window.rml",
		modelName = "zk_endgame",
		model = {
			gameEnded = false,
			tab = showingTab,
			statTitle = "",
			totalTime = "",
			noData = false,
			usingAllyteams = StatsGraph.IsUsingAllyteams(),
			UpdateProbe = function(event)
				local scale = WG.uiScale or 1
				StatsGraph.UpdateProbe(event.parameters.mouse_x/scale - window.x, event.parameters.mouse_y/scale - window.y)
			end,
			HideProbe = function()
				StatsGraph.HideProbe()
			end,
		},
		x = '20%',
		y = '16%',
		width  = '60%',
		height = '62%',
		dockable = false,
		draggable = true,
		resizable = true,
		minWidth = 500,
		minHeight = 400,
		OnResize = StatsGraph.Resize,
	})
	if not window then
		return false
	end
	StatsGraph.Initialize(window, STATS_TOP)

	for _, tab in ipairs({"awards", "stats", "apm"}) do
		window:OnClick("tab-" .. tab, function()
			ShowTab(tab)
		end)
	end
	window:OnClick("exit", function()
		if Spring.GetMenuName and Spring.GetMenuName() ~= "" then
			Spring.Reload("")
		else
			Spring.SendCommands("quit","quitforce")
		end
	end)
	return true
end

local function SetEndgameCaption(winners)
	local gaiaAllyTeamID = select(6, Spring.GetTeamInfo(Spring.GetGaiaTeamID(), false))
	if #winners > 1 then
		if spec then
			endgame_caption = "Game over!"
			endgame_fontcolor = {1,1,1,1}
		else
			local i_win = false
			for i = 1, #winners do
				if (winners[i] == myAllyTeamID) then
					i_win = true
				end
			end

			if i_win then
				endgame_caption = "Victory!"
				endgame_fontcolor = {0,1,0,1}
			else
				endgame_caption = "Defeat!"
				endgame_fontcolor = {1,0,0,1}
			end
		end
	elseif #winners == 1 then
		local winnerTeamName = Spring.GetGameRulesParam("allyteam_long_name_"  .. winners[1]) or "Team " .. winners[1]
		if string.len(winnerTeamName) > 10 then
			winnerTeamName = Spring.GetGameRulesParam("allyteam_short_name_" .. winners[1]) or "Team " .. winners[1]
		end
		if spec then
			if (winners[1] == gaiaAllyTeamID) then
				endgame_caption = "Draw!"
				endgame_fontcolor = {1,1,1,1}
			else
				endgame_caption = (winnerTeamName .. " wins!")
				endgame_fontcolor = {1,1,1,1}
			end
		elseif (winners[1] == myAllyTeamID) then
			endgame_caption = "Victory!"
			endgame_fontcolor = {0,1,0,1}
		elseif (winners[1] == gaiaAllyTeamID) then
			endgame_caption = "Draw!"
			endgame_fontcolor = {1,1,0,1}
		else
			endgame_caption = "Defeat!" -- could somehow add info on who won (eg. for FFA) but as-is it won't fit
			endgame_fontcolor = {1,0,0,1}
		end
	else
		-- The server stopped (also after a vote to exit), the connection timed out or the player was kicked.
		-- These cases look the same from here.
		endgame_caption = "Game aborted"
		endgame_fontcolor = {0.7,0.7,0.7,1}
	end
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
--callins

local function StartEndgameTimer()
	if Spring.GetModOptions().singleplayercampaignbattleid then
		-- SP has its own endgame thing
		return
	end

	showEndgameWindowTimer = endgameWindowDelay
end

function widget:Initialize()
	-- Create the window and configure it to display mid-game stats
	-- but don't display it yet; wait until toggled on or game over
	if not SetupControls() then
		widgetHandler:RemoveWidget()
		return
	end

	SetTeamNamesAndColors()
	spec = Spring.GetSpectatingState()
	myAllyTeamID = Spring.GetMyAllyTeamID() -- changes with the watched team after resigning
	Spring.SendCommands("endgraph 0")

	--apm stats setup
	WG.AddPlayerStatsToPanel = AddPlayerStatsToPanel

	if WG.awardList then
		SetupAwardsPanel()
	end

	widgetHandler:RemoveCallIn("GameFrame")
	if Spring.IsGameOver() then
		StartEndgameTimer()
	end

	widgetHandler:RegisterGlobal("SetAwardList", SetAwardList)
	widgetHandler:AddAction("togglestatsgraph", ToggleStatsGraph, nil, 'tp')

	if WG.GlobalCommandBar then
		local toggleKey = WG.crude.GetHotkey("togglestatsgraph") or ""
		if toggleKey ~= "" then
			toggleKey = " (\255\0\255\0"..toggleKey.."\255\255\255\255)"
		end
		global_command_button = WG.GlobalCommandBar.AddCommand("LuaUI/Images/graphs_icon.png", "Toggle graphs" .. toggleKey, ToggleStatsGraph)
	end
end

function widget:GameOver(winners)
	SetEndgameCaption(winners)
	StartEndgameTimer()
end

function widget:Update(dt)
	if not showEndgameWindowTimer then
		return
	end
	showEndgameWindowTimer = showEndgameWindowTimer - dt
	if showEndgameWindowTimer > 0 then
		return
	end
	showEndgameWindowTimer = nil

	local screenWidth, screenHeight = Spring.GetViewGeometry()
	window:SetPos(screenWidth*0.2, screenHeight*0.19, screenWidth*0.6, screenHeight*0.62)
	StatsGraph.SetPageTop(STATS_TOP_BELOW_TABS)
	StatsGraph.SelectButton(1)
	window:Set("gameEnded", true)
	if endgame_caption then
		window:SetText("caption", endgame_caption)
		window:SetStyle("caption", "color", RmlWindow.ToColor(endgame_fontcolor))
	end

	if WG.awardList then
		ShowTab('awards')
	else
		ShowTab('stats')
	end
	ToggleStatsGraph(true)
end

function widget:GameFrame(f)
	-- Redraw the currently-displayed stats graph every fifteen seconds
	if f%450 == 1 and showingTab == 'stats' then
		StatsGraph.Refresh()
	end
end

function widget:ViewResize()
	StatsGraph.Resize()
end

function widget:Shutdown()
	window = nil
	if global_command_button then
		global_command_button:Hide()
	end
	widgetHandler:DeregisterGlobal("SetAwardList")
	widgetHandler:RemoveAction("togglestatsgraph")
end
