--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function widget:GetInfo()
  return {
    name      = "RmlUi Commander Upgrade",
    desc      = "Interface for commander upgrade selection (RmlUi version of Chili Commander Upgrade).",
    author    = "GoogleFrog, Sparkezel",
    date      = "29 December 2015",
    license   = "GNU GPL, v2 or later",
	handler   = true,
    layer     = -10,
    enabled   = false,
    replaces  = "Chili Commander Upgrade",
  }
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local RmlWindow = VFS.Include("LuaUI/Headers/rmlui/window.lua")

local mainWindow, selectionWindow

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Most things are local to their own code block. These blocks are (in order)
-- * Replacement Window Handler. This creates and updates the window which holds
--   the replacement buttons.
-- * Current Module Tracker. This does not directly control windows. This block of
--   code keeps track of the data behind the modules system. This includes a
--   list of current modules and functions for getting the replacementSet and
--   whether a module choice is still valid.
-- * Main Button Handler. This updates the module selection buttons and keeps
--   click functions and restrictions.
-- * Main Window Handler. This handles the main window. Will handle
--   acceptance and rejection of the current module setup.
-- * Command Handling. Handles command displaying and issuing to the upgradable
--   units.
-- * Callins. This block handles widget callins. Does barely anything.

-- Module config
local moduleDefs, chassisDefs, upgradeUtilities, LEVEL_BOUND, _, moduleDefNames = VFS.Include("LuaRules/Configs/dynamic_comm_defs.lua")

VFS.Include("LuaRules/Configs/customcmds.h.lua")

-- Configurable things, possible to add to Epic Menu later.
local BUTTON_SIZE = 55
local ROW_COUNT = 6

-- Index of module which is selected for the purposes of replacement.
local activeSlotIndex

-- Current commander cost multiplier
local costMultiplier = 1

-- Whether already owned modules are shown
local alreadyOwnedShown = false

local INACTIVE_COLOR = RmlWindow.ToColor({0.5, 0.5, 0.5, 0.5})
local ACTIVE_COLOR = RmlWindow.ToColor({0, 1, 0, 1})

local commanderUnitDefID = {}
for i = 1, #UnitDefs do
	if UnitDefs[i].customParams.dynamic_comm then
		commanderUnitDefID[i] = true
	end
end

local UPGRADE_CMD_DESC = {
	id      = CMD_UPGRADE_UNIT,
	type    = CMDTYPE.ICON,
	tooltip = 'Upgrade Commander',
	cursor  = 'Repair',
	action  = 'upgradecomm',
	params  = {},
	texture = 'LuaUI/Images/commands/Bold/upgrade.png',
}

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Selection Window Handling

-- The modules shown by the buttons of the selection window.
local newButtonModules = {}

local function CreateModuleSelectionWindow()
	local screenWidth = Spring.GetViewGeometry()
	local minimapHeight = screenWidth/6 + 45
	
	return RmlWindow.New(widget, {
		name = "ModuleSelectionWindow",
		document = "LuaUI/Widgets/rmlui/module_selection.rml",
		x = 200,
		y = minimapHeight,
		width = 3*BUTTON_SIZE + 10,
		height = 3*BUTTON_SIZE + 10,
		dockable = true,
		dockableSavePositionOnly = true,
		dockableNoResize = true,
		tweakDraggable = true,
		tweakResizable = true,
	})
end

local function AddNewSelectionButton(buttonIndex)
	local id = "module" .. buttonIndex
	selectionWindow:AddElement("modules", id, "zk-button zk-tint", '<div class="zk-tint-border"></div><div class="zk-tint-bk"></div><texture id="' .. id .. '-image"/>')
	selectionWindow:OnClick(id, function()
		SelectNewModule(newButtonModules[buttonIndex])
	end)
end

local function HideModuleSelection()
	selectionWindow:Hide()
end

