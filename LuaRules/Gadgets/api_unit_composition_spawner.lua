--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
if not gadgetHandler:IsSyncedCode() then
	return
end
--------------------------------------------------------------------------------
--------------------------------------------------------------------------------


function gadget:GetInfo()
	return {
		name      = "Unit Composition Spawning API",
		desc      = "Implements unit spawning and composition building functions",
		author    = "Stiofan",
		date      = "2026",
		license   = "GNU GPL, v2 or later",
		layer     = 0,
		enabled   = true  --  loaded by default?
	}
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local spGetGameFrame = Spring.GetGameFrame

local modOptions = Spring.GetModOptions()
local GaiaTeamID = Spring.GetGaiaTeamID()
local mapSizeX, mapSizeZ = Game.mapSizeX, Game.mapSizeZ
local classGroupings, sectionGroupings, defaultTaggedUnitDefNames , taggedUnitDefIDs = VFS.Include("LuaRules/Configs/unit_class_groupings.lua")
local allCompositions = VFS.Include("LuaRules/Configs/unit_compositions.lua")
local SPACING_MIN = 0
local SPACING_MAX = 80
local Y_OFFSET = 0

-- we can prequeue spawns, so can offload some work other gadets would need to do.
-- structure of {{spawnFrame,teamID, x, z, unitComposition}, ...}
local queuedSpawns = {}


--Utilities
--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

