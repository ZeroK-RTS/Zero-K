--------------------------------------------------------------------------------
-- RmlUi FactoryPanel
--
-- RmlUi port of Chili FactoryPanel (gui_chili_facpanel.lua).
-- Per-factory rows: icon (select/goto/rally), build options, build queue,
-- ETA, clear-queue, and player name separators while spectating.
--
-- Dropped from the chili original: drag-drop queue reordering (relies on
-- chili per-widget mouse geometry windows).
--------------------------------------------------------------------------------

local version = "v0.019"

function widget:GetInfo()
	return {
		name      = "RmlUi FactoryPanel",
		desc      = version .. " - RmlUi buildmenu for factories. (RmlUi port of Chili FactoryPanel)",
		author    = "CarRepairer",
		date      = "2013-07-06",
		license   = "GNU GPL, v2 or later",
		layer     = 1001,
		enabled   = false,
	}
end

VFS.Include("LuaRules/Configs/customcmds.h.lua")

local MODEL_NAME = "zk_facpanel"
local DOC_PATH = "LuaUI/Widgets/rmlui/facpanel.rml"

local rmlContext, document, dm

local echo = Spring.Echo

--------------------------------------------------------------------------------
-- Options
--------------------------------------------------------------------------------

options_path = 'Settings/HUD Panels/FactoryPanel'
options = {
	buttonsize = {
		type = 'number',
		name = 'Button Size',
		min = 40, max = 100, step = 5,
		value = 50,
	},
	showAllPlayers = {
		name = "Show All Players",
		type = 'bool',
		desc = 'When spectating, show the factory queues of all players.',
		value = false,
	},
	showETA = {
		name = "Show ETA",
		type = 'bool',
		desc = 'Show ETA for the unit currently being built.',
		value = true,
	},
	maxVisibleBuilds = {
		type = 'number',
		name = 'Visible Units in Que',
		desc = "The maximum units to show in the factory's queue",
		min = 2, max = 14,
		value = 5,
	},
}

--------------------------------------------------------------------------------
-- State
--------------------------------------------------------------------------------

local facs = {}
local facsByUnitId = {}
local unfinished_facs = {}
local pressedFac  = -1
local waypointFac = -1
local waypointMode = 0   -- 0 = off; 1=lazy; 2=greedy

local myTeamID = 0
local showAllPlayers = false

local EMPTY_TABLE = {}

local GetUnitDefID      = Spring.GetUnitDefID
local GetUnitHealth     = Spring.GetUnitHealth
local DrawUnitCommands  = Spring.DrawUnitCommands
local GetFullBuildQueue = Spring.GetFullBuildQueue
local GetUnitIsBuilding = Spring.GetUnitIsBuilding

local CMD_RAW_MOVE = CMD.RAW_MOVE or 31100

local sound_waypoint  = LUAUI_DIRNAME .. 'Sounds/buildbar_waypoint.wav'
local sound_click     = LUAUI_DIRNAME .. 'Sounds/buildbar_click.wav'
local sound_queue_add = LUAUI_DIRNAME .. 'Sounds/buildbar_add.wav'
local sound_queue_rem = LUAUI_DIRNAME .. 'Sounds/buildbar_rem.wav'
local sound_queue_clear = LUAUI_DIRNAME .. 'Sounds/buildbar_hover.wav'

--------------------------------------------------------------------------------
-- Data model
--------------------------------------------------------------------------------

local RebuildModel
local ClickBuild

