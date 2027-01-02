--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- The statistics page of the RmlUi end game window: statistic buttons, line graph,
-- legend and the values under the mouse. The RmlUi version of gui_chili_endgraph.lua.
-- Authors: Funkencool (public domain), Sparkezel. License: GNU GPL, v2 or later.

local GetHiddenTeamRulesParam = Spring.Utilities.GetHiddenTeamRulesParam

local floor, ceil = math.floor, math.ceil
local max, min    = math.max, math.min

local buttongroups = {
	{"Economy", {
		{"metalProduced"   , "Metal Produced", "Cumulative total of metal produced."},
		{"metalUsed"       , "Metal Used", "Cumulative total of metal used."},
		{"metal_income"    , "Metal Income", "Total metal income."},
		{"metal_base_mex"  , "Base Extraction", "Cumulative total of non-overdrive metal produced by extractors."},
		{"metal_overdrive" , "Metal Overdrive", "Cumulative total of metal produced by overdrive."},
		{"metal_reclaim"   , "Metal Reclaimed", "Cumulative total of metal reclaimed. Includes wreckage, unit reclaim and construction cancellation."},
		{{{"metal_excess", "Metal Excess"}, {"metal_shared", "Metal Shared"}}, "Metal Excess", "Cumulative total of metal lost to excess."},
		{"energy_income"   , "Energy Income", "Total energy income."},
		{{{"energy_excess", "Energy Excess"}, {"energy_shared", "Energy Shared"}}, "Energy Excess", "Cumulative total of energy lost to excess."},
		},
	},

	{"Units", {
		{"unit_value"      , "Total Value", "Total value of units and structures."},
		{"unit_value_army" , "Army Value", "Value of mobile units excluding constructors, commanders, Iris, Owl, Djinn, Charon and Hercules."},
		{"unit_value_def"  , "Defence Value", "Value of armed structures (and shields) with range up to and including Cerberus and Artemis."},
		{"unit_value_econ" , "Economy Value", "Value of economic structures, factories and constructors."},
		{"unit_value_other", "Other Value", "Value of units and structures that do not fit any other category."},
		{"unit_value_killed", "Value Killed", "Cumulative total of value of enemy units and structured destroyed by the team. Includes nanoframes."},
		{"unit_value_lost" , "Value Lost", "Cumulative total of value of the teams destroyed units and structures. Includes nanoframes."},
		{"unit_lost_tally" , "Units Lost", "Total number of units lost. Includes crawling bombs and nanoframes. Does not include drones, units spawned by projectiles, or silo missiles."},
		{"damage_dealt"    , "Damage Dealt", "Cumulative damage inflicted measured by the cost of the damaged unit in proportion to damage dealt."},
		{"damage_received" , "Damage Received", "Cumulative damage received measured by the cost of the damaged unit in proportion to damage dealt."},
		{"attrition_kill"    , "Attrition Kills", "Cumulative value killed divided by value lost."},
		{"attrition_damage" , "Attrition Damage", "Cumulative value damaged divided by value damage received."},
		},
	},
}

local functionStats = {}
local rulesParamStats = {
	metal_excess = true,
	metal_shared = true,
	metal_overdrive = true,
	metal_base_mex = true,
	metal_reclaim = true,
	energy_excess = true,
	energy_shared = true,
	unit_value = true,
	unit_value_army = true,
	unit_value_def = true,
	unit_value_econ = true,
	unit_value_other = true,
	unit_value_killed = true,
	unit_value_lost = true,
	unit_lost_tally = true,
	metal_income = true,
	energy_income = true,
	damage_dealt = true,
	damage_received = true,
}
local hiddenStats = {
	damage_dealt = true,
	unit_value_killed = true,
	attrition_kill = true,
	attrition_damage = true,
}

local function GetLogOddsLabel(value)
	if Spring.Utilities.IsNanOrInf(value) then
		return "?"
	end
	value = math.exp(value)
	if Spring.Utilities.IsNanOrInf(value) then
		return "??"
	end
	return string.format("%.2f", value)
end

local labelScaleFunc = {
	attrition_kill = GetLogOddsLabel,
	attrition_damage = GetLogOddsLabel,
}

