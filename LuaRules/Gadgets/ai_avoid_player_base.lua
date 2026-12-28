if not gadgetHandler:IsSyncedCode() then
	return false
end

function gadget:GetInfo()
	return {
		name      = "AI Avoid Player Base",
		desc      = "Prevents allied AIs from constructing buildings near human players' bases or structures",
		author    = "FabianSinn",
		date      = "2026",
		license   = "GNU GPL, v2 or later",
		layer     = -1, -- before ai_CAI (layer 0) so GG.IsAIBuildBlocked is available
		enabled   = true,
	}
end

local modOptions = Spring.GetModOptions()
local rawMode = modOptions.ai_avoid_player_base or "auto"
local isAutoMode = (rawMode == "auto")

local function IsMissionOrCampaign()
	if VFS.FileExists("mission.lua") or GG.MOD_MISSION or GG.load_galaxy_mission_handler then
		return true
	end
	local battleID = modOptions.singleplayercampaignbattleid
	if battleID and battleID ~= "" and battleID ~= "-1" then
		return true
	end
	return false
end

local mode = isAutoMode and (IsMissionOrCampaign() and "off" or "factories") or rawMode

local MODE_CONFIG = {
	factories = { factoryRadius = 600, structureRadius = 0,   commRadius = 600, ownFactoryRadius = 256, hardBlockSkirmishAI = false },
	territory = { factoryRadius = 600, structureRadius = 400, commRadius = 500, ownFactoryRadius = 256, hardBlockSkirmishAI = true  },
	wide      = { factoryRadius = 768, structureRadius = 576, commRadius = 600, ownFactoryRadius = 256, hardBlockSkirmishAI = true  },
}

local cfg = MODE_CONFIG[mode]
if not cfg then
	return false
end

local spGetGameFrame        = Spring.GetGameFrame
local spGetTeamList         = Spring.GetTeamList
local spGetTeamInfo         = Spring.GetTeamInfo
local spGetTeamLuaAI        = Spring.GetTeamLuaAI
local spGetAllUnits         = Spring.GetAllUnits
local spGetUnitDefID        = Spring.GetUnitDefID
local spGetUnitTeam         = Spring.GetUnitTeam
local spGetUnitPosition     = Spring.GetUnitPosition
local spGetUnitIsDead       = Spring.GetUnitIsDead
local spGiveOrderToUnit     = Spring.GiveOrderToUnit
local spValidUnitID         = Spring.ValidUnitID

local floor = math.floor
local ceil  = math.ceil
local max   = math.max
local min   = math.min

local CMD_INSERT = CMD.INSERT
local CMD_STOP   = CMD.STOP

local CELL_SIZE = 64
local GRID_W = ceil(Game.mapSizeX / CELL_SIZE)
local GRID_H = ceil(Game.mapSizeZ / CELL_SIZE)

-- Minimum clearance when an AI has 0 factories yet so tight teammate spawns never deadlock opening factory placement
local OPENING_FACTORY_CLEARANCE = 240
local OPENING_FACTORY_CLEARANCE_SQ = OPENING_FACTORY_CLEARANCE * OPENING_FACTORY_CLEARANCE

--------------------------------------------------------------------------------
-- Team classification
--------------------------------------------------------------------------------
local gaiaTeamID = Spring.GetGaiaTeamID()
local aiTeams = {}         -- [teamID] = allyTeamID
local skirmishAITeams = {} -- [teamID] = true (non-LuaAI skirmish AIs such as CircuitAI)
local humanTeams = {}      -- [teamID] = allyTeamID
local allyHasHuman = {}    -- [allyTeamID] = true
local allyHasAI = {}       -- [allyTeamID] = true
local allyHasLuaAI = {}    -- [allyTeamID] = true

for _, teamID in ipairs(spGetTeamList()) do
	if teamID ~= gaiaTeamID then
		local _, _, _, isAI, _, allyTeamID = spGetTeamInfo(teamID, false)
		if isAI then
			aiTeams[teamID] = allyTeamID
			allyHasAI[allyTeamID] = true
			local luaAI = spGetTeamLuaAI(teamID)
			if not luaAI or luaAI == "" then
				skirmishAITeams[teamID] = true
			else
				allyHasLuaAI[allyTeamID] = true
			end
		else
			humanTeams[teamID] = allyTeamID
			allyHasHuman[allyTeamID] = true
		end
	end
end

