local version = 2.131
function widget:GetInfo()
  return {
    name      = "RmlUi Attrition Counter",
    desc      = "Shows a counter that keeps track of player/team kills/losses (RmlUi version of Attrition Counter)",
    author    = "Anarchid, Klon, Sparkezel",
    date      = "Dec 2012, Aug 2015",
    license   = "GPL",
    layer     = -10,
    enabled   = false,
    replaces  = "Attrition Counter",
  }
end

include("colors.lua")
VFS.Include("LuaRules/Configs/constants.lua")

local RmlWindow = VFS.Include("LuaUI/Headers/rmlui/window.lua")
local GetLeftRightAllyTeamIDs = VFS.Include("LuaUI/Headers/allyteam_selection_utilities.lua")

options_path = 'Settings/HUD Panels/Extras/Attrition Counter'
options_order = {'updateFrequency'}
options = {
	updateFrequency = { -- fixme: this setting should die and the counters should update if and only if needed
		name = "Update every N Frames",
		type = 'number',
		min = 1,
		max = 150,
		value = 10,
		step = 1,
	},
}

local blue = {.2,.2,1,1}

local abs = math.abs
local floor = math.floor
local Echo = Spring.Echo

local GetUnitHealth = Spring.GetUnitHealth
local GetTeamColor = Spring.GetTeamColor
local GetTeamInfo = Spring.GetTeamInfo
local GetPlayerInfo = Spring.GetPlayerInfo
local UnitDestroyed = Spring.UnitDestroyed -- (unitID, unitDefID, unitTeam, attackerID, attackerDefID, attackerTeam)

local spectating = Spring.GetSpectatingState();

local WINDOW_HEIGHT = 65

local window
local global_command_button

local tooltips = {
	["own-units"] = "Units Destroyed",
	["own-metal"] = "Metal Value Destroyed",
	["other-units"] = "Units Destroyed",
	["other-metal"] = "Metal Value Destroyed",
}

local myTeam
local myAllyTeam
local gaiaTeam
local enemyAllyTeam

local h = 0.00000001

