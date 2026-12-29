-- Copyright (C) 2024 Brackman
-- Smartest Builders 3.6
-- Give player orders priority, including shift queues and area mex.
-- Target reclaimable features directly and queue the next one near completion.
-- Recover if an automatic order is rejected without a command notification.
-- Don't reclaim surplus metal without storage or put trees before affordable repairs.
-- Fix builder transfers, repeated orders, disappearing targets and enemy reclaim range.

function widget:GetInfo()
	return {
		name         = "Smartest Builders",
		desc         = "3.6 - Idle builders repair/build/reclaim depending on current resources",
		author       = "Brackman",
		date         = "2022-01-16, last change 2026-12-16",
		license      = "GNU GPL v2",
		layer        = -10000, -- see CommandNotify before commands are expanded
		enabled      = false
	}
end

include("keysym.h.lua")
VFS.Include("LuaRules/Configs/customcmds.h.lua")
local mmax = math.max
local msqrt = math.sqrt

local spGetUnitRulesParam = Spring.GetUnitRulesParam
local spGetUnitsInCylinder = Spring.GetUnitsInCylinder
local spGetFeaturesInCylinder = Spring.GetFeaturesInCylinder
local spGetFeatureResources = Spring.GetFeatureResources
local spGetUnitPosition = Spring.GetUnitPosition
local spGetUnitCurrentCommand = Spring.GetUnitCurrentCommand
local spGetUnitCommandCount = Spring.GetUnitCommandCount
local spGetFeaturePosition = Spring.GetFeaturePosition
local spGetFeatureReclaimable = Spring.GetFeatureReclaimable
local spGetUnitHealth = Spring.GetUnitHealth
local spGetUnitAllyTeam = Spring.GetUnitAllyTeam
local myTeamID = Spring.GetMyTeamID()
local myAllyTeamID = Spring.GetMyAllyTeamID()
local spGetGroundHeight = Spring.GetGroundHeight
local spGetUnitResources = Spring.GetUnitResources
local spGetGameFrame = Spring.GetGameFrame
local spGetUnitTeam = Spring.GetUnitTeam
local spValidUnitID = Spring.ValidUnitID
local spGetUnitDefID = Spring.GetUnitDefID
local spGetTeamResources = Spring.GetTeamResources
local spGetUnitIsCloaked = Spring.GetUnitIsCloaked
local spGetTeamList = Spring.GetTeamList
local spEcho = Spring.Echo
local spGiveOrderToUnit = Spring.GiveOrderToUnit

local idleBuilderList = {}
local idleBuilderListLength = 0
local idleBuilderListNotEmpty = false
local idleBuilderNr = 0 --number of all in idleBuilderList for which idleBuilderEnabledList is true
local currentListIndex = 1
local idleBuilderStatusList = {}
  --nil means builder is dead or has never been idle
  --function reference means builder is currently doing that function (if idleBuilderEnabledList[]==true); builders will always have reclaim function references instead of ReclaimOnlyIfNoTeamExcess function references so that team excess is updated correctly; builders will have updateBuilder function if update is needed even if they are busy
local idleBuilderParamsList = {}
local idleBuilderRepairTargetList = {}
local idleBuilderEnabledList = {}
  --nil means builder is not in idleBuilderList
  --false means builder is disabled due to a manual command or death but is still in idleBuilderList
  --true means builder is enabled and in idleBuilderList
local idleBuilderLastWidgetCmdFrameList = {}
local builderOrder = {} -- at most one task and its next reclaim
local expiredOrder = {}
local checkQueue = {}
local stopped = {}
local reclaimed = {} -- finished units that a reclaim turned back into nanoframes
local updateBuilder
local updateFrameDistance = 15
local updateFrameDistanceHalved
local idleBuilderNeedsActionReset = {}
local currentlyUpdatedBuilderID = nil --this is only set by GameFrame to lock the updating for UnitIdle
local buildRadiusExtension = 201
local lastComID = nil

--only checks personal and area cloaking state to enable/disable builder:
local idleCloakerList = {} --list of enabled cloaked areaCloakable builders
local idleCloakerListLength = 0
local idleCloakerListNotEmpty = false
local idleCloakerNr = 0 --number of all in idleCloakerList for which idleCloakerEnabledList is true
local idleCloakerEnabledList = {}
  --nil means cloaker is not in idleCloakerList
  --false means cloaker is disabled due to a manual command or death or decloaking but is still in idleCloakerList
  --true means cloaker is enabled and in idleCloakerList
local orderTable = {{}, {}, {}}
local airConFinishedFrames = {}

local caretakerDefID = UnitDefNames.staticcon.id
local striderhubDefID = UnitDefNames.striderhub.id
local athenaDefID = UnitDefNames.athena.id
local funnelwebDefID = UnitDefNames.striderfunnelweb.id
local terraDefID = UnitDefNames.terraunit.id
local mexDefID = UnitDefNames.staticmex.id

local craneDefID = UnitDefNames.planecon.id
local waspDefID = UnitDefNames.gunshipcon.id

