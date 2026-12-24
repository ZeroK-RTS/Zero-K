--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function widget:GetInfo()
  return {
    name      = "RmlUi Objectives",
    desc      = "Displays mission objectives (RmlUi version of Objectives).",
    author    = "KingRaptor (L.J. Lim), Sparkezel",
    date      = "Dec 2011",
    license   = "GNU GPL, v2 or later",
    layer     = -1, -- make sure it draws before point tracker
    enabled   = false,
    replaces  = "Objectives",
  }
end
include("Widgets/COFCTools/ExportUtilities.lua")

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
local debugMode = false
if not (VFS.FileExists("mission.lua") or debugMode) then
	return
end

local RmlWindow = VFS.Include("LuaUI/Headers/rmlui/window.lua")

local listWindow, buttonWindow

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
local statusImages = {
	complete = "LuaUI/Images/commands/states/fire_atwill.png",
	incomplete = "LuaUI/Images/commands/states/fire_return.png",
	failed = "LuaUI/Images/commands/states/fire_hold.png"
}
local statusColors = {
	complete = {0.5, 0.5, 0.5, 1},
	incomplete = {1, 1, 1, 1},
	failed = {0.5, 0.5, 0.5, 1}
}

local objectives = {}	-- [objID] = {row, status, unitsOrPositions = {}, index = 0}
local unitsWithObjectives = {}
local unread = false
local open = false
local rowsCreated = 0

local ROW_RML = [[
<texture class="status" id="ID-image"/>
<div class="title"><div class="zk-outline" id="ID-title"></div></div>
]]
--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
local function Expand()
	listWindow:Show()
	if unread then
		buttonWindow:SetClass("expand", "read", true)
		unread = false
	end
	open = true
end

local function Minimize()
	listWindow:Hide()
	open = false
end


local function CyclePointsOrUnits(objID)
	local obj = objectives[objID]
	if not obj then
		Spring.Echo("Objective " .. objID .. "not found")
		return
	end
	local maxTries = #obj.unitsOrPositions
	for i=1, maxTries, 1 do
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
			local x,y,z = Spring.GetUnitPosition(target)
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
		Spring.Log(widget:GetInfo().name, LOG.WARNING, "Attempt to modify missing objective "..id)
		return
	end
	
	if title and title ~= '' then
		listWindow:SetText(obj.row .. "-title", title)
	end
	if description and description ~= '' then
		listWindow:SetTooltip(obj.row, description)
	end
	
	-- pos is deprecated, use the point/unit tables instead
	if status then
		status = string.lower(status)
		if statusImages[status] then
			listWindow:SetImage(obj.row .. "-image", statusImages[status])
		end
		obj.status = status
	end
	color = color or statusColors[status]
	if color then
		listWindow:SetStyle(obj.row .. "-title", "color", RmlWindow.ToColor(color))
	end
	
	Spring.PlaySoundFile("sounds/message_private.wav", 1, "ui")
end

