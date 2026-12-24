--------------------------------------------------------------------------------
-- RmlUi Commander Upgrade - logic core
--
-- Pure state machine extracted from gui_chili_commander_upgrade.lua.
-- No engine globals: moduleDefs/chassisDefs and upgradeUtilities are injected
-- via the config table, so this file is testable standalone under lupa.
--
-- Returns the factory: CreateCore(config) -> core
--   config.moduleDefs       array of module def tables (defaults {})
--   config.chassisDefs      chassis def tables (defaults {})
--   config.upgradeUtilities {ModuleIsValid, ModuleSetsAreIdentical,
--                            ModuleListToByDefID} (sensible fallbacks applied)
--------------------------------------------------------------------------------

local function CreateCore(config)
	config = config or {}
	local moduleDefs = config.moduleDefs or {}
	local chassisDefs = config.chassisDefs or {}
	local upgradeUtilities = config.upgradeUtilities or {}

	upgradeUtilities.ModuleListToByDefID = upgradeUtilities.ModuleListToByDefID or function(moduleList)
		local byDefID = {}
		for i = 1, #moduleList do
			local defID = moduleList[i]
			byDefID[defID] = (byDefID[defID] or 0) + 1
		end
		return byDefID
	end

	--------------------------------------------------------------------------------
	-- State
	--------------------------------------------------------------------------------

	local currentModulesBySlot = {}
	local currentModulesByDefID = {}
	local currentModuleData = {}
	local alreadyOwnedModules = {}
	local alreadyOwnedModulesByDefID = {}

	local upgradeSignature = { level = 0, chassis = 0, profileID = 0, alreadyOwned = {} }

	local morphBaseCost = 0
	local morphBuildPower = 1
	local costMultiplier = 1
	local activeSlotIndex = nil

	--------------------------------------------------------------------------------
	-- Validity / replacement sets (verbatim from the chili original)
	--------------------------------------------------------------------------------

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

				-- Add the module once accepted
				if accepted then
					replacementSet[#replacementSet + 1] = i
				end
			end
		end
		return replacementSet
	end

	--------------------------------------------------------------------------------
	-- Morph cost
	--------------------------------------------------------------------------------

	local function UpdateMorphCost(newCost)
		newCost = ((newCost or 0) + morphBaseCost)
		return math.floor(costMultiplier * newCost), math.floor(newCost / morphBuildPower)
	end

	--------------------------------------------------------------------------------
	-- Slot/module tracking internals
	--------------------------------------------------------------------------------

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

	local function Reset(newAlreadyOwned)
		currentModulesBySlot = {}
		currentModulesByDefID = {}
		currentModuleData = {}
		alreadyOwnedModules = newAlreadyOwned or {}
		alreadyOwnedModulesByDefID = upgradeUtilities.ModuleListToByDefID(alreadyOwnedModules)
	end

	local function GetCurrentModules()
		return currentModulesBySlot
	end

	local function GetModulesByDefID()
		return currentModulesByDefID
	end

	local function GetModuleData()
		return currentModuleData
	end

	local function GetAlreadyOwned()
		return alreadyOwnedModules
	end

	local function GetAlreadyOwnedByDefID()
		return alreadyOwnedModulesByDefID
	end

	local function GetUpgradeSignature()
		return upgradeSignature
	end

	--------------------------------------------------------------------------------
	-- Core API
	--------------------------------------------------------------------------------

	local core = {}

	function core.GetSlotModule(slot, emptyModule)
		return GetSlotModule(slot, emptyModule)
	end

	function core.UpdateSlotModule(slot, moduleDefID)
		return UpdateSlotModule(slot, moduleDefID)
	end

	function core.Reset(newAlreadyOwned)
		return Reset(newAlreadyOwned)
	end

	function core.ModuleIsValid(level, chassis, slotAllows, slotIndex)
		return ModuleIsValid(level, chassis, slotAllows, slotIndex)
	end

	function core.GetNewReplacementSet(level, chassis, slotAllows, ignoreSlot)
		return GetNewReplacementSet(level, chassis, slotAllows, ignoreSlot)
	end

	function core.UpdateMorphCost(newCost)
		return UpdateMorphCost(newCost)
	end

	function core.GetCurrentModules()
		return GetCurrentModules()
	end

	function core.GetModulesByDefID()
		return GetModulesByDefID()
	end

	function core.GetModuleData()
		return GetModuleData()
	end

	function core.GetAlreadyOwned()
		return GetAlreadyOwned()
	end

	function core.GetAlreadyOwnedByDefID()
		return GetAlreadyOwnedByDefID()
	end

	function core.GetUpgradeSignature()
		return GetUpgradeSignature()
	end

	function core.GetMorphCosts()
		return GetMorphCosts()
	end

	return core
end

return CreateCore
