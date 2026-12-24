--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function widget:GetInfo()
	return {
		name	= "RmlUi News Ticker",
		desc	= "v1.012 Keeps you up to date on important battlefield events (RmlUi port of Chili News Ticker)",
		author	= "KingRaptor",
		date	= "July 26, 2009",
		license	= "GNU GPL, v2 or later",
		layer	= 0,
		enabled	= false
	}
end

VFS.Include("LuaRules/Configs/constants.lua")

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local rmlContext, document, dm

local MODEL_NAME = "zk_news_ticker"
local DOC_PATH = "LuaUI/Widgets/rmlui/news_ticker.rml"

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local soundTimeout = 0
local lastEventFrame = {}

local timerUpdate = 0
local lastMExcessEvent = 0
local lastEStallEvent = 0
local airSpotted = false
local nukeSpotted = false

local UPDATE_PERIOD = 0.03	-- seconds
local UPDATE_PERIOD_RESOURCES = 90	-- gameframes
local RESOURCE_WARNING_PERIOD = 900	-- gameframes
local MAX_EVENTS = 20
local TICKER_WIDTH = 430
local metalMap = false

local mIncome = 0

local colorRed = {1,0,0,1}
local colorOrange = {1,0.5,0,1}
local colorYellow = {1,1,0,1}
local colorGreen = {0,1,0,1}

local myTeam				= Spring.GetMyTeamID()

local Echo				= Spring.Echo
local spGetTeam			= Spring.GetUnitTeam
local spInView			= Spring.IsUnitInView
local spGetTeamRes		= Spring.GetTeamResources
local spGetLastAttacker		= Spring.GetUnitLastAttacker
local spGetMyTeamID		= Spring.GetMyTeamID
local spAreTeamsAllied		= Spring.AreTeamsAllied

local spPlaySoundFile		= Spring.PlaySoundFile

--------------------------------------------------------------------------------
--CONFIG
--------------------------------------------------------------------------------
local fontSize = 12
local labelSpacing = 15
local scrollSpeed = math.ceil(60*UPDATE_PERIOD)

local function Rgba(c)
	if not c then
		return "rgba(255,255,255,255)"
	end
	return "rgba(" .. math.floor(c[1]*255) .. "," .. math.floor(c[2]*255) .. "," .. math.floor(c[3]*255) .. "," .. math.floor((c[4] or 1)*255) .. ")"
end

local SetTickerVisiblity

local model
model = {
	events = {},
	bg_color = "rgba(255,255,255,204)",
	click_event = function(ev, i)
		local t = dm:__GetTable()
		local e = t.events[i]
		if e and e.has_pos then
			SetCameraTarget(e.pos_x, e.pos_y, e.pos_z, 1)
		end
	end,
}

options_path = 'Settings/HUD Panels/News Ticker'
options = {
	backgroundOpacity = {
		name = "Background opacity",
		type = "number",
		value = 0.8, min = 0, max = 1, step = 0.01,
		OnChange = function(self)
			model.bg_color = "rgba(255,255,255," .. math.floor((self.value or 0.7)*255) .. ")"
			if dm then dm:__SetDirty("bg_color") end
		end,
	},
	minCostMult = {
		name = "Minimum cost mult (1-20)",
		type = "number",
		value = 10, min = 1, max = 20, step = 1,
		desc = "Multiplies metal income for minimum cost of newsworthy units",
	},
	hideBar = {
		name = "Hide Bar",
		type = "bool",
		value = false,
		desc = "Hides the visible bar",
		OnChange = function(self)
			SetTickerVisiblity(not self.value)
		end
	},
	useSounds = {
		name = "Use Sounds",
		type = "bool",
		value = true,
		desc = "Voice announcements for events.",
	},

}

local timeoutConstant = 60

local sounds = {
	unitComplete = {file = "sounds/reply/advisor/unit_operational.wav"},
	structureComplete = {file = "sounds/reply/advisor/construction_complete.wav"},
	factoryIdle = {file = "sounds/reply/advisor/factory_idle.wav"},

	aircraftShotDown = {file = "sounds/reply/advisor/aircraft_shot_down.wav"},
	commanderLost = {file = "sounds/reply/advisor/commander_lost.wav"},
	buildingDestroyed = {file = "sounds/reply/advisor/building_destroyed.wav"},
	unitLost = {file = "sounds/reply/advisor/unit_lost.wav"},

	enemyAirSpotted = {file = "sounds/reply/advisor/enemy_aircraft_spotted.wav"},

	stallingMetal = {file = "sounds/reply/advisor/stall_metal.wav"},
	stallingEnergy = {file = "sounds/reply/advisor/stall_energy.wav"},

	excessMetal = {file = "sounds/reply/advisor/excess_metal.wav"},
}
for name,data in pairs(sounds) do
	data.timeout = data.timeout or timeoutConstant