local TEAM_WRAP = 20
local ATTRITION_METRIC_EXTENT = 4.6
local PROBE_FONT_SIZE = 13
local PROBE_PADDING = 6
local PROBE_OFFSET = 12

-- Distance of the plot from the edges of the window
local PLOT_LEFT, PLOT_RIGHT, PLOT_BOTTOM = 171, 67, 62
local PLOT_TOP_IN_PAGE = 7

local gaiaTeamID = Spring.GetGaiaTeamID()

local StatsGraph = {}

local window
local pageTop = 0
local selectedButton = 1
local buttonData = {}
local usingAllyteams = Spring.Utilities.Gametype.isSoloTeams() -- Within team stats make no sense.
local highlightedTeamId = false
local highlightedAllyTeamId = false

-- What is drawn: lines (back to front), graphMin, graphMax, statistic, graphLength, generalHistory, totalTime
local plot
local probeIndex, probeWidth, probeHeight

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Names and order of the legend

local teamNames = {}
local teamToPosition = {}
local allyTeamToPosition = {}

local function SetupTeams()
	local teams = Spring.GetTeamList()
	for i = 1, #teams do
		local teamID = teams[i]
		local _, playerID, _, isAI = Spring.GetTeamInfo(teamID, false)
		if isAI then
			teamNames[teamID] = select(2, Spring.GetAIInfo(teamID))
		else
			teamNames[teamID] = Spring.GetPlayerInfo(playerID, false)
		end
	end
	
	local teamPos, allyTeamPos = 1, 1
	local function SetTeamPosition(teamID)
		if teamID ~= gaiaTeamID and not teamToPosition[teamID] then
			teamToPosition[teamID] = teamPos
			teamPos = teamPos + 1
		end
	end
	local function SetAllyTeamPositions(allyTeamID)
		local teamList = Spring.GetTeamList(allyTeamID)
		if #teamList == 0 or teamList[1] == gaiaTeamID then
			return
		end
		allyTeamToPosition[allyTeamID] = allyTeamPos
		allyTeamPos = allyTeamPos + 1
		for i = 1, #teamList do
			SetTeamPosition(teamList[i])
		end
	end
	
	local myAllyTeam = false
	if not Spring.GetSpectatingState() then
		myAllyTeam = Spring.GetMyAllyTeamID()
		SetTeamPosition(Spring.GetMyTeamID())
		SetAllyTeamPositions(myAllyTeam)
	end
	local allyTeamList = Spring.GetAllyTeamList()
	for i = 1, #allyTeamList do
		if allyTeamList[i] ~= myAllyTeam then
			SetAllyTeamPositions(allyTeamList[i])
		end
	end
end

local function GetPosition(teamID)
	return (usingAllyteams and allyTeamToPosition or teamToPosition)[teamID] or 0
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Text

--formats final stat to fit in label
local function numFormat(label)
	if not label then
		return ''
	end
	local number = math.floor(label)
	local string = ""
	if math.abs(number)/1000000000 >= 1 then
		string = string.sub(number/1000000000 .. "", 0, 4) .. "B"
	elseif math.abs(number)/1000000 >= 1 then
		string = string.sub(number/1000000 .. "", 0, 4) .. "M"
	elseif math.abs(number)/10000 >= 1 then
		string = string.sub(number/1000 .. "", 0, 4) .. "k"
	else
		string = math.floor(number) .. ""
	end
	return string
end

local function formatTime(seconds)
	local hours = math.floor(seconds/3600)
	local minutes = math.floor(seconds/60) % 60
	local seconds = seconds % 60
	if minutes < 10 then
		minutes = "0" .. minutes
	end
	if seconds < 10 then
		seconds = "0" .. seconds
	end
	return hours .. ":" .. minutes .. ":" .. seconds
end

local function GetValueText(statistic, value)
	return labelScaleFunc[statistic] and labelScaleFunc[statistic](value) or numFormat(value)
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Data

