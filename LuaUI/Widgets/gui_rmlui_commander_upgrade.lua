--------------------------------------------------------------------------------
-- RmlUi Commander Upgrade
--
-- RmlUi port of Chili Commander Upgrade (gui_chili_commander_upgrade.lua).
-- Interface for commander upgrade selection: pick a slot, choose a module,
-- then accept to morph the selected commanders.
--------------------------------------------------------------------------------

local MODEL_NAME = "zk_comm_upgrade"
local DOC_PATH = "LuaUI/Widgets/rmlui/commander_upgrade.rml"

local moduleDefs, chassisDefs, upgradeUtilities, LEVEL_BOUND = VFS.Include("LuaRules/Configs/dynamic_comm_defs.lua")
local CreateCore = VFS.Include("LuaUI/Headers/rmlui/commander_upgrade_core.lua")

local rmlContext, document, dm

local upgradeUnitID = nil
local upgradeLevel = nil
local upgradeChassis = nil
local upgradeSlots = nil
local costMultiplier = 1
local morphBaseCost = 0
local morphBuildPower = 1
local activeSlotIndex = nil

local core = nil

--------------------------------------------------------------------------------
-- Data model mirror
--------------------------------------------------------------------------------

local model = {
	visible = false,
	slots = {},
	replacements = {},
	cost = 0,
	time = 0,
	active_slot = 0,
}

local function SyncSlots()
	local currentModules = core and core.GetCurrentModules() or {}
	local slots = {}
	for i = 1, #(upgradeSlots or {}) do
		local moduleDefID = currentModules[i]
		local defData = moduleDefID and moduleDefs[moduleDefID]
		slots[i] = {
			index = i,
			name = defData and defData.humanName or ("Slot " .. i),
			image = defData and defData.image or "",
			description = defData and defData.description or "",
			active = (i == activeSlotIndex),
		}
	end
	model.slots = slots
	if dm then dm:__SetDirty("slots") end
	model.active_slot = activeSlotIndex or 0
	if dm then dm:__SetDirty("active_slot") end
end

local function SyncReplacements()
	if not activeSlotIndex then
		model.replacements = {}
		if dm then dm:__SetDirty("replacements") end
		return
	end
	local slotData = upgradeSlots and upgradeSlots[activeSlotIndex]
	if not slotData then
		model.replacements = {}
		if dm then dm:__SetDirty("replacements") end
		return
	end
	local replacementSet = core.GetNewReplacementSet(upgradeLevel, upgradeChassis, slotData.slotAllows, activeSlotIndex)
	local replacements = {}
	for i = 1, #replacementSet do
		local defData = moduleDefs[replacementSet[i]]
		replacements[i] = {
			defID = replacementSet[i],
			name = defData and defData.humanName or ("Module " .. replacementSet[i]),
			image = defData and defData.image or "",
			description = defData and defData.description or "",
		}
	end
	model.replacements = replacements
	if dm then dm:__SetDirty("replacements") end
end

local function SyncCosts()
	local base, buildPower, multiplier = core.GetMorphCosts()
	morphBaseCost = base
	morphBuildPower = buildPower
	costMultiplier = multiplier
end

local function UpdateMorphCost(newCost)
	newCost = ((newCost or 0) + morphBaseCost)
	model.cost = math.floor(costMultiplier * newCost)
	if dm then dm:__SetDirty("cost") end
	model.time = math.floor(newCost / morphBuildPower)
	if dm then dm:__SetDirty("time") end
end

--------------------------------------------------------------------------------
-- UI flow
--------------------------------------------------------------------------------

local function HideMainWindow()
	model.visible = false
	if dm then dm:__SetDirty("visible") end
	activeSlotIndex = nil
	model.replacements = {}
	if dm then dm:__SetDirty("replacements") end
	SyncSlots()
end