-- Zero runtime overhead if no allyTeam mixes human and AI teams, or if
-- factories mode only has SkirmishAIs (handled natively via CircuitAI ally_base)
local anyMixedAllyTeam = false
local anyMixedLuaAI = false
for allyTeamID in pairs(allyHasHuman) do
	if allyHasAI[allyTeamID] then
		anyMixedAllyTeam = true
		if allyHasLuaAI[allyTeamID] then
			anyMixedLuaAI = true
		end
	end
end
if not anyMixedAllyTeam or (not cfg.hardBlockSkirmishAI and not anyMixedLuaAI) then
	return false
end

--------------------------------------------------------------------------------
-- UnitDef classification
--------------------------------------------------------------------------------
local factoryDefs = {}      -- [unitDefID] = true (main factories and Strider Hub; excludes plates and Missile Silo)
local structureDefs = {}    -- [unitDefID] = true (all static player structures)
local blockedBuildDefs = {} -- [unitDefID] = true (static builds AI may not place in player zones)
local builderUnitDefs = {}  -- [unitDefID] = true (units capable of building structures)
local commanderDefs = {}    -- [unitDefID] = true

for unitDefID, ud in pairs(UnitDefs) do
	local cp = ud.customParams
	local isIgnored = cp and (cp.dontcount or cp.mobilebuilding)
	if ud.isImmobile and not isIgnored then
		structureDefs[unitDefID] = true
		blockedBuildDefs[unitDefID] = true
		local isPlate = cp and cp.child_of_factory
		local isMissileSilo = cp and cp.missile_silo_capacity
		if not isPlate and not isMissileSilo and ((cp and cp.factorytab) or ud.isFactory or (ud.buildOptions and #ud.buildOptions > 0)) then
			factoryDefs[unitDefID] = true
		end
	end
	if cp and cp.commtype then
		commanderDefs[unitDefID] = true
	end
end

for unitDefID, ud in pairs(UnitDefs) do
	local buildOptions = ud.buildOptions
	if buildOptions then
		for i = 1, #buildOptions do
			if blockedBuildDefs[buildOptions[i]] then
				builderUnitDefs[unitDefID] = true
				break
			end
		end
	end
end

--------------------------------------------------------------------------------
-- Two-stage spatial tracking:
--   1) 64-elmo conservative coarse grid for O(1) fast rejection
--   2) Exact Euclidean distance check against tracked structures on coarse hit
--------------------------------------------------------------------------------
local allyHumanGrid = {}     -- [allyTeamID][cellKey] = refcount
local allyHumanStructs = {}  -- [allyTeamID][unitID] = { x = x, z = z, radiusSq = r^2 }
local trackedHumanUnits = {} -- [unitID] = { allyTeamID, teamID, cx, cz, offsets, isFactory }
local humanFactoryCount = {} -- [humanTeamID] = count
local humanCommanders = {}   -- [allyTeamID][unitID] = humanTeamID

local aiFactories = {}       -- [aiTeamID][unitID] = { x = x, z = z }
local aiFactoryCount = {}    -- [aiTeamID] = count
local trackedAIFactoryTeam = {} -- [unitID] = aiTeamID

for allyTeamID in pairs(allyHasHuman) do
	if allyHasAI[allyTeamID] then
		allyHumanGrid[allyTeamID] = {}
		allyHumanStructs[allyTeamID] = {}
		humanCommanders[allyTeamID] = {}
	end
end
for teamID in pairs(humanTeams) do
	humanFactoryCount[teamID] = 0
end
for teamID in pairs(aiTeams) do
	aiFactories[teamID] = {}
	aiFactoryCount[teamID] = 0
end

local offsetCache = {}
local function GetCircleOffsets(radius)
	if radius <= 0 then
		return nil
	end
	-- Pad coarse grid stamp by 1 cell so quantization never causes false negatives
	local padded = radius + CELL_SIZE
	if offsetCache[padded] then
		return offsetCache[padded]
	end
	local rCells = ceil(padded / CELL_SIZE)
	local rSq = padded * padded
	local offsets = {}
	local n = 0
	for dx = -rCells, rCells do
		for dz = -rCells, rCells do
			local wx = dx * CELL_SIZE
			local wz = dz * CELL_SIZE
			if wx * wx + wz * wz <= rSq then
				n = n + 1
				offsets[n] = dx
				n = n + 1
				offsets[n] = dz
			end
		end
	end
	offsetCache[padded] = offsets
	return offsets