local function GetTeamStats(teams, statistic, usingAllyteams, graphLength)
	local spectating, specFullView = Spring.GetSpectatingState()
	local graphMax, graphMin = 0, 0
	local teamScores = {}
	for i = 1, #teams do
		local teamID = teams[i]
		if Spring.GetTeamStatsHistory(teamID, 0, graphLength) then
			local effectiveTeam = usingAllyteams and select(6, Spring.GetTeamInfo(teamID, false)) or teamID
			teamScores[effectiveTeam] = teamScores[effectiveTeam] or {}
			local stats
			if rulesParamStats[statistic] then
				stats = {}
				for i = 0, graphLength do
					stats[i] = {}
					if hiddenStats[statistic] and (Spring.IsGameOver() or (spectating and specFullView)) then
						stats[i][statistic] = GetHiddenTeamRulesParam(teamID, "stats_history_" .. statistic .. "_" .. i) or 0
					else
						stats[i][statistic] = Spring.GetTeamRulesParam(teamID, "stats_history_" .. statistic .. "_" .. i) or 0
					end
				end
			else
				stats = Spring.GetTeamStatsHistory(teamID, 0, graphLength)
			end
			for b = 1, graphLength do
				teamScores[effectiveTeam][b] = (teamScores[effectiveTeam][b] or 0) + (stats and stats[b][statistic] or 0)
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
	local range = ToLogOdds(ATTRITION_METRIC_EXTENT)
	for i = 1, #teams do
		local teamID = teams[i]
		if Spring.GetTeamStatsHistory(teamID, 0, graphLength) then
			local effectiveTeam = usingAllyteams and select(6, Spring.GetTeamInfo(teamID, false)) or teamID
			if teamID and not output[effectiveTeam] then
				output[effectiveTeam] = {}
				for b = 1, graphLength do
					if dealt[effectiveTeam][b] <= 0 or taken[effectiveTeam][b] <= 0 then
						output[effectiveTeam][b] = 0
					else
						output[effectiveTeam][b] = ToLogOdds(dealt[effectiveTeam][b] / taken[effectiveTeam][b])
					end
				end
			end
		end
	end
	return output, range, -range
end

function functionStats.attrition_kill(teams, statistic, usingAllyteams, graphLength)
	return GetAttritionMetric(teams, 'unit_value_killed', 'unit_value_lost', usingAllyteams, graphLength)
end

function functionStats.attrition_damage(teams, statistic, usingAllyteams, graphLength)
	return GetAttritionMetric(teams, 'damage_dealt', 'damage_received', usingAllyteams, graphLength)
end