local function ShowModuleSelection(moduleSet, supressButton)
	-- The number of modules which need to be displayed.
	local moduleCount = #moduleSet
	
	if moduleCount == 0 then
		HideModuleSelection()
		return
	end
	
	-- Resize window to fit module count
	local rows, columns
	if moduleCount < 3*ROW_COUNT then
		columns = math.min(moduleCount, 3)
		rows = math.ceil(moduleCount/3)
	else
		columns = math.ceil(moduleCount/ROW_COUNT)
		rows = math.ceil(moduleCount/columns)
	end
	selectionWindow:Resize(columns*BUTTON_SIZE + 10, rows*BUTTON_SIZE + 10)
	
	for i = #newButtonModules + 1, moduleCount do
		AddNewSelectionButton(i)
	end
	for i = 1, math.max(moduleCount, #newButtonModules) do
		local id = "module" .. i
		selectionWindow:SetStyle(id, "display", (i <= moduleCount and "block") or "none")
		if i <= moduleCount then
			local moduleData = moduleDefs[moduleSet[i]]
			newButtonModules[i] = moduleSet[i]
			selectionWindow:SetImage(id .. "-image", moduleData.image)
			selectionWindow:SetTooltip(id, moduleData.description)
			selectionWindow:SetClass(id, "zk-static", supressButton)
			selectionWindow:SetStyle(id, "left", ((i - 1)%columns)*BUTTON_SIZE + 5 .. "dp")
			selectionWindow:SetStyle(id, "top", math.floor((i - 1)/columns)*BUTTON_SIZE + 5 .. "dp")
		end
	end
	
	selectionWindow:Show()
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Keep track of the current modules and generate restrictions

local alreadyOwnedModules = {}
local alreadyOwnedModulesByDefID = {}

local currentModulesBySlot = {}
local currentModulesByDefID = {}

local function ResetCurrentModules(newAlreadyOwned)
	currentModulesBySlot = {}
    currentModulesByDefID = {}
	alreadyOwnedModules = newAlreadyOwned
	alreadyOwnedModulesByDefID = upgradeUtilities.ModuleListToByDefID(newAlreadyOwned)
end

local function GetCurrentModules()
	return currentModulesBySlot
end

local function GetAlreadyOwned()
	return alreadyOwnedModules
end

local function GetSlotModule(slot, emptyModule)
	return currentModulesBySlot[slot] or emptyModule
end

local function UpdateSlotModule(slot, moduleDefID)
	if currentModulesBySlot[slot] then
		local oldID = currentModulesBySlot[slot]
		local count = currentModulesByDefID[oldID]
		if count and count > 1 then
			currentModulesByDefID[oldID] = count - 1
		else
			currentModulesByDefID[oldID] = nil
		end
	end
	
	currentModulesBySlot[slot] = moduleDefID
	currentModulesByDefID[moduleDefID] = (currentModulesByDefID[moduleDefID] or 0) + 1
end

local function ModuleIsValid(level, chassis, slotAllows, slotIndex)
	local moduleDefID = currentModulesBySlot[slotIndex]
	return upgradeUtilities.ModuleIsValid(level, chassis, slotAllows, moduleDefID, alreadyOwnedModulesByDefID, currentModulesByDefID)
end

local function GetNewReplacementSet(level, chassis, slotAllows, ignoreSlot)
	local replacementSet = {}
	local haveEmpty = false
	for i = 1, #moduleDefs do
		local data = moduleDefs[i]
		if slotAllows[data.slotType] and (data.requireLevel or 0) <= level and
				((not data.requireChassis) or data.requireChassis[chassis]) and not data.unequipable then
			local accepted = true
			
			-- Check whether required modules are present, not counting ignored slot
			if data.requireOneOf then
				local foundRequirement = false
				for j = 1, #data.requireOneOf do
					local req = data.requireOneOf[j]
					if (alreadyOwnedModulesByDefID[req] or
						(currentModulesByDefID[req] and
							(currentModulesBySlot[ignoreSlot] ~= req or
							currentModulesByDefID[req] > 1))) then
						
						foundRequirement = true
						break
					end
				end
				if not foundRequirement then
					accepted = false
				end
			end
			
			-- Check whether prohibited modules are present, not counting ignored slot
			if accepted and data.prohibitingModules then
				for j = 1, #data.prohibitingModules do
					local prohibit = data.prohibitingModules[j]
					if (alreadyOwnedModulesByDefID[prohibit] or
						(currentModulesByDefID[prohibit] and
							(currentModulesBySlot[ignoreSlot] ~= prohibit or
							currentModulesByDefID[prohibit] > 1))) then
						
						accepted = false
						break
					end
				end
			end

			-- cheapass hack to prevent cremcom dual wielding same weapon (not supported atm)
			-- proper solution: make the second instance of a weapon apply projectiles x2 or reloadtime x0.5 and get cremcoms unit script to work with that
			local limit = data.limit
			if chassis == 5 and data.slotType == "basic_weapon" and limit == 2 then
				limit = 1
			end

			-- Check against module limit, not counting ignored slot
			if accepted and limit and (currentModulesByDefID[i] or alreadyOwnedModulesByDefID[i]) then
				local count = (currentModulesByDefID[i] or 0) + (alreadyOwnedModulesByDefID[i] or 0)
				if currentModulesBySlot[ignoreSlot] == i then
					count = count - 1
				end
				if count >= limit then
					accepted = false
				end
			end
			
			-- Only put one empty module in the accepted set (for the case of slots which allow two or more types)
			if accepted and data.emptyModule then
				if haveEmpty then
					accepted = false
				else
					haveEmpty = true
				end
			end
			
			-- Add the module once accepted
			if accepted then
				replacementSet[#replacementSet + 1] = i
			end
		end
	end
	return replacementSet
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Current Module Button Handling

-- Buttons are kept, module data is not and may change size between
-- invocations of the window.
local currentModuleData = {}
local currentModuleButtonCount = 0

local function ResetCurrentModuleData()
	currentModuleData = {}
end

local function ClearActiveButton()
	if alreadyOwnedShown then
		mainWindow:SetStyle("owned-tint", "image-color", INACTIVE_COLOR)
	end
	if activeSlotIndex then
		mainWindow:SetStyle("slot" .. activeSlotIndex .. "-tint", "image-color", INACTIVE_COLOR)
	end
	alreadyOwnedShown = false
	activeSlotIndex = false
end

local function CurrentModuleClick(slotIndex)
	if (not activeSlotIndex) or activeSlotIndex ~= slotIndex then
		ClearActiveButton()
		mainWindow:SetStyle("slot" .. slotIndex .. "-tint", "image-color", ACTIVE_COLOR)
		activeSlotIndex = slotIndex
		ShowModuleSelection(currentModuleData[slotIndex].replacementSet)
	else
		mainWindow:SetStyle("slot" .. slotIndex .. "-tint", "image-color", INACTIVE_COLOR)
		activeSlotIndex = false
		HideModuleSelection()
	end
end

local function AlreadyOwnedModuleClick()
	if not alreadyOwnedShown then
		ClearActiveButton()
		mainWindow:SetStyle("owned-tint", "image-color", ACTIVE_COLOR)
		alreadyOwnedShown = true
		ShowModuleSelection(GetAlreadyOwned(), true)
	else
		mainWindow:SetStyle("owned-tint", "image-color", INACTIVE_COLOR)
		alreadyOwnedShown = false
		HideModuleSelection()
	end
end

local SLOT_RML = [[
<div class="zk-tint-border"></div><div class="zk-tint-bk" id="ID-tint"></div>
<texture class="slot-image" id="ID-image"/>
<div class="slot-name zk-outline" id="ID-name"></div>
]]

local function AddCurrentModuleButton(slotIndex)
	local id = "slot" .. slotIndex
	mainWindow:AddElement("slots", id, "zk-button zk-tint", (SLOT_RML:gsub("ID", id)))
	mainWindow:OnClick(id, function()
		CurrentModuleClick(slotIndex)
	end)
end

-- This type of module replacement updates the button as well.
-- UpdateSlotModule only updates module tracking. This function
-- does not update replacementSet.
local function ModuleReplacmentWithButton(slotIndex, moduleDefID)
	local moduleData = moduleDefs[moduleDefID]
	local id = "slot" .. slotIndex
	mainWindow:SetTooltip(id, moduleData.description)
	mainWindow:SetImage(id .. "-image", moduleData.image)
	mainWindow:SetText(id .. "-name", moduleData.humanName)
	UpdateSlotModule(slotIndex, moduleDefID)
end

local function SetCurrentModuleButton(moduleDefID, slotIndex, level, chassis, slotAllows, empty)
	if slotIndex > currentModuleButtonCount then
		currentModuleButtonCount = slotIndex
		AddCurrentModuleButton(slotIndex)
	end
	
	currentModuleData[slotIndex] = currentModuleData[slotIndex] or {}
	local current = currentModuleData[slotIndex]
	
	current.level = level
	current.chassis = chassis
	current.slotAllows = slotAllows
	current.empty = empty
	current.replacementSet = GetNewReplacementSet(level, chassis, slotAllows, slotIndex)

	ModuleReplacmentWithButton(slotIndex, moduleDefID)
end

function SelectNewModule(moduleDefID)
	if (not activeSlotIndex) or alreadyOwnedShown then
		return
	end
	
	ModuleReplacmentWithButton(activeSlotIndex, moduleDefID)
	
	-- Check whether module choices are still valid
	local requireUpdate = true
	local newCost = 0
	for repeatBreak = 1, 2 * #currentModuleData do
		newCost = 0
		requireUpdate = false
		for i = 1, #currentModuleData do
			local data = currentModuleData[i]
			if ModuleIsValid(data.level, data.chassis, data.slotAllows, i) then
				newCost = newCost + moduleDefs[GetSlotModule(i, data.empty)].cost
			else
				requireUpdate = true
				ModuleReplacmentWithButton(i, data.empty)
			end
		end
		if not requireUpdate then
			break
		end
	end
	
	UpdateMorphCost(newCost)
	
	-- Update each replacement set
	for i = 1, #currentModuleData do
		local data = currentModuleData[i]
		data.replacementSet = GetNewReplacementSet(data.level, data.chassis, data.slotAllows, i)
	end
	
	ShowModuleSelection(currentModuleData[activeSlotIndex].replacementSet)
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Main Module Window Handling

local mainWindowShown = false
local morphBuildPower

function UpdateMorphCost(newCost)
	newCost = ((newCost or 0) + morphBaseCost)
	mainWindow:SetText("cost", math.floor(costMultiplier * newCost))
	mainWindow:SetText("time", math.floor(newCost/morphBuildPower))
end

local function HideMainWindow()
	if mainWindowShown then
		SaveModuleLoadout()
		mainWindow:Hide()
		mainWindowShown = false
	end
	HideModuleSelection()
end

local function CreateMainWindow()
	local screenWidth = Spring.GetViewGeometry()
	local minimapHeight = screenWidth/6 + 45
	
	mainWindow = RmlWindow.New(widget, {
		name = "CommanderUpgradeWindow",
		document = "LuaUI/Widgets/rmlui/commander_upgrade.rml",
		x = 0,
		y = minimapHeight,
		width = 201,
		height = 332,
		minWidth = 201,
		minHeight = 332,
		dockable = true,
		dockableSavePositionOnly = true,
		tweakDraggable = true,
		tweakResizable = true,
	})
	if not mainWindow then
		return false
	end
	
	mainWindow:OnClick("accept", function()
		if mainWindowShown then
			SendUpgradeCommand(GetCurrentModules())
		end
	end)
	mainWindow:OnClick("owned", AlreadyOwnedModuleClick)
	mainWindow:OnClick("cancel", HideMainWindow)
	return true
end

local function ShowModuleListWindow(unitID, slotDefaults, level, chassis, alreadyOwnedModules)
	if level > chassisDefs[chassis].maxNormalLevel then
		morphBaseCost = chassisDefs[chassis].extraLevelCostFunction(level)
		level = chassisDefs[chassis].maxNormalLevel
		morphBuildPower = chassisDefs[chassis].levelDefs[level].morphBuildPower
	else
		morphBaseCost = chassisDefs[chassis].levelDefs[level].morphBaseCost
		morphBuildPower = chassisDefs[chassis].levelDefs[level].morphBuildPower
	end
	
	if Spring.ValidUnitID(unitID) then
		morphBuildPower = morphBuildPower * (Spring.GetGameRulesParam("econ_mult_" .. (Spring.GetUnitAllyTeam(unitID) or "")) or 1)
	end
	local slots = chassisDefs[chassis].levelDefs[level].upgradeSlots

	if not mainWindowShown then
		mainWindow:Show()
		mainWindowShown = true
	end
	
	ClearActiveButton()
	HideModuleSelection()
	ResetCurrentModuleData()
	ResetCurrentModules(alreadyOwnedModules)
	
	-- Data is added here to generate reasonable replacementSets in actual adding.
	for i = 1, #slots do
		local slotData = slots[i]
		UpdateSlotModule(i, (slotDefaults and slotDefaults[i]) or slotData.defaultModule)
	end
	
	-- Check that the module in each slot is valid
	local requireUpdate = true
	local newCost = 0
	for repeatBreak = 1, 2 * #slots do
		requireUpdate = false
		newCost = 0
		for i = 1, #slots do
			local slotData = slots[i]
			if ModuleIsValid(level, chassis, slotData.slotAllows, i) then
				newCost = newCost + moduleDefs[GetSlotModule(i, slotData.empty)].cost
			else
				requireUpdate = true
				UpdateSlotModule(i, slotData.empty)
			end
		end
		if not requireUpdate then
			break
		end
	end
	
	UpdateMorphCost(newCost)
	
	-- Actually add the default modules and slot data
	for i = 1, #slots do
		local slotData = slots[i]
		SetCurrentModuleButton(GetSlotModule(i, slotData.empty), i, level, chassis, slotData.slotAllows, slotData.empty)
	end
	for i = 1, currentModuleButtonCount do
		mainWindow:SetStyle("slot" .. i, "display", (i <= #slots and "block") or "none")
	end
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Command Handling

local upgradeSignature = {}
local savedSlotLoadout = {}

function SendUpgradeCommand(newModules)
	-- Find selected eligible units
	local units = Spring.GetSelectedUnits()
	local upgradableUnits = {}
	for i = 1, #units do
		local unitID = units[i]
		local level = Spring.GetUnitRulesParam(unitID, "comm_level")
		local chassis = Spring.GetUnitRulesParam(unitID, "comm_chassis")
		if level == upgradeSignature.level and chassis == upgradeSignature.chassis then
			local alreadyOwned = {}
			local moduleCount = Spring.GetUnitRulesParam(unitID, "comm_module_count")
			for i = 1, moduleCount do
				local module = Spring.GetUnitRulesParam(unitID, "comm_module_" .. i)
				alreadyOwned[#alreadyOwned + 1] = module
			end
			
			table.sort(alreadyOwned)
			
			if upgradeUtilities.ModuleSetsAreIdentical(alreadyOwned, upgradeSignature.alreadyOwned) then
				upgradableUnits[#upgradableUnits + 1] = unitID
			end
		end
	end
	
	-- Create upgrade command params and issue it to units.
	if #upgradableUnits > 0 then
		local params = {}
		params[1] = upgradeSignature.level
		params[2] = upgradeSignature.chassis
		params[3] = #upgradeSignature.alreadyOwned
		params[4] = #newModules
		
		local index = 5
		for j = 1,  #upgradeSignature.alreadyOwned do
			params[index] = upgradeSignature.alreadyOwned[j]
			index = index + 1
		end
		for j = 1,  #newModules do
			params[index] = newModules[j]
			index = index + 1
		end
		Spring.GiveOrderToUnitArray(upgradableUnits, CMD_MORPH_UPGRADE_INTERNAL, params, 0)
	end
	
	-- Remove main window
	--Spring.Echo("Upgrade UI Debug - Upgrade Command Sent")
	HideMainWindow()
end

function SaveModuleLoadout()
	local currentModules = GetCurrentModules()
	if not (upgradeSignature and currentModules) then
		return
	end
	local profileID = upgradeSignature.profileID
	local level = upgradeSignature.level
	if not (profileID and level) then
		return
	end
	savedSlotLoadout[profileID] = savedSlotLoadout[profileID] or {}
	savedSlotLoadout[profileID][level] = GetCurrentModules()
end

local function CreateModuleListWindowFromUnit(unitID)
	local level = Spring.GetUnitRulesParam(unitID, "comm_level")
	local chassis = Spring.GetUnitRulesParam(unitID, "comm_chassis")
	local profileID = Spring.GetUnitRulesParam(unitID, "comm_profileID")
	costMultiplier = math.pow(2, (Spring.GetUnitRulesParam(unitID, "tech_level") or 1) - 1)
	
	if not (chassisDefs[chassis] and chassisDefs[chassis].levelDefs[math.min(chassisDefs[chassis].maxNormalLevel, level+1)]) then
		return
	end
	
	-- Find the modules which are already owned
	local alreadyOwned = {}
	local moduleCount = Spring.GetUnitRulesParam(unitID, "comm_module_count")
	for i = 1, moduleCount do
		local module = Spring.GetUnitRulesParam(unitID, "comm_module_" .. i)
		alreadyOwned[#alreadyOwned + 1] = module
	end
	table.sort(alreadyOwned)
	
	-- Record the signature of the morphing unit for later application.
	upgradeSignature.level = level
	upgradeSignature.chassis = chassis
	upgradeSignature.profileID = profileID
	upgradeSignature.alreadyOwned = alreadyOwned
	
	-- Load default loadout
	local slotDefaults = {}
	if profileID and level then
		if savedSlotLoadout[profileID] and savedSlotLoadout[profileID][level] then
			slotDefaults = savedSlotLoadout[profileID][level]
		else
			local chassisModuleDefs = moduleDefNames[(chassisDefs[chassis] or {}).name] or {}
			local commProfileInfo = WG.ModularCommAPI.GetCommProfileInfo(profileID)
			if commProfileInfo and commProfileInfo.modules and commProfileInfo.modules[level + 1] then
				local defData = commProfileInfo.modules[level + 1]
				for i = 1, #defData do
					slotDefaults[i] = chassisModuleDefs[defData[i]]
				end
			end
		end
	end
	
	-- Create the window
	ShowModuleListWindow(unitID, slotDefaults, level + 1, chassis, alreadyOwned)
end

local function GetCommanderUpgradeAttributes(unitID, cullMorphing)
	local unitDefID = Spring.GetUnitDefID(unitID)
	if not commanderUnitDefID[unitDefID] then
		return false
	end
	if cullMorphing and Spring.GetUnitRulesParam(unitID, "morphing") == 1 then
		return false
	end
	local level = Spring.GetUnitRulesParam(unitID, "comm_level")
	if not level then
		return false
	end
	local chassis = Spring.GetUnitRulesParam(unitID, "comm_chassis")
	local staticLevel = Spring.GetUnitRulesParam(unitID, "comm_staticLevel")
	return level, chassis, staticLevel
end

function widget:CommandNotify(cmdID, cmdParams, cmdOptions)
	if cmdID ~= CMD_UPGRADE_UNIT then
		return false
	end
	
	local units = Spring.GetSelectedUnits()
	local upgradeID = false
	for i = 1, #units do
		local unitID = units[i]
		local level, chassis, staticLevel = GetCommanderUpgradeAttributes(unitID, true)
		if level and (not staticLevel) and chassis and (not LEVEL_BOUND or level < LEVEL_BOUND) then
			upgradeID = unitID
			break
		end
	end
	
	if not upgradeID then
		return true
	end
	
	CreateModuleListWindowFromUnit(upgradeID)
	return true
end

local cachedSelectedUnits
function widget:SelectionChanged(selectedUnits)
	cachedSelectedUnits = selectedUnits
end

function widget:CommandsChanged()
	local units = cachedSelectedUnits or Spring.GetSelectedUnits()
	if mainWindowShown then
		--Spring.Echo("Upgrade UI Debug - Number of units selected", #units)
		local foundMatchingComm = false
		for i = 1, #units do
			local unitID = units[i]
			local level, chassis, staticLevel = GetCommanderUpgradeAttributes(unitID)
			if level and (not staticLevel) and level == upgradeSignature.level and chassis == upgradeSignature.chassis then
				local alreadyOwned = {}
				local moduleCount = Spring.GetUnitRulesParam(unitID, "comm_module_count")
				for i = 1, moduleCount do
					local module = Spring.GetUnitRulesParam(unitID, "comm_module_" .. i)
					alreadyOwned[#alreadyOwned + 1] = module
				end
				table.sort(alreadyOwned)

				if upgradeUtilities.ModuleSetsAreIdentical(alreadyOwned, upgradeSignature.alreadyOwned) then
					foundMatchingComm = true
					break
				end
			end
		end
		
		if foundMatchingComm then
			local customCommands = widgetHandler.customCommands
			customCommands[#customCommands+1] = UPGRADE_CMD_DESC
		else
			----Spring.Echo("Upgrade UI Debug - Commander Deselected")
			HideMainWindow() -- Hide window if no commander matching the window is selected
		end
	end
	
	if not mainWindowShown then
		local foundRulesParams = false
		for i = 1, #units do
			local unitID = units[i]
			local level, chassis, staticLevel = GetCommanderUpgradeAttributes(unitID, true)
			if level and (not staticLevel) and chassis and (not LEVEL_BOUND or level < LEVEL_BOUND) then
				foundRulesParams = true
				break
			end
		end
		
		if foundRulesParams then
			local customCommands = widgetHandler.customCommands

			customCommands[#customCommands+1] = {
				id      = CMD_UPGRADE_UNIT,
				type    = CMDTYPE.ICON,
				tooltip = 'Upgrade Commander',
				cursor  = 'Repair',
				action  = 'upgradecomm',
				params  = {},
				texture = 'LuaUI/Images/commands/Bold/upgrade.png',
			}
		end
	end
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Callins

function widget:Initialize()
	selectionWindow = CreateModuleSelectionWindow()
	if not (selectionWindow and CreateMainWindow()) then
		widgetHandler:RemoveWidget(widget)
	end
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
