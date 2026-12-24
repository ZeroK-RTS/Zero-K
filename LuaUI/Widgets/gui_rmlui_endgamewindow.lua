--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function widget:GetInfo()
  return {
    name      = "RmlUi EndGame Window",
    desc      = "v0.005 RmlUi EndGame Window. Creates award control and receives stats control from another widget. (RmlUi port of Chili EndGame Window)",
    author    = "CarRepairer",
    date      = "2013-09-05",
    license   = "GNU GPL, v2 or later",
    layer     = 0,
    enabled   = false,
  }
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

-- Spring aliases
local spSendCommands   = Spring.SendCommands
local echo             = Spring.Echo
local GetGameSeconds   = Spring.GetGameSeconds
local spGetTeamInfo    = Spring.GetTeamInfo
local spGetPlayerInfo  = Spring.GetPlayerInfo
local floor = math.floor

local MODEL_NAME = "zk_endgame_window"
local DOC_PATH = "LuaUI/Widgets/rmlui/endgame_window.rml"

local rmlContext, document, dm

-- Data models are dirty-driven: re-evaluate a binding after mutating its field.
local function MarkDirty(...)
	if not dm then
		return
	end
	for i = 1, select('#', ...) do
		dm:__SetDirty((select(i, ...)))
	end
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Constants and parameters
local endgameWindowDelay = 2
local TAB_HEIGHT = 40
local SELECT_TAB_COLOR = "rgba(250,122,66,255)"
local TAB_COLOR = "rgba(60,60,60,255)"

local awardNames = VFS.Include("LuaRules/Configs/award_names.lua")
local awardDescs = VFS.Include("LuaRules/Configs/award_descs.lua")

local spec
local showingTab
local endgame_caption
local endgame_fontcolor
local gameEnded
local showEndgameWindowTimer
local myPlayerID = Spring.GetMyPlayerID()
local updateFlag = true

local teamNames = {}
local teamColors = {}

--------------------------------------------------------------------------------
-- Data model

local UpdateChart

local model
model = {
	caption_text = '',
	caption_color = 'rgba(255,255,255,255)',
	tab = 'awards',
	tab_is_awards = false,
	tab_is_stats = false,
	tab_is_apm = false,
	awards_visible = false,
	stats_visible = false,
	apm_visible = false,
	point_is_first = false,
	awards = {},
	apm = {},
	stats = {},
	stat_options = {
		{key = 'metal_income',   name = "Metal Income",   desc = "Total metal income.", selected = false},
		{key = 'energy_income',  name = "Energy Income",  desc = "Total energy income.", selected = false},
		{key = 'unit_value',     name = "Total Value",    desc = "Total value of units and structures.", selected = false},
		{key = 'damage_dealt',   name = "Damage Dealt",   desc = "Cumulative damage inflicted.", selected = false},
		{key = 'attrition_kill', name = "Attrition",      desc = "Value killed divided by value lost (log odds).", selected = false},
	},
	selected_stat = 'metal_income',
	chart_points = {},
	show_tab = function(ev, tab)
		model.tab = tab
		if dm then dm:__SetDirty("tab") end
		model.tab_is_awards = (tab == 'awards')
		if dm then dm:__SetDirty("tab_is_awards") end
		model.tab_is_stats = (tab == 'stats')
		if dm then dm:__SetDirty("tab_is_stats") end
		model.tab_is_apm = (tab == 'apm')
		if dm then dm:__SetDirty("tab_is_apm") end
		model.awards_visible = (tab == 'awards')
		if dm then dm:__SetDirty("awards_visible") end
		model.stats_visible = (tab == 'stats')
		if dm then dm:__SetDirty("stats_visible") end
		model.apm_visible = (tab == 'apm')
		if dm then dm:__SetDirty("apm_visible") end
		MarkDirty("tab", "tab_is_awards", "tab_is_stats", "tab_is_apm", "awards_visible", "stats_visible", "apm_visible")
	end,
	select_stat = function(ev, key)
		model.selected_stat = key
		if dm then dm:__SetDirty("selected_stat") end
		for i = 1, #model.stat_options do
			model.stat_options[i].selected = (model.stat_options[i].key == key)
		end
		MarkDirty("selected_stat", "stat_options")
		UpdateChart()
	end,
	exit = function()
		if Spring.GetMenuName and Spring.GetMenuName() ~= "" then
			Spring.Reload("")
		else
			Spring.SendCommands("quit", "quitforce")
		end
	end,
}

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
--utilities

