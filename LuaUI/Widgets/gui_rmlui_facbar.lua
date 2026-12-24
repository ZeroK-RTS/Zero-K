--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local version = "v0.053"

function widget:GetInfo()
  return {
    name      = "RmlUi FactoryBar",
    desc      = version .. " - RmlUi buildmenu for factories. (RmlUi port of Chili FactoryBar)",
    author    = "CarRepairer (converted from jK's Buildbar)",
    date      = "2010-11-10",
    license   = "GNU GPL, v2 or later",
    layer     = 1001,
    enabled   = false,
  }
end

VFS.Include("LuaRules/Configs/customcmds.h.lua")

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local MODEL_NAME = "zk_facbar"
local DOC_PATH = "LuaUI/Widgets/rmlui/facbar.rml"

local rmlContext, document, dm

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local echo = Spring.Echo

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

options_path = 'Settings/HUD Panels/FactoryBar'
options = {
	maxVisibleBuilds = {
		type = 'number',
		name = 'Visible Units in Que',
		desc = "The maximum units to show in the factory's queue",
		min = 2, max = 14,
		value = 5,
	},

	buttonsize = {
		type = 'number',
		name = 'Button Size',
		min = 40, max = 100, step = 5,
		value = 50,
	},
}

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local EMPTY_TABLE = {}

-- list and interface vars
local facs = {}
local unfinished_facs = {}
local pressedFac  = -1
local waypointFac = -1
local waypointMode = 0   -- 0 = off; 1=lazy; 2=greedy

local myTeamID = 0
local inTweak  = false

local cycle_half_s = 1
local cycle_2_s = 1

-------------------------------------------------------------------------------
-- SOUNDS
-------------------------------------------------------------------------------

local sound_waypoint  = LUAUI_DIRNAME .. 'Sounds/buildbar_waypoint.wav'
local sound_click     = LUAUI_DIRNAME .. 'Sounds/buildbar_click.wav'
local sound_queue_add = LUAUI_DIRNAME .. 'Sounds/buildbar_add.wav'
local sound_queue_rem = LUAUI_DIRNAME .. 'Sounds/buildbar_rem.wav'

local GetTeamColor = Spring.GetTeamColor

-------------------------------------------------------------------------------

local GetUnitDefID      = Spring.GetUnitDefID
local GetUnitHealth     = Spring.GetUnitHealth
local DrawUnitCommands  = Spring.DrawUnitCommands
local GetFullBuildQueue = Spring.GetFullBuildQueue
local GetUnitIsBuilding = Spring.GetUnitIsBuilding

local push        = table.insert

--------------------------------------------------------------------------------
-- Data model
--------------------------------------------------------------------------------

local RebuildModel
local ClickBuild

local model
model = {
	facbar_title = '',
	facs = {},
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
		Spring.Echo("FactoryBar: Entered easy waypoint mode")
		Spring.PlaySoundFile(sound_waypoint, 1, 'ui')
		waypointMode = 2 -- greedy mode
		waypointFac  = i
	end,
	click_build = function(ev, i, j)
		ClickBuild(i, j)
	end,
	click_qbuild = function(ev, i, j)
		ClickBuild(i, j)
	end,
}

--------------------------------------------------------------------------------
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

RebuildModel = function()
	local t = dm:__GetTable()
	t.facs = {}
	for i, facInfo in ipairs(facs) do
		local unitDefID = facInfo.unitDefID

		local unitBuildDefID = -1
		local unitBuildID    = -1
		local progress

		-- building?
		unitBuildID      = GetUnitIsBuilding(facInfo.unitID)
		if unitBuildID then
			unitBuildDefID = GetUnitDefID(unitBuildID)
			_, _, _, _, progress = GetUnitHealth(unitBuildID)
			unitDefID      = unitBuildDefID
		elseif (unfinished_facs[facInfo.unitID]) then
			_, _, _, _, progress = GetUnitHealth(facInfo.unitID)
			if (progress >= 1) then
				progress = -1
				unfinished_facs[facInfo.unitID] = nil
			end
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

		t.facs[i] = {
			unitID = facInfo.unitID,
			icon = "unitpics/" .. UnitDefs[unitDefID].buildpicname,
			show_bo = (pressedFac == i),
			show_q = (pressedFac ~= i),
			fac_tooltip = WG.Translate("interface", "lmb") .. ' - ' .. WG.Translate("interface", "select") .. '\n'
				.. WG.Translate("interface", "mmb") .. ' - ' .. WG.Translate("interface", "go_to") .. '\n'
				.. WG.Translate("interface", "rmb") .. ' - ' .. WG.Translate("interface", "quick_rallypoint_mode"),
			buttons = buttons,
			qbuttons = qbuttons,
		}
	end
	dm:__SetDirty("facs")
end