local model
model = {
	facpanel_title = '',
	rows = {},
	click_fac = function(ev, i)
		local facInfo = facs[i]
		if not facInfo then
			return
		end
		Spring.PlaySoundFile(sound_click, 1, 'ui')
		Spring.SelectUnit(facInfo.unitID)
	end,
	click_goto = function(i)
		local facInfo = facs[i]
		if not facInfo then
			return
		end
		local x, y, z = Spring.GetUnitPosition(facInfo.unitID)
		SetCameraTarget(x, y, z)
	end,
	click_waypoint = function(i)
		Spring.Echo("FactoryPanel: Entered Quick Rallypoint mode")
		Spring.PlaySoundFile(sound_waypoint, 1, 'ui')
		waypointMode = 2 -- greedy mode
		waypointFac  = i
	end,
	click_build = function(ev, i, j)
		ClickBuild(i, j, false)
	end,
	click_qbuild = function(ev, i, j)
		ClickBuild(i, j, true)
	end,
	click_clear = function(ev, i)
		local facInfo = facs[i]
		if not facInfo then
			return
		end
		local commands = Spring.GetFactoryCommands(facInfo.unitID, -1) or {}
		for _, command in ipairs(commands) do
			Spring.GiveOrderToUnit(facInfo.unitID, CMD.REMOVE, {command.tag}, CMD.OPT_CTRL)
		end
		Spring.PlaySoundFile(sound_queue_clear, 0.97, 'ui')
		RebuildModel()
	end,
}

--------------------------------------------------------------------------------
-- Helpers
--------------------------------------------------------------------------------

local function GetBuildQueue(unitID)
	local result = {}
	local queue = GetFullBuildQueue(unitID)
	if (queue ~= nil) then
		for _, buildPair in ipairs(queue) do
			local udef, count = next(buildPair, nil)
			if result[udef] ~= nil then
				result[udef] = result[udef] + count
			else
				result[udef] = count
			end
		end
	end
	return result
end

local function GetPlayerName(teamID)
	local _, player, _, isAI = Spring.GetTeamInfo(teamID, false)
	if isAI then
		local _, aiName, _, shortName = Spring.GetAIInfo(teamID)
		return (aiName or 'Bot') .. ' (' .. (shortName or '') .. ')'
	end
	return (player and Spring.GetPlayerInfo(player, false)) or 'noname'
end

local function GetEtaText(unitBuildID)
	if not options.showETA.value then
		return ''
	end
	local eta = WG.etaTable and WG.etaTable[unitBuildID]
	if eta and eta.timeLeft then
		return string.format('%d:%02d', eta.timeLeft / 60, eta.timeLeft % 60)
	end
	return '?:??'
end

ClickBuild = function(i, j, right)
	local facInfo = facs[i]
	if not facInfo then
		return
	end
	local entry = model.rows[i]
	if not entry then
		return
	end
	local btn = right and entry.qbuttons and entry.qbuttons[j] or entry.buttons and entry.buttons[j]
	if not btn then
		return
	end

	local alt, ctrl, meta, shift = Spring.GetModKeyState()
	local opt = 0
	if alt   then opt = opt + CMD.OPT_ALT   end
	if ctrl  then opt = opt + CMD.OPT_CTRL  end
	if meta  then opt = opt + CMD.OPT_META  end
	if shift then opt = opt + CMD.OPT_SHIFT end
	if right then opt = opt + CMD.OPT_RIGHT end

	Spring.GiveOrderToUnit(facInfo.unitID, -(btn.defID), EMPTY_TABLE, opt)
	Spring.PlaySoundFile(right and sound_queue_rem or sound_queue_add, 0.95, 'ui')

	RebuildModel()
end

--------------------------------------------------------------------------------
-- Factory list management
--------------------------------------------------------------------------------

local function AddFactory(unitID, unitDefID, unitTeam)
	local bo = UnitDefs[unitDefID] and UnitDefs[unitDefID].buildOptions
	if bo and #bo > 0 then
		local allyTeamID = Spring.GetUnitAllyTeam(unitID)
		facs[#facs + 1] = {
			unitID = unitID,
			unitDefID = unitDefID,
			buildList = bo,
			teamID = unitTeam,
			allyTeamID = allyTeamID,
		}
		facsByUnitId[unitID] = #facs
		return true
	end
	return false
end

local UpdateFactoryList