local function numFormat(label)
	if not label then
		return ''
	end
	local number = math.floor(label)
	if math.abs(number)/1000000000 >= 1 then
		return string.sub(number/1000000000 .. "", 0, 4) .. "B"
	elseif math.abs(number)/1000000 >= 1 then
		return string.sub(number/1000000 .. "", 0, 4) .. "M"
	elseif math.abs(number)/10000 >= 1 then
		return string.sub(number/1000 .. "", 0, 4) .. "k"
	else
		return math.floor(number) .. ""
	end
end

local function formatTime(seconds)
	local hours = math.floor(seconds/3600)
	local minutes = math.floor(seconds/60) % 60
	local secs = seconds % 60
	if minutes < 10 then
		minutes = "0" .. minutes
	end
	if secs < 10 then
		secs = "0" .. secs
	end
	return hours .. ":" .. minutes .. ":" .. secs
end

local function SetTeamNamesAndColors()
	for _, teamID in ipairs(Spring.GetTeamList()) do
		local _, leader, isDead, isAI, _, allyTeamID = Spring.GetTeamInfo(teamID, false)
		if isAI then
			local _, name = Spring.GetAIInfo(teamID)
			teamNames[teamID] = name
		else
			teamNames[teamID] = Spring.GetPlayerInfo(leader, false)
		end
		local r, g, b = Spring.GetTeamColor(teamID)
		teamColors[teamID] = string.format("rgba(%d,%d,%d,255)", floor(r*255), floor(g*255), floor(b*255))
	end
end

--------------------------------------------------------------------------------
-- Awards

local function AwardRow(awardType, record)
	return {
		trophy = 'LuaRules/Images/awards/trophy_' .. awardType .. '.png',
		name = awardNames[awardType] or awardType,
		record = record or '',
		desc = awardDescs[awardType] or '',
	}
end