end

local function StampGrid(grid, cx, cz, offsets, delta)
	if not grid or not offsets then
		return
	end
	for i = 1, #offsets, 2 do
		local gx = cx + offsets[i]
		local gz = cz + offsets[i + 1]
		if gx >= 0 and gx < GRID_W and gz >= 0 and gz < GRID_H then
			local key = gz * GRID_W + gx
			local newVal = (grid[key] or 0) + delta
			if newVal > 0 then
				grid[key] = newVal
			else
				grid[key] = nil
			end
		end
	end
end

local function UntrackUnit(unitID)
	local h = trackedHumanUnits[unitID]
	if h then
		StampGrid(allyHumanGrid[h.allyTeamID], h.cx, h.cz, h.offsets, -1)
		if allyHumanStructs[h.allyTeamID] then
			allyHumanStructs[h.allyTeamID][unitID] = nil
		end
		if h.isFactory then
			humanFactoryCount[h.teamID] = max(0, (humanFactoryCount[h.teamID] or 0) - 1)
		end
		trackedHumanUnits[unitID] = nil
	end

	local aiTeamID = trackedAIFactoryTeam[unitID]
	if aiTeamID then
		if aiFactories[aiTeamID] and aiFactories[aiTeamID][unitID] then
			aiFactories[aiTeamID][unitID] = nil
			aiFactoryCount[aiTeamID] = max(0, (aiFactoryCount[aiTeamID] or 0) - 1)
		end
		trackedAIFactoryTeam[unitID] = nil
	end

	for _, commMap in pairs(humanCommanders) do
		if commMap[unitID] then
			commMap[unitID] = nil
		end
	end
end

local function TrackUnit(unitID, unitDefID, teamID)
	UntrackUnit(unitID)

	local humanAlly = humanTeams[teamID]
	if humanAlly and allyHumanGrid[humanAlly] then
		if commanderDefs[unitDefID] then
			humanCommanders[humanAlly][unitID] = teamID
		end
		if structureDefs[unitDefID] then
			local isFactory = factoryDefs[unitDefID] and true or false
			local radius = isFactory and cfg.factoryRadius or cfg.structureRadius
			if radius > 0 then
				local x, _, z = spGetUnitPosition(unitID)
				if x then
					if isFactory then
						humanFactoryCount[teamID] = (humanFactoryCount[teamID] or 0) + 1
					end
					local cx = max(0, min(GRID_W - 1, floor(x / CELL_SIZE)))
					local cz = max(0, min(GRID_H - 1, floor(z / CELL_SIZE)))
					local offsets = GetCircleOffsets(radius)
					StampGrid(allyHumanGrid[humanAlly], cx, cz, offsets, 1)
					allyHumanStructs[humanAlly][unitID] = {
						x = x,
						z = z,
						radiusSq = radius * radius,
					}
					trackedHumanUnits[unitID] = {
						allyTeamID = humanAlly,
						teamID = teamID,
						cx = cx,
						cz = cz,
						offsets = offsets,
						isFactory = isFactory,
					}
				end
			end
		end
		return
	end

	local aiAlly = aiTeams[teamID]
	if aiAlly and allyHumanGrid[aiAlly] and factoryDefs[unitDefID] then
		local x, _, z = spGetUnitPosition(unitID)
		if x then
			aiFactories[teamID][unitID] = { x = x, z = z }
			aiFactoryCount[teamID] = (aiFactoryCount[teamID] or 0) + 1
			trackedAIFactoryTeam[unitID] = teamID
		end
	end
end

--------------------------------------------------------------------------------
-- Query API
--------------------------------------------------------------------------------
local commRadiusSq = cfg.commRadius * cfg.commRadius
local ownFactoryRadiusSq = cfg.ownFactoryRadius * cfg.ownFactoryRadius