-- adds Unit List lists together! accounts for different "spellings"
local function AddCompositionLists(tableList)
	local returnList = {}
	for index, table in ipairs(tableList) do
		for i, v in pairs(table) do
			if type(v) == "table" then
				returnList[#returnList +1] = v
			elseif type(i) =="table" then
				returnList[#returnList +1] = i
			elseif type(i) =="string"and type(v) == "number" then
				returnList[#returnList +1] = {unitDefName = i, unitCount = v}
			else
				Spring.Echo("Input of AddCompositionLists unit_composition_spawner has error")
				--Spring.Utilities.TableEcho(table)
			end
		end
	end
	return returnList
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

--
local function CheckTagInGroupMatch(tagsToMatch,groupsToMatch)
	for index, tag in ipairs(tagsToMatch) do
		for index, group in ipairs(groupsToMatch) do
			if tag == group  then
				return true
			end
		end
	end
	return false
end

local function GetUnitDefListByClassGroupGroupSectionAndMoveType(taggedUnitDefNameTable,classGroups,sectionGroups,moveGroups)
	local returnUnitList
	for unitDefName, unitDefTags in pairs(taggedUnitDefNameTable) do
		--pyramid is meh, but break doesnt go to the next loop does it?
		if not classGroups or CheckTagInGroupMatch(unitDefTags.classTags,classGroups) then
			if not sectionGroups or CheckTagInGroupMatch(unitDefTags.sectionTags,sectionGroups) then
				if not moveGroups or 
				unitDefTags.movementTags[1] == "static" or 
				-- this ends up with mostly BW in bombs as an issue maybe, other gs and planes are not bound to normal roles, they are too finiky for that
				unitDefTags.movementTags[1] == "air" or 
				CheckTagInGroupMatch(unitDefTags.movementTags,moveGroups) then
					if not returnUnitList then
						returnUnitList = {unitDefName}
					else
						table.insert(returnUnitList,unitDefName)
					end
				end
			end
		end
	end
	return returnUnitList
end

local function GetRandomUnitsFromDefListByCount(targetCount,unitDefNameList,multiRandomise)
	if not unitDefNameList or unitDefNameList == {} then
		Spring.Echo("unitDefList for compbuilder ended up empty")
		return {}, 0
	end
	local returnCost = 0
	local unitDefName = unitDefNameList[math.random(#unitDefNameList)]
	if not multiRandomise then
		returnCost = UnitDefNames[unitDefName].metalCost * targetCount
		local returnUnitArray = {} 
		returnUnitArray[1] = {unitDefName = unitDefName, unitCount = targetCount}
		return  returnUnitArray,returnCost
	end
	local unitCount = 0
	local unitDefArrayKeys = {}
	local returnUnitArray = {}
	while unitCount < targetCount do
		if not unitDefArrayKeys[unitDefName] then
			local unitArrayKey = #returnUnitArray + 1
			unitDefArrayKeys[unitDefName] = unitArrayKey
			returnCost = returnCost + UnitDefNames[unitDefName].metalCost
			returnUnitArray[unitArrayKey] = {unitDefName = unitDefName, unitCount = 1}
		else
			local unitArrayKey = unitDefArrayKeys[unitDefName]
			local newUnitCount = returnUnitArray[unitArrayKey].unitCount + 1
			returnCost = returnCost + UnitDefNames[unitDefName].metalCost
			returnUnitArray[unitArrayKey] = {unitDefName = unitDefName, unitCount = newUnitCount}
		end
		unitCount = unitCount + 1
		unitDefName = unitDefNameList[math.random(#unitDefNameList)]
	end
	return returnUnitArray,returnCost
end


local function GetRandomUnitsFromDefListForCost(budget,unitDefNameList,multiRandomise,maxUnits)
	if not unitDefNameList or unitDefNameList == {} then
		Spring.Echo("unitDefList for compbuilder ended up empty")
		return {},budget,0
	end
	local unitDefArrayKeys = {}
	local returnUnitArray = {}
	local remainingBudget = budget
	local unitCount = 0
	local shuffledUnitDefNameList = unitDefNameList -- to copy or not to copy... shouldnt make much difference
	Spring.Utilities.PermuteList(shuffledUnitDefNameList)
	local unitDefName
	local unitCost
	local loopWithHit = true
	while loopWithHit do --while theres at least one unit that may fit into budget we continue
		loopWithHit = false
		for i = 1,  #shuffledUnitDefNameList, 1 do --we walk a shuffled list of all options instead of randomising to try and spend all budget
			unitDefName = shuffledUnitDefNameList[i]
			unitCost = Spring.Utilities.GetUnitCost(nil,UnitDefNames[unitDefName].id)--GetCostFromUnitDefName(unitDefName)
			if not multiRandomise and unitCost <= remainingBudget then --we found a shuffled unit that fits and spend all budget
				unitCount = math.floor(remainingBudget/unitCost)
				if maxUnits and unitCount > maxUnits then
					unitCount = maxUnits
					Spring.Echo("hit max units")
					Spring.Echo(unitDefName)
				end
				returnUnitArray[1] = {unitDefName = unitDefName, unitCount = unitCount}
				remainingBudget = remainingBudget - (unitCost*unitCount)
				return returnUnitArray,remainingBudget,unitCount
			elseif unitCost <= remainingBudget then -- we found something that fits and add it to return table before looking for another 
			-- TODO There is an argument to randomise here instead of walking the array, but it spends most budget this way
				if not unitDefArrayKeys[unitDefName] then
					local unitArrayKey = #returnUnitArray + 1
					unitDefArrayKeys[unitDefName] = unitArrayKey
					returnUnitArray[unitArrayKey] = {unitDefName = unitDefName, unitCount = 1}
				else
					local unitArrayKey = unitDefArrayKeys[unitDefName]
					local newUnitCount = returnUnitArray[unitArrayKey].unitCount + 1
					returnUnitArray[unitArrayKey] = {unitDefName = unitDefName, unitCount = newUnitCount}
				end
				remainingBudget = remainingBudget - unitCost
				loopWithHit = true
				unitCount = unitCount + 1
				if maxUnits and unitCount >= maxUnits then
					return returnUnitArray,remainingBudget,unitCount
				end
			end
		end
		Spring.Utilities.PermuteList(shuffledUnitDefNameList)
	end
	--[[Spring.Echo(unitDefCountList)
	for key, value in pairs(unitDefCountList) do
		Spring.Echo(key)
		Spring.Echo(value)
	end--]]
	return returnUnitArray,remainingBudget,unitCount
end

--[[ 
The compositions should be  akin to "scout"= 2 where 2 is the fraction of the budget allocated on the budget
 so for:{
 	scout = 2,
	skirm = 1,
 } 
	2/3 of the budget goes into scouts
	1/3 goes into skirmishers
A more complex setup would be
{
	{classGroup = scout, budgetFraction = 2, minUnits = 1, multiRandomise = true, wreckChance = 0.5},
	{classGroup = skirm, budgetFraction = 1, minUnits =2, multiRandomise = false},
	{classGroup = cloakriot, budgetFraction 0.2, minUnits = 5}
}
You can define specific units, minimum unit counts, if we randomise multiple times in a certain class, if theres a chance for them to be wrecks etc.
returns something akin to 
{ unitDefName = "vehriot",count = 2,wreckChance = 0.5,spacing = 64}
]]
local function CompositionBuilder(budget,unitGroupingsWithParams,defaultParams)
	
	local returnComposition = {}
	local typeComposition = {}
	local defaultParams = defaultParams or {}
	local defaultSectionGroups = defaultParams.sectionGroups or {"baseGame","extraUnits","planetWars"}
	local defaultMovementGroups = defaultParams.movementGroups or defaultParams.moveGroups or {"veh","bot","amph","hover","spider"}
	local defaultMultiRandomise =  true --math.random() > 0.3 -- guh false by default
	if defaultParams["multiRandomise"] == false then defaultMultiRandomise = false end
	local defaultMinUnits = defaultParams.minUnits or nil
	local defaultMaxUnits = defaultParams.maxUnits or nil
	local defaultWreckChance = defaultParams.wreckChance or nil
	local defaultSpacing = defaultParams.defaulSpacing or nil -- nil leads to slightly randomised spacing
	local defaultTaggedUnitList = defaultParams.taggedUnitDefNames or defaultTaggedUnitDefNames
	local defaultSpawnPattern = defaultParams.defaultSpawnPattern or nil
	local defaultBuildProgress = defaultParams.buildProgress or nil
	
	local budgetTotalFractions = 0
	local totalExcessBudget = 0
	for index, data in pairs(unitGroupingsWithParams) do
		local budgetFraction = 1
		if type(data) == "table" and data.classGroup then
			budgetFraction = data.fraction or budgetFraction
		elseif type(data) == "number" then
			budgetFraction = data or 1
		else
			Spring.Echo("Input of Compositionbuilder in unit_composition_spawner has error")
			Spring.Echo(index)
			Spring.Echo(data)
			Spring.Utilities.TableEcho(data)
		end
		if not budgetFraction then
			budgetFraction = 1
		end
		budgetTotalFractions = budgetTotalFractions + budgetFraction
	end
	if budgetTotalFractions <= 0 then
		error("the total budgetfraction ends up 0 or negative")
	end
	
	--its meh that we loop twice but otherwise we can't get the total Fractions right? I suppose using % would work, but that is more math on the end user
	for index, data in pairs(unitGroupingsWithParams) do
		--TODO consider forced building? with x,z offset to center so people can make specific bases?
		local classGroups = nil
		local sectionGroups = defaultSectionGroups
		local budgetFraction = 1
		local multiRandomise = defaultMultiRandomise
		local minUnits = defaultMinUnits
		local maxUnits = defaultMaxUnits
		local wreckChance = defaultWreckChance
		local spacing = defaultSpacing
		local spawnPattern = defaultSpawnPattern
		local buildProgress = defaultBuildProgress
		local unitCount
		local excessBudget = 0
		if type(data) == "table" and data.classGroup then
			classGroups = data.classGroup or classGroups
			sectionGroups =  data.sectionGroups or sectionGroups
			budgetFraction = data.budgetFraction or budgetFraction
			multiRandomise = data.multiRandomise or multiRandomise
			minUnits = data.minUnits or minUnits
			maxUnits = data.maxUnits or maxUnits
			wreckChance = data.wreckChance or wreckChance
			spacing = data.spacing or spacing
			spawnPattern = data.spawnPattern or spawnPattern
			buildProgress = data.buildProgress or buildProgress
		elseif type(data) == "number" then
			classGroups = index
			budgetFraction = data or 1
		else
			Spring.Echo("Input of Compositionbuilder in unit_composition_spawner has error")
		end
		--there is likely a more satisfying way to do the excess?
		-- for now, lets return it
		local budgetToSpend = budget*(budgetFraction/budgetTotalFractions)
		--Spring.Echo("budget for ".. classGroups)
		--Spring.Echo(budgetToSpend)
		--Spring.Echo(budgetFraction)
		--Spring.Echo(budgetTotalFractions)
		--Spring.Utilities.TableEcho(classGroups)
		--Spring.Echo(classGroups)
		--Spring.Echo(maxUnits)
		
		--A specific unitDefName is supplied
		if UnitDefNames[classGroups] then
			local unitCost = Spring.Utilities.GetUnitCost(nil,UnitDefNames[classGroups].id)
			local count = math.floor(budgetToSpend/unitCost)
			excessBudget = budgetToSpend - (unitCost*count)
			if minUnits and count < minUnits then
				count = minUnits
			end
			if maxUnits and count > maxUnits then
				count = maxUnits
				excessBudget = budgetToSpend - (unitCost * maxUnits)
			end
			if count > 0 then
				typeComposition = {{unitDefName = classGroups, unitCount = count}}
			else
				typeComposition = {}
			end
			--Spring.Utilities.TableEcho(typeComposition)
		else
		-- a grouping is supplied
			if type(classGroups) ~= table then
				--Spring.Echo(classGroups)
				--Spring.Echo(budgetFraction)
				classGroups = {classGroups}
				--Spring.Utilities.TableEcho(classGroups)
			end
			local selectedUnitDefList = GetUnitDefListByClassGroupGroupSectionAndMoveType(defaultTaggedUnitList,classGroups,sectionGroups,defaultMovementGroups)
			--Spring.Utilities.TableEcho(selectedUnitDefList)
			typeComposition,excessBudget,unitCount = GetRandomUnitsFromDefListForCost(budgetToSpend,selectedUnitDefList,multiRandomise,maxUnits)
			--Spring.Utilities.TableEcho(typeComposition)
			if minUnits and unitCount < minUnits then
				local unitsToMin = minUnits - unitCount
				if not multiRandomise and unitCount > 0 then
					-- we add to the existing unit!
					typeComposition[1].count =  typeComposition[1].count + unitsToMin
					if budgetFraction ~= 0 then -- if budgeted, eats excess
						excessBudget = excessBudget - (UnitDefNames[typeComposition[1].unitDefName].metalCost * unitsToMin)
					end
				else
					--anything goes!
					--TODO should we get the cheapest instead of any of the category?
					local minUnitComposition,unitCost = GetRandomUnitsFromDefListByCount(unitsToMin,selectedUnitDefList,multiRandomise)
					typeComposition = AddCompositionLists({minUnitComposition,typeComposition})
					if budgetFraction ~= 0 then -- if budgeted, eats excess
						excessBudget = excessBudget - unitCost
					end
				end
			end
		end
		--Spring.Utilities.TableEcho(typeComposition)
		for index, compositionUnit in ipairs(typeComposition) do
			compositionUnit.wreckChance = wreckChance
			compositionUnit.spacing = spacing
			compositionUnit.spawnPattern = spawnPattern
			compositionUnit.buildProgress = buildProgress
		end
		totalExcessBudget = totalExcessBudget + excessBudget
		returnComposition = AddCompositionLists({returnComposition,typeComposition})
	end
	return returnComposition, totalExcessBudget  -- Bandaid fix!! there must be a better way
end

-- Spawns unit compositions/Lists at a given x,z position for a given teamID, with optional noGoZones to avoid
-- Example Unit composition: { { unitDefName = "vehriot",count = 2,wreckChance = 0.5,spacing = 64}}
-- alternate queuedSpawns {"vehriot" = 2, "cloakassault" = 3}
local function CompositionSpawner(unitCompositionTable,xInput,zInput,teamID,noGoZonesInput)
	local noGoZones = noGoZonesInput --we return a new list of nogozones, idk if its better practice to assume the inital array keeps them or not
	local spawnedUnits = {}
	local timeToGroundOffset = 5
	local localX,localZ = xInput,zInput
	for index, data in pairs(unitCompositionTable) do -- { 1 ={ unitDefName = "vehriot",count = 2,wreckChance = 0.5,spacing = 64}}
		local unitDefName = nil
		local spawnCount = 1
		local spawnAsWreckChance = 0 --TODO hmm chance vs ratio... I suppose we can have wrecks, and normal units defined, but a chance covers that too
		local spacing = nil --if unset is randomised a little per spawn
		local dropPod = true
		local buildProgress = nil
		local spawnPattern = "centered" -- we take the position of the last spawned unit to start the next search
		if type(data) == "table" and data.unitDefName then
			unitDefName = data.unitDefName
			spawnCount = data.unitCount or 1
			spawnAsWreckChance = data.wreckChance or spawnAsWreckChance
			spacing = data.spacing or nil
			dropPod = data.dropPod or dropPod
			spawnPattern = data.spawnPattern or spawnPattern
			buildProgress = data.buildProgress or buildProgress
		elseif type(data) == "number" then -- alternate queue type {"vehriot" = 2, "cloakassault" = 3}
			unitDefName = index
			spawnCount = data
		else
			Spring.Echo("Content of composition list is faulty")
			break
		end
		--Spring.Echo(unitDefName)
		--Spring.Echo(spawnCount)

		for i = 1, spawnCount, 1 do
			local unitID = nil
			--Spring.MarkerAddPoint(localX, 0, localZ, "SearchStart")
			if not UnitDefNames[unitDefName] then
				Spring.Echo("UnitdefName in spawnlist is faulty")
				break
			end
			--Spring.MarkerAddPoint(localX, 0, localZ, "search Start")
			local facing,sX,sZ,searchSuccess = 0,0,0,false -- no point but oh well
			localX,localZ,facing,sX,sZ,searchSuccess = GG.NoGoZonesGetValidSpawnPositionForUnit(UnitDefNames[unitDefName].id,{localX,localZ},false,noGoZones)
			if searchSuccess then
				local localY = Spring.GetGroundHeight(localX, localZ) + Y_OFFSET 
				if dropPod then
					--GG.DropUnit(unitDefName, x, y, z, facing, teamID, useSetUnitVelocity, timeToGround, fallGravity, absSpawnHeight, absBrakeHeight, dyncommID, staticDyncommLevel, dynamicCommanderOnly)
					-- TODO mess with till its neat!(it is pretty neat! but maybe someone has a good idea)
					unitID = GG.DropUnit(unitDefName,localX,localY,localZ,facing,teamID,true, 100 + timeToGroundOffset)
				else
					unitID = Spring.CreateUnit(unitDefName,localX,localY,localZ,facing,teamID)
				end
			else
				Spring.Echo("Search for spawnpoint failed")
			end
			if unitID then
				timeToGroundOffset = timeToGroundOffset + 5
				local localSpacing = spacing
				if not localSpacing then
					localSpacing = math.random (SPACING_MIN,SPACING_MAX)
				end
				noGoZones = GG.NoGoZonesAddNoGoZone(localX,localZ,math.max(sX, sZ)+localSpacing,noGoZones)
				if buildProgress and buildProgress < 1 then
					Spring.SetUnitHealth(unitID, {build = buildProgress})
				elseif spawnAsWreckChance == 1 or spawnAsWreckChance > math.random() then
					local featureID = Spring.CreateUnitWreck(unitID)
					if featureID then
						Spring.TransferFeature(featureID,GaiaTeamID)--wrecks being neutral team seems good! makes base outlines decently visible
					end
					--TODO for factories this causes a looping error in the factory flattening gadget until something else is placed/created. Seems to be harmless, but is best handled still...
					Spring.DestroyUnit(unitID,false,true,nil,true)
				else
					spawnedUnits[unitID] = true
				end
			else
				Spring.Echo("Failed to Spawn")
			end
			if spawnPattern == "centered" and searchSuccess then
				localX,localZ = xInput,zInput  --there is a different spawnpattern possible by using the following point for the next spawn start
			end
		end
		if true then -- especially at high counts of units the growth of tendrils can get quite far! So we default to returning to center unless theres a better options
			localX,localZ = xInput,zInput
		end
		-- This also may be the place to do offsets or a "direction" of growth for the spawner
	end
	return spawnedUnits, noGoZones
end

local function CheckQueuedSpawns(frame)
	for index, spawnData in ipairs(queuedSpawns) do
		local spawnFrame= spawnData.spawnFrame
		if frame >= spawnFrame then
			local unitComposition,x,z,teamID,noGoZones = spawnData.unitComposition,spawnData.x,spawnData.z,spawnData.teamID,spawnData.noGoZones
			CompositionSpawner(unitComposition,x,z,teamID,noGoZones)
			table.remove(queuedSpawns,index)
		end
	end
end

-- I could accept a sort of inital queue set by modoptions! Maybe the way maps do it for their things in campagin might be good to loook at
local function QueueCompositionSpawn(spawnFrame,unitComposition,x,z,teamID,noGoZones)
	--we do some defaults
	spawnFrame = spawnFrame or 100
	teamID = teamID or GaiaTeamID
	x = x or math.random(1,mapSizeX)
	z = z or math.random(1,mapSizeZ)
	unitComposition = unitComposition or GG.UnitSpawnerCompositionBuilder(2000,{assault = 1},{sectionGroups = {"baseGame","extraUnits"},movementGroups = {"veh","bot","hover"}})
	noGoZones = noGoZones or nil

	queuedSpawns[#queuedSpawns + 1] = {spawnFrame = spawnFrame,unitComposition = unitComposition,x = x,z = z,teamID = teamID,noGoZones = noGoZones}
end


-- TODO remove or keep functions that show off how stuff works?
local function spawningTest()
	local spawnList = {}
	-- class groupings include all sections, so will have chickens and extras
	-- For Cost test
	local riot = GetRandomUnitsFromDefListForCost(2000,classGroupings.riot) -- 2k cost of one riot
	-- for cost test, with multirandom
	local assault = GetRandomUnitsFromDefListForCost(2000,classGroupings.assault,true) --2k cost of any assaults
	
	-- count test
	local chickens = GetRandomUnitsFromDefListByCount(3,sectionGroupings.chickens) -- 3 identical chickens
	-- count test, with multirandom
	local skirm = GetRandomUnitsFromDefListByCount(3,classGroupings.skirm,true) 	-- 3 random skirms
	
	-- direct insert test
	local dante = {striderdante = 1,athena = 2} -- 1 dante 2 athena
	-- complex direct insert test
	local aa = { -- 3 crashers, each with 50% chance to be a wreck. 3 tarantula wrecks
		{unitDefName = "vehaa", unitCount = 3, wreckChance = 0.5, spacing = 1000}, -- spacing accounts for future spawns, so order does matter
		{unitDefName = "spideraa", unitCount = 3, wreckChance = 1, spacing = 1}
	}

	-- adding compositions normalises them to the more complex spelling to allow duplicates in units and further editing
	spawnList = GG.UnitSpawnerAddCompositionLists({chickens,riot,skirm,assault,dante,aa})

	
	local x,z = math.random(1,mapSizeX),math.random(1,mapSizeZ)

	-- TODO? These markers print lots of "wrapped text" etc to console for some reason. 
	-- Annoying, not harmful but idk what causes it, feel free to comment out.
	Spring.MarkerAddPoint(x, 0, z, "SpawnTEST") 
	GG.UnitSpawnerCompositionSpawner(spawnList,x,z,GaiaTeamID)

	local x,z = math.random(1,mapSizeX),math.random(1,mapSizeZ)
	Spring.MarkerAddPoint(x, 0, z, "DELAYED SpawnTEST")
	GG.UnitSpawnerQueueCompositionSpawn(500,spawnList,x,z,GaiaTeamID) --Queued spawn at fram 500 or more.
	

	local wreckList = table.copy(spawnList)
	--mass editing test
	for index, value in ipairs(wreckList) do -- all units are given a wreckchange of 100%
		value.wreckChance = 1
	end

	local x,z = math.random(1,mapSizeX),math.random(1,mapSizeZ)
	Spring.MarkerAddPoint(x, 0, z, "WRECKTEST")
	GG.UnitSpawnerCompositionSpawner(wreckList,x,z,GaiaTeamID)

	local x,z = math.random(1,mapSizeX),math.random(1,mapSizeZ)
	Spring.MarkerAddPoint(x, 0, z, "DELAYED WRECKTEST")
	GG.UnitSpawnerQueueCompositionSpawn(400,wreckList,x,z,GaiaTeamID)
end

local function CompositionBuilderTest()
	local spawnList, excess = GG.UnitSpawnerCompositionBuilder(
	10000,
		{
			{classGroup = "factory", maxUnits = 1},
			{classGroup = "staticcon", maxUnits = 3},
			{classGroup = "riot", maxUnits = 3, sectionGroups = {"extraUnits"},multirandomise = true},
			assault = 1,
			skirm = 1,
			turretLight = 1,
			energypylon = 1
		},{sectionGroups = {"baseGame"},movementGroups = {"veh","bot","hover"}}
	)
	--There is a questiong of how to handle excess, but returning seems best since one can then decide
	Spring.Echo("excess =" .. excess)

	local x,z = math.random(1,mapSizeX),math.random(1,mapSizeZ)
	Spring.MarkerAddPoint(x, 0, z, "COMPOSITIONTEST")
	local unitIds = GG.UnitSpawnerCompositionSpawner(spawnList,x,z,GaiaTeamID,nil)

	local x,z = math.random(1,mapSizeX),math.random(1,mapSizeZ)
	Spring.MarkerAddPoint(x, 0, z, "DELAYED COMPOSITIONTEST")
	GG.UnitSpawnerQueueCompositionSpawn(300,spawnList,x,z,GaiaTeamID,nil)
	
end

local function TestFuncs()
	local skirmishers = GetUnitDefListByClassGroupGroupSectionAndMoveType(defaultTaggedUnitDefNames,{"skirm"},{"baseGame","extraUnits"})
	Spring.Utilities.TableEcho(skirmishers)
	
	Spring.Echo("spawningTest")
	spawningTest()
	Spring.Echo("compositionTest")
	CompositionBuilderTest()

	--Spring.Utilities.TableEcho(classGroupings.riot)
	--Spring.Utilities.TableEcho(sectionGroupings.chickens)
end

function gadget:GameStart()
	Y_OFFSET = 20 -- The offset seems in flavour for drops, though is silly for pregame wrecks and structures
	--TestFuncs()
	
end

function gadget:GameFrame(f)
	CheckQueuedSpawns(f)
end

GG.UnitSpawnerCheckTagInGroupMatch = CheckTagInGroupMatch
GG.UnitSpawnerGetUnitDefListByGroupSectionAndMoveType = GetUnitDefListByClassGroupGroupSectionAndMoveType

GG.UnitSpawnerGetRandomUnitsFromDefListForCost = GetRandomUnitsFromDefListForCost
GG.UnitSpawnerGetRandomUnitsFromDefListByCount = GetRandomUnitsFromDefListByCount

GG.UnitSpawnerAddCompositionLists = AddCompositionLists
GG.UnitSpawnerCompositionBuilder = CompositionBuilder
GG.UnitSpawnerCompositionSpawner = CompositionSpawner
GG.UnitSpawnerQueueCompositionSpawn = QueueCompositionSpawn