local function SetAwardList(awardList)
	-- Registered as a global
	-- Called from awards.lua gadget
	model.awards = {}
	if dm then dm:__SetDirty("awards") end
	local order = {}
	for teamID, awards in pairs(awardList) do
		local playerHasAward = false
		local entries = {}
		for awardType, record in pairs(awards) do
			playerHasAward = true
			entries[#entries + 1] = AwardRow(awardType, record)
		end
		if playerHasAward then
			model.awards[#model.awards + 1] = {
				team_name = teamNames[teamID] or ("AllyTeam " .. teamID),
				team_color = teamColors[teamID] or 'rgba(255,255,255,255)',
				awards = entries,
			}
		end
	end
	MarkDirty("awards")
end

--------------------------------------------------------------------------------
-- APM

local function SetAPMStats(teamID, stats)
	for i = 1, #model.apm do
		if model.apm[i].teamID == teamID then
			model.apm[i].mps = stats.MPS
			model.apm[i].mcm = stats.MCM
			model.apm[i].kpm = stats.KPM
			model.apm[i].apm = stats.APM
			return
		end
	end
	model.apm[#model.apm + 1] = {
		teamID = teamID,
		team_name = teamNames[teamID] or ("AllyTeam " .. teamID),
		team_color = teamColors[teamID] or 'rgba(255,255,255,255)',
		mps = stats.MPS,
		mcm = stats.MCM,
		kpm = stats.KPM,
		apm = stats.APM,
	}
	MarkDirty("apm")
end

function AddPlayerStatsToPanel(stats)
	if not (stats and dm) then
		return
	end
	SetAPMStats(stats.teamID, stats)
end

--------------------------------------------------------------------------------
-- Stats graph

-- The original widget draws line graphs through chili's DrawControl/gl.BeginEnd.
-- In the RmlUi port each team's series is rendered as a grouped bar chart.
local function GetTeamStats(teams, statistic, usingAllyteams, graphLength)
	local graphMax, graphMin = 0, 0
	local teamScores = {}
	for i = 1, #teams do
		local teamID = teams[i]
		if Spring.GetTeamStatsHistory(teamID, 0, graphLength) then
			local effectiveTeam = usingAllyteams and select(6, Spring.GetTeamInfo(teamID, false)) or teamID
			teamScores[effectiveTeam] = teamScores[effectiveTeam] or {}
			local stats = Spring.GetTeamStatsHistory(teamID, 0, graphLength) or {}
			for b = 1, graphLength do
				local sample = stats[b] or {}
				teamScores[effectiveTeam][b] = (teamScores[effectiveTeam][b] or 0) + (sample[statistic] or 0)
				if graphMax < teamScores[effectiveTeam][b] then
					graphMax = teamScores[effectiveTeam][b]
				end
				if graphMin > teamScores[effectiveTeam][b] then
					graphMin = teamScores[effectiveTeam][b]
				end
			end
		end
	end
	return teamScores, graphMax, graphMin
end

local function ToLogOdds(value)
	return math.log(value)
end

local function GetAttritionMetric(teams, dealtStat, takenStat, usingAllyteams, graphLength)
	local dealt = GetTeamStats(teams, dealtStat, usingAllyteams, graphLength)
	local taken = GetTeamStats(teams, takenStat, usingAllyteams, graphLength)
	local output = {}
	for i = 1, #teams do
		local teamID = teams[i]
		if teamID then
			local effectiveTeam = usingAllyteams and select(6, Spring.GetTeamInfo(teamID, false)) or teamID
			output[effectiveTeam] = output[effectiveTeam] or {}
			for b = 1, graphLength do
				local d = dealt[effectiveTeam] and dealt[effectiveTeam][b] or 0
				local k = taken[effectiveTeam] and taken[effectiveTeam][b] or 0
				if d <= 0 or k <= 0 then
					output[effectiveTeam][b] = 0
				else
					output[effectiveTeam][b] = ToLogOdds(d / k)
				end
			end
		end
	end
	return output
end

local functionStats = {
	attrition_kill = function(teams, statistic, usingAllyteams, graphLength)
		return GetAttritionMetric(teams, 'unit_value_killed', 'unit_value_lost', usingAllyteams, graphLength)
	end,
	attrition_damage = function(teams, statistic, usingAllyteams, graphLength)
		return GetAttritionMetric(teams, 'damage_dealt', 'damage_received', usingAllyteams, graphLength)
	end,
}

UpdateChart = function()
	local teams = Spring.GetTeamList()
	local statistic = model.selected_stat
	local graphLength = Spring.GetGameRulesParam("gameover_historyframe")
		or (Spring.GetTeamStatsHistory(Spring.GetMyTeamID(), 0, 1) and 40)
		or 40

	local statFn = functionStats[statistic]
	local teamScores, graphMax, graphMin
	if statFn then
		teamScores, graphMax, graphMin = statFn(teams, statistic, false, graphLength)
	else
		teamScores, graphMax, graphMin = GetTeamStats(teams, statistic, false, graphLength)
		if graphMax < 5 then
			graphMax = 5
		end
		if graphMin > 0 then
			graphMin = 0
		end
	end

	local points = {}
	local i = 0
	for teamID, v in pairs(teamScores) do
		i = i + 1
		local entry = {
			label = teamNames[teamID] or ("Team " .. teamID),
			color = teamColors[teamID] or 'rgba(255,255,255,255)',
		}
		local series = v
		local bars = {}
		for b = 1, graphLength do
			local value = series and series[b] or 0
			local heightPct = 0
			local extent = (graphMax - graphMin)
			if extent > 0 then
				heightPct = (value - graphMin) / extent * 100
			end
			if heightPct < 0 then heightPct = 0 end
			if heightPct > 100 then heightPct = 100 end
			bars[b] = {
				h = string.format("%d%%", math.floor(heightPct + 0.5)),
			}
		end
		entry.bars = bars
		points[i] = entry
	end
	model.chart_points = points
	if dm then dm:__SetDirty("chart_points") end
	MarkDirty("chart_points")
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
--show, hide, and toggle

local function ShowTab(tab)
	model.tab = tab
	if dm then dm:__SetDirty("tab") end
end

local documentVisible = false

local function ToggleStatsGraph(wantedState)
	local currentState = documentVisible
	if wantedState == nil then
		wantedState = not currentState
	end

	if currentState == wantedState then
		return
	end

	if currentState == true then
		documentVisible = false
		if document then
			document:Hide()
		end
	else
		documentVisible = true
		if document then
			document:Show()
		end
	end
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
--setup

local function SetupControls()
	ToggleStatsGraph(false)

	model.caption_text = endgame_caption or ''
	if dm then dm:__SetDirty("caption_text") end
	model.caption_color = endgame_fontcolor and
		string.format("rgba(%d,%d,%d,255)", floor(endgame_fontcolor[1]*255), floor(endgame_fontcolor[2]*255), floor(endgame_fontcolor[3]*255))
		or 'rgba(255,255,255,255)'
	MarkDirty("caption_text", "caption_color")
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
				if (winners[i] == Spring.GetMyAllyTeamID()) then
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
		elseif (winners[1] == Spring.GetMyAllyTeamID()) then
			endgame_caption = "Victory!"
			endgame_fontcolor = {0,1,0,1}
		elseif (winners[1] == gaiaAllyTeamID) then
			endgame_caption = "Draw!"
			endgame_fontcolor = {1,1,0,1}
		else
			endgame_caption = "Defeat!"
			endgame_fontcolor = {1,0,0,1}
		end
	end
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
--callins

local function StartEndgameTimer (delay)
	if Spring.GetModOptions().singleplayercampaignbattleid then
		-- SP has its own endgame thing
		return
	end

	gameEnded = true
	showEndgameWindowTimer = endgameWindowDelay
end

function widget:Initialize()
	if not RmlUi then
		widgetHandler:RemoveWidget(self)
		return
	end

	rmlContext = RmlUi.GetContext("shared")
	dm = rmlContext:OpenDataModel(MODEL_NAME, model)
	if not dm then
		Spring.Log(widget:GetInfo().name, LOG.ERROR, "failed to open data model")
		widgetHandler:RemoveWidget(self)
		return
	end

	document = rmlContext:LoadDocument(DOC_PATH, widget)
	if not document then
		Spring.Log(widget:GetInfo().name, LOG.ERROR, "failed to load document")
		widgetHandler:RemoveWidget(self)
		return
	end

	SetTeamNamesAndColors()
	spec = Spring.GetSpectatingState()
	Spring.SendCommands("endgraph 0")
	WG.AddPlayerStatsToPanel = AddPlayerStatsToPanel
	widgetHandler:RegisterGlobal("SetAwardList", SetAwardList)

	SetupControls()
	document:Hide()
end

function widget:GameOver(winners)
	SetEndgameCaption(winners)
	StartEndgameTimer(endgameWindowDelay)
end

function widget:Update(dt)
	if not gameEnded then
		return
	end
	showEndgameWindowTimer = showEndgameWindowTimer - dt
	if showEndgameWindowTimer > 0 then
		return
	end

	model.caption_text = endgame_caption or ''
	if dm then dm:__SetDirty("caption_text") end
	model.caption_color = endgame_fontcolor and
		string.format("rgba(%d,%d,%d,255)", floor(endgame_fontcolor[1]*255), floor(endgame_fontcolor[2]*255), floor(endgame_fontcolor[3]*255))
		or 'rgba(255,255,255,255)'
	MarkDirty("caption_text", "caption_color")

	if WG.awardList then
		SetAwardList(WG.awardList)
		ShowTab('awards')
	else
		ShowTab('stats')
		UpdateChart()
	end

	ToggleStatsGraph(true)
end

function widget:Shutdown()
	widgetHandler:DeregisterGlobal("SetAwardList")
	WG.AddPlayerStatsToPanel = nil
	if document then
		document:Close()
		document = nil
	end
	if rmlContext and dm then
		rmlContext:RemoveDataModel(MODEL_NAME)
		dm = nil
	end
end