ClickBuild = function(i, j)
	local facInfo = facs[i]
	if not facInfo then
		return
	end
	local entry = model.facs[i]
	local btn = entry and entry.buttons[j]
	if not btn then
		return
	end

	local alt, ctrl, meta, shift = Spring.GetModKeyState()
	local opt = 0
	if alt   then opt = opt + CMD.OPT_ALT   end
	if ctrl  then opt = opt + CMD.OPT_CTRL  end
	if meta  then opt = opt + CMD.OPT_META  end
	if shift then opt = opt + CMD.OPT_SHIFT end

	Spring.GiveOrderToUnit(facInfo.unitID, -(btn.defID), EMPTY_TABLE, opt)
	Spring.PlaySoundFile(sound_queue_add, 0.95, 'ui')

	RebuildModel()
end

local function WaypointHandler(x, y, button)
  if (button == 1) or (button > 3) then
    Spring.Echo("FactoryBar: Exited easy waypoint mode")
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
  if type == 'ground' then
    Spring.GiveOrderToUnit(facs[waypointFac].unitID, CMD_RAW_MOVE, param, opt)
  elseif type == 'unit' then
    Spring.GiveOrderToUnit(facs[waypointFac].unitID, CMD.GUARD, {param}, opt)
  elseif type ~= 'feature' then
    return -- sky, ignore
  else --feature
    type, param = Spring.TraceScreenRay(x, y, true)
    if not param then
      return -- there's sky behind the feature, ignore
    end
    Spring.GiveOrderToUnit(facs[waypointFac].unitID, CMD_RAW_MOVE, param, opt)
  end
end

local function UpdateFactoryList()

  facs = {}

  local teamUnits = Spring.GetTeamUnits(myTeamID)
  local totalUnits = #teamUnits

  for num = 1, totalUnits do
    local unitID = teamUnits[num]
    local unitDefID = GetUnitDefID(unitID)
    if UnitDefs[unitDefID].isFactory then
		local bo =  UnitDefs[unitDefID] and UnitDefs[unitDefID].buildOptions
		if bo and #bo > 0 then
		  push(facs, {unitID = unitID, unitDefID = unitDefID, buildList = UnitDefs[unitDefID].buildOptions})
		  local _, _, _, _, buildProgress = GetUnitHealth(unitID)
		  if (buildProgress) and (buildProgress < 1) then
			unfinished_facs[unitID] = true
		  end
		end
    end
  end

  RebuildModel()
end

function widget:DrawWorld()
	-- Draw factories command lines
	if waypointMode > 1 then
		local unitID
		if waypointMode > 1 then
			unitID = facs[waypointFac].unitID
		end
		DrawUnitCommands(unitID)
	end
end

function widget:UnitCreated(unitID, unitDefID, unitTeam)
  if (unitTeam ~= myTeamID) then
    return
  end

  if UnitDefs[unitDefID].isFactory then
	local bo =  UnitDefs[unitDefID] and UnitDefs[unitDefID].buildOptions
	if bo and #bo > 0 then
		push(facs, {unitID = unitID, unitDefID = unitDefID, buildList = UnitDefs[unitDefID].buildOptions})
		RebuildModel()
	end
  end
  unfinished_facs[unitID] = true
end

function widget:UnitGiven(unitID, unitDefID, unitTeam, oldTeam)
  widget:UnitCreated(unitID, unitDefID, unitTeam)
end

function widget:UnitDestroyed(unitID, unitDefID, unitTeam)
  if (unitTeam ~= myTeamID) then
    return
  end
  if UnitDefs[unitDefID].isFactory then
    for i, facInfo in ipairs(facs) do
      if unitID == facInfo.unitID then

        table.remove(facs, i)
        unfinished_facs[unitID] = nil
		RebuildModel()
        return
      end
    end
  end
end

function widget:UnitTaken(unitID, unitDefID, unitTeam, newTeam)
  widget:UnitDestroyed(unitID, unitDefID, unitTeam)
end

function widget:Update()
	if myTeamID ~= Spring.GetMyTeamID() then
		myTeamID = Spring.GetMyTeamID()
		UpdateFactoryList()
	end
	inTweak = widgetHandler:InTweakMode()

	cycle_half_s = (cycle_half_s % 16) + 1
	cycle_2_s = (cycle_2_s % (32*2)) + 1


	if cycle_half_s == 1 then
		for i, facInfo in ipairs(facs) do
			if Spring.ValidUnitID( facInfo.unitID ) then
				RebuildModel()
			end
		end
	end
end

function widget:SelectionChanged(selectedUnits)
	pressedFac = -1

	if (#selectedUnits == 1) then
		for cnt, f in ipairs(facs) do
			if f.unitID == selectedUnits[1] then
				pressedFac = cnt
			end
		end
	end

	RebuildModel()
end

function widget:MouseRelease(x, y, button)
	if (waypointMode > 0) and (not inTweak) and (waypointFac > 0) then
		WaypointHandler(x, y, button)
	end
	return -1
end

function widget:MousePress(x, y, button)
	if waypointMode > 1 then
		-- greedy waypointMode
		return (button ~= 2) -- we allow middle click scrolling in greedy waypoint mode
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

	model.facbar_title = WG.Translate("interface", "factories")
	if dm then
		dm:__SetDirty("facbar_title")
	end

	myTeamID = Spring.GetMyTeamID()

	UpdateFactoryList()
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