local function OpenModuleWindow(unitID)
	local level = Spring.GetUnitRulesParam(unitID, "comm_level")
	local chassis = Spring.GetUnitRulesParam(unitID, "comm_chassis")
	local profileID = Spring.GetUnitRulesParam(unitID, "comm_profileID")
	costMultiplier = 2 ^ ((Spring.GetUnitRulesParam(unitID, "tech_level") or 1) - 1)

	upgradeUnitID = unitID
	upgradeLevel = level + 1
	upgradeChassis = chassis

	local chassisDef = chassisDefs[chassis]
	if not (chassisDef and chassisDef.levelDefs[math.min(chassisDef.maxNormalLevel, upgradeLevel)]) then
		return
	end

	local slotLevel = math.min(chassisDef.maxNormalLevel, upgradeLevel)
	local levelDef = chassisDef.levelDefs[slotLevel]
	upgradeSlots = levelDef.upgradeSlots

	if levelDef.extraLevelCostFunction then
		morphBaseCost = levelDef.extraLevelCostFunction(upgradeLevel)
	else
		morphBaseCost = levelDef.morphBaseCost or 0
	end
	morphBuildPower = levelDef.morphBuildPower or 1

	local alreadyOwned = {}
	local moduleCount = Spring.GetUnitRulesParam(unitID, "comm_module_count") or 0
	for i = 1, moduleCount do
		alreadyOwned[#alreadyOwned + 1] = Spring.GetUnitRulesParam(unitID, "comm_module_" .. i)
	end

	core.Reset(alreadyOwned)
	for i = 1, #upgradeSlots do
		core.UpdateSlotModule(i, upgradeSlots[i].defaultModule)
	end

	activeSlotIndex = nil
	model.visible = true
	if dm then dm:__SetDirty("visible") end
	model.replacements = {}
	if dm then dm:__SetDirty("replacements") end
	SyncSlots()
	UpdateMorphCost(0)
end

model.select_slot = function(ev, slotIndex)
	if activeSlotIndex == slotIndex then
		activeSlotIndex = nil
		HideMainWindow()
		model.visible = true
		if dm then dm:__SetDirty("visible") end
		return
	end
	activeSlotIndex = slotIndex
	SyncReplacements()
	SyncSlots()
end

model.pick_module = function(ev, moduleDefID)
	if not activeSlotIndex then
		return
	end
	core.UpdateSlotModule(activeSlotIndex, moduleDefID)
	activeSlotIndex = nil
	model.replacements = {}
	if dm then dm:__SetDirty("replacements") end
	SyncSlots()
	UpdateMorphCost(0)
end

model.accept = function()
	if not model.visible then
		return
	end
	local currentModules = core.GetCurrentModules()
	local units = Spring.GetSelectedUnits()
	local upgradableUnits = {}
	for i = 1, #units do
		local unitID = units[i]
		local level = Spring.GetUnitRulesParam(unitID, "comm_level")
		local chassis = Spring.GetUnitRulesParam(unitID, "comm_chassis")
		if level == upgradeLevel - 1 and chassis == upgradeChassis then
			upgradableUnits[#upgradableUnits + 1] = unitID
		end
	end
	if #upgradableUnits > 0 then
		local params = { upgradeLevel - 1, upgradeChassis }
		for i = 1, #upgradeSlots do
			params[i + 2] = currentModules[i]
		end
		Spring.GiveOrderToUnitArray(upgradableUnits, CMD.UPGRADE_UNIT or 40001, params, 0)
	end
	HideMainWindow()
end

model.cancel = function()
	HideMainWindow()
end

--------------------------------------------------------------------------------
-- Widget callins
--------------------------------------------------------------------------------

function widget:GetInfo()
	return {
		name = "RmlUi Commander Upgrade",
		desc = "Interface for commander upgrade selection (RmlUi port).",
		author = "GoogleFrog",
		date = "29 December 2015",
		license = "GNU GPL, v2 or later",
		handler = true,
		layer = -10,
		enabled = false,
	}
end

function widget:CommandNotify(cmdID, cmdParams, cmdOptions)
	if cmdID ~= (CMD.UPGRADE_UNIT or 40001) then
		return false
	end
	local units = Spring.GetSelectedUnits()
	for i = 1, #units do
		local unitID = units[i]
		local level = Spring.GetUnitRulesParam(unitID, "comm_level")
		local chassis = Spring.GetUnitRulesParam(unitID, "comm_chassis")
		if level and chassis and (not LEVEL_BOUND or level < LEVEL_BOUND) then
			OpenModuleWindow(unitID)
			return true
		end
	end
	return true
end

function widget:Initialize()
	if not RmlUi then
		widgetHandler:RemoveWidget(self)
		return
	end
	core = CreateCore({
		moduleDefs = moduleDefs,
		chassisDefs = chassisDefs,
		upgradeUtilities = upgradeUtilities,
	})
	rmlContext = RmlUi.GetContext("shared")
	dm = rmlContext:OpenDataModel(MODEL_NAME, model)
	if not dm then
		widgetHandler:RemoveWidget(self)
		return
	end
	document = rmlContext:LoadDocument(DOC_PATH, self)
	if not document then
		widgetHandler:RemoveWidget(self)
		return
	end
	document:Show()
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
