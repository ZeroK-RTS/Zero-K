--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function widget:GetInfo()
  return {
    name      = "RmlUi Attrition Counter",
    desc      = "Shows a counter that keeps track of player/team kills/losses. (RmlUi port of Chili Attrition Counter)",
    author    = "Anarchid, Klon",
    date      = "Dec 2012, Aug 2015",
    license   = "GPL",
    layer     = -10,
    enabled   = false
  }
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

VFS.Include("LuaRules/Configs/constants.lua")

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

local rmlContext, document, dm
local windowVisible = true

local MODEL_NAME = "zk_attrition_counter"
local DOC_PATH = "LuaUI/Widgets/rmlui/attrition_counter.rml"

local grey_css = "rgba(128,128,128,255)"
local blue_css = "rgba(51,51,255,255)"
local white_css = "rgba(255,255,255,255)"

local model = {
	rate_text = '---',
	rate_color = grey_css,
	self_name = '',
	self_name_color = white_css,
	other_name = '',
	other_name_color = white_css,
	own_units = 0,
	own_metal = '/ 0',
	other_units = 0,
	other_metal = '/ 0',
	self_tip = '',
	other_tip = '',
}

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local abs = math.abs
local floor = math.floor
local Echo = Spring.Echo

local GetUnitHealth = Spring.GetUnitHealth
local GetTeamColor = Spring.GetTeamColor
local GetTeamInfo = Spring.GetTeamInfo
local GetPlayerInfo = Spring.GetPlayerInfo

local spectating = Spring.GetSpectatingState()

local global_command_button

local gaiaTeam
local myTeam
local myAllyTeam
local enemyAllyTeam

local h = 0.00000001