local teams = {
	--	[teamID] = {
	--		lostUnits = <number>
	--		lostMetal = <number>
	-- 		rate = (allyTeams[other].lostMetal / #allyTeams[other].teamIDs) / lostMetal : <number> -- unused
	--		friendAllyTeamID = teamID <number>
	--		enemyAllyTeamID = teamID <number>
	--		color = {R,G,B,A} <table<number, ..., string>>
	--		name = playername <string>
}setmetatable(teams, {__index = function (t, k) rawset(t, k, {lostUnits = 0, lostMetal = h, rate = -1}); return t[k] end})

local allyTeams = {
	--	[allyTeamID] = {
	--		lostUnits = <number>
	--		lostMetal = <number>
	-- 		rate = allyTeams[other].lostMetal / lostMetal : <number>
	--		teamIDs = { <number>  teamID = true, ... }
	--		color = {R,G,B,A}
	--		name = allyteam# or playername <string>
	--		numPlayers = <number>
	--		highestElo = teamID <number>
	--      name = <string>
}setmetatable(allyTeams, {__index = function (t, k) rawset(t, k, {lostUnits = 0, lostMetal = h, rate = -1, numPlayers = 0, teamIDs = {}}); return t[k] end}) --

local frame = 0 -- options.updateFrequency.value
local doUpdate = false

local deadUnits = {} -- in spec mode UnitDestroyed would sometimes be called twice for the same unit, so we need to prevent it from counting twice
local capturedUnits = {} -- UnitTaken doesn't seem to have the luxury of reading capture_controller when unit is returned to owner


------------------------------------------------------------------------------------------------------------------------------------
--------------- local functions
------------------------------------------------------------------------------------------------------------------------------------

local function rgbToString(c)
	if(c) then
		return '\255'..string.char(floor(c[1]*255))..string.char(floor(c[2]*255))..string.char(floor(c[3]*255))
	else
		return rgbToString({1,1,1,1});
	end
end

local function cap (x) return math.max(math.min(x,1),0) end

local function GetTeamName(teamID)
	local _,leader,_,isAI,_,allyTeamID = Spring.GetTeamInfo(teamID, false)
	if teamID == gaiaTeamID then
		return "gaia"
	else
		local name = "player";
		if isAI then
			_,name = Spring.GetAIInfo(teamID)
		else
			name = GetPlayerInfo(leader, false)
		end
		return name;
	end
end

local function GetOpposingAllyTeams()
	local gaiaAllyTeamID = select(6, Spring.GetTeamInfo(Spring.GetGaiaTeamID(), false))
	local returnData = {}
	local allyTeamList = GetLeftRightAllyTeamIDs()
	for i = 1, #allyTeamList do
		local allyTeamID = allyTeamList[i]

		local teamList = Spring.GetTeamList(allyTeamID)
		if allyTeamID ~= gaiaAllyTeamID and #teamList > 0 then

			local name = Spring.GetGameRulesParam("allyteam_long_name_" .. allyTeamID)
			if string.len(name) > 10 then
				name = Spring.GetGameRulesParam("allyteam_short_name_" .. allyTeamID)
			end

			returnData[#returnData + 1] = {
				allyTeamID = allyTeamID, -- allyTeamID for the team
				name = name, -- Large display name of the team
				teamID = teamList[1], -- representitive teamID
				color = {Spring.GetTeamColor(teamList[1])} or {1,1,1,1}, -- color of the teams text (color of first player)
			}
		end
	end

	if #returnData ~= 2 then
		return
	end
	
	return returnData
end

local function UpdateCounters()
	local rate = allyTeams[myAllyTeam].rate
	local caption, color
	if rate > 9.99 then
		caption = 'PWN!'
		color = blue
	else
		caption = tostring(floor(rate*100))..'%'
		color = {
			cap(3-rate*2),
			cap(2*rate-1),
			cap((rate-2) / 2),
			1}
	end
	window:SetText("rate", caption)
	window:SetStyle("rate", "color", RmlWindow.ToColor(color))
	
	window:SetText("own-units-text", allyTeams[enemyAllyTeam].lostUnits)
	window:SetText("own-metal-text", '/ '..floor(allyTeams[enemyAllyTeam].lostMetal))
	
	window:SetText("other-units-text", allyTeams[myAllyTeam].lostUnits)
	window:SetText("other-metal-text", ' / '..floor(allyTeams[myAllyTeam].lostMetal))
end


local function UpdateTooltips()
	local at = allyTeams[myAllyTeam]
	local ttip = rgbToString(at.color)..at.name..'\n\008Units Lost:        '..floor(at.lostUnits)
		..'\nMetal Lost:        '..floor(at.lostMetal)..'\nLost Units / Metal by Player:'
	for team, _ in pairs (at.teamIDs) do
		local t = teams[team]
		ttip = ttip..'\n'..rgbToString(t.color)..(t.name or 'Unnamed Player')..'\008'..':  '..floor(t.lostUnits)..' / '..floor(t.lostMetal)
	end
	tooltips["name-self"] = ttip
	
	at = allyTeams[enemyAllyTeam]
	ttip = rgbToString(at.color)..at.name..'\n\008Units Lost:        '..floor(at.lostUnits)
		..'\nMetal Lost:        '..floor(at.lostMetal)..'\nLost Units / Metal by Player:'
	for team, _ in pairs (at.teamIDs) do
		local t = teams[team]
		ttip = ttip..'\n'..rgbToString(t.color)..(t.name or 'Unnamed Player')..'\008'..':  '..floor(t.lostUnits)..' / '..floor(t.lostMetal)
	end
	tooltips["name-other"] = ttip
end


local function UpdateRates()
	local friendTeam = allyTeams[myAllyTeam]
	local enemyTeam = allyTeams[enemyAllyTeam]
	
	-- player vs enemy team average. the information is largely misleading as no connection to players' individual kills can be made
	-- -> players with no activity at all will show good rates, more active players will show bad rates even when possibly making cost
	--[[
	for i, _ in pairs(teams) do
		enemyTeam = allyTeams[teams[i].enemyAllyTeam]
		teams[i].rate = enemyTeam.lostMetal / (enemyTeam.numPlayers * teams[i].lostMetal)
		
	end
	--]]
	
	-- The total can fall to 0 when captured units return.
	local friendLost = math.max(h, friendTeam.lostMetal)
	local enemyLost = math.max(h, enemyTeam.lostMetal)
	friendTeam.rate = enemyLost / friendLost
	enemyTeam.rate = friendLost / enemyLost
end

-- The Chili and the RmlUi version of this widget pass this on when one replaces the other.
local function SaveCounts()
	WG.AttritionCounts = {
		drawFrame = Spring.GetDrawFrame(),
		teams = teams,
		allyTeams = allyTeams,
		deadUnits = deadUnits,
		capturedUnits = capturedUnits,
		isHidden = window and not window.visible,
	}
end

local function LoadCounts()
	local counts = WG.AttritionCounts
	WG.AttritionCounts = nil
	if not counts or counts.drawFrame ~= Spring.GetDrawFrame() then
		return
	end
	for teamID, team in pairs(counts.teams) do
		teams[teamID].lostUnits, teams[teamID].lostMetal = team.lostUnits, team.lostMetal
	end
	local hasLosses = false
	for allyTeamID, allyTeam in pairs(counts.allyTeams) do
		allyTeams[allyTeamID].lostUnits, allyTeams[allyTeamID].lostMetal = allyTeam.lostUnits, allyTeam.lostMetal
		hasLosses = hasLosses or allyTeam.lostUnits > 0
	end
	deadUnits, capturedUnits = counts.deadUnits, counts.capturedUnits
	if counts.isHidden then
		window:SetVisibility(false)
	end
	if hasLosses then
		UpdateRates()
		UpdateCounters()
	end
end


------------------------------------------------------------------------------------------------------------------------------------
--------------- widget: functions
------------------------------------------------------------------------------------------------------------------------------------

local function languageChanged ()
	if global_command_button then
		global_command_button.tooltip = WG.Translate("interface", "toggle_attrition_counter_name") .. "\n\n" .. WG.Translate("interface", "toggle_attrition_counter_desc")
		global_command_button:Invalidate()
	end
	-- todo: translate the rest of the widget as well
end

function widget:Initialize()
	--[[ in the original design, "own" team was supposed to be on the left,
	     but when speccing it's better to put the geographical left there ]]
	if spectating then
		myAllyTeam = GetLeftRightAllyTeamIDs()[1]
	else
		myAllyTeam = Spring.GetMyAllyTeamID()
	end
	myTeam = Spring.GetMyTeamID()
	gaiaTeam = Spring.GetGaiaTeamID()

	local _teams = Spring.GetTeamList()
	local opposingTeams = GetOpposingAllyTeams();

	if(opposingTeams) then
		for i,td in pairs(opposingTeams) do
			allyTeams[td.allyTeamID].color = td.color;
			allyTeams[td.allyTeamID].name = td.name;
			allyTeams[td.allyTeamID].numPlayers = td.name;
			
			if(myAllyTeam ~= td.allyTeamID) then enemyAllyTeam = td.allyTeamID end
		end
		
		for i, t in pairs(_teams) do
			local _,leader,_,isAI,_,allyTeamID = Spring.GetTeamInfo(t, false)
			local elo = 0;
			
			allyTeams[allyTeamID].teamIDs[t] = true;
			teams[t].name = GetTeamName(t);
			teams[t].friendlyAllyTeam = allyTeamID;
			teams[t].enemyAllyTeam = (allyTeamID == myAllyTeam and enemyAllyTeam or myAllyTeam);
			
			if(isAI) then
				elo = 1000;
			else
				local keys = select(10,GetPlayerInfo(leader));
				elo = (keys and keys.elo) or 1000;
			end
			
			teams[t].elo = elo;
			
			if allyTeams[allyTeamID].highestElo then
				if elo > teams[allyTeams[allyTeamID].highestElo].elo then
					allyTeams[allyTeamID].highestElo = teamID
				end
			else
				allyTeams[allyTeamID].highestElo = teamID
			end
		end
	else
		Echo("<AttritionCounter>: unsupported team configuration (FFA?), disabling");
		widgetHandler:RemoveWidget()
		return
	end
	
	if not CreateWindow() then
		widgetHandler:RemoveWidget()
		return
	end
	LoadCounts()
	UpdateTooltips()

	WG.InitializeTranslation (languageChanged, GetInfo().name)
end


function widget:Shutdown()
	SaveCounts()
	WG.ShutdownTranslation(GetInfo().name)
	if global_command_button then
		global_command_button:Hide()
	end
end

-- Clicks go through the window, so RmlUi does not know which text is under the mouse.
local function GetHoveredTooltip()
	local mx, my = Spring.GetMouseState()
	local _, vsy = Spring.Orig.GetViewSizes()
	my = vsy - my
	for id, tooltip in pairs(tooltips) do
		local element = window:GetElement(id)
		local x, y = mx - element.absolute_left, my - element.absolute_top
		if x >= 0 and y >= 0 and x < element.offset_width and y < element.offset_height then
			return tooltip
		end
	end
end

function widget:Update()
	if window.visible then
		window:SetTooltip("", GetHoveredTooltip())
	end
end

function widget:GameFrame(n)
	frame = frame - 1
	if frame <= 0 and doUpdate or frame <= - 3000 then -- force update every so and so many seconds
		frame = options.updateFrequency.value
		UpdateRates()
		UpdateCounters()
		UpdateTooltips()
		doUpdate = false
	end
end


local function UnitTransfered(unitID, unitDefID, oldTeamID, newTeamID)
	-- check if transfer is due to mind control
	local captureController = Spring.GetUnitRulesParam(unitID,"capture_controller");
	if captureController == nil or captureController == -1 then
		-- unit is not presently mind controlled
		if capturedUnits[unitID] and capturedUnits[unitID] == unitDefID then
			-- unit was freed crom capture - refund score
			capturedUnits[unitID] = nil;
			local buildProgress = select(5, GetUnitHealth(unitID))
			local worth = Spring.Utilities.GetUnitCost(unitID, unitDefID) * buildProgress
			local team = teams[newTeamID]
			team.lostUnits = team.lostUnits - 1
			team.lostMetal = team.lostMetal - worth
			
			local allyTeam = allyTeams[team.friendlyAllyTeam]
			allyTeam.lostUnits = allyTeam.lostUnits - 1
			allyTeam.lostMetal = allyTeam.lostMetal - worth
			
			doUpdate = true
		end
	else
		-- transfers of presently captured units are ignored; they are already dead to us
		if not (capturedUnits[unitID] and capturedUnits[unitID] == unitDefID) then
			-- unit has now become mind-controlled for the first time; oldTeamID lost it
			capturedUnits[unitID] = unitDefID; -- verify unitdef in case of ID recycling
			local buildProgress = select(5, GetUnitHealth(unitID))
			local worth = Spring.Utilities.GetUnitCost(unitID, unitDefID) * buildProgress
			local team = teams[oldTeamID]
			team.lostUnits = team.lostUnits + 1
			team.lostMetal = team.lostMetal + worth
			
			local allyTeam = allyTeams[team.friendlyAllyTeam]
			allyTeam.lostUnits = allyTeam.lostUnits + 1
			allyTeam.lostMetal = allyTeam.lostMetal + worth
			doUpdate = true
		end
	end
end

function widget:UnitTaken(unitID, unitDefID, oldTeamID, newTeamID) --//will be executed repeatedly if there's more than 1 unit transfer
	UnitTransfered(unitID, unitDefID, oldTeamID, newTeamID);
end

function widget:UnitGiven(unitID, unitDefID, newTeamID, oldTeamID) --//will be executed repeatedly if there's more than 1 unit transfer
	UnitTransfered(unitID, unitDefID, oldTeamID, newTeamID);
end

function widget:UnitDestroyed(unitID, unitDefID, teamID, attUnitID, attDefID, attTeamID)
	
	-- if its also the same kind of unit, its safe to assume that it is the very same unit
	-- else it is most likely not the same unit but an old table entry and a re-used unitID. we just keep the entry
	-- small margin of error remains
	
	
	
	-- prevents factory-cancel from counting as kill.
	-- TODO: only count mobile units because statics are never factory-made
	local buildProgress = select(5, GetUnitHealth(unitID))
	if GetUnitHealth(unitID) > 0 and buildProgress < 1 then return end
	
	-- don't count morphed units
	local wasMorphed = Spring.GetUnitRulesParam(unitID, "wasMorphedTo");
	if wasMorphed then return end

	if teamID == gaiaTeam then return end
	
	if deadUnits[unitID] and deadUnits[unitID] == unitDefID then
		deadUnits[unitID] = nil
		return
	end
	
	capturedUnits[unitID] = nil;
	
		
	deadUnits[unitID] = unitDefID

		-- might just ignore gaia, it will set up a table for it and track its losses but nothing else will happen?
		-- not sure about the health check?

	local ud = UnitDefs[unitDefID]
	if ud.customParams.dontcount or ud.customParams.is_drone then return end
	
	-- ignore deaths of presently mind-controlled units
	local captureController = Spring.GetUnitRulesParam(unitID,"capture_controller");
	if captureController and captureController ~= -1 then return end
		
	local worth = Spring.Utilities.GetUnitCost(unitID, unitDefID) * buildProgress
	
	-- if teamID and unitID and unitDefID and teamID ~= gaiaTeam then
	local team = teams[teamID]
	team.lostUnits = team.lostUnits + 1
	team.lostMetal = team.lostMetal + worth
	
	local allyTeam = allyTeams[team.friendlyAllyTeam]
	allyTeam.lostUnits = allyTeam.lostUnits + 1
	allyTeam.lostMetal = allyTeam.lostMetal + worth
		
	doUpdate = true
		
	-- else Echo("<AttritionCounter>: missing param"..(teamID or 'teamID').." - "..(unitID or 'unitID').." - "..(unitDefID or 'UnitDefID')) return end
end


------------------------------------------------------------------------------------------------------------------------------------
--------------- layout
------------------------------------------------------------------------------------------------------------------------------------

local function SetName(id, allyTeam)
	window:SetText(id, allyTeam.name)
	window:SetStyle(id, "color", RmlWindow.ToColor(allyTeam.color))
	window:SetStyle(id, "top", allyTeam.name:find("\n") and "9.5dp" or "19.5dp")
end

function CreateWindow()
	window = RmlWindow.New(widget, {
		name = "AttritionCounter",
		document = "LuaUI/Widgets/rmlui/attrition_counter.rml",
		right = 0,
		y = "10%",
		width = 400,
		height = WINDOW_HEIGHT,
		minWidth = 250,
		minHeight = WINDOW_HEIGHT,
		dockable = true,
		dockableSavePositionOnly = true,
		draggable = false,
		resizable = false,
		tweakDraggable = true,
		tweakResizable = true,
		passClicks = true,
		OnResize = function(width, height)
			if height > WINDOW_HEIGHT then
				window:Resize(width, WINDOW_HEIGHT)
			end
		end,
	})
	if not window then
		return false
	end
	
	SetName("name-self", allyTeams[myAllyTeam])
	SetName("name-other", allyTeams[enemyAllyTeam])
	window:Show()
	
	if WG.GlobalCommandBar then
		local function ToggleWindow()
			window:SetVisibility(not window.visible)
		end
		global_command_button = WG.GlobalCommandBar.AddCommand("LuaUI/Images/AttritionCounter/Skull.png", "", ToggleWindow)
	end
	return true
end
