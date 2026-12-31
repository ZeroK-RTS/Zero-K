--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
if not gadgetHandler:IsSyncedCode() then
	return
end
--------------------------------------------------------------------------------
--------------------------------------------------------------------------------


function gadget:GetInfo()
	return {
		name      = "Game Start Wrecks and neutrals Modoptions",
		desc      = "Implements Game start wrecks and neutral units",
		author    = "Stiofan",
		date      = "2026",
		license   = "GNU GPL, v2 or later",
		layer     = 0.5, -- using 0 or less causes issues with units not animating among other things. using 1 or more causes CreateUnit to not return a usable unit ID it seems.
		enabled   = true  --  loaded by default?
	}
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local WRECK_TO_UNIT_COST_MULT = 2.5 -- mult to get from wreck -> unit cost


-- Parameters for usable area guestimation Params
--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
local mapSizeX, mapSizeZ = Game.mapSizeX, Game.mapSizeZ
local MAP_SIZE_UNIT = 512 --Elmo to lobby mapsize

local STARTBOX_CIRCLE_CHECK_RADIUS = 700

local PLACEMENT_CHECK_ID = UnitDefNames["staticrearm"].id -- a lil bigger, but should be placable often

-- Parameters and Modoptions factored into generation of units
--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local AUTO_MAP_CAMP_COUNT_BASE_MULT = 2/100
local AUTO_MAP_CAMP_VALUE_BASE_MULT = 70/100 -- flattening the value curve, may need to reduce it further
local AUTO_CAMP_VALUE_OFFSET = 1000

local AUTO_MIN_CAMP_COUNT_MULT = 0.2

local NEUTRAL_ADDITIONAL_WRECK_RATIO = 0.6
local NEUTRAL_POI_RATIO = 0.5

local NEUTRAL_MOBILE_MIN = 30
local NEUTRAL_MOBILE_MAX = 50
local NEUTRAL_EDGE_OFFSET = 0--500 lets see what happens if 0

local NEUTRAL_CHICKEN_CHANCE = 0.2 --TODO theres some figuring out to be done, but I'll keep this open. Specific compositions are likely it

local AUTO_WRECK_COUNT_MULT = 1.5
local AUTO_WRECK_VALUE_MULT = 0.7

local MEX_SEARCH_RADIUS = MAP_SIZE_UNIT * 1200 --guesstimation

local modOptions = Spring.GetModOptions()
local autoNeutrals = tonumber(modOptions.starting_auto_neutrals) or 0
local autoWrecks = tonumber(modOptions.starting_auto_wrecks) or 0

local autoNeutralsCountPercentMult =  tonumber(modOptions.starting_auto_neutrals_count_percent) or 100
local autoNeutralsValuePercentMult =  tonumber(modOptions.starting_auto_neutrals_value_percent) or 100

local startingNeutralCount = tonumber(modOptions.starting_neutral_count) or 0
local startingNeutralValue = tonumber(modOptions.starting_neutral_value) or 0

local startingWreckCount = tonumber(modOptions.starting_wrecks_count) or 0
local startingWreckValue = tonumber(modOptions.starting_wrecks_value) or 0

--local startingNeutralMobileRatio = tonumber(modOptions.starting_neutral_mobile) or NEUTRAL_MOBILE_RATIO -- I prefer it being variable :O
local startingNeutralChickenChance = tonumber(modOptions.starting_neutral_chicken_chance) or NEUTRAL_CHICKEN_CHANCE
local startingNeutralWreckRatio = tonumber(modOptions.starting_neutral_wrecks_ratio) or NEUTRAL_ADDITIONAL_WRECK_RATIO

-- Compositions and nogozones setup
local allCompositions = VFS.Include("LuaRules/Configs/unit_compositions.lua")
local classGroupings, sectionGroupings, defaultTaggedUnitDefNames , taggedUnitDefIDs = VFS.Include("LuaRules/Configs/unit_class_groupings.lua")
local mobileCompositions = allCompositions.neutralCamps.mobileCompositions
local staticCompositions = allCompositions.neutralCamps.staticCompositions
local pointsOfInterestCompositions = allCompositions.neutralCamps.pointsOfInterest
local mexAndGeoNoGoZones = GG.NoGoZonesGetMexAndGeoNoGoZones()
local localNoGoZones = mexAndGeoNoGoZones
local usableMapArea,usableMapRatio,waterAreaRatio,startBoxAreaRatio = 0,0,0,0