local teams = {
	--	[teamID] = {
	--		lostUnits = <number>
	--		lostMetal = <number>
	--		rate = (allyTeams[other].lostMetal / #allyTeams[other].teamIDs) / lostMetal : <number> -- unused
	--		friendAllyTeamID = teamID <number>
	--		enemyAllyTeamID = teamID <number>
	--		color = {R,G,B,A} <table<number, ..., string>>
	--		name = playername <string>
}setmetatable(teams, {__index = function (t, k) rawset(t, k, {lostUnits = 0, lostMetal = h, rate = -1}); return t[k] end})

local allyTeams = {
	--	[allyTeamID] = {
	--		lostUnits = <number>
	--		lostMetal = <number>
	--		rate = allyTeams[other].lostMetal / lostMetal : <number>
	--		teamIDs = { <number>  teamID = true, ... }
	--		color = {R,G,B,A}
	--		name = allyteam# or playername <string>
	--		numPlayers = <number>
	--		highestElo = teamID <number>
	--      name = <string>
}setmetatable(allyTeams, {__index = function (t, k) rawset(t, k, {lostUnits = 0, lostMetal = h, rate = -1, numPlayers = 0, teamIDs = {}}); return t[k] end}) --

local frame = 0
local doUpdate = false

------------------------------------------------------------------------------------------------------------------------------------
--------------- local functions
------------------------------------------------------------------------------------------------------------------------------------

local function RgbToCss(c)
	if not c then
		return white_css
	end
	return "rgba(" .. floor(c[1]*255) .. "," .. floor(c[2]*255) .. "," .. floor(c[3]*255) .. "," .. floor((c[4] or 1)*255) .. ")"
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
	local caption
	if rate < 0 then caption = 'N/A'; dm.rate_color = grey_css
	elseif rate > 9.99 then caption = 'PWN!'; dm.rate_color = blue_css
	else
		caption = tostring(floor(rate*100))..'%'
		dm.rate_color = RgbToCss({
			cap(3-rate*2),
			cap(2*rate-1),
			cap((rate-2) / 2),
			1})
	end

	dm.rate_text = caption

	dm.own_units = allyTeams[enemyAllyTeam].lostUnits
	dm.own_metal = '/ '..floor(allyTeams[enemyAllyTeam].lostMetal)

	dm.other_units = allyTeams[myAllyTeam].lostUnits
	dm.other_metal = '/ '..floor(allyTeams[myAllyTeam].lostMetal)
end

local function UpdateTooltips()
	local at = allyTeams[myAllyTeam]
	local ttip = at.name..'\n\n'..'Units Lost: \t\t\t'..floor(at.lostUnits)
		..'\nMetal Lost: \t\t\t'..floor(at.lostMetal)..'\n\n\nLost Units / Metal by Player:\n\n'
	for team, _ in pairs (at.teamIDs) do
		local t = teams[team]
		ttip = ttip..(t.name or 'Unnamed Player')..':  '..floor(t.lostUnits)..' / '..floor(t.lostMetal).."\n"
	end
	dm.self_tip = ttip

	at = allyTeams[enemyAllyTeam]
	ttip = at.name..'\n\n'..'Units Lost: \t\t\t'..floor(at.lostUnits)
		..'\nMetal Lost: \t\t\t'..floor(at.lostMetal)..'\n\n\nLost Units / Metal by Player:\n\n'
	for team, _ in pairs (at.teamIDs) do
		local t = teams[team]
		ttip = ttip..(t.name or 'Unnamed Player')..':  '..floor(t.lostUnits)..' / '..floor(t.lostMetal).."\n"
	end
	dm.other_tip = ttip
end

local function UpdateRates()
	local friendTeam = allyTeams[myAllyTeam]
	local enemyTeam = allyTeams[enemyAllyTeam]

	friendTeam.rate = enemyTeam.lostMetal / friendTeam.lostMetal
	enemyTeam.rate = friendTeam.lostMetal / enemyTeam.lostMetal
end

------------------------------------------------------------------------------------------------------------------------------------
--------------- widget: functions
------------------------------------------------------------------------------------------------------------------------------------

local function languageChanged ()
	if global_command_button then
		global_command_button.tooltip = WG.Translate("interface", "toggle_attrition_counter_name") .. "\n\n" .. WG.Translate("interface", "toggle_attrition_counter_desc")
	end
	-- todo: translate the rest of the widget as well
end

function widget:Initialize()
	if not RmlUi then
		widgetHandler:RemoveWidget(self)
		return
	end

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

	rmlContext = RmlUi.GetContext("shared")
	dm = rmlContext:OpenDataModel(MODEL_NAME, model)
	if not dm then
		Spring.Log(widget:GetInfo().name, LOG.ERROR, "failed to open data model")
		widgetHandler:RemoveWidget(self)
		return
	end

	model.self_name = allyTeams[myAllyTeam].name
	if dm then dm:__SetDirty("self_name") end
	model.self_name_color = RgbToCss(allyTeams[myAllyTeam].color)
	if dm then dm:__SetDirty("self_name_color") end
	model.other_name = allyTeams[enemyAllyTeam].name
	if dm then dm:__SetDirty("other_name") end
	model.other_name_color = RgbToCss(allyTeams[enemyAllyTeam].color)
	if dm then dm:__SetDirty("other_name_color") end

	document = rmlContext:LoadDocument(DOC_PATH, widget)
	if not document then
		Spring.Log(widget:GetInfo().name, LOG.ERROR, "failed to load document")
		widgetHandler:RemoveWidget(self)
		return
	end
	document:Show()
	windowVisible = true

	UpdateTooltips()

	WG.InitializeTranslation (languageChanged, GetInfo().name)

	if WG.GlobalCommandBar then
		local function ToggleWindow()
			if document then
				windowVisible = not windowVisible
				if windowVisible then
					document:Show()
				else
					document:Hide()
				end
			end
		end
		global_command_button = WG.GlobalCommandBar.AddCommand("LuaUI/Images/AttritionCounter/Skull.png", "", ToggleWindow)
	end
end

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

local deadUnits = {} -- in spec mode UnitDestroyed would sometimes be called twice for the same unit, so we need to prevent it from counting twice
local capturedUnits = {} -- UnitTaken doesn't seem to have the luxury of reading capture_controller when unit is returned to owner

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

	local team = teams[teamID]
	team.lostUnits = team.lostUnits + 1
	team.lostMetal = team.lostMetal + worth

	local allyTeam = allyTeams[team.friendlyAllyTeam]
	allyTeam.lostUnits = allyTeam.lostUnits + 1
	allyTeam.lostMetal = allyTeam.lostMetal + worth

	doUpdate = true
end