local fireflyDefID = UnitDefNames.dronelight.id
local clawDefID = UnitDefNames.wolverine_mine.id
local lampDefID = UnitDefNames.tele_beacon.id
local gullDefID = UnitDefNames.dronecarry.id
local glintDefID = UnitDefNames.starlight_satellite.id
local viperDefID = UnitDefNames.droneheavyslow.id

local CMD_REPAIR = CMD.REPAIR
local CMD_RECLAIM = CMD.RECLAIM
local builderOptions = CMD.OPT_INTERNAL + CMD.OPT_SHIFT
local CMD_STOP = CMD.STOP
local CMD_WAIT = CMD.WAIT

local MIN_STORAGE = 0.5
local HIDDEN_STORAGE = 10000
local ORDER_TIMEOUT = 300 -- frames without a command echo

local function isBuilderType(unitDefID)
	local unitDef = UnitDefs[unitDefID]
	return unitDef and (unitDef.isBuilder and not unitDef.isFactory)
end

local function isCom(unitDefID)
	return UnitDefs[unitDefID].customParams.commtype
end

local function isAreaCloaker(unitID, unitDefID)
	local areaCloakable = UnitDefs[unitDefID].customParams.area_cloak
	local comAreaCloakable = spGetUnitRulesParam(unitID, "comm_area_cloak")
	return ((areaCloakable and areaCloakable ~=0) or (comAreaCloakable and comAreaCloakable ~=0))
end

local function isAreaCloaked(unitID)
	local areaCloaked = spGetUnitRulesParam(unitID, "areacloaked")
	return (areaCloaked and areaCloaked ~=0)
end

local function isInvalidUnit(unitDefID)
	return (unitDefID == fireflyDefID or unitDefID == clawDefID or unitDefID == lampDefID or unitDefID == gullDefID or unitDefID == glintDefID or unitDefID == viperDefID or not unitDefID)
end

local function isIdle(unitID)
	return spGetUnitCommandCount(unitID) == 0
end

local function isNotAtWaitCmd(unitID)
	return spGetUnitCurrentCommand(unitID) ~= CMD_WAIT
end

local function resStatus(teamID, resType, bp, rateChange) --1: deficit, 2: normal, 3: excess
	local current, storage, _, income, expense, _, _, received = spGetTeamResources(teamID, resType)
	if not storage then
		return 3
	end
	storage = mmax(storage - HIDDEN_STORAGE, MIN_STORAGE)
	local totalRate = income - expense + (received or 0) + rateChange
	if totalRate >= 0 and current >= storage then
		return 3
	end
	if storage <= MIN_STORAGE then
		return totalRate < 0 and 1 or 3
	end
	-- Keep the metal buffer for building. Low energy alone needn't interrupt repairs.
	if current < 100 and totalRate < (resType == "metal" and bp or 0) then
		return 1
	end
	if totalRate >= 0 and current >= storage-50 then
		return 3
	end
	return 2
end

local function removeOrder(unitID, orders)
	orders.cancel = true
	-- Remove the successor first so it cannot start when the current task ends.
	for i=#orders,1,-1 do
		local order = orders[i]
		if order.tag and (not order.removing or spGetGameFrame() - order.removing >= ORDER_TIMEOUT) then
			if spGiveOrderToUnit(unitID, CMD.REMOVE, {order.tag}, 0) then
				order.removing = spGetGameFrame()
			end
		end
	end
end