end

local noMonitor = {
	[UnitDefNames.terraunit.id] = true,
}

local useDeathMinCost = true
local useCompleteMinCost = true
local logDeathInView = true
local logCompleteInView = true

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

-- add a news event - adds it to the ticker and plays a sound if needed
local function AddEvent(str, unitDefID, color, sound, pos)
	if #model.events > MAX_EVENTS then
		return
	end
	local frame = Spring.GetGameFrame()
	if unitDefID then
		if lastEventFrame[unitDefID] == frame then return end -- FIXME: stupid way of doing spam protection
		lastEventFrame[unitDefID] = frame
	end

	if not options.hideBar.value then
		local x = TICKER_WIDTH
		local lastLabel = model.events[#model.events]
		if lastLabel then
			x = math.max(x, lastLabel.x + lastLabel.w + labelSpacing)
		end

		local t = dm:__GetTable()
		t.events[#t.events + 1] = {
			text = str,
			color = Rgba(color),
			x = x,
			w = string.len(str) * fontSize/2,
			has_pos = (pos ~= nil),
			pos_x = pos and pos[1] or 0,
			pos_y = pos and pos[2] or 0,
			pos_z = pos and pos[3] or 0,
		}
		dm:__SetDirty("events")
	end

	if options.useSounds.value and soundTimeout < frame then
		if WG.Cutscene and WG.Cutscene.IsInCutscene() then
			return
		end
		local soundInfo = sounds[sound]
		if not soundInfo then return end
		spPlaySoundFile(soundInfo.file, 1, 'ui')
		soundTimeout = frame + soundInfo.timeout
	end
end

--WG.AddNewsEvent = AddEvent	-- if we ever want other widgets to use the ticker

-- scrolls events, removes the ones that run off the edge
local function ProcessLabels(dt)
	local scroll = scrollSpeed * (dt / UPDATE_PERIOD)
	local t = dm:__GetTable()
	local events = t.events
	local toRemove = {}
	for i = 1, #events do
		local label = events[i]
		label.x = label.x - scroll
		if label.x + label.w <= 0 then
			toRemove[#toRemove + 1] = i
		end
	end
	for i = #toRemove, 1, -1 do
		table.remove(events, toRemove[i])
	end
	if #toRemove > 0 then
		dm:__SetDirty("events")
	end
end

SetTickerVisiblity = function(bool)
	if document then
		if bool then
			document:Show()
		else
			document:Hide()
		end
	end
end

local function CheckSpecState()
	 if (Spring.GetSpectatingState() or Spring.IsReplay()) and (not Spring.IsCheatingEnabled()) then
		Echo("<Unit News> Spectator mode or replay. Widget removed.")
		widgetHandler:RemoveWidget()
	end
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function widget:Update(dt)
	if myTeam ~= spGetMyTeamID() then
		myTeam = spGetMyTeamID()
	end
	timerUpdate = timerUpdate + dt
	if timerUpdate > UPDATE_PERIOD then
		ProcessLabels(timerUpdate)
		timerUpdate = 0
	end
end

function widget:GameFrame(n)
	if n%UPDATE_PERIOD_RESOURCES == 0 then
		local mlevel, mstore,mpull,mincome = spGetTeamRes(myTeam, "metal")
		mstore = mstore - HIDDEN_STORAGE
		mIncome = mincome	-- global = our local
		if mstore > 0 and mlevel/mstore >= 0.95 and (not metalMap) and lastMExcessEvent + RESOURCE_WARNING_PERIOD < n then
			AddEvent("Excessing metal", nil, colorYellow, "excessMetal")
			lastMExcessEvent = n
		end
		local elevel,estore,epull,eincome = spGetTeamRes(myTeam, "energy")
		estore = estore - HIDDEN_STORAGE
		if estore > 0 and  elevel/estore <= 0.2 and lastEStallEvent + RESOURCE_WARNING_PERIOD < n  then
			AddEvent("Stalling energy", nil, colorOrange, "stallingEnergy")
			lastEStallEvent = n
		end
	end
end

function widget:UnitEnteredLos(unitID, unitTeam)
	if (not spAreTeamsAllied(unitTeam, myTeam)) then
		local unitDef = UnitDefs[Spring.GetUnitDefID(unitID)]
		local pos = {Spring.GetUnitPosition(unitID)}
		if unitDef.canFly and not airSpotted then
			AddEvent("Enemy aircraft spotted", nil, colorRed, "enemyAirSpotted", pos)
			airSpotted = true
		elseif unitDef.customParams.is_nuke and not nukeSpotted then
			AddEvent("Enemy nuke silo spotted", nil, colorRed, "enemyNukeSpotted", pos)
			nukeSpotted = true
		end
	end
end

function widget:UnitDestroyed(unitID, unitDefID, unitTeam)
	--don't report cancelled constructions etc.
	local killer = spGetLastAttacker(unitID)
	if killer == nil or killer == -1 or noMonitor[unitDefID] then return end
	local ud = UnitDefs[unitDefID]
	--don't bother player with cheap stuff
	if (spGetTeam(unitID) ~= myTeam) or (ud.metalCost < (mIncome * options.minCostMult.value) and useDeathMinCost) then return end
	--can u c me?
	if (spInView(unitID)) and (logDeathInView == false) then return end

	local pos = {Spring.GetUnitPosition(unitID)}

	local humanName = Spring.Utilities.GetHumanName(ud)
	if (ud.canFly) then AddEvent(humanName .. " shot down", unitDefID, colorRed, "aircraftShotDown", pos)
	elseif (ud.isFactory) then AddEvent(humanName .. ": factory destroyed", unitDefID, colorRed, "buildingDestroyed", pos)
	elseif (ud.customParams.commtype) then AddEvent(humanName .. ": commander lost", unitDefID, colorRed, "commanderLost", pos)
	elseif (ud.isImmobile) then AddEvent(humanName .. ": building destroyed", unitDefID, colorRed, "buildingDestroyed", pos)
	elseif (ud.modCategories.ship) or (ud.modCategories.sub) then AddEvent(humanName .. " sunk", unitDefID, colorRed, "unitLost", pos)
	elseif (ud.isBuilder) then AddEvent(humanName .. ": constructor lost", unitDefID, colorRed, "unitLost", pos)
	else AddEvent(humanName .. ": unit lost", unitDefID, colorRed, "unitLost", pos)
	end
end

function widget:UnitFinished(unitID, unitDefID, unitTeam)
	--visibility check
	if (spGetTeam(unitID) ~= myTeam) or (spInView(unitID)) and (logCompleteInView == false) then return end
	local ud = UnitDefs[unitDefID]
	-- cheap units aren't newsworthy unless they're builders
	if ((not ud.isBuilder) and (UnitDefs[unitDefID].metalCost < (mIncome * options.minCostMult.value) and useCompleteMinCost)) or noMonitor[unitDefID] then return end
	local pos = {Spring.GetUnitPosition(unitID)}

	local humanName = Spring.Utilities.GetHumanName(ud)
	if (not ud.canMove) or (ud.isFactory) then
		AddEvent(humanName .. ": construction completed", unitDefID, colorGreen, "structureComplete", pos)
	else
		AddEvent(humanName .. ": unit operational", unitDefID, colorGreen, "unitComplete", pos)
	end
end

function widget:UnitIdle(unitID, unitDefID, unitTeam)
	local ud = UnitDefs[unitDefID]
	if ud.isFactory and (spGetTeam(unitID) == myTeam) then
		local pos = {Spring.GetUnitPosition(unitID)}
		AddEvent(Spring.Utilities.GetHumanName(ud) .. ": factory idle", unitDefID, colorYellow, "factoryIdle", pos)
	end
end

function widget:TeamDied(teamID)
	local player = Spring.GetPlayerList(teamID)[1]
	-- chicken team has no players (normally)
	if player then
		local playerName = Spring.GetPlayerInfo(player, false)
		AddEvent(playerName .. ' died', nil, colorOrange)
	end
end

function widget:PlayerChanged(playerID)
	local playerName,active,isSpec,teamID = Spring.GetPlayerInfo(playerID, false)
	local _,_,isDead = Spring.GetTeamInfo(teamID, false)
	if (isSpec) then
		if not isDead then
			AddEvent(playerName .. ' resigned', nil, colorOrange)
		end
	elseif (Spring.GetDrawFrame()>120) then --// skip `changed status` message flood when entering the game
		AddEvent(playerName .. ' changed status', nil, colorYellow)
	end
end

function widget:PlayerRemoved(playerID, reason)
	local playerName,active,isSpec = Spring.GetPlayerInfo(playerID, false)
	if isSpec then return end
	if reason == 0 then
		AddEvent(playerName .. ' timed out', nil, colorOrange)
	elseif reason == 1 then
		AddEvent(playerName .. ' quit', nil, colorOrange)
	elseif reason == 2 then
		AddEvent(playerName .. ' got kicked', nil, colorOrange)
	else
		AddEvent(playerName .. ' left (unknown reason)', nil, colorOrange)
	end
end

function widget:Initialize()
	if not RmlUi then
		widgetHandler:RemoveWidget(widget)
		return
	end
	metalMap = (not Spring.GetGameRulesParam("mex_count") or Spring.GetGameRulesParam("mex_count") == -1)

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
	document:Show()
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