local function IsAIBuildBlocked(teamID, x, z, isFactoryBuild)
	local allyTeamID = aiTeams[teamID]
	if not allyTeamID then
		return false
	end
	local grid = allyHumanGrid[allyTeamID]
	if not grid then
		return false
	end

	-- Compute nearest own factory distance so an AI isn't locked out immediately around its own factory
	local minOwnFacDistSq
	if ownFactoryRadiusSq > 0 then
		for _, f in pairs(aiFactories[teamID]) do
			local dx, dz = x - f.x, z - f.z
			local dSq = dx * dx + dz * dz
			if dSq <= ownFactoryRadiusSq and (not minOwnFacDistSq or dSq < minOwnFacDistSq) then
				minOwnFacDistSq = dSq
			end
		end
	end

	local isOpeningFactory = isFactoryBuild and (aiFactoryCount[teamID] or 0) == 0

	-- Stage 1: O(1) coarse grid prefilter
	local cx = max(0, min(GRID_W - 1, floor(x / CELL_SIZE)))
	local cz = max(0, min(GRID_H - 1, floor(z / CELL_SIZE)))
	if grid[cz * GRID_W + cx] then
		-- Stage 2: Exact Euclidean check
		local structs = allyHumanStructs[allyTeamID]
		for _, s in pairs(structs) do
			local dx, dz = x - s.x, z - s.z
			local dSq = dx * dx + dz * dz
			local limitSq = isOpeningFactory and min(s.radiusSq, OPENING_FACTORY_CLEARANCE_SQ) or s.radiusSq
			if dSq < limitSq then
				-- Only exempt own-factory vicinity if this spot is clearly closer to the AI's own factory
				-- and not right on top of a human structure
				if not (minOwnFacDistSq and minOwnFacDistSq < dSq and dSq >= OPENING_FACTORY_CLEARANCE_SQ) then
					return true
				end
			end
		end
	end

	-- Early-game protection around allied human commanders before they build a factory
	if commRadiusSq > 0 then
		local limitSq = isOpeningFactory and min(commRadiusSq, OPENING_FACTORY_CLEARANCE_SQ) or commRadiusSq
		for commID, hTeamID in pairs(humanCommanders[allyTeamID]) do
			if (humanFactoryCount[hTeamID] or 0) == 0 then
				local ux, _, uz = spGetUnitPosition(commID)
				if ux then
					local dx, dz = x - ux, z - uz
					local dSq = dx * dx + dz * dz
					if dSq < limitSq then
						if not (minOwnFacDistSq and minOwnFacDistSq < dSq and dSq >= OPENING_FACTORY_CLEARANCE_SQ) then
							return true
						end
					end
				end
			end
		end
	end

	return false
end

--------------------------------------------------------------------------------
-- Fail-open loop breaker for SkirmishAIs (e.g. CircuitAI) in strict modes.
-- CircuitAI retries a failed build task TASK_RETRIES (10) times before aborting
-- (11 attempts total), and IBuilderTask::OnUnitIdle wipes buildPos before
-- AddBlocker runs, so deterministic tasks (like Fusion) can loop indefinitely
-- if Lua keeps rejecting them. If the same (teamID, buildDefID) is rejected
-- repeatedly in a rolling window, grant a brief fail-open grace period so the
-- AI places the building instead of locking up.
--------------------------------------------------------------------------------
local SKIRMISH_FAIL_OPEN_LIMIT = 14        -- > 1 full CircuitAI retry cycle (11 attempts)
local SKIRMISH_FAIL_WINDOW     = 30 * 60   -- 60 seconds
local SKIRMISH_FAIL_GRACE      = 30 * 20   -- 20 seconds (covers build command + AllowUnitCreation)

local skirmishBlockState = {} -- [teamID] = { [buildDefID] = { count, windowStart, exemptUntil } }

local function ShouldFailOpenSkirmishAI(teamID, buildDefID)
	if not skirmishAITeams[teamID] then
		return false
	end
	local frame = spGetGameFrame()
	local teamState = skirmishBlockState[teamID]
	if not teamState then
		teamState = {}
		skirmishBlockState[teamID] = teamState
	end
	local entry = teamState[buildDefID]
	if entry and frame <= entry.exemptUntil then
		return true
	end
	if not entry or (frame - entry.windowStart) > SKIRMISH_FAIL_WINDOW then
		teamState[buildDefID] = { count = 1, windowStart = frame, exemptUntil = -1 }
		return false
	end
	entry.count = entry.count + 1
	if entry.count >= SKIRMISH_FAIL_OPEN_LIMIT then
		entry.count = 0
		entry.windowStart = frame
		entry.exemptUntil = frame + SKIRMISH_FAIL_GRACE
		return true
	end
	return false
end