-- Append, even if the queue looks empty. A player order may be on its way.
-- Unlike an ordinary shifted order, INSERT never toggles a matching order off.
local function appendOrder(unitID, cmdID, target, x, z, range)
	-- Use the engine's five-parameter target form. A player's shift-click
	-- on that same target (one parameter) must not cancel both commands.
	local params
	if cmdID == CMD_RAW_MOVE then
		params = {-1, cmdID, builderOptions, x, spGetGroundHeight(x,z), z, 16}
	else
		params = {-1, cmdID, builderOptions, target, x, spGetGroundHeight(x,z), z, range}
	end
	if spGiveOrderToUnit(unitID, CMD.INSERT, params, CMD.OPT_ALT) then
		local orders = builderOrder[unitID] or {}
		orders[#orders+1] = {id = cmdID, target = target, params = params, pending = spGetGameFrame()}
		builderOrder[unitID] = orders
	end
end

local function giveOrder(unitID, cmdID, target, x, z, range)
	local orders = builderOrder[unitID]
	if orders then
		if orders[1].id ~= cmdID or orders[1].target ~= target then
			removeOrder(unitID, orders) -- choose again on idle
		end
	elseif isIdle(unitID) then
		appendOrder(unitID, cmdID, target, x, z, range)
	end
end

local function wait(unitID, x, z, range, speed, bp, busy, rateChange, unitsInRange, featuresInRange)
	local currentX,_,currentZ = spGetUnitPosition(unitID)
	if speed ~= 0 and currentX and (currentX-x)^2 + (currentZ-z)^2 > 16*16 then
		giveOrder(unitID, CMD_RAW_MOVE, nil, x, z)
	elseif builderOrder[unitID] then
		removeOrder(unitID, builderOrder[unitID])
	end
	idleBuilderStatusList[unitID] = wait
	return false --noActionFound
end

local function tryReclaimEnemy(unitID, x, z, range, speed, unitsInRange)
	if speed ~= 0 then
		range = range - buildRadiusExtension
	end
	local maxBuildProgress = 0
	local minCaptureProgress = 0.5
	local unitToReclaim = nil
	for indx=1,#unitsInRange do
		local unitInRange = unitsInRange[indx]
		if spGetUnitAllyTeam(unitInRange) ~= myAllyTeamID then
			local _,_,_,captureProgress,buildProgress = spGetUnitHealth(unitInRange)
			if buildProgress and buildProgress < 1.0 and unitInRange ~= unitID and captureProgress and captureProgress <= minCaptureProgress and not isInvalidUnit(spGetUnitDefID(unitInRange)) and ((buildProgress > maxBuildProgress and captureProgress <= minCaptureProgress) or captureProgress < minCaptureProgress) then
				local xTarget,_,zTarget = spGetUnitPosition(unitInRange)
				if xTarget and zTarget then
					xTarget, zTarget = xTarget - x, zTarget - z
					if xTarget*xTarget + zTarget*zTarget < range*range then
						maxBuildProgress = buildProgress
						minCaptureProgress = captureProgress
						unitToReclaim = unitInRange
					end
				end
			end
		end
	end
	if unitToReclaim and spValidUnitID(unitID) then
		giveOrder(unitID, CMD_RECLAIM, unitToReclaim, x, z, range)
		idleBuilderStatusList[unitID] = updateBuilder--instead of tryReclaimEnemy to update checks for best target
		return false
	else
		return true --noActionFound
	end
end

local function tryRepair(unitID, x, z, range, speed, bp, busy, rateChange, unitsInRange, featuresInRange)
	local maxMissingRelHealth = 0.0
	local minCaptureProgress = 0.5
	local unitToRepair = nil
	local currentX
	local currentZ
	if speed ~= 0 then
		currentX,_,currentZ = spGetUnitPosition(unitID)
		currentX = currentX or x
		currentZ = currentZ or z
	end
	for indx=1,#unitsInRange do
		local unitInRange = unitsInRange[indx]
		if spGetUnitAllyTeam(unitInRange) == myAllyTeamID then
			local health,maxHealth,_,captureProgress,buildProgress = spGetUnitHealth(unitInRange)
			if health and maxHealth and health < maxHealth and unitInRange ~= unitID and buildProgress and buildProgress >= 1.0 and captureProgress and captureProgress <= minCaptureProgress and not isInvalidUnit(spGetUnitDefID(unitInRange)) and UnitDefs[spGetUnitDefID(unitInRange)].repairable and maxHealth ~= 0 then
				local missingRelHealth = 1.0 - health/maxHealth
				if speed ~= 0 then
					local dist = 0.0
					local xTarget,_,zTarget = spGetUnitPosition(unitInRange)
					if xTarget then
						xTarget, zTarget = xTarget-currentX, zTarget-currentZ
						dist = msqrt(xTarget*xTarget + zTarget*zTarget)
					end
					missingRelHealth = missingRelHealth / (1.0 / bp + dist / (speed * missingRelHealth * UnitDefs[spGetUnitDefID(unitInRange)].metalCost))
				end
				if (missingRelHealth > maxMissingRelHealth and captureProgress <= minCaptureProgress) or captureProgress < minCaptureProgress then
					maxMissingRelHealth = missingRelHealth
					minCaptureProgress = captureProgress
					unitToRepair = unitInRange
				end
			end
		end
	end
	if unitToRepair and spValidUnitID(unitID) then
		idleBuilderRepairTargetList[unitID] = unitToRepair
		giveOrder(unitID, CMD_REPAIR, unitToRepair, x, z, range)
		idleBuilderStatusList[unitID] = tryRepair
		return false, featuresInRange
	else
		return true, featuresInRange
	end
end

local function tryRepairAndKeepTarget(unitID, x, z, range, speed, bp, busy, rateChange, unitsInRange, featuresInRange)
	if busy and idleBuilderStatusList[unitID] == tryRepair and spValidUnitID(idleBuilderRepairTargetList[unitID]) then
		local xTarget,_,zTarget = spGetUnitPosition(idleBuilderRepairTargetList[unitID])
		if xTarget then
			xTarget,zTarget = xTarget-x,zTarget-z
			if xTarget*xTarget + zTarget*zTarget <= range*range then
				local health,maxHealth,_,captureProgress,buildProgress = spGetUnitHealth(idleBuilderRepairTargetList[unitID])
				if health and maxHealth and captureProgress and buildProgress and health < maxHealth and captureProgress <= 0.5 and buildProgress >= 1.0 then
					return false, featuresInRange
				end
			end
		end
	end
	return tryRepair(unitID, x, z, range, speed, bp, busy, rateChange, unitsInRange, featuresInRange)
end

local function tryBuildOwn(unitID, x, z, range, speed, bp, busy, rateChange, unitsInRange, featuresInRange) --only own squad units or allied mex so far
	local maxBuildProgress = 0
	local minCaptureProgress = 0.5
	local bestMobility = 1
	local unitToRepair = nil
	for indx=1,#unitsInRange do
		local unitInRange = unitsInRange[indx]
		local _,_,_,captureProgress,buildProgress = spGetUnitHealth(unitInRange)
		if buildProgress and buildProgress < 1.0 and unitInRange ~= unitID and captureProgress and captureProgress <= minCaptureProgress then
			local unitDefInRange = spGetUnitDefID(unitInRange)
			local mobility
			if unitDefInRange and UnitDefs[unitDefInRange].speed == 0 then
				mobility = 0
			else
				mobility = 1
			end
			if (spGetUnitTeam(unitInRange) == myTeamID or (unitDefInRange == mexDefID and spGetUnitAllyTeam(unitInRange) == myAllyTeamID)) and (((mobility < bestMobility or (mobility <= bestMobility and buildProgress > maxBuildProgress)) and captureProgress <= minCaptureProgress) or captureProgress < minCaptureProgress) and not isInvalidUnit(unitDefInRange) and not reclaimed[unitInRange] and isNotAtWaitCmd(unitInRange) then
				minCaptureProgress = captureProgress
				bestMobility = mobility
				maxBuildProgress = buildProgress
				unitToRepair = unitInRange
			end
		end
	end
	if unitToRepair and spValidUnitID(unitID) then
		giveOrder(unitID, CMD_REPAIR, unitToRepair, x, z, range)
		idleBuilderStatusList[unitID] = updateBuilder--instead of tryBuildOwn to update checks for best target
		return false, featuresInRange
	else
		return true, featuresInRange
	end
end

-- Some maps set metal on individual features after definitions have loaded.
-- Plain area reclaim skips them, and Ctrl-area can take metal instead of trees.
local function isReclaimable(featureID)
	if spGetFeatureReclaimable then
		return spGetFeatureReclaimable(featureID)
	end
	local def = FeatureDefs[Spring.GetFeatureDefID(featureID)]
	return def and def.reclaimable
end

local function reclaimFeature(unitID, x, z, range, featuresInRange, energy, action, skipMetal, after)
	featuresInRange = featuresInRange or spGetFeaturesInCylinder(x, z, range)
	local bestDist = range*range
	local target, targetX, targetZ
	for indx=1,#featuresInRange do
		local featureID = featuresInRange[indx]
		local metal,_,power = spGetFeatureResources(featureID)
		local amount = energy and (power or 0) or metal
		if featureID ~= after and amount and amount >= 0.05 and not (skipMetal and metal >= 0.05) and isReclaimable(featureID) then
			local fx,_,fz = spGetFeaturePosition(featureID)
			local dist = fx and ((fx-x)^2 + (fz-z)^2)
			if dist and dist <= bestDist then
				bestDist = dist
				target, targetX, targetZ = featureID, fx, fz
			end
		end
	end
	if target then
		if after then
			appendOrder(unitID, CMD_RECLAIM, Game.maxUnits + target, targetX, targetZ, 0)
		else
			giveOrder(unitID, CMD_RECLAIM, Game.maxUnits + target, targetX, targetZ, 0)
			idleBuilderStatusList[unitID] = action
		end
		return false, featuresInRange
	end
	return true, featuresInRange
end

local function tryReclaimMetal(unitID, x, z, range, speed, bp, busy, rateChange, unitsInRange, featuresInRange)
	return reclaimFeature(unitID, x, z, range, featuresInRange, false, tryReclaimMetal)
end

local function tryReclaimEnergy(unitID, x, z, range, speed, bp, busy, rateChange, unitsInRange, featuresInRange)
	return reclaimFeature(unitID, x, z, range, featuresInRange, true, tryReclaimEnergy, rateChange.metalExcess)
end

local function tryReclaimMetalOnlyIfNoTeamExcess(unitID, x, z, range, speed, bp, busy, rateChange, unitsInRange, featuresInRange)
	local noTeamMetalExcess = false
	local allyTeamTeams = spGetTeamList(myAllyTeamID)
	if allyTeamTeams then
		for teamIndex,teamID in pairs(allyTeamTeams) do
			noTeamMetalExcess = noTeamMetalExcess or (teamID ~= myTeamID and resStatus(teamID, "metal", bp, 0) < 3)
		end
	end
	if noTeamMetalExcess then
		return tryReclaimMetal(unitID, x, z, range, speed, bp, busy, rateChange, unitsInRange, featuresInRange)
	end
	return true, featuresInRange --noActionFound
end

local function tryReclaimEnergyOnlyIfNoTeamExcess(unitID, x, z, range, speed, bp, busy, rateChange, unitsInRange, featuresInRange)
	local noTeamEnergyExcess = false
	local allyTeamTeams = spGetTeamList(myAllyTeamID)
	if allyTeamTeams then
		for teamIndex,teamID in pairs(allyTeamTeams) do
			noTeamEnergyExcess = noTeamEnergyExcess or (teamID ~= myTeamID and resStatus(teamID, "energy", bp, 0) < 3)
		end
	end
	if noTeamEnergyExcess then
		return tryReclaimEnergy(unitID, x, z, range, speed, bp, busy, rateChange, unitsInRange, featuresInRange)
	end
	return true, featuresInRange --noActionFound
end

local function tryBuildNoobAlly(unitID, x, z, range, speed, bp, busy, rateChange, unitsInRange, featuresInRange)
	--idleBuilderStatusList[unitID] = tryBuildNoobAlly
	return true, featuresInRange --noActionFound
end

local function updateBuilderParams(unitID, unitDefID)
	local unitDef = UnitDefs[unitDefID]
	local x,_,z = spGetUnitPosition(unitID)
	local speed = unitDef.speed
	local range
	if speed == 0 then
		range = unitDef.buildDistance
	else
		range = unitDef.buildDistance + buildRadiusExtension
	end
	idleBuilderParamsList[unitID] = {x = x, z = z, range = range, speed = speed, bp = unitDef.buildSpeed}
	return unitID
end

local function disableBuilder(unitID)
	if idleBuilderEnabledList[unitID] then
		idleBuilderNr = idleBuilderNr - 1
		idleBuilderListNotEmpty = (idleBuilderNr > 0)
		idleBuilderEnabledList[unitID] = false
	end
end

-- UnitCommand precedes the queue change. Match the echoed INSERT once,
-- then keep its tag for the lifetime of the task.
local function findTag(unitID, order, count)
	local params = order.params
	for i=count,1,-1 do
		local id,opts,tag,p1,p2,p3,p4,p5 = spGetUnitCurrentCommand(unitID, i)
		if id == order.id and opts == builderOptions and (not order.tag or tag == order.tag)
				and p1 == params[4] and p2 == params[5] and p3 == params[6] and p4 == params[7] and p5 == params[8] then
			return tag
		end
	end
end

local function canUpdate(unitID)
	if spGetUnitTeam(unitID) ~= myTeamID then
		disableBuilder(unitID)
		return false
	end
	local count = spGetUnitCommandCount(unitID)
	if not count then
		return false
	end
	local orders = builderOrder[unitID]
	if orders then
		local owned = 0
		for i=#orders,1,-1 do
			local order = orders[i]
			if order.pending then
				if spGetGameFrame() - order.pending >= ORDER_TIMEOUT then
					-- AllowCommand can reject an INSERT silently. Allow another
					-- attempt, but remember the signature in case it was just late.
					expiredOrder[unitID] = table.remove(orders, i)
				end
			else
				order.tag = findTag(unitID, order, count)
				if order.tag then
					owned = owned + 1
				else
					table.remove(orders, i)
				end
			end
		end
		if #orders > 0 then
			-- Zero-K can temporarily put RAW_BUILD in front of our target.
			if stopped[unitID] or orders.cancel or (count > owned and not (count == owned+1 and spGetUnitCurrentCommand(unitID) == CMD_RAW_BUILD)) then
				removeOrder(unitID, orders)
				return false
			end
			return owned == #orders
		end
		builderOrder[unitID] = nil
	end
	if count ~= 0 or stopped[unitID] then
		disableBuilder(unitID)
		return false
	end
	return true
end

updateBuilder = function(unitID, busy, after)
	if checkQueue[unitID] or not canUpdate(unitID) then
		return
	end
	busy = busy and builderOrder[unitID] ~= nil
	if not busy then
		idleBuilderNeedsActionReset[unitID] = nil
	end
	local idleBuilderParams = idleBuilderParamsList[unitID]
	if not idleBuilderParams or select(5,spGetUnitHealth(unitID)) ~= 1 then
		return
	end
	local x = idleBuilderParams.x
	local z = idleBuilderParams.z
	local range = idleBuilderParams.range
	local speed = idleBuilderParams.speed
	local bp = idleBuilderParams.bp
	local unitsInRange = spValidUnitID(unitID) and spGetUnitsInCylinder(x,z,range)
	if unitsInRange and tryReclaimEnemy(unitID, x, z, range, speed, unitsInRange) then --and (idleBuilderStatusList[unitID] ~= tryReclaimEnemy or not busy)
		local noActionFound = true
		local orderTableIdx = 1
		local featuresInRange = nil
		local status = {}
		local rateChange
		if busy and spValidUnitID(unitID) then
			local metalMake, metalUse, energyMake, energyUse = spGetUnitResources(unitID)
			rateChange = {metal = (metalUse or 0) - (metalMake or 0), energy = (energyUse or 0) - (energyMake or 0)}
		else
			rateChange = {metal = 0, energy = 0}
		end
		for _,resType in pairs({"metal", "energy"}) do
			status[resType] = resStatus(myTeamID, resType, bp, rateChange[resType])
		end
		rateChange.metalExcess = status.metal == 3
		if busy then
			while noActionFound and orderTableIdx <= #(orderTable[status.metal][status.energy]) do
				noActionFound = (idleBuilderStatusList[unitID] ~= orderTable[status.metal][status.energy][orderTableIdx])
				if noActionFound then
					noActionFound, featuresInRange = orderTable[status.metal][status.energy][orderTableIdx](unitID, x, z, range, speed, bp, busy, rateChange, unitsInRange, featuresInRange)
					orderTableIdx = orderTableIdx + 1
				elseif after then
					-- Only queue more of the same resource if it still wins.
					local action = idleBuilderStatusList[unitID]
					local energy = action == tryReclaimEnergy
					reclaimFeature(unitID, x, z, range, featuresInRange, energy, action, energy and rateChange.metalExcess, after)
				end
			end
			if noActionFound and idleBuilderStatusList[unitID] ~= wait and spValidUnitID(unitID) then
				wait(unitID, x, z, range, speed, bp, busy, rateChange, unitsInRange, featuresInRange)
			end
		else
			while noActionFound and orderTableIdx <= #(orderTable[status.metal][status.energy]) do
				noActionFound, featuresInRange = orderTable[status.metal][status.energy][orderTableIdx](unitID, x, z, range, speed, bp, busy, rateChange, unitsInRange, featuresInRange)
				orderTableIdx = orderTableIdx + 1
			end
			if noActionFound and spValidUnitID(unitID) then
				wait(unitID, x, z, range, speed, bp, busy, rateChange, unitsInRange, featuresInRange)
				--idleBuilderStatusList[unitID] = wait
			end
		end
	end
	idleBuilderLastWidgetCmdFrameList[unitID] = spGetGameFrame()
	return nil
end

local function addBuilder(unitID, unitDefID)
	if not idleBuilderEnabledList[unitID] then
		idleBuilderStatusList[unitID] = nil
		if idleBuilderEnabledList[unitID] == nil then
			idleBuilderListLength = idleBuilderListLength + 1
			idleBuilderList[idleBuilderListLength] = unitID
		end
		updateBuilderParams(unitID, unitDefID)
		if isCom(unitDefID) then
			lastComID = unitID
		end
		idleBuilderNr = idleBuilderNr + 1
		idleBuilderEnabledList[unitID] = true
		idleBuilderListNotEmpty = true
	end
	if idleBuilderStatusList[unitID] ~= wait then
		if unitID ~= currentlyUpdatedBuilderID and spGetGameFrame() > (idleBuilderLastWidgetCmdFrameList[unitID] or 0) then
			updateBuilder(unitID, false)
		else
			idleBuilderNeedsActionReset[unitID] = true
		end
	end
end

local function disableCloaker(unitID)
	if idleCloakerEnabledList[unitID] then
		idleCloakerNr = idleCloakerNr - 1
		idleCloakerListNotEmpty = (idleCloakerNr > 0)
		idleCloakerEnabledList[unitID] = false

	end
end

local function addCloaker(unitID)
	if idleCloakerEnabledList[unitID] == nil then
		idleCloakerList[idleCloakerListLength + 1] = unitID
		idleCloakerListLength = idleCloakerListLength + 1
		idleCloakerNr = idleCloakerNr + 1

	elseif not idleCloakerEnabledList[unitID] then
		idleCloakerNr = idleCloakerNr + 1

	end
	idleCloakerEnabledList[unitID] = true
	idleCloakerListNotEmpty = true
end

function widget:Initialize()
	local loadText  = "LOADED "
	if(Spring.IsReplay() or Spring.GetSpectatingState()) then
		spEcho(loadText.."AND REMOVED "..widget:GetInfo().name)
		widgetHandler:RemoveWidget()
	else
		spEcho(loadText..widget:GetInfo().name)
		--metal deficit:
		orderTable[1][1] = {tryReclaimMetal, tryReclaimEnergy, tryRepairAndKeepTarget, tryBuildOwn} --energy deficit
		orderTable[1][2] = {tryRepairAndKeepTarget, tryReclaimMetal, tryReclaimEnergy, tryBuildOwn} --energy normal
		orderTable[1][3] = {tryRepairAndKeepTarget, tryReclaimMetal, tryBuildOwn, tryReclaimEnergyOnlyIfNoTeamExcess} --energy excess
		--metal normal:
		orderTable[2][1] = {tryReclaimEnergy, tryReclaimMetal, tryBuildOwn, tryRepairAndKeepTarget} --energy deficit
		orderTable[2][2] = {tryRepairAndKeepTarget, tryBuildOwn, tryReclaimMetal, tryReclaimEnergy} --energy normal
		orderTable[2][3] = {tryRepairAndKeepTarget, tryBuildOwn, tryReclaimMetal, tryReclaimEnergyOnlyIfNoTeamExcess} --energy excess
		--metal excess:
		orderTable[3][1] = {tryReclaimEnergy, tryReclaimMetalOnlyIfNoTeamExcess, tryBuildOwn, tryRepairAndKeepTarget} --energy deficit
		orderTable[3][2] = {tryBuildOwn, tryRepairAndKeepTarget, tryReclaimEnergy, tryReclaimMetalOnlyIfNoTeamExcess, tryBuildNoobAlly} --energy normal
		orderTable[3][3] = {tryBuildOwn, tryRepairAndKeepTarget, tryReclaimMetalOnlyIfNoTeamExcess, tryReclaimEnergyOnlyIfNoTeamExcess, tryBuildNoobAlly} --energy excess
		local myUnits = Spring.GetTeamUnits(myTeamID)
		if myUnits then
			for myUnitIndx=1,#myUnits do
				local myUnitID = myUnits[myUnitIndx]
				if spValidUnitID(myUnitID) and isIdle(myUnitID) and select(5,spGetUnitHealth(myUnitID))==1 then
					widget:UnitIdle(myUnitID, spGetUnitDefID(myUnitID), myTeamID)
				end
			end
		end
		if updateFrameDistance > 1 then
			updateFrameDistanceHalved = math.ceil(0.5 * updateFrameDistance)
		else
			updateFrameDistanceHalved = 0
		end
	end
end

function widget:UnitIdle(unitID, unitDefID, unitTeam)
	if unitTeam == myTeamID and isBuilderType(unitDefID) then
		local areaCloakable = isAreaCloaker(unitID, unitDefID)
		if not(areaCloakable and isAreaCloaked(unitID)) then
			local airConFinishedFrame = airConFinishedFrames[unitID]
			if airConFinishedFrame and airConFinishedFrame + 1 >= (spGetGameFrame() or 0) then
				airConFinishedFrames[unitID] = nil
			else
				checkQueue[unitID] = true
			end
		end
		if areaCloakable and spGetUnitIsCloaked(unitID) then
			addCloaker(unitID)
		end
	end
end

function widget:UnitFinished(unitID, unitDefID, unitTeam)
	reclaimed[unitID] = nil
	if unitTeam == myTeamID and (unitDefID == caretakerDefID or unitDefID == striderhubDefID or unitDefID == athenaDefID or unitDefID == funnelwebDefID) then
		widget:UnitIdle(unitID, unitDefID, unitTeam)
	elseif unitDefID == craneDefID or unitDefID == waspDefID then
		airConFinishedFrames[unitID] = spGetGameFrame()
	end
end

function widget:UnitDestroyed(unitID, unitDefID, unitTeam, attackerID, attackerDefID, attackerTeam)
	disableBuilder(unitID)
	idleBuilderStatusList[unitID] = nil
	idleBuilderParamsList[unitID] = nil
	idleBuilderRepairTargetList[unitID] = nil
	idleBuilderLastWidgetCmdFrameList[unitID] = nil
	idleBuilderNeedsActionReset[unitID] = nil
	airConFinishedFrames[unitID] = nil
	builderOrder[unitID], checkQueue[unitID], stopped[unitID] = nil, nil, nil
	expiredOrder[unitID] = nil
	reclaimed[unitID] = nil
	disableCloaker(unitID)
end

function widget:UnitGiven(unitID, unitDefID, newTeam, oldTeam)
	if newTeam == myTeamID then
		if isIdle(unitID) then
			widget:UnitIdle(unitID, unitDefID, newTeam)
		end
	end
end

function widget:UnitTaken(unitID, unitDefID, oldTeam, newTeam)
	if oldTeam == myTeamID then
		widget:UnitDestroyed(unitID, unitDefID, oldTeam, nil, nil, nil)
	end
end

function widget:UnitReverseBuilt(unitID, unitDefID, unitTeam)
	reclaimed[unitID] = true -- the engine ends an automatic repair of it at once
	if(unitTeam == myTeamID) then -- and idleBuilderEnabledList[unitID] ~= nil and select(5,spGetUnitHealth(unitID))==1
		disableBuilder(unitID)
		disableCloaker(unitID)
	end
end

function widget:PlayerChanged(playerID)
	myTeamID = Spring.GetMyTeamID()
	myAllyTeamID = Spring.GetMyAllyTeamID()
end

function widget:TeamChanged(teamID)
	myTeamID = Spring.GetMyTeamID()
	myAllyTeamID = Spring.GetMyAllyTeamID()
end

function widget:UnitCmdDone(unitID)
	local orders = builderOrder[unitID]
	if orders and orders[2] then
		checkQueue[unitID] = true
	end
end

function widget:GameFrame(frame)
	for unitID in pairs(checkQueue) do
		checkQueue[unitID] = nil
		if canUpdate(unitID) and not builderOrder[unitID] then
			local unitDefID = spGetUnitDefID(unitID)
			if isBuilderType(unitDefID) and not (isAreaCloaker(unitID, unitDefID) and isAreaCloaked(unitID)) then
				addBuilder(unitID, unitDefID)
			end
		end
	end
	-- A direct reclaim would otherwise wait for another round trip per feature.
	-- Look ahead once, with about a second of work left at this builder's rate.
	if frame % 6 == 0 then
		for unitID,orders in pairs(builderOrder) do
			local order = orders[1]
			if order.tag and not orders.cancel and not orders[2] and not order.checked
					and order.id == CMD_RECLAIM and order.target >= Game.maxUnits and idleBuilderEnabledList[unitID] then
				local featureID = order.target - Game.maxUnits
				local metal,_,energy,_,left,total = spGetFeatureResources(featureID)
				if metal and (total and total*left or metal+energy) <= idleBuilderParamsList[unitID].bp then
					order.checked = true
					updateBuilder(unitID, true, featureID)
				end
			end
		end
	end
	if frame % updateFrameDistance == updateFrameDistanceHalved then
		if idleCloakerListNotEmpty then
			for cloakerIdx=1,idleCloakerListLength do
				local cloakerID = idleCloakerList[cloakerIdx]
				if idleCloakerEnabledList[cloakerID] then
					if isAreaCloaked(cloakerID) then
						disableBuilder(cloakerID)
					elseif not idleBuilderEnabledList[cloakerID] and isIdle(cloakerID) then
						addBuilder(cloakerID, spGetUnitDefID(cloakerID))
					end
				end
			end
		end
		if idleBuilderListNotEmpty then
			repeat currentListIndex = (currentListIndex % idleBuilderListLength) + 1
			until idleBuilderEnabledList[idleBuilderList[currentListIndex]]
			currentlyUpdatedBuilderID = idleBuilderList[currentListIndex]
			currentlyUpdatedBuilderID = updateBuilder(currentlyUpdatedBuilderID, not idleBuilderNeedsActionReset[currentlyUpdatedBuilderID])
		end
		WG.smartestBuildersFrame = frame
	end
end

local function playerOrder(unitID)
	local order = builderOrder[unitID]
	if order then
		order.cancel = true
		checkQueue[unitID] = true
	end
end

function widget:CommandNotify(cmdID, cmdParams, cmdOptions)
	local selected = Spring.GetSelectedUnits()
	for i=1,#selected do
		playerOrder(selected[i])
	end
end

function widget:UnitCommandNotify(unitID, cmdID, cmdParams, cmdOptions)
	playerOrder(unitID)
end

function widget:UnitCommand(unitID, unitDefID, unitTeam, cmdID, cmdParams, cmdOptions, cmdTag, playerID)
	if unitTeam ~= myTeamID or not isBuilderType(unitDefID) then
		return
	end
	local orders = builderOrder[unitID]
	if cmdID == CMD.INSERT and playerID == Spring.GetMyPlayerID() and cmdParams[1] == -1 and cmdParams[3] == builderOptions then
		local order = orders and orders[#orders]
		local expired = expiredOrder[unitID]
		if order and order.pending and cmdParams[2] == order.id and cmdParams[4] == order.params[4] then
			order.pending = nil
		elseif expired and cmdParams[2] == expired.id and cmdParams[4] == expired.params[4] then
			-- A very late echo must not restart a stopped builder or follow a player queue.
			expiredOrder[unitID] = nil
			expired.pending = nil
			orders = orders or {}
			orders[#orders+1] = expired
			orders.cancel = true
			builderOrder[unitID] = orders
		end
	elseif playerID and playerID >= 0 and cmdID ~= CMD.REMOVE then
		-- Network orders can be marked synced too. Gadgets use player -1.
		stopped[unitID] = cmdID == CMD_STOP or nil
	end
	if orders or idleBuilderEnabledList[unitID] then
		checkQueue[unitID] = true
	end
end

function widget:UnitCreated(unitID, unitDefID, unitTeam, builderID)
	reclaimed[unitID] = nil
	--just in case a new builder has the same unitID as a previously destroyed one that has not been deleted properly (because readded):
	if idleBuilderEnabledList[unitID] ~= nil then
		widget:UnitDestroyed(unitID, unitDefID, unitTeam)
	elseif idleCloakerEnabledList[unitID] ~= nil then
		disableCloaker(unitID)
	end
	if unitTeam == myTeamID then
		if unitDefID and isCom(unitDefID) then
			if builderID then
				widget:UnitIdle(unitID, unitDefID, unitTeam)
			elseif lastComID and idleBuilderEnabledList[lastComID] then
				widget:UnitIdle(unitID, unitDefID, unitTeam)
			end
		end
	end
	if idleBuilderListNotEmpty and unitDefID ~= terraDefID then --not updating on terra solves bug that terra build cmd cancels 1st building in queue
		local x,_,z = spGetUnitPosition(unitID)
		local unitsInRange = spGetUnitsInCylinder(x,z,500,myTeamID)
		for indx=1,#unitsInRange do
			local unitInRange = unitsInRange[indx]
			if idleBuilderEnabledList[unitInRange] and unitInRange ~= currentlyUpdatedBuilderID then
				updateBuilder(unitInRange, true)
			end
		end
	end
end

function widget:UnitCloaked(unitID, unitDefID, unitTeam)
	if unitTeam == myTeamID and isBuilderType(unitDefID) and isAreaCloaker(unitID, unitDefID) then --and idleBuilderEnabledList[unitID] ~= nil and spGetUnitIsCloaked(unitID)
		if isIdle(unitID) then --idleBuilderEnabledList[unitID] then
			addCloaker(unitID)
		end
		if isAreaCloaked(unitID) then
			disableBuilder(unitID)
		end
	end
end

function widget:UnitDecloaked(unitID, unitDefID, unitTeam)
	if unitTeam == myTeamID then
		if isAreaCloaker(unitID, unitDefID) and isBuilderType(unitDefID) and isIdle(unitID) then
			addBuilder(unitID, unitDefID)
		end
		disableCloaker(unitID)
	end
end