local function LoadData()
	plot = nil
	local statNameData, labelCaption = buttonData[selectedButton][1], buttonData[selectedButton][2]
	local teams = Spring.GetTeamList()
	local graphLength = Spring.GetGameRulesParam("gameover_historyframe") or (Spring.GetTeamStatsHistory(Spring.GetMyTeamID()) - 1)
	local generalHistory = Spring.GetTeamStatsHistory(Spring.GetMyTeamID(), 0, graphLength)
	local totalTime = Spring.GetGameRulesParam("gameover_second")
		or (generalHistory and generalHistory[graphLength] and generalHistory[graphLength]["time"])
		or 0

	local statistic = statNameData
	if type(statNameData) ~= "string" then
		local statIndex = usingAllyteams and 1 or 2
		statistic = statNameData[statIndex][1]
		labelCaption = statNameData[statIndex][2]
	end
	window:Set("statTitle", labelCaption)
	window:Set("totalTime", "Total Time: " .. formatTime(totalTime))
	-- If there's not at least two data points then don't draw the graph, labels, intervals, or players
	window:Set("noData", graphLength < 2)
	if graphLength < 2 then
		return
	end

	--finds highest stat out all the player stats, i.e. the highest point of the graph
	local gaia = usingAllyteams
		and select(6, Spring.GetTeamInfo(gaiaTeamID, false))
		or gaiaTeamID

	local teamScores, graphMax, graphMin
	if functionStats[statistic] then
		teamScores, graphMax, graphMin = functionStats[statistic](teams, statistic, usingAllyteams, graphLength)
	else
		teamScores, graphMax, graphMin = GetTeamStats(teams, statistic, usingAllyteams, graphLength)
		if graphMax < 5 then
			graphMax = 5
		end
		if graphMin > 0 then
			graphMin = 0
		end
	end

	local highlightID = highlightedTeamId
	if usingAllyteams then
		highlightID = highlightedAllyTeamId
	end
	if not teamScores[highlightID] then
		highlightID = false
	end

	local lines, highlightedLine = {}, nil
	for teamID, values in pairs(teamScores) do
		if teamID ~= gaia then
			local isHighlighted = (not highlightID) or teamID == highlightID
			local colorTeam, name = teamID, teamNames[teamID] or "???"
			if usingAllyteams then
				local isMine = not Spring.GetSpectatingState() and teamID == Spring.GetMyAllyTeamID()
				colorTeam = isMine and Spring.GetMyTeamID() or Spring.GetTeamList(teamID)[1]
				name = Spring.GetGameRulesParam("allyteam_long_name_" .. teamID) or ("Team " .. teamID)
			end
			local r, g, b = Spring.GetTeamColor(colorTeam)
			local line = {
				teamID = teamID,
				name = name,
				values = values,
				isHighlighted = isHighlighted,
				color = {r, g, b},
				drawColor = isHighlighted and {r, g, b} or {r*0.32, g*0.32, b*0.32},
			}
			if teamID == highlightID then
				highlightedLine = line
			else
				table.insert(lines, 1, line) -- the first team is in front, as in Chili
			end
		end
	end
	lines[#lines + 1] = highlightedLine -- in front of the others

	plot = {
		lines = lines,
		statistic = statistic,
		graphMin = graphMin,
		graphMax = graphMax,
		graphLength = graphLength,
		generalHistory = generalHistory,
		totalTime = totalTime,
	}
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Drawing

local function GetPlotSize()
	return window.width - PLOT_LEFT - PLOT_RIGHT, window.height - pageTop - PLOT_TOP_IN_PAGE - PLOT_BOTTOM
end

-- 0 is the bottom of the plot, 1 the top
local function GetPlotHeight(value)
	return (value - plot.graphMin)/(plot.graphMax*1.005 - plot.graphMin)
end

local function DrawLines()
	if not plot then
		window:SetShown("plot-lines", false)
		return
	end
	local scale = WG.uiScale or 1
	local width, height = GetPlotSize()
	width, height = floor(width*scale + 0.5), floor(height*scale + 0.5)
	local svg = {('<svg xmlns="http://www.w3.org/2000/svg" width="%d" height="%d" viewBox="0 0 %d %d">'):format(width, height, width, height)}
	for i = 1, #plot.lines do
		local line = plot.lines[i]
		local points = {}
		for j = 1, #line.values do
			points[j] = ("%.1f,%.1f"):format((j - 1)/(#line.values - 1)*width, (0.9975 - GetPlotHeight(line.values[j]))*height)
		end
		local color = line.drawColor
		svg[#svg + 1] = ('<polyline fill="none" stroke-linejoin="round" stroke="#%02x%02x%02x" stroke-width="%d" points="%s"/>'):format(
			floor(color[1]*255 + 0.5), floor(color[2]*255 + 0.5), floor(color[3]*255 + 0.5),
			line.isHighlighted and 3 or 2, table.concat(points, " "))
	end
	svg[#svg + 1] = "</svg>"
	window:SetAttribute("plot-lines", "src", table.concat(svg))
	window:SetShown("plot-lines", true)
end

local function GetIntervals()
	if not plot then
		return "", ""
	end
	local graphMin, graphMax = plot.graphMin, plot.graphMax
	local lines, labels = {}, {}
	for i = 1, 4 do
		local value = (graphMax - graphMin)*i/5 + graphMin
		lines[i] = ('<div class="interval" style="bottom: %.2f%%;"></div>'):format(0.997*i/5*100 - 0.8)
		labels[i] = ('<div class="interval-label" style="bottom: %d%%;">%s</div>'):format(i*20 + 1, GetValueText(plot.statistic, value))
	end
	if graphMin < 0 then
		lines[5] = ('<div class="interval zero" style="bottom: %.2f%%;"></div>'):format(0.997*(-graphMin/(graphMax - graphMin))*100 - 0.8)
	end
	return table.concat(lines), table.concat(labels)
end

local function DrawTeams()
	local legend, endValues = {}, {}
	local lines = plot and plot.lines or {}
	for i = 1, #lines do
		local line = lines[i]
		local color = window.ToColor(line.drawColor)
		local position = GetPosition(line.teamID) - 1
		legend[i] = ('<button class="zk-button legend-name" id="legend-%d" style="left: %ddp; top: %ddp; color: %s;">%s</button>'):format(
			line.teamID, 40 + 230*floor(position/TEAM_WRAP), (position%TEAM_WRAP)*20 + 16, color, window.ToRml(line.name))
		local endValue = line.values[#line.values]
		endValues[i] = ('<div class="end-value" style="top: %.2f%%; color: %s;">%s</div>'):format(
			min(99, max(2, (1 - GetPlotHeight(endValue))*100)) - 1, color, GetValueText(plot.statistic, endValue))
	end
	window:SetRml("legend", table.concat(legend))
	window:SetRml("end-values", table.concat(endValues))
	for i = 1, #lines do
		local teamID = lines[i].teamID
		window:OnClick("legend-" .. teamID, function()
			if usingAllyteams then
				highlightedAllyTeamId = (highlightedAllyTeamId ~= teamID) and teamID
			else
				highlightedTeamId = (highlightedTeamId ~= teamID) and teamID
			end
			StatsGraph.Refresh()
		end)
	end
end

function StatsGraph.HideProbe()
	probeIndex = nil
	window:SetShown("probe", false)
	window:SetShown("probe-line", false)
end

-- Reads the statistics again and draws everything.
function StatsGraph.Refresh()
	LoadData()
	StatsGraph.HideProbe()
	local intervalLines, intervalLabels = GetIntervals()
	window:SetRml("intervals", intervalLines)
	window:SetRml("interval-labels", intervalLabels)
	DrawTeams()
	DrawLines()
end

-- Buttons lower than 28 have their own picture.
local function UpdateButtonClass()
	local groupHeight = (window.height - pageTop - 25)*(#buttongroups[1][2] + 0.7)/(#buttonData + 1.4)
	local isLow = (groupHeight - 28)/#buttongroups[1][2] - 3 < 28
	for i = 1, #buttonData do
		window:SetClass("stats-button-" .. i, "zk-low", isLow)
	end
end

function StatsGraph.Resize()
	UpdateButtonClass()
	StatsGraph.HideProbe()
	DrawLines()
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Values under the mouse

local function GetProbeTime(index)
	local seconds
	if rulesParamStats[plot.statistic] or functionStats[plot.statistic] then
		-- The gadget samples at frame 0, then every 450 frames, and at game over.
		seconds = (index - 1)*15
	else
		seconds = plot.generalHistory[index].time
	end
	return "Time: " .. formatTime(floor(min(seconds, plot.totalTime)))
end

local function FillProbe(index, width, height)
	-- List the values in the order of the plotted lines, highest first.
	local lines = {}
	for i = 1, #plot.lines do
		lines[i] = plot.lines[i]
	end
	table.sort(lines, function(a, b)
		local valueA, valueB = a.values[index], b.values[index]
		if valueA ~= valueB then
			return valueA > valueB
		end
		return GetPosition(a.teamID) < GetPosition(b.teamID)
	end)

	local timeText = GetProbeTime(index)
	local rows = max(1, floor((height - 2*PROBE_PADDING)/(PROBE_FONT_SIZE + 2)) - 1)
	local texts, columnWidths = {}, {}
	for i = 1, #lines do
		local column = ceil(i/rows)
		texts[i] = lines[i].name .. ": " .. GetValueText(plot.statistic, lines[i].values[index])
		columnWidths[column] = max(columnWidths[column] or 0, gl.GetTextWidth(texts[i]))
	end
	-- Keep all values in the plot when many teams or long names need columns.
	local textWidth = 0
	for i = 1, #columnWidths do
		textWidth = textWidth + columnWidths[i]*PROBE_FONT_SIZE + 8
	end
	textWidth = max(textWidth, gl.GetTextWidth(timeText)*PROBE_FONT_SIZE + 8)
	local fontSize = max(1, min(PROBE_FONT_SIZE, floor(PROBE_FONT_SIZE*(width - 12*max(1, #columnWidths))/textWidth)))
	local rowHeight = fontSize + 2

	local rml = {('<div class="probe-column" style="left: %ddp; top: %ddp;">%s</div>'):format(PROBE_PADDING, PROBE_PADDING, timeText)}
	local columnX = 0
	for column = 1, #columnWidths do
		rml[#rml + 1] = ('<div class="probe-column" style="left: %.1fdp; top: %ddp;">'):format(PROBE_PADDING + columnX, PROBE_PADDING + rowHeight)
		for i = (column - 1)*rows + 1, min(column*rows, #lines) do
			rml[#rml + 1] = ('<div style="color: %s;">%s</div>'):format(window.ToColor(lines[i].color), window.ToRml(texts[i]))
		end
		rml[#rml + 1] = "</div>"
		columnX = columnX + columnWidths[column]*fontSize + 12
	end
	window:SetRml("probe", table.concat(rml))

	probeWidth = max(gl.GetTextWidth(timeText)*fontSize, columnX - 12) + 2*PROBE_PADDING
	probeHeight = (min(rows, #lines) + 1)*rowHeight + 2*PROBE_PADDING
	window:SetStyle("probe", "font-size", fontSize .. "dp")
	window:SetStyle("probe", "line-height", rowHeight .. "dp")
	window:SetStyle("probe", "width", probeWidth .. "dp")
	window:SetStyle("probe", "height", probeHeight .. "dp")
	window:SetStyle("probe-line", "left", ((index - 1)/(plot.graphLength - 1)*100) .. "%")
end

-- x and y are Chili units from the top left corner of the window.
function StatsGraph.UpdateProbe(x, y)
	if not plot then
		return
	end
	local width, height = GetPlotSize()
	x, y = x - PLOT_LEFT, y - pageTop - PLOT_TOP_IN_PAGE
	if x < 0 or y < 0 or x > width or y > height then
		StatsGraph.HideProbe()
		return
	end
	-- Snap to the nearest plotted vertex. Do not invent values between samples.
	local index = floor(x/width*(plot.graphLength - 1) + 0.5) + 1
	if index ~= probeIndex then
		probeIndex = index
		FillProbe(index, width, height)
	end
	local probeX = x + PROBE_OFFSET
	if probeX + probeWidth > width then
		probeX = x - probeWidth - PROBE_OFFSET
	end
	window:SetStyle("probe", "left", max(0, probeX) .. "dp")
	window:SetStyle("probe", "top", max(0, min(y + PROBE_OFFSET, height - probeHeight)) .. "dp")
	window:SetShown("probe", true)
	window:SetShown("probe-line", true)
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Setup

function StatsGraph.SelectButton(index)
	window:SetClass("stats-button-" .. selectedButton, "endgame-selected", false)
	selectedButton = index
	window:SetClass("stats-button-" .. selectedButton, "endgame-selected", true)
	StatsGraph.Refresh()
end

-- Distance of the page from the top of the window
function StatsGraph.SetPageTop(top)
	pageTop = top
	window:SetStyle("stats", "top", top .. "dp")
	if buttonData[1] then
		UpdateButtonClass()
	end
end

function StatsGraph.IsUsingAllyteams()
	return usingAllyteams
end

function StatsGraph.Initialize(newWindow, top)
	window = newWindow
	SetupTeams()
	StatsGraph.SetPageTop(top)

	local rml = {}
	for i = 1, #buttongroups do
		local group = buttongroups[i][2]
		rml[#rml + 1] = ('<div class="stats-group zk-panel" style="flex: %.1f 1 0dp;"><div class="stats-group-title">%s</div><div class="stats-group-buttons">'):format(
			#group + 0.7, buttongroups[i][1])
		for j = 1, #group do
			buttonData[#buttonData + 1] = group[j]
			rml[#rml + 1] = ('<button class="zk-button" id="stats-button-%d" tooltip="%s"><div class="stats-caption">%s</div></button>'):format(
				#buttonData, window.Escape(group[j][3]), window.ToRml(group[j][2]))
		end
		rml[#rml + 1] = "</div></div>"
	end
	window:SetRml("stats-button", table.concat(rml))
	for i = 1, #buttonData do
		window:OnClick("stats-button-" .. i, function()
			StatsGraph.SelectButton(i)
		end)
	end
	window:SetClass("stats-button-" .. selectedButton, "endgame-selected", true)
	UpdateButtonClass()

	window:OnClick("use-allyteams", function()
		usingAllyteams = not usingAllyteams
		window:Set("usingAllyteams", usingAllyteams)
		StatsGraph.Refresh()
	end)
end

return StatsGraph