--------------------------------------------------------------------------------
-- Deferred CMD.STOP nudge for SkirmishAIs (e.g. CircuitAI)
-- Returning false from AllowCommand does not re-fire UnitIdle, which otherwise
-- leaves CircuitAI builders idle until task timeout. A deferred STOP triggers
-- OnUnitIdle so the AI aborts the blocked build task and moves on.
--------------------------------------------------------------------------------
local pendingStops = {}
local hasPendingStops = false

local function QueueStopNudge(unitID, teamID, cmdOptions)
	if not skirmishAITeams[teamID] then
		return
	end
	if cmdOptions and cmdOptions.shift then
		return
	end
	pendingStops[unitID] = true
	hasPendingStops = true
end

function gadget:GameFrame()
	if not hasPendingStops then
		return
	end
	hasPendingStops = false
	local toStop = pendingStops
	pendingStops = {}
	for unitID in pairs(toStop) do
		if spValidUnitID(unitID) and not spGetUnitIsDead(unitID) then
			spGiveOrderToUnit(unitID, CMD_STOP, {}, 0)
		end
	end
end

--------------------------------------------------------------------------------
-- Callins
--------------------------------------------------------------------------------
function gadget:Initialize()
	if isAutoMode and IsMissionOrCampaign() then
		gadgetHandler:RemoveGadget()
		return
	end
	GG.IsAIBuildBlocked = IsAIBuildBlocked

	for _, unitID in ipairs(spGetAllUnits()) do
		local unitDefID = spGetUnitDefID(unitID)
		local teamID = spGetUnitTeam(unitID)
		if unitDefID and teamID then
			TrackUnit(unitID, unitDefID, teamID)
		end
	end
end

function gadget:GamePreload()
	if isAutoMode and IsMissionOrCampaign() then
		gadgetHandler:RemoveGadget()
		return
	end
end

function gadget:GameStart()
	if isAutoMode and IsMissionOrCampaign() then
		gadgetHandler:RemoveGadget()
		return
	end
end

function gadget:Shutdown()
	GG.IsAIBuildBlocked = nil
end

function gadget:UnitCreated(unitID, unitDefID, teamID)
	TrackUnit(unitID, unitDefID, teamID)
end

function gadget:UnitDestroyed(unitID)
	UntrackUnit(unitID)
end

function gadget:UnitGiven(unitID, unitDefID, newTeam)
	TrackUnit(unitID, unitDefID, newTeam)
end

function gadget:UnitTaken(unitID)
	UntrackUnit(unitID)
end

function gadget:AllowCommand_GetWantedCommand()
	local wanted = { [CMD_INSERT] = true }
	for unitDefID in pairs(blockedBuildDefs) do
		wanted[-unitDefID] = true
	end
	return wanted
end

function gadget:AllowCommand_GetWantedUnitDefID()
	return builderUnitDefs
end

function gadget:AllowCommand(unitID, unitDefID, teamID, cmdID, cmdParams, cmdOptions)
	if not aiTeams[teamID] then
		return true
	end
	if not cfg.hardBlockSkirmishAI and skirmishAITeams[teamID] then
		return true
	end

	local buildDefID, x, z
	if cmdID < 0 then
		buildDefID = -cmdID
		x = cmdParams[1]
		z = cmdParams[3]
	elseif cmdID == CMD_INSERT and cmdParams[2] and cmdParams[2] < 0 then
		buildDefID = -cmdParams[2]
		x = cmdParams[4]
		z = cmdParams[6]
	else
		return true
	end

	if not (blockedBuildDefs[buildDefID] and x and z) then
		return true
	end

	if IsAIBuildBlocked(teamID, x, z, factoryDefs[buildDefID]) then
		if ShouldFailOpenSkirmishAI(teamID, buildDefID) then
			return true
		end
		if cmdID < 0 or cmdParams[1] == 0 then
			QueueStopNudge(unitID, teamID, cmdOptions)
		end
		return false
	end

	return true
end

function gadget:AllowUnitCreation(unitDefID, builderID, builderTeam, x, y, z)
	if not (aiTeams[builderTeam] and blockedBuildDefs[unitDefID] and x and z) then
		return true
	end
	if not cfg.hardBlockSkirmishAI and skirmishAITeams[builderTeam] then
		return true
	end
	if IsAIBuildBlocked(builderTeam, x, z, factoryDefs[unitDefID]) then
		if ShouldFailOpenSkirmishAI(builderTeam, unitDefID) then
			return true
		end
		if builderID then
			QueueStopNudge(builderID, builderTeam, nil)
		end
		return false
	end
	return true
end
