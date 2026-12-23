--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function widget:GetInfo()
	return {
		name    = "EndGame Stats",
		desc    = "v0.913 Chili replacement for default end game statistics",
		author  = "Funkencool",
		date    = "2013",
		license = "public domain",
		layer   = -1,
		enabled = true
	}
end

--[[
	TO DO:
		Come up with better way of handling specs, active players and players who died (currently doesn't show players who have died
--]]

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local GetHiddenTeamRulesParam = Spring.Utilities.GetHiddenTeamRulesParam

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

local gameOver = false

local graphLength = 0
local usingAllyteams = Spring.Utilities.Gametype.isSoloTeams() -- Within team stats make no sense.
Spring.Echo("usingAllyteams", usingAllyteams)
local curGraph = {}

-- Spring aliases
local echo = Spring.Echo

-- CHILI CONTROLS
local Chili, window0, graphPanel, graphSelect, graphLabel, graphTime
local wasActive = {}
local playerNames = {}
local highlightedTeamId = false
local highlightedAllyTeamId = false

local gaiaTeamID = Spring.GetGaiaTeamID()

local SELECT_BUTTON_COLOR = {0.98, 0.48, 0.26, 0.85}
local SELECT_BUTTON_FOCUS_COLOR = {0.98, 0.48, 0.26, 0.85}
local BUTTON_COLOR
local BUTTON_FOCUS_COLOR

local TEAM_WRAP = 20
local ATTRITION_METRIC_EXTENT = 4.6

local teamToPosition = {}
do
	local pos = 1
	
	local spectating = Spring.GetSpectatingState()
	local myAllyTeam = false
	if not spectating then
		myAllyTeam = Spring.GetMyAllyTeamID()
		teamToPosition[Spring.GetMyTeamID()] = pos
		pos = pos + 1
	end
	
	local function SetAllyTeamPositions(allyTeamID)
		local teamList = Spring.GetTeamList(allyTeamID)
		for i = 1, #teamList do
			local teamID = teamList[i]
			if teamID ~= gaiaTeamID and not teamToPosition[teamID] then
				teamToPosition[teamID] = pos
				pos = pos + 1
			end
		end
	end
	
	if myAllyTeam then
		SetAllyTeamPositions(myAllyTeam)
	end
	
	local allyTeamList = Spring.GetAllyTeamList()
	for i = 1, #allyTeamList do
		if allyTeamList[i] ~= myAllyTeam then
			SetAllyTeamPositions(allyTeamList[i])
		end
	end
end

local function TeamToPosition(teamID)
	return teamToPosition[teamID] or 0
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
--utilities

local teamNames = {}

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

local UpdateProbe = function() end
local HideProbe = function() end

local function MakeProbe(lines, statistic, graphLength, generalHistory, totalTime)
	local probeLine = Chili.Line:New{
		name = "statsProbeLine",
		parent = graphPanel,
		x = 0, y = 0, bottom = 0, width = 1,
		minWidth = 1,
		style = "vertical",
		borderColor = {1,1,1,0.8},
	}
	local probe = Chili.Panel:New{
		name = "statsProbe",
		parent = graphPanel,
		x = 0, y = 0,
		padding = {6,6,6,6},
		backgroundColor = {0,0,0,0.9},
		-- The readout must not take hover or clicks from the plot or legend.
		HitTest = function() return false end,
	}
	local timeLabel = Chili.Label:New{
		parent = probe,
		x = 0, y = 0,
		caption = "",
		font = {size = 13},
	}
	for i = 1, #lines do
		lines[i].label = Chili.Label:New{
			parent = probe,
			x = 0, y = 0,
			caption = "",
			font = {size = 13, color = lines[i].color},
		}
	end

	HideProbe = function()
		probeLine:Hide()
		probe:Hide()
	end
	UpdateProbe = function()
		local mx, my, _, _, _, outside = Spring.ScaledGetMouseState()
		local x, y = graphPanel:ScreenToClient(mx, select(2, Spring.GetViewSizes()) - my)
		local width, height = graphPanel.clientArea[3], graphPanel.clientArea[4]
		if outside or not graphPanel:IsVisibleOnScreen() or width <= 0 or height <= 0 or x < 0 or y < 0 or x > width or y > height then
			HideProbe()
			return
		end
		-- Snap to the nearest plotted vertex. Do not invent values between samples.
		local index = math.floor(x/width*(graphLength - 1) + 0.5) + 1
		local seconds
		if rulesParamStats[statistic] or functionStats[statistic] then
			-- The gadget samples at frame 0, then every 450 frames, and at game over.
			seconds = math.min((index - 1)*15, totalTime)
		else
			seconds = math.min(generalHistory[index].time, totalTime)
		end
		timeLabel:SetCaption("Time: " .. formatTime(math.floor(seconds)))
		-- List the values in the order of the plotted lines, highest first.
		table.sort(lines, function(a, b)
			local valueA, valueB = a.values[index], b.values[index]
			if valueA ~= valueB then
				return valueA > valueB
			end
			return TeamToPosition(a.teamID) < TeamToPosition(b.teamID)
		end)
		local rowHeight = math.ceil(timeLabel.font:GetLineHeight(13)) + 2
		local rows = math.max(1, math.floor((height - 12)/rowHeight) - 1)
		local columnWidths = {}
		for i = 1, #lines do
			local line = lines[i]
			local value = line.values[index]
			local text = labelScaleFunc[statistic] and labelScaleFunc[statistic](value) or numFormat(value)
			line.label:SetCaption(line.name .. ": " .. text)
			local column = math.floor((i - 1)/rows) + 1
			columnWidths[column] = math.max(columnWidths[column] or 0, line.label.font:GetTextWidth(line.label.caption, 13) + 8)
		end
		local textWidth = 0
		for i = 1, #columnWidths do
			textWidth = textWidth + columnWidths[i]
		end
		textWidth = math.max(textWidth, timeLabel.font:GetTextWidth(timeLabel.caption, 13) + 8)
		-- Keep all values in the plot when many teams or long names need columns.
		local fontSize = math.max(1, math.min(13, math.floor(13*(width - 12*math.max(1, #columnWidths))/textWidth)))
		if timeLabel.font.size ~= fontSize then
			timeLabel.font:SetSize(fontSize)
			timeLabel:UpdateLayout()
		end
		rowHeight = math.ceil(timeLabel.font:GetLineHeight()) + 2
		local columnX, columnWidth = 0, 0
		for i = 1, #lines do
			local line = lines[i]
			if line.label.font.size ~= fontSize then
				line.label.font:SetSize(fontSize)
				line.label:UpdateLayout()
			end
			if i > 1 and (i - 1)%rows == 0 then
				columnX = columnX + columnWidth + 12
				columnWidth = 0
			end
			line.label:SetPos(columnX, ((i - 1)%rows + 1)*rowHeight)
			columnWidth = math.max(columnWidth, line.label.width)
		end
		local probeWidth = math.max(timeLabel.width, columnX + columnWidth) + 12
		local probeHeight = (math.min(rows, #lines) + 1)*rowHeight + 12
		local probeX = x + 12
		if probeX + probeWidth > width then
			probeX = x - probeWidth - 12
		end
		probe:SetPos(math.max(0, probeX), math.max(0, math.min(y + 12, height - probeHeight)), probeWidth, probeHeight)
		probeLine:SetPos((index - 1)/(graphLength - 1)*width)
		probeLine:Show()
		probe:Show()
		probe:BringToFront()
	end
	HideProbe()
end

local function drawIntervals(statistic, graphMin, graphMax)
	for i = 1, 4 do
		local line = Chili.Line:New{
			parent = graphPanel,
			x = 0,
			bottom = (0.997*(i)/5*100 - 0.8) .. "%",
			height = 0,
			width = "100%",
		}
		if graphMin and graphMax then
			local value = ((graphMax - graphMin)*i)/5 + graphMin
			if statistic and labelScaleFunc[statistic] then
				value = labelScaleFunc[statistic](value)
			else
				value = numFormat(value)
			end
			local label = Chili.Label:New{
				parent = graphPanel,
				x = 5,
				bottom = (i/5*100 + 1) .. "%",
				width = "100%",
				caption = value,
				objectOverrideFont = WG.GetFont(),
			}
			label:BringToFront()
		end
	end
	if graphMin and graphMin < 0 then
		local line = Chili.Line:New{
			parent = graphPanel,
			x = 0,
			bottom = (0.997*(-graphMin/(graphMax - graphMin))*100 - 0.8) .. "%",
			height = 0,
			width = "100%",
			borderColor = {1,1,1,0.4}
		}
	end
end

local getEngineArrays = function(statNameData, caption) end

local function SetHighlightedTeam(teamID)
	if highlightedTeamId == teamID then
		highlightedTeamId = false
	else
		highlightedTeamId = teamID
	end
	if curGraph.statNameData then
		graphPanel:ClearChildren()
		lineLabels:ClearChildren()
		getEngineArrays(curGraph.statNameData,curGraph.caption)
	end
end

local function SetHighlightedAllyTeam(allyTeamID)
	if highlightedAllyTeamId == allyTeamID then
		highlightedAllyTeamId = false
	else
		highlightedAllyTeamId = allyTeamID
	end
	if curGraph.statNameData then
		graphPanel:ClearChildren()
		lineLabels:ClearChildren()
		getEngineArrays(curGraph.statNameData,curGraph.caption)
	end
end

-- This is broken.
--
-- It sets the label's new position in absolute pixels instead of percent, which means
-- that the label is now in a fixed position; if you resize the window, the repositioned
-- label moves out of place relative to the graph. And if you resize the window enough,
-- the repositioned label may move outside the window, creating scrollbars and bogus
-- blank space below the graphs.
--
-- It could set the new position using percentages, but then the problem arises that
-- the adjustment is in pixels (11 pixels, the height of the text), so you have to convert
-- that to percent. You could figure out what that is using adjustment_pct = 11 / parent_window_height,
-- but the parent window height is defined as 100%, and if you query the parent window
-- for its height, it returns it in pixels... but with the wrong value.
--
-- So for now I'm just commenting this out. Even besides the scrollbar issue, it was never
-- working right before - it couldn't correctly deal with multiple overlapping labels.
-- Shouldn't be a problem; overlapping labels are rare, and not that big a deal when
-- they do happen.
--
--[[
local function fixLabelAlignment()
	local doAgain
	for a = 1, #lineLabels.children do
		for b = 1, #lineLabels.children do
			if lineLabels.children[a] ~= lineLabels.children[b] then
				if lineLabels.children[a].y >= lineLabels.children[b].y and lineLabels.children[a].y < lineLabels.children[b].y+11 then
					lineLabels.children[a]:SetPos(0, lineLabels.children[b].y+11)
					doAgain = false
				end
			end
		end
	end
	if doAgain then
		fixLabelAlignment()
	end
end
--]]

local function SetButtonSelected(button, isSelected)
	if isSelected then
		button.backgroundColor = SELECT_BUTTON_COLOR
		button.focusColor = SELECT_BUTTON_FOCUS_COLOR
	else
		button.backgroundColor = BUTTON_COLOR
		button.focusColor = BUTTON_FOCUS_COLOR
	end
	button:Invalidate()
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
--draw graphs

--Total package of graph: Draws graph and labels for each nonSpec player
local function drawGraph(graphArray, statistic, graphMin, graphMax, teamID, team_num, isHighlighted, probeLines)
	if #graphArray == 0 then
		return
	end
	
	local r,g,b,a = Spring.GetTeamColor(
		usingAllyteams
		and ((not Spring.GetSpectatingState() and teamID == Spring.GetMyAllyTeamID()) and Spring.GetMyTeamID() or Spring.GetTeamList(teamID)[1])
		or teamID
	)
	local teamColor = {r,g,b,a}
	local teamColorDark = {r*0.32,g*0.32,b*0.32,a}
	local endValue = graphArray[#graphArray]
	local lineLabel = labelScaleFunc[statistic] and labelScaleFunc[statistic](endValue) or numFormat(endValue)

	local name = ""
	if usingAllyteams then
		name = Spring.GetGameRulesParam("allyteam_long_name_" .. teamID)
	else
		name = teamNames[teamID] or "???"
	end
	probeLines[#probeLines + 1] = {teamID = teamID, name = name, color = teamColor, values = graphArray}

	--gets vertex's from array and plots them
	local drawLine = function()
		for i = 1, #graphArray do
			local ordinate = graphArray[i]
			gl.Vertex((i - 1)/(#graphArray - 1), 0.9975 - (ordinate - graphMin)/(graphMax - graphMin))
		end
	end

	--adds value to end of graph
	local label1 = Chili.Label:New{
		parent = lineLabels,
		y = (math.min(99, math.max(2, (1 - (graphArray[#graphArray] - graphMin)/(graphMax - graphMin)) * 100, 2)) - 1 .. "%"),
		bottom = 1,
		width = "100%",
		caption = lineLabel,
		font = {color = (isHighlighted and teamColor) or teamColorDark},
	}

	--adds player to Legend
	if team_num then
		local label2 = Chili.Button:New{
			parent = graphPanel,
			x = 40 + 230*math.floor((team_num - 1)/TEAM_WRAP), y = ((team_num - 1)%TEAM_WRAP)*20 + 16,
			width = 230,
			height = 20,

			borderColor     = {0, 0, 0, 0},
			borderColor2    = {0, 0, 0, 0},
			backgroundColor = {0, 0, 0, 0},
			caption = name,
			align= "left",
			alignPadding = 0.08,
			font = {color = (isHighlighted and teamColor) or teamColorDark},
			noClickThrough = true,
			OnMouseOver = {function() UpdateProbe() end},
			OnMouseMove = {function() UpdateProbe() end},
			OnMouseOut = {function() HideProbe() end},
			OnClick = {
				function(...)
					if usingAllyteams then
						SetHighlightedAllyTeam(teamID)
					else
						SetHighlightedTeam(teamID)
					end
				 end
			}
		}
	end

	--creates graph element
	local graph = Chili.Control:New{
		parent  = graphPanel,
		x       = 0,
		y       = 0,
		height  = "100%",
		width   = "100%",
		padding = {0,0,0,0},
		drawcontrolv2 = true,
		DrawControl = function (obj)
			local x = obj.x
			local y = obj.y
			local w = obj.width
			local h = obj.height

			gl.PushMatrix()
			gl.Translate(x, y, 0)
			gl.Scale(w, h, 1)
			gl.LineWidth((isHighlighted and 3) or 2)
			if isHighlighted then
				gl.Color(teamColor)
			else
				gl.Color(teamColorDark)
			end
			gl.BeginEnd(GL.LINE_STRIP, drawLine)
			gl.LineWidth(1)
			gl.PopMatrix()
		end
	}
	
	return graph, label1
end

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
					if hiddenStats[statistic] and (gameOver or (spectating and specFullView)) then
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

getEngineArrays = function(statNameData, labelCaption)
	UpdateProbe = function() end
	HideProbe = function() end
	local teams = Spring.GetTeamList()
	local graphLength = Spring.GetGameRulesParam("gameover_historyframe") or (Spring.GetTeamStatsHistory(Spring.GetMyTeamID()) - 1)
	local generalHistory = Spring.GetTeamStatsHistory(Spring.GetMyTeamID(), 0, graphLength)
	local totalTime = Spring.GetGameRulesParam("gameover_second")
		or (generalHistory and generalHistory[graphLength] and generalHistory[graphLength]["time"])
		or 0

	--Applies label of the selected graph at bottom of window
	local statistic = statNameData
	curGraph.statNameData = statNameData
	if type(statNameData) ~= "string" then
		local statIndex = usingAllyteams and 1 or 2
		statistic = statNameData[statIndex][1]
		labelCaption = statNameData[statIndex][2]
	end
	
	curGraph.caption = labelCaption
	graphLabel:SetCaption(labelCaption)
	graphTime:SetCaption("Total Time: " .. formatTime(totalTime))
	-- If there's not at least two data points then don't draw the graph, labels, intervals, or players
	if graphLength < 2 then
		Chili.Label:New{
			parent = graphPanel,
			x = "10%",
			y = "30%",
			width = "80%",
			height = "100%",
			caption = "No Data",
			align = "center",
			textColor = {1,1,0,1},
			objectOverrideFont = WG.GetFont(fontsize),
		}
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
	
	local highlightID = (usingAllyteams and highlightedAllyTeamId)
	if not usingAllyteams then
		highlightID = highlightedTeamId
	end
	
	local probeLines = {}
	for teamID, v in pairs(teamScores) do
		if teamID ~= gaia and teamID ~= highlightID then
			drawGraph(v, statistic, graphMin, graphMax*1.005, teamID, TeamToPosition(teamID), not highlightID, probeLines)
		end
	end
	if highlightID then
		local graph, label = drawGraph(teamScores[highlightID], statistic, graphMin, graphMax*1.005, highlightID, TeamToPosition(highlightID), true, probeLines)
		if graph then
			graph:BringToFront()
		end
		if label then
			label:BringToFront()
		end
	end

	-- Commented out for now because it's broken; see above
	-- fixLabelAlignment()

	graphPanel:Invalidate()
	graphPanel:UpdateClientArea()
	drawIntervals(statistic, graphMin, graphMax)
	MakeProbe(probeLines, statistic, graphLength, generalHistory, totalTime)
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
--setup

function makePanel()
	Chili = WG.Chili
	local selW = 140

	window0 = Chili.Control:New {
		x = "0",
		y = "0",
		width = "100%",
		height = "100%",
		padding = {0,0,0,4},
		buttonPressed = 1,
	}
	lineLabels = Chili.Control:New {
		parent = window0,
		y = 0,
		right = 0,
		bottom = 40,
		width = 35,
		padding = {0,0,0,0},
	}
	graphSelect	= Chili.StackPanel:New {
		parent = window0,
		minHeight = 70,
		x = 0,
		y = 0,
		width = selW,
		height = "100%",
		padding = {0,0,0,0},
		itemMargin = {0,0,0,0},
		resizeItems = true,
		weightedResize = true,
	}
	graphPanel = Chili.Panel:New {
		parent = window0,
		x = selW + 4,
		right = 40,
		y = 0,
		bottom = 40,
		padding = {2, 2, 2, 2},
		hitTestAllowEmpty = true,
		OnMouseOver = {function() UpdateProbe() end},
		OnMouseMove = {function() UpdateProbe() end},
		OnMouseOut = {function() HideProbe() end},
	}
	graphLabel = Chili.Label:New {
		parent = window0,
		caption = "",
		x = "20%",
		bottom = 5,
		width = "70%",
		height = 30,
		align = "center",
		autosize = true,
		objectOverrideFont = WG.GetFont(30),
	}
	graphTime = Chili.Label:New {
		parent = window0,
		bottom = 25,
		right = 50,
		width = 50,
		height = 10,
		caption = "",
		objectOverrideFont = WG.GetFont(),
	}

	drawIntervals()
	graphPanel:Invalidate()
	graphPanel:UpdateClientArea()

	window0.graphButtons = {}
	local gb_i = 1
	for i = 1, #buttongroups do
		local group = buttongroups[i][2]
		local grouppanel = Chili.Panel:New {
			parent = graphSelect,
			weight = #group + 0.7,
			padding = {1,1,1,1},
		}
		local grouplabel = Chili.Label:New {
			parent = grouppanel,
			x = 5,
			y = 3,
			caption = buttongroups[i][1],
			objectOverrideFont = WG.GetSpecialFont(16, "yellow", {color = {1,1,0,1}}),

		}
		local groupstack = Chili.StackPanel:New {
			parent = grouppanel,
			x = 0,
			y = 16,
			bottom = 0,
			width = "100%",
			itemMargin = {1,1,1,2},
			resizeItems = true,
		}
		for j = 1, #group do
			local gb_il = gb_i -- even more local instance than gb_i
			window0.graphButtons[gb_i] = Chili.Button:New {
				statNameData = group[j][1],
				caption = group[j][2],
				tooltip = group[j][3],
				parent = groupstack,
				objectOverrideFont = WG.GetFont(),
				OnClick = {
					function(obj)
						if window0.buttonPressed then
							SetButtonSelected(window0.graphButtons[window0.buttonPressed], false)
						end
						window0.buttonPressed = gb_il -- has to be the very local one
						SetButtonSelected(obj, true)
						graphPanel:ClearChildren()
						lineLabels:ClearChildren()
						getEngineArrays(obj.statNameData,obj.caption)
					end
				}
			}
			gb_i = gb_i + 1
		end
	end
	BUTTON_COLOR = window0.graphButtons[1].backgroundColor
	BUTTON_FOCUS_COLOR = window0.graphButtons[1].focusColor

	local allyToggle = Chili.Checkbox:New {
		parent = window0,
		noFont = true,
		right = 32, bottom = 2,
		checked = usingAllyteams,
		OnClick = {
			function()
				usingAllyteams = not usingAllyteams
				if curGraph.statNameData then
					graphPanel:ClearChildren()
					lineLabels:ClearChildren()
					getEngineArrays(curGraph.statNameData, curGraph.caption)
				end
			end
		}
	}

	local allyToggleLabel = Chili.Label:New {
		parent = window0,
		caption = "Teams",
		bottom = 5, right = 50,
		width = 50, height = 10,
		align = "right",
		objectOverrideFont = WG.GetFont(),
	}

	return window0
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
--callins

function widget:Initialize()
	WG.MakeStatsPanel = makePanel

	local teams = Spring.GetTeamList()
	for i = 1, #teams do
		local teamID = teams[i]
		local _, playerID, _, isAI = Spring.GetTeamInfo(teamID, false)
		local name
		if isAI then
			name = select(2, Spring.GetAIInfo(teamID))
		else
			name = Spring.GetPlayerInfo(playerID, false)
		end
		teamNames[teamID] = name
	end
end

function widget:GameOver()
	gameOver = true
end

function widget:GameFrame(n)
	-- remember people's names in case they leave
	if n > 0 then
		local teams	= Spring.GetTeamList()
		for i = 1, #teams do
			local teamID = teams[i]
			playerNames[teamID] = Spring.GetPlayerInfo(select(2, Spring.GetTeamInfo(teamID, false)), false)
		end
		widgetHandler:RemoveCallIn("GameFrame")
	end
end