RebuildModel = function()
	local t = dm:__GetTable()
	local rows = {}
	local curTeam = nil
	for i, facInfo in ipairs(facs) do
		local unitDefID = facInfo.unitDefID

		local unitBuildDefID = -1
		local unitBuildID    = -1
		local progress

		unitBuildID = GetUnitIsBuilding(facInfo.unitID)
		if unitBuildID then
			unitBuildDefID = GetUnitDefID(unitBuildID)
			_, _, _, _, progress = GetUnitHealth(unitBuildID)
		elseif (unfinished_facs[facInfo.unitID]) then
			_, _, _, _, progress = GetUnitHealth(facInfo.unitID)
			if (progress >= 1) then
				progress = -1
				unfinished_facs[facInfo.unitID] = nil
			end
		end

		if showAllPlayers and facInfo.teamID ~= curTeam then
			curTeam = facInfo.teamID
			rows[#rows + 1] = {
				is_separator = true,
				player_name = GetPlayerName(curTeam),
			}
		end

		local buildList   = facInfo.buildList
		local buildQueue  = GetBuildQueue(facInfo.unitID)

		local buttons = {}
		for j, unitDefIDb in ipairs(buildList) do
			local ud = UnitDefs[unitDefIDb]
			local amount = buildQueue[unitDefIDb] or 0
			buttons[j] = {
				defID = unitDefIDb,
				icon = "unitpics/" .. ud.buildpicname,
				cost = ud.metalCost .. ' m',
				count = amount > 0 and tostring(amount) or '',
				progress = ((unitDefIDb == unitBuildDefID) and math.floor(progress * 100) or 0) .. "%",
				queued = amount > 0,
				tooltip = "Build Unit: " .. ud.humanName .. " - " .. ud.tooltip,
			}
		end

		local qbuttons = {}
		local queue = Spring.GetFullBuildQueue(facInfo.unitID, options.maxVisibleBuilds.value + 1) or {}
		local n = 1
		while (queue[n]) and (#qbuttons < options.maxVisibleBuilds.value) do
			local unitDefIDb, count = next(queue[n], nil)
			local ud = UnitDefs[unitDefIDb]
			qbuttons[#qbuttons + 1] = {
				defID = unitDefIDb,
				icon = "unitpics/" .. ud.buildpicname,
				cost = ud.metalCost .. ' m',
				count = tostring(count),
				progress = ((unitDefIDb == unitBuildDefID) and math.floor(progress * 100) or 0) .. "%",
				queued = true,
				tooltip = "Build Unit: " .. ud.humanName .. " - " .. ud.tooltip,
			}
			n = n + 1
		end

		rows[#rows + 1] = {
			is_separator = false,
			row_index = #rows,
			unitID = facInfo.unitID,
			icon = "unitpics/" .. UnitDefs[unitDefID].buildpicname,
			selected = (pressedFac == i),
			show_bo = (pressedFac == i),
			show_q = (pressedFac ~= i),
			eta_text = (unitBuildID and GetEtaText(unitBuildID)) or '',
			fac_tooltip = WG.Translate("interface", "lmb") .. ' - ' .. WG.Translate("interface", "select") .. '\n'
				.. WG.Translate("interface", "mmb") .. ' - ' .. WG.Translate("interface", "go_to") .. '\n'
				.. WG.Translate("interface", "rmb") .. ' - ' .. WG.Translate("interface", "quick_rallypoint_mode"),
			buttons = buttons,
			qbuttons = qbuttons,
		}
	end
	t.rows = rows
	dm:__SetDirty("rows")
end

UpdateFactoryList = function()
	facs = {}
	facsByUnitId = {}
	showAllPlayers = options.showAllPlayers.value and Spring.GetSpectatingState()

	local teamUnits = showAllPlayers and Spring.GetAllUnits() or Spring.GetTeamUnits(myTeamID)
	for num = 1, #teamUnits do
		local unitID = teamUnits[num]
		local unitDefID = GetUnitDefID(unitID)
		if UnitDefs[unitDefID] and UnitDefs[unitDefID].isFactory then
			AddFactory(unitID, unitDefID, Spring.GetUnitTeam(unitID))
		end
	end

	RebuildModel()
end

--------------------------------------------------------------------------------
-- Waypoint handling
--------------------------------------------------------------------------------

local function WaypointHandler(x, y, button)
	if (button == 1) or (button > 3) then
		Spring.Echo("FactoryPanel: Exited Quick Rallypoint mode")
		Spring.PlaySoundFile(sound_waypoint, 1, 'ui')
		waypointFac  = -1
		waypointMode = 0
		return
	end

	local alt, ctrl, meta, shift = Spring.GetModKeyState()
	local opt = CMD.OPT_RIGHT
	if alt   then opt = opt + CMD.OPT_ALT   end
	if ctrl  then opt = opt + CMD.OPT_CTRL  end
	if meta  then opt = opt + CMD.OPT_META  end
	if shift then opt = opt + CMD.OPT_SHIFT end

	local type, param = Spring.TraceScreenRay(x, y)
	if type == 'unit' then
		Spring.GiveOrderToUnit(facs[waypointFac].unitID, CMD.GUARD, {param}, opt)
	else
		Spring.GiveOrderToUnit(facs[waypointFac].unitID, CMD_RAW_MOVE, param, opt)
	end
end

--------------------------------------------------------------------------------
-- Callins
--------------------------------------------------------------------------------

function widget:DrawWorld()
	if waypointMode > 1 and facs[waypointFac] then
		DrawUnitCommands(facs[waypointFac].unitID)
	end
end

function widget:UnitCreated(unitID, unitDefID, unitTeam)
	if (unitTeam ~= myTeamID) and not showAllPlayers then
		return
	end
	if UnitDefs[unitDefID] and UnitDefs[unitDefID].isFactory then
		if AddFactory(unitID, unitDefID, unitTeam) then
			RebuildModel()
		end
	end
end

function widget:UnitGiven(unitID, unitDefID, unitTeam)
	widget:UnitCreated(unitID, unitDefID, unitTeam)
end

function widget:UnitDestroyed(unitID, unitDefID, unitTeam)
	if (unitTeam ~= myTeamID) and not showAllPlayers then
		return
	end
	if UnitDefs[unitDefID] and UnitDefs[unitDefID].isFactory then
		for i, facInfo in ipairs(facs) do
			if unitID == facInfo.unitID then
				table.remove(facs, i)
				RebuildModel()
				return
			end
		end
	end
end

function widget:UnitTaken(unitID, unitDefID, unitTeam)
	widget:UnitDestroyed(unitID, unitDefID, unitTeam)
end

local updateT = -1
function widget:Update(dt)
	updateT = updateT - dt
	if myTeamID ~= Spring.GetMyTeamID() then
		myTeamID = Spring.GetMyTeamID()
		UpdateFactoryList()
	end

	if updateT < 0 then
		updateT = 0.25
		RebuildModel()
	end
end

function widget:SelectionChanged(selectedUnits)
	pressedFac = -1
	if #selectedUnits == 1 then
		for cnt, f in ipairs(facs) do
			if f.unitID == selectedUnits[1] then
				pressedFac = cnt
				break
			end
		end
	end
	RebuildModel()
end

function widget:MouseRelease(x, y, button)
	if (waypointMode > 0) and (not widgetHandler:InTweakMode()) and (waypointFac > 0) then
		WaypointHandler(x, y, button)
	end
	return -1
end

function widget:MousePress(x, y, button)
	if waypointMode > 1 then
		return (button ~= 2)
	end
	waypointFac  = -1
	waypointMode = 0
	return false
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
	document:Show()

	myTeamID = Spring.GetMyTeamID()
	UpdateFactoryList()
end

function widget:Shutdown()
	if rmlContext and dm then
		rmlContext:RemoveDataModel(MODEL_NAME)
		dm = nil
	end
	if document then
		document:Close()
		document = nil
	end
end