local function AddUnitOrPosToObjective(id, toAdd)
	if not id then
		Spring.Log(widget:GetInfo().name, LOG.ERROR, "Attempt to add unit or position to objective with no ID")
		return
	end
	local obj = objectives[id]
	if not obj then
		Spring.Log(widget:GetInfo().name, LOG.WARNING, "Attempt to modify missing objective "..id)
		return
	end
	obj.unitsOrPositions[#obj.unitsOrPositions + 1] = toAdd
	if type(toAdd) == "number" then
		unitsWithObjectives[toAdd] = true
	end
end

local function AddRow()
	-- A list that is scrolled to the bottom stays there.
	local scroll = listWindow:GetElement("scroll")
	local atBottom = scroll.scroll_top >= scroll.scroll_height - scroll.client_height - 1
	rowsCreated = rowsCreated + 1
	local row = "row" .. rowsCreated
	listWindow:AddElement("list", row, "zk-button", (ROW_RML:gsub("ID", row)))
	if atBottom then
		listWindow.document:UpdateDocument()
		scroll.scroll_top = scroll.scroll_height
	end
	return row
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
		objectives[id] = {
			status = status,
			unitsOrPositions = {},
			index = 0,
			row = AddRow(),
		}
		local obj = objectives[id]
		
		-- pos is deprecated, use the point/unit tables instead
		if (pos) then
			obj.unitsOrPositions[#obj.unitsOrPositions + 1] = pos
		end
		
		listWindow:SetText(obj.row .. "-title", title or '')
		listWindow:SetImage(obj.row .. "-image", statusImages[status])
		listWindow:SetTooltip(obj.row, description)
		listWindow:OnClick(obj.row, function() CyclePointsOrUnits(id) end)
		color = color or statusColors[status]
		if color then
			listWindow:SetStyle(obj.row .. "-title", "color", RmlWindow.ToColor(color))
		end
		
		Spring.PlaySoundFile("sounds/message_private.wav", 1, "ui")
		if not unread then
			buttonWindow:SetClass("expand", "read", false)
			unread = true
		end
	end
end

local function RemoveObjective(id)
	if not id then
		Spring.Log(widget:GetInfo().name, LOG.ERROR, "Attempt to remove objective with no ID")
		return
	end
	local obj = objectives[id]
	if not obj then
		Spring.Log(widget:GetInfo().name, LOG.WARNING, "Attempt to remove missing objective "..id)
		return
	end
	listWindow:RemoveElement(obj.row)
	objectives[id] = nil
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

function ReceiveMissionObjectives(newObjectives)
	-- first remove all existing objectives
	for id in pairs(objectives) do
		RemoveObjective(id)
	end
	for index, obj in pairs(newObjectives) do
		AddObjective(obj.id, obj.title, obj.description, obj.pos, obj.status, obj.color)
		local unitsOrPositions = obj.unitsOrPositions or {}
		for i=1, #unitsOrPositions do
			AddUnitOrPosToObjective(obj.id, unitsOrPositions[i])
		end
	end
end
--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- remove unit from objective if necessary
function widget:UnitDestroyed(unitID)
	if unitsWithObjectives[unitID] then
		for objID, obj in pairs(objectives) do
			for i=#obj.unitsOrPositions, 1, -1 do
				if obj.unitsOrPositions[i] == unitID then
					table.remove(obj.unitsOrPositions, i)
				end
			end
		end
		unitsWithObjectives[unitID] = nil
	end
end

function widget:Initialize()
	local vsx, vsy = Spring.GetViewGeometry()
	local width, height = 480, 240
	local y = vsy * 0.20 + 50	-- put it under proconsole
	
	listWindow = RmlWindow.New(widget, {
		name = "objectivesWindow",
		document = "LuaUI/Widgets/rmlui/mission_objectives.rml",
		x = (vsx - width)/2,
		y = (vsy - height)/2,
		width = width,
		height = height,
		dockable = false,
		draggable = true,
		tweakDraggable = true,
	})
	buttonWindow = listWindow and RmlWindow.New(widget, {
		name = "objectivesButtonWindow",
		document = "LuaUI/Widgets/rmlui/mission_objectives_button.rml",
		right = 0,
		y = y,
		width = 64,
		height = 64,
		dockable = true,
		tweakDraggable = true,
	})
	if not buttonWindow then
		widgetHandler:RemoveWidget()
		return
	end
	
	buttonWindow:OnClick("expand", function()
		if open then Minimize() else Expand() end
	end)
	listWindow:OnClick("close", Minimize)
	buttonWindow:Show()
	
	WG.AddObjective = AddObjective
	WG.ModifyObjective = ModifyObjective
	WG.AddUnitOrPosToObjective = AddUnitOrPosToObjective
	WG.RemoveObjective = RemoveObjective
	
	widgetHandler:RegisterGlobal("MissionObjectivesFromSynced", ReceiveMissionObjectives)
	
	if debugMode then
		MakeTestObjectives()
	end
	
	-- fetch objectives from gadget
	-- doesn't catch the case if widget is toggled before game start but meh
	Spring.SendLuaRulesMsg("sendMissionObjectives")
end

function widget:Shutdown()
	WG.AddObjective = nil
	WG.ModifyObjective = nil
	WG.AddUnitOrPosToObjective = nil
	WG.RemoveObjective = nil
	widgetHandler:DeregisterGlobal("MissionObjectivesFromSynced")
end
--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