local CHICKEN_SECTION_GROUPS = {"chickens","extraChickens"}


-- Team setup
--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
---
--TODO is there an easier way to get all teams and do this sort of thing?
local GaiaTeamID     = Spring.GetGaiaTeamID()
local GaiaAllyTeamID = select(6, Spring.GetTeamInfo(GaiaTeamID, false))
local initalAllianceCount = -1 --subtract gaia
for index, allyTeamID in ipairs(Spring.GetAllyTeamList()) do
	local teamlist = Spring.GetTeamList(allyTeamID)
	if (#teamlist) >0 then
		initalAllianceCount = initalAllianceCount +1
	end
end
local neutralAllyTeamID = GaiaAllyTeamID
local startingNeutralsTeamInput = tonumber(modOptions.starting_neutrals_team) or 0

if startingNeutralsTeamInput > 0 and startingNeutralsTeamInput <= initalAllianceCount then -- if inbetween 0 and max teamcount, we have a team to spawn on!
	neutralAllyTeamID = startingNeutralsTeamInput -1 -- -1 for offset 
	if neutralAllyTeamID == GaiaAllyTeamID then --TODO there is likely a better solution, it seems sometimes Gaia is not the last team in the list
		neutralAllyTeamID = neutralAllyTeamID + 1
	end
else -- anything else translates to gaia neutrals
	neutralAllyTeamID = GaiaAllyTeamID
end


local neutralUnitIds = {}

--Utility
--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- TODO would this be a useful util function? maybe it already exists :o
local function GetRandomTeamIDFromAllyTeam(allyTeamID)
	local allyTeamList = Spring.GetTeamList(allyTeamID) or GaiaAllyTeamID
	local teamMateCount = 0
	local teamToSpawnOn
	if allyTeamID == GaiaAllyTeamID then
		return GaiaTeamID
	end
	
	for _,_ in ipairs(allyTeamList) do
		teamMateCount = teamMateCount + 1 
	end
	teamToSpawnOn = allyTeamList[math.random(1,teamMateCount)] or nil
	return teamToSpawnOn
end

--Stars and Bars thingy. This is half googlesearch vibed
local function split_integer(totalBudget, splitCount, min_val)
    min_val = min_val or 0
	splitCount = splitCount or 1
	
	if splitCount == 1 then
        return { totalBudget }
    end
	
    local remaining = totalBudget - (splitCount * min_val)
	if remaining <= 0 then
		Spring.Echo("Total V is too small for N items with the given min_val")
		remaining = splitCount * min_val
	end


    -- 1. Generate N - 1 random cut-points between 0 and remaining
    local cuts = {}
    for i = 1, splitCount - 1 do
        cuts[i] = math.random(0, remaining)
    end

    -- 2. Sort the cut-points in ascending order
    table.sort(cuts)
	
    -- 3. Calculate differences between adjacent cut-points and add min_val
    local result = {}
    local prev = 0
    for i = 1, splitCount - 1 do
        result[i] = (cuts[i] - prev) + min_val
        prev = cuts[i]
    end
    result[splitCount] = (remaining - prev) + min_val
	
    return result
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local function GetGroupCompositionByBudgetAndType(budget,compositionType)
    if not budget then
        budget = 300
    end
    if not compositionType then
        compositionType = allCompositions.mobileCompositions
    end
    if (budget < 500) then
        return compositionType.tinyCost[math.random(#compositionType.tinyCost)]
	elseif (budget < 1500) then
        return compositionType.lowCost[math.random(#compositionType.lowCost)]
    elseif (budget < 3000) then
        return compositionType.mediumCost[math.random(#compositionType.mediumCost)]
    elseif (budget < 7500) then
        return compositionType.highCost[math.random(#compositionType.highCost)]
    elseif (budget >= 7500) then
        return compositionType.ludicrousCost[math.random(#compositionType.ludicrousCost)]
    end
    return {assault = 1}
end

local function SpendAllBudget(budget,compositions,defaultParams)
	local nextComposition = GetGroupCompositionByBudgetAndType(budget,compositions)
	--Spring.Echo("Budget remaining: " .. budget)
	local previousUnitComposition, budget = GG.UnitSpawnerCompositionBuilder(budget,nextComposition,defaultParams)
	--Spring.Utilities.TableEcho(previousUnitComposition)
	local nextUnitComposition = {}
	local iteration = 0
	while budget > 100 and iteration < 10 do -- most things have something that will go under this
		--Spring.Echo("Budget remaining: " .. budget)
		nextComposition = GetGroupCompositionByBudgetAndType(budget,compositions)
		--Spring.Utilities.TableEcho(nextComposition)
		nextUnitComposition, budget = GG.UnitSpawnerCompositionBuilder(budget,nextComposition,defaultParams)
		previousUnitComposition = GG.UnitSpawnerAddCompositionLists({previousUnitComposition,nextUnitComposition})
		iteration = iteration + 1
	end
	--Spring.Echo(budget) excess Printer
	if iteration == 10 then
		Spring.MarkerAddPoint(mapSizeX, 0, mapSizeZ, "10 iterations")
	end
	return previousUnitComposition
end



local function GetMixedComposition(staticValue,mobileValue,defaultParams)
	local mobileUnitComposition = SpendAllBudget(mobileValue,mobileCompositions,defaultParams)
	local staticUnitComposition = SpendAllBudget(staticValue,staticCompositions,defaultParams)
	return GG.UnitSpawnerAddCompositionLists({staticUnitComposition,mobileUnitComposition})
end


local function SetupUnitComposition(campValue,mobileRatio,defaultParams)
	local unitComposition = {}
	-- 1/2 budget goes to POI!
	local poiBudget = campValue * NEUTRAL_POI_RATIO
	local remainingValue = campValue - poiBudget
	
	local poiGroupComposition = SpendAllBudget(poiBudget,pointsOfInterestCompositions,defaultParams)
	
	--Spring.Utilities.TableEcho(poiGroupComposition)
	
	if mobileRatio == 1 then
		unitComposition = SpendAllBudget(remainingValue,mobileCompositions,defaultParams)
	elseif mobileRatio == 0 then
		unitComposition = SpendAllBudget(remainingValue,staticCompositions,defaultParams)
	else
		local mobileBudget = remainingValue * mobileRatio
		local staticBudget = remainingValue - mobileBudget
		unitComposition = GetMixedComposition(staticBudget,mobileBudget,defaultParams)
	end
	local returnComposition = GG.UnitSpawnerAddCompositionLists({poiGroupComposition,unitComposition})
	return returnComposition
end

local function PatrolAroundCamp(x,z,unitID)
	local unitPosX, _, unitPosZ = Spring.GetUnitPosition(unitID)
	local unitPosX2,unitPosZ2 = 2*x-unitPosX,2*z-unitPosZ
	
	--TODO have another look at this
	Spring.GiveOrderToUnit(unitID,CMD.PATROL,{x + math.random(-200,200),0,z + math.random(-200,200)},CMD.OPT_SHIFT)
	Spring.GiveOrderToUnit(unitID,CMD.PATROL,{unitPosX2 + math.random(-200,200),0,unitPosZ2 + math.random(-200,200)},CMD.OPT_SHIFT)
	--Spring.GiveOrderToUnit(unitID,CMD.PATROL,{x + math.random(-300,300),0,z + math.random(-300,300)},CMD.OPT_SHIFT)
	--Spring.GiveOrderToUnit(unitID,CMD.PATROL,{unitPosX + math.random(-100,100),0,unitPosZ + math.random(-100,100)},CMD.OPT_SHIFT)
end

local function HandleCampUnits(x,z,unitIDs)
	for unitID, _ in pairs(unitIDs) do
		
		--TODO? adding all neutrals here since all neutrals do want to patrol
		neutralUnitIds[unitID] = unitID
		local unitDefID = Spring.GetUnitDefID(unitID)
		local unitDef = UnitDefs[unitDefID]
		local unitTeam = Spring.GetUnitTeam(unitID)
		
		if unitDef.isFactory and neutralAllyTeamID == GaiaAllyTeamID then -- factories
			Spring.GiveOrderToUnit(unitID, CMD.MOVE_STATE, 2, 0) -- we set units to roam and attack nearby enemies! full zombie behavior may be imbalanced/is counterproductive to their defencive intent
			Spring.GiveOrderToUnit(unitID, CMD.FIRE_STATE, 2, 0)
			GG.Zombies.SetRandomFactoryOrders(unitID, unitDefID) -- random queued units!
			PatrolAroundCamp(x,z,unitID)
		
		elseif unitDef.name == "cloakbomb" or unitDef.name == "shieldbomb" then -- bombs that dont want to move get no orders
		
		else-- all other units
			Spring.GiveOrderToUnit(unitID, CMD.MOVE_STATE, 1, 0) -- roam is a bit too spicy it seems
			PatrolAroundCamp(x,z,unitID)
		end
		
		-- didnt work with custom param search so im hardcoding it for now
		if  unitDef.name == "turretaaheavy" or  unitDef.name == "subtacmissile" or unitDef.name == "shipcarrier" then
			Spring.Echo(unitDef.name)
			Spring.GiveOrderToUnit(unitID, CMD.STOCKPILE, {}, CMD.OPT_CTRL)
		end
	end
end

local function HandleCampGameStart()
	for unitID, _ in pairs(neutralUnitIds) do
		local unitDefId = Spring.GetUnitDefID(unitID)
		local unitDef = UnitDefs[unitDefId]
		local unitTeam = Spring.GetUnitTeam(unitID)
		
		-- TODO put this in spawner api?
		--manually add storage since it seems to break
		if unitDef.metalStorage > 0 then
			local _, storage = Spring.GetTeamResources(unitTeam,"metal")
			storage = storage + unitDef.metalStorage
			Spring.SetTeamResource(unitTeam,"ms",storage)
		end

		if unitDef.energyStorage > 0 then
			local _, storage = Spring.GetTeamResources(unitTeam,"energy")
			storage = storage + unitDef.energyStorage
			Spring.SetTeamResource(unitTeam,"es",storage)
		end
		
		--todo modoption to hide on gamestart
		Spring.SetUnitAlwaysVisible(unitID, false)
		local allyTeamList = Spring.GetAllyTeamList()
		for i = 1, #allyTeamList do
			local allyTeamID = allyTeamList[i]
			if allyTeamID ~= neutralAllyTeamID and allyTeamID ~= GaiaAllyTeamID then
				Spring.SetUnitLosState(unitID, allyTeamID, 0)
			end
		end
	end
end

local function GetCampSpawnPairPositions(ignoreStartbox)
	local mapOffsetX, mapOffsetZ = NEUTRAL_EDGE_OFFSET, NEUTRAL_EDGE_OFFSET
	local x,z = math.random(mapOffsetX,mapSizeX-mapOffsetX),math.random(mapOffsetZ,mapSizeZ-mapOffsetZ)
	local x2,z2
	local iteration = 0
	x,z = GG.NoGoZonesGetValidSpawnPositionForUnit(PLACEMENT_CHECK_ID,{x,z},true,localNoGoZones)
	x2,z2 = mapSizeX-x,mapSizeZ-z
	-- My startbox jutsu has improved!! 
	while 
	(GG.MapUtilityCheckAnyCircularStartboxOverlap(x,z,STARTBOX_CIRCLE_CHECK_RADIUS) and not ignoreStartbox) or 
	(GG.MapUtilityCheckAnyCircularStartboxOverlap(x2,z2,STARTBOX_CIRCLE_CHECK_RADIUS) and not ignoreStartbox) or 
	GG.MapUtilityCheckLavaOrRoughTerrain(x,z) or 
	GG.MapUtilityCheckLavaOrRoughTerrain(x2,z2) do
		x,z = math.random(mapOffsetX,mapSizeX-mapOffsetX),math.random(mapOffsetZ,mapSizeZ-mapOffsetZ)
		x,z = GG.NoGoZonesGetValidSpawnPositionForUnit(PLACEMENT_CHECK_ID,{x,z},true,localNoGoZones)
		x2,z2 = mapSizeX-x,mapSizeZ-z
		if iteration > 10 then
			x,z = mapSizeX/2,mapSizeZ/2
			x2,z2 = mapSizeX-x,mapSizeZ-z
			break
		end
		iteration = iteration +1
	end
	return x,z,x2,z2
end

local function SpawnCampPair(campBudget,sectionGroups,mobileRatio,additionalWreckRatio,mapWaterRatio)
	--we mirror for an attempt at fairness.
	local x,z,x2,z2 = GetCampSpawnPairPositions(startBoxAreaRatio > 0.5)
	local heighPos1, heighPos2 = Spring.GetGroundHeight(x,z),Spring.GetGroundHeight(x2,z2)
	local moveGroups = nil
	
	if (heighPos1 < -25 and heighPos2 < -25) or mapWaterRatio > 0.9 then -- we do ship things if both camps are in water
		moveGroups = {"amph","hover","sea"}
	elseif heighPos1 < -25 or heighPos2 < -25 or mapWaterRatio > 0.3 then -- we do amphibious things when only one is! or there is alot of water
		moveGroups = {"amph","hover"}
	end

	local thereBeChickens = false
	local thisMobileRatio = mobileRatio
	if math.random() < startingNeutralChickenChance then
		sectionGroups = CHICKEN_SECTION_GROUPS
		thisMobileRatio = 0.8
		thereBeChickens = true
		additionalWreckRatio = additionalWreckRatio * 1/NEUTRAL_POI_RATIO
	end

	local defaultParams = {movementGroups = moveGroups, sectionGroups = sectionGroups, multiRandomise = true,}
	local unitComposition = SetupUnitComposition(campBudget,thisMobileRatio,defaultParams)
	if thereBeChickens then
		for index, value in ipairs(unitComposition) do
			local unitSectionTags = defaultTaggedUnitDefNames[value.unitDefName].sectionTags
			if not GG.UnitSpawnerCheckTagInGroupMatch(unitSectionTags,CHICKEN_SECTION_GROUPS) then
				value.wreckChance = 1
			else
				value.buildProgress = nil
			end
		end
	end

	local wreckBudget = 0
	if additionalWreckRatio ~= 0 then
		wreckBudget = campBudget * additionalWreckRatio * WRECK_TO_UNIT_COST_MULT
	end

	if wreckBudget > 0 then
		local wreckComposition = SetupUnitComposition(wreckBudget,thisMobileRatio)
		for index, value in ipairs(wreckComposition) do
			value.wreckChance = 1
			value.spacing = math.random(32,64)
		end
		unitComposition = GG.UnitSpawnerAddCompositionLists({unitComposition,wreckComposition})
	end
	--Spring.Echo("Start neutrals")
	--Spring.Utilities.TableEcho(unitComposition)
	local unitIDs1Pod = nil
	local unitIDs2Pod = nil
	local advGeo = math.random() > 0.5
	local teamID = GetRandomTeamIDFromAllyTeam(neutralAllyTeamID)
	unitIDs1Pod,localNoGoZones = GG.UnitSpawnerCompositionSpawner(unitComposition,x,z,teamID,localNoGoZones)

	if sectionGroups ~= CHICKEN_SECTION_GROUPS then
		unitIDs1Pod = Spring.Utilities.MergeTable(unitIDs1Pod, GG.MapUtilityBuildMexInRadius(x,z,MEX_SEARCH_RADIUS,teamID))
		unitIDs1Pod = Spring.Utilities.MergeTable(unitIDs1Pod, GG.MapUtilityBuildGeosInRadius(x,z,MEX_SEARCH_RADIUS,teamID,advGeo))
	end
	HandleCampUnits(x,z,unitIDs1Pod)
	--Spring.MarkerAddPoint(x, 0, z, "Reports of Remnants") -- important as they arent visible globaly
	
	
	teamID = GetRandomTeamIDFromAllyTeam(neutralAllyTeamID)
	unitIDs2Pod,localNoGoZones = GG.UnitSpawnerCompositionSpawner(unitComposition,x2,z2,teamID,localNoGoZones)

	if sectionGroups ~= CHICKEN_SECTION_GROUPS then -- nogozones make the order of opperations not matter for spawning these later, so thats neat!
		unitIDs2Pod = Spring.Utilities.MergeTable(unitIDs2Pod, GG.MapUtilityBuildMexInRadius(x2,z2,MEX_SEARCH_RADIUS,teamID))
		unitIDs2Pod = Spring.Utilities.MergeTable(unitIDs2Pod, GG.MapUtilityBuildGeosInRadius(x2,z2,MEX_SEARCH_RADIUS,teamID,advGeo))
	end
	HandleCampUnits(x2,z2,unitIDs2Pod)
	--Spring.MarkerAddPoint(x2, 0, z2, "Reports of Remnants")
end

local function SpawnNeutralCamps(inputCampCount,totalCampBudget,mapWaterRatio,additionalWreckRatio)
	local unitIDs
	local teamID = GaiaTeamID
	local thereBeChickens = false
	local thereBeUnevenCamps = false
	local budgetSplits = {}
	
	if inputCampCount % 2 == 1 then
		thereBeUnevenCamps = true
		inputCampCount = inputCampCount + 1
	end
	
	local splitCount = math.floor(inputCampCount/2)
	
	budgetSplits = split_integer(totalCampBudget,splitCount,700)
	--table.sort(budgetSplits) -- sorting makes the center capm the largest
	
	--Spring.Utilities.TableEcho(budgetSplits)
	
	if thereBeUnevenCamps then
		local campBudget = table.remove(budgetSplits,#budgetSplits)
		local sectionGroups = nil
		local thisMobileRatio = math.random(NEUTRAL_MOBILE_MIN,NEUTRAL_MOBILE_MAX)/100
		local height = Spring.GetGroundHeight(mapSizeX/2,mapSizeZ/2)
		--if the middle is too rough, or a pond on an otherwise non water map, we make 2 camps instead
		if GG.MapUtilityCheckLavaOrRoughTerrain(mapSizeX/2,mapSizeZ/2) or (height < 0 and mapWaterRatio < 0.3) then			
			unitIDs = SpawnCampPair(campBudget/2,sectionGroups,thisMobileRatio,additionalWreckRatio,mapWaterRatio)
		else
			local moveGroups = nil
			if (height < -25 and mapWaterRatio > 0.3) or mapWaterRatio > 0.9 then -- we do ship things if were in water and theres a good bit of water
				moveGroups = {"amph","hover","sea"}
			elseif height < -25 or mapWaterRatio > 0.3 then -- we do amphibious things when were not in water but there is alot of water
				moveGroups = {"amph","hover"}
			end
			if math.random() < startingNeutralChickenChance then
				sectionGroups = CHICKEN_SECTION_GROUPS
				thisMobileRatio = 0.8
				thereBeChickens = true
			end

			local defaultParams = {movementGroups = moveGroups, sectionGroups = sectionGroups, multiRandomise = true}
			local unitComposition = SetupUnitComposition(campBudget,thisMobileRatio,defaultParams)

			if thereBeChickens then
				for index, value in ipairs(unitComposition) do
					local unitSectionTags = defaultTaggedUnitDefNames[value.unitDefName].sectionTags
					if not GG.UnitSpawnerCheckTagInGroupMatch(unitSectionTags,CHICKEN_SECTION_GROUPS) then
						value.wreckChance = 1
					else
						value.buildProgress = nil
					end
				end
			end

			--Spring.Utilities.TableEcho(unitComposition)
			local wreckBudget = 0
			if additionalWreckRatio ~= 0 then
				wreckBudget = campBudget * additionalWreckRatio * WRECK_TO_UNIT_COST_MULT
			end
			if wreckBudget > 0 then
				local wreckComposition = SetupUnitComposition(wreckBudget,math.random())
				for index, value in ipairs(wreckComposition) do
					value.wreckChance = 1
					value.spacing = math.random(32,64)
				end
				unitComposition = GG.UnitSpawnerAddCompositionLists({unitComposition,wreckComposition})
			end
				teamID = GetRandomTeamIDFromAllyTeam(neutralAllyTeamID)
				unitIDs,localNoGoZones = GG.UnitSpawnerCompositionSpawner(unitComposition,mapSizeX/2,mapSizeZ/2,teamID,localNoGoZones)
				
				if not thereBeChickens then
					unitIDs = Spring.Utilities.MergeTable(unitIDs, GG.MapUtilityBuildMexInRadius(mapSizeX/2,mapSizeZ/2,MEX_SEARCH_RADIUS*1.3,teamID))
				 	unitIDs = Spring.Utilities.MergeTable(unitIDs, GG.MapUtilityBuildGeosInRadius(mapSizeX/2,mapSizeZ/2,MEX_SEARCH_RADIUS*1.3,teamID,(math.random()>0.5)))
				end
				HandleCampUnits(mapSizeX/2,mapSizeZ/2,unitIDs)
			--Spring.MarkerAddPoint(mapSizeX/2, 0, mapSizeZ/2, "Reports of Remnants")
		end
	end
	
	for index, budget in ipairs(budgetSplits) do
		local sectionGroups = nil
		local thisMobileRatio = math.random(NEUTRAL_MOBILE_MIN,NEUTRAL_MOBILE_MAX)/100
		--Spring.Echo(thisMobileRatio)
		local theseUnitIDs = SpawnCampPair(budget/2,sectionGroups,thisMobileRatio,additionalWreckRatio,mapWaterRatio)
	end
end

--TODO revisit this
-- duplicate of spawning neutral camps without the startbox check
local function SpawnWreckClump(wreckFieldCount,wreckFieldValue)
	local unitIDs
	local unitComposition
	local unitValue = wreckFieldValue * WRECK_TO_UNIT_COST_MULT
	for i = 1, wreckFieldCount/2, 1 do
		local mobileRatio = math.random()
		--we mirror for an attempt at fairness
		local x,z = math.random(0,mapSizeX),math.random(mapSizeZ)
		local x2,z2 = mapSizeX-x,mapSizeZ-z
		
		local unitComposition = SetupUnitComposition(unitValue,mobileRatio)
		for index, value in ipairs(unitComposition) do
			value.wreckChance = 1
			--value.spacing = math.random(0,64)
		end
		
		unitIDs,localNoGoZones = GG.UnitSpawnerCompositionSpawner(unitComposition,x,z,GaiaTeamID,localNoGoZones)
		Spring.MarkerAddPoint(x, 0, z, "Wreckfield") --people have eyes... but it may still be good to ping
		unitIDs,localNoGoZones = GG.UnitSpawnerCompositionSpawner(unitComposition,x2,z2,GaiaTeamID,localNoGoZones)
		Spring.MarkerAddPoint(x2, 0, z2, "Wreckfield")
	end
	--uneven number results in big map center field
	if wreckFieldCount % 2 == 1 then
		unitValue = unitValue * 3 
		local unitComposition = SetupUnitComposition(unitValue,0.5)
		for index, value in ipairs(unitComposition) do
			value.wreckChance = 1
			--value.spacing = math.random(0,64)
		end
		unitIDs,localNoGoZones = GG.UnitSpawnerCompositionSpawner(unitComposition,mapSizeX/2,mapSizeZ/2,GaiaTeamID,localNoGoZones)
	end
end

--could maybe be improved with mex analysis
local function GuesstimateCampCountAndValueByMapArea(mapArea)
	--LETS START GUESSTIMATING!!!
	
	--TODO this system could use improvement
	-- maybe mex income additionals
	-- only value, then should randomise into what sort of split of camps works. Large medium small, massive etcetc.
	
	-- count...
	-- smallest maps are 8x8 so area 64 -- count can be 1-2, uneven camps are bigger and centered
	-- some medium small maps are 10x12 so 120 -could stomach 2-3?
	-- lets go with 45 area per camp base? with how maps work I would need a function to do it well..
	-- but this estimation is okay
	local campCount = math.ceil(autoNeutralsCountPercentMult/100 * AUTO_MAP_CAMP_COUNT_BASE_MULT * mapArea^1.1)
	
	
	-- value...
	-- 8x8 -> 64 so 64 * 100 -> 640m ?
	-- seems a lil much since 
	-- 10x12 -> 120 so 120 *100 -> 1200m for 2-3 camps?
	-- we ball, trial and error
	-- it may be smart to revamp things into a entire map budget split between the amount of camps rather than the inverse
	-- though this scales the neutrals nicely Imo
	--local campValue = mapArea * autoNeutralsMapToValue + AUTO_MAP_VALUE_OFFSET
	
	--> this was per camp budget, lets instead try making a budget for all camps that we split dynamically later
	
	local campValue = math.ceil(autoNeutralsValuePercentMult/100 * AUTO_MAP_CAMP_VALUE_BASE_MULT * mapArea^2) + AUTO_CAMP_VALUE_OFFSET
	
	return campCount, campValue
end

---> input for count and value. Value is all camps now 
---> we add if desired, the generated count to that
local function SetupNeutralAndWreckSpawn()
	
	-- modoptions act as offsets to generated values if the automatic generation is enabled
	local neutralCount,neutralValue = startingNeutralCount,startingNeutralValue
	local wreckCount,wreckValue = startingWreckCount, startingWreckValue
	
	usableMapArea,usableMapRatio,waterAreaRatio,startBoxAreaRatio = GG.MapUtilityGetMapArea()
	local count,value = GuesstimateCampCountAndValueByMapArea(usableMapArea)
	
	if autoNeutrals ~= 0 then
		local campsToSpawn = 0
		local maxCamps = count
		local minCamps = math.ceil(count * AUTO_MIN_CAMP_COUNT_MULT) -- should always be 1 anyhow
		Spring.SendPublicChat(minCamps .. " " .. maxCamps)
		if maxCamps < 1 and count < 1 then
			campsToSpawn = 1
		else
			campsToSpawn = math.random(minCamps,maxCamps)
		end
		neutralCount,neutralValue = neutralCount + campsToSpawn, neutralValue + value
	end
	
	if neutralCount > 0 and neutralValue > 0 then
		SpawnNeutralCamps(neutralCount,neutralValue,waterAreaRatio,startingNeutralWreckRatio)
	end
	
	if autoWrecks ~= 0 then
		wreckCount,wreckValue = wreckCount + count*AUTO_WRECK_COUNT_MULT, wreckValue + value*AUTO_WRECK_VALUE_MULT
	end
	if wreckCount > 0 and wreckValue > 0 then
		SpawnWreckClump(wreckCount,wreckValue)
	end
	
	-- todo modoption to show on init
	for unitID, _ in pairs(neutralUnitIds) do
		local unitDefID = Spring.GetUnitDefID(unitID)
		local unitDef = UnitDefs[unitDefID]
		if unitDef.cloakCost > 0 or unitDef.customParams.idle_cloak or unitDef.stealth then
		else
			Spring.SetUnitAlwaysVisible(unitID, true)
			local allyTeamList = Spring.GetAllyTeamList()
			for i = 1, #allyTeamList do
				local allyTeamID = allyTeamList[i]
				Spring.SetUnitLosState(unitID, allyTeamID, 15)
			end
		end
	end
end

local function Statistics()
	
	local usableMapArea,usableMapRatio,waterAreaRatio,startBoxAreaRatio = GG.MapUtilityGetMapArea()
	Spring.Echo("Area Guestimation")
	Spring.Echo(usableMapArea)
	Spring.Echo(usableMapRatio)
	Spring.Echo(waterAreaRatio)
	Spring.Echo(startBoxAreaRatio)
	
	local count,value = GuesstimateCampCountAndValueByMapArea(usableMapArea)
	Spring.Echo("Value and count Guestimation")
	Spring.Echo(value)
	Spring.Echo(count)
	
	
end
	
function gadget:Initialize()
	SetupNeutralAndWreckSpawn()
end

function gadget:GameStart()
	--SetupNeutralAndWreckSpawn()
	
	HandleCampGameStart()
	
	--Statistics()
end