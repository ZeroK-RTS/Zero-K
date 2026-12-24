--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function widget:GetInfo()
  return {
    name      = "RmlUi Objectives",
    desc      = "Displays mission objectives. (RmlUi port of Chili Objectives)",
    author    = "KingRaptor (L.J. Lim)",
    date      = "Dec 2011",
    license   = "GNU GPL, v2 or later",
    layer     = -1,
    enabled   = false
  }
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local MODEL_NAME = "zk_mission_objectives"
local DOC_PATH = "LuaUI/Widgets/rmlui/mission_objectives.rml"

local rmlContext, document, dm

local debugMode = false
if not (VFS.FileExists("mission.lua") or debugMode) then
	return
end

local statusImages = {
	complete = "LuaUI/Images/commands/states/fire_atwill.png",
	incomplete = "LuaUI/Images/commands/states/fire_return.png",
	failed = "LuaUI/Images/commands/states/fire_hold.png"
}
local statusColors = {
	complete = 'rgba(128,128,128,255)',
	incomplete = 'rgba(255,255,255,255)',
	failed = 'rgba(128,128,128,255)',
}

local objectives = {}	-- [objID] = {title, desc, status, unitsOrPositions = {}, index}
local seqCounter = 0
local objectiveOrder = {}
local unitsWithObjectives = {}
local unread = false
local open = false

local CyclePointsOrUnits

local function MarkDirty(...)
	if not dm then return end
	for i = 1, select('#', ...) do
		dm:__SetDirty((select(i, ...)))
	end
end

local model
model = {
	open = false,
	unread = false,
	objectives = {},
	toggle_open = function()
		open = not open
		model.open = open
		if dm then dm:__SetDirty("open") end
		if open and unread then
			unread = false
			model.unread = false
			if dm then dm:__SetDirty("unread") end
		end
		MarkDirty("open", "unread")
	end,
	minimize = function()
		open = false
		model.open = false
		if dm then dm:__SetDirty("open") end
		MarkDirty("open", "unread")
	end,
	click_objective = function(ev, i)
		local id = objectiveOrder[i]
		if not id then
			return
		end
		CyclePointsOrUnits(id)
	end,
}

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local function RgbaFromTable(c)
	if not c then
		return nil
	end
	return string.format("rgba(%d,%d,%d,%d)", math.floor(c[1]*255), math.floor(c[2]*255), math.floor(c[3]*255), math.floor((c[4] or 1)*255))
end

local function RebuildModel()
	local t = dm:__GetTable()
	t.objectives = {}
	objectiveOrder = {}
	local ids = {}
	for id in pairs(objectives) do
		ids[#ids + 1] = id
	end
	table.sort(ids, function(a, b)
		return (objectives[a].seq or 0) < (objectives[b].seq or 0)
	end)
	for k = 1, #ids do
		local id = ids[k]
		local obj = objectives[id]
		local i = #objectiveOrder + 1
		objectiveOrder[i] = id
		t.objectives[i] = {
			title = obj.title,
			desc = obj.desc,
			status_img = statusImages[obj.status] or statusImages.incomplete,
			color = obj.color or statusColors[obj.status] or statusColors.incomplete,
		}
	end
	dm:__SetDirty("objectives")
end

CyclePointsOrUnits = function(objID)
	local obj = objectives[objID]
	if not obj then
		Spring.Echo("Objective " .. objID .. " not found")
		return
	end
	local maxTries = #obj.unitsOrPositions
	for i = 1, maxTries, 1 do
		obj.index = obj.index + 1
		if (obj.index > #obj.unitsOrPositions) then
			obj.index = 1
		end
		local target = obj.unitsOrPositions[obj.index]
		if type(target) == "table" then	-- is a point
			local y = Spring.GetGroundHeight(target[1], target[2])
			SetCameraTarget(target[1], y, target[2])
			return
		else	-- is a unit
			local x, y, z = Spring.GetUnitPosition(target)
			if (x and y and z) then
				SetCameraTarget(x, y, z)
				return
			end
		end
	end
end

local function ModifyObjective(id, title, description, pos, status, color)
	if not id then
		Spring.Log(widget:GetInfo().name, LOG.ERROR, "Attempt to modify objective with no ID")
		return
	end
	local obj = objectives[id]
	if not obj then
		Spring.Log(widget:GetInfo().name, LOG.WARNING, "Attempt to modify missing objective " .. id)
		return
	end

	if title and title ~= '' then
		obj.title = title
	end
	if description and description ~= '' then
		obj.desc = description
	end

	if status then
		status = string.lower(status)
		if statusImages[status] then
			obj.status = status
		end
	end
	if (status) or color then
		obj.color = RgbaFromTable(color) or statusColors[status] or obj.color
	end

	RebuildModel()
	Spring.PlaySoundFile("sounds/message_private.wav", 1, "ui")
end

local function AddUnitOrPosToObjective(id, toAdd)
	if not id then
		Spring.Log(widget:GetInfo().name, LOG.ERROR, "Attempt to add unit or position to objective with no ID")
		return
	end
	local obj = objectives[id]
	if not obj then
		Spring.Log(widget:GetInfo().name, LOG.WARNING, "Attempt to modify missing objective " .. id)
		return
	end
	obj.unitsOrPositions[#obj.unitsOrPositions + 1] = toAdd
	if type(toAdd) == "number" then
		unitsWithObjectives[toAdd] = true
	end
end

local function AddObjective(id, title, description, pos, status, color)
	if not id then
		Spring.Log(widget:GetInfo().name, LOG.ERROR, "Attempt to add objective with no ID")
		return
	end
	status = string.lower(status or '')
	if objectives[id] then	-- duplicate objective
		ModifyObjective(id, title, description, pos, status, color)
	else
		seqCounter = seqCounter + 1
		objectives[id] = {
			seq = seqCounter,
			title = title or '',
			desc = description or '',
			status = status,
			unitsOrPositions = {},
			index = 0,
			color = RgbaFromTable(color),
		}

		if (pos) then
			objectives[id].unitsOrPositions[#objectives[id].unitsOrPositions + 1] = pos
		end

		RebuildModel()
		Spring.PlaySoundFile("sounds/message_private.wav", 1, "ui")
		if not unread then
			unread = true
			model.unread = true
			if dm then dm:__SetDirty("unread") end
			MarkDirty("unread")
		end
	end
end

local function RemoveObjective(id)
	if not id then
		Spring.Log(widget:GetInfo().name, LOG.ERROR, "Attempt to remove objective with no ID")
		return
	end
	objectives[id] = nil
	RebuildModel()
end

local function MakeTestObjectives()
	AddObjective("testObj", "Test", "This is a test", {1000, 1000}, "incomplete")
	RemoveObjective("testObj")
	AddObjective("startGame", "Start the Game", "Play some Zero-K\n(Protip: Some objectives can be clicked to set camera target)", nil, "complete", {0,1,0.2,1})
	AddObjective("killPicasso", "Kill Picasso", "The mad modder emmanuel has fled to Germany and changed his name to PicassoCT. Show him that none can hide from the might of Spring!", {5000, 1000}, "incomplete")
	AddObjective("dontRead", "Don't read this", "", nil, "incomplete")
	AddUnitOrPosToObjective("dontRead", {5000, 1500})
	ModifyObjective("dontRead", nil, "What did I tell you? You just lost The Game!", nil, "failed")
	AddObjective("pad1", "Padding 1", "", nil, "incomplete")
	AddObjective("pad2", "Padding 2", nil, nil, "complete")
	AddObjective("pad3", "Padding 3", "test", nil, "incomplete")
	AddObjective("pad3", "Padding 3.1", nil, nil, "failed")
end

local function ReceiveMissionObjectives(newObjectives)
	-- first remove all existing objectives
	for id in pairs(objectives) do
		RemoveObjective(id)
	end
	for index, obj in pairs(newObjectives) do
		AddObjective(obj.id, obj.title, obj.description, obj.pos, obj.status, obj.color)
		for i = 1, #(obj.unitsOrPositions or {}) do
			AddUnitOrPosToObjective(obj.id, obj.unitsOrPositions[i])
		end
	end
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- remove unit from objective if necessary
function widget:UnitDestroyed(unitID)
	if unitsWithObjectives[unitID] then
		for objID, obj in pairs(objectives) do
			for i = #obj.unitsOrPositions, 1, -1 do
				if obj.unitsOrPositions[i] == unitID then
					table.remove(obj.unitsOrPositions, i)
				end
			end
		end
		unitsWithObjectives[unitID] = nil
	end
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

	WG.AddObjective = AddObjective
	WG.ModifyObjective = ModifyObjective
	WG.AddUnitOrPosToObjective = AddUnitOrPosToObjective
	WG.RemoveObjective = RemoveObjective

	widgetHandler:RegisterGlobal("MissionObjectivesFromSynced", ReceiveMissionObjectives)

	if debugMode then
		MakeTestObjectives()
	end

	-- fetch objectives from gadget
	Spring.SendLuaRulesMsg("sendMissionObjectives")
end

function widget:Shutdown()
	WG.AddObjective = nil
	WG.ModifyObjective = nil
	WG.AddUnitOrPosToObjective = nil
	WG.RemoveObjective = nil
	widgetHandler:DeregisterGlobal("MissionObjectivesFromSynced")
	if document then
		document:Close()
		document = nil
	end
	if rmlContext and dm then
		rmlContext:RemoveDataModel(MODEL_NAME)
		dm = nil
	end
end
