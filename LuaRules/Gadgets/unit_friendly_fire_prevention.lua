--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
if not gadgetHandler:IsSyncedCode() then
	return
end
--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function gadget:GetInfo()
	return {
		name      = "Friendly Fire Prevention",
		desc      = "Adds a state for units to not fire at positions with allies within a chosen radius.",
		author    = "Kaladum",
		date      = "11 December 2026",
		license   = "GNU GPL, v2 or later",
		layer     = -1,
		enabled   = true,
	}
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local spFindUnitCmdDesc     = Spring.FindUnitCmdDesc
local spEditUnitCmdDesc     = Spring.EditUnitCmdDesc
local spInsertUnitCmdDesc   = Spring.InsertUnitCmdDesc
local spGetUnitDefID        = Spring.GetUnitDefID
local spGetUnitTeam         = Spring.GetUnitTeam
local spGetUnitAllyTeam     = Spring.GetUnitAllyTeam
local spGetUnitPosition     = Spring.GetUnitPosition
local spGetUnitVelocity     = Spring.GetUnitVelocity
local spGetGroundHeight     = Spring.GetGroundHeight
local spGetUnitsInCylinder  = Spring.GetUnitsInCylinder
local spGetUnitWeaponTarget = Spring.GetUnitWeaponTarget
local spGetUnitCurrentCommand = Spring.GetUnitCurrentCommand
local spGetUnitStates       = Spring.GetUnitStates
local spGiveOrderToUnit     = Spring.GiveOrderToUnit
local spUnitWeaponHoldFire  = Spring.UnitWeaponHoldFire
local spValidUnitID         = Spring.ValidUnitID

local floor = math.floor
local sqrt  = math.sqrt
local asin  = math.asin
local cos   = math.cos
local HALF_PI = math.pi/2

local CMD_ATTACK       = CMD.ATTACK
local CMD_AREA_ATTACK  = CMD.AREA_ATTACK
local CMD_REMOVE       = CMD.REMOVE
local CMD_OPT_INTERNAL = CMD.OPT_INTERNAL
local CMD_FRIENDLY_FIRE_PREVENTION = Spring.Utilities.CMD.FRIENDLY_FIRE_PREVENTION

-- State index -> radius in elmos. State 0 disables the check.
local STATE_RADIUS = {[0] = 0, 100, 200, 400}
local STATE_COUNT = 4

-- Ally lookups are cached on a grid of this size (elmos).
local CACHE_GRID = 16
-- The cache is cleared once per slow update. Clearing at frame 8 of 16 matches
-- unit_target_priority: automatic targeting happens around n%16 == 0.
local CACHE_PERIOD = 16
local CACHE_PHASE = 8

local friendlyFirePreventionCmdDesc = {
	id      = CMD_FRIENDLY_FIRE_PREVENTION,
	type    = CMDTYPE.ICON_MODE,
	name    = "Friendly Fire Prevention",
	action  = 'friendlyfireprevention',
	tooltip = 'Do not fire at positions with allied units within the chosen radius. Force Fire ignores this.',
	params  = {0, 'Off', '100', '200', '400'}
}

local defaultStates = {}
local unitWeaponData = {} -- unitDefID -> weaponNum -> {speed, gravity, leadLimit}
local watchedWeaponDefs = {} -- weaponDefIDs that need the AllowWeaponTarget callin
local unitHighTrajectoryType = {}
local defaultGravity = Game.gravity/900 -- elmos/frame^2 (Game.gravity is in elmos/second^2 we need to convert to elmos/frame^2. The game runs at 30 frames per second, so we divide by 30^2 = 900)

for unitDefID = 1, #UnitDefs do
	local ud = UnitDefs[unitDefID]
	if ud.customParams.friendly_fire_prevention_default then
		defaultStates[unitDefID] = tonumber(ud.customParams.friendly_fire_prevention_default) or 0
		unitHighTrajectoryType[unitDefID] = ud.highTrajectoryType or 0
		local weapons = {}
		for i = 1, #ud.weapons do
			local wd = WeaponDefs[ud.weapons[i].weaponDef]
			watchedWeaponDefs[wd.id] = true
			local leadLimit = wd.leadLimit
			weapons[i] = {
				speed = math.max(0.01, wd.projectilespeed or 1),
				-- The engine's lead prediction uses myGravity or else map gravity for every weapon type, missiles included.
				gravity = (wd.myGravity and wd.myGravity > 0 and wd.myGravity) or defaultGravity,
				-- Negative means unlimited, as in the engine.
				leadLimit = (leadLimit and leadLimit >= 0) and leadLimit or nil,
			}
		end
		unitWeaponData[unitDefID] = weapons
	end
end

local unitState = {}
local unitDefOf = {}

local alliesNearCache = {}

--------------------------------------------------------------------------------
-- Safety checks

-- Helper units such as terraform markers can't take damage, so friendly fire checks should ignore them.
local ignoredUnitDefs = {} -- The ignored unit types are cached here for quick lookup
for unitDefID = 1, #UnitDefs do
	local customParams = UnitDefs[unitDefID].customParams
	if customParams.dontkill or customParams.dontcount then
		ignoredUnitDefs[unitDefID] = true
	end
end

-- Allies higher than this above ground or water are treated as airborne and ignored.
-- Covers flying aircraft, jumping units, transported units and thrown units.
-- Cruising aircraft fly at 78 elmos or higher (except Blastwing at 30), so 60 ignores
-- them while units on the ground, landed aircraft and units about to land still count.
local AIRBORNE_HEIGHT = 60

local function IsAirborne(unitID)
	local x, y, z = spGetUnitPosition(unitID)
	if not x then
		return false
	end
	local surface = spGetGroundHeight(x, z)
	if surface < 0 then
		surface = 0 -- Measure from the water surface, so ships and submarines are never airborne (unless they are flown by a transport gunship which looks really funny).
	end
	return (y - surface) > AIRBORNE_HEIGHT
end

local function AlliesNear(x, z, radius, allyTeam)
	local key = allyTeam .. "_" .. radius .. "_" .. floor(x/CACHE_GRID) .. "_" .. floor(z/CACHE_GRID)
	local cached = alliesNearCache[key]
	if cached ~= nil then
		return cached
	end
	local found = false
	-- The shooter itself counts as an ally, so it won't splash itself either.
	local units = spGetUnitsInCylinder(x, z, radius)
	for i = 1, #units do
		local unitID = units[i]
		if spGetUnitAllyTeam(unitID) == allyTeam and not ignoredUnitDefs[spGetUnitDefID(unitID)] and not IsAirborne(unitID) then
			found = true
			break
		end
	end
	alliesNearCache[key] = found
	return found
end

-- Checks if the unit is using high trajectory mode. Returns true if it is.
-- This is required to correctly calculate the projectile flight time for high trajectory shots.
local function IsHighTrajectory(unitID, unitDefID)
	local trajType = unitHighTrajectoryType[unitDefID]
	if trajType == 1 then
		return true
	elseif trajType == 2 then
		local states = spGetUnitStates(unitID)
		return states and states.trajectory
	end
	return false
end

-- Flight time in frames that the engine uses to lead the target (CWeapon::GetAccuratePredictedImpactTime).
-- The engine treats every weapon as ballistic here, including missiles, and falls back to
-- distance/speed when the target is beyond ballistic reach. Ignores height difference.
local function GetFlightFrames(unitID, unitDefID, weaponNum, dist)
	local weapons = unitWeaponData[unitDefID]
	local data = weapons and weapons[weaponNum]
	if not data then
		return 0
	end
	local speed, gravity = data.speed, data.gravity
	local s = dist*gravity/(speed*speed) -- What fraction of the maximum possible range (at 45 degrees) is used for the shot
	if s > 1 then -- Beyond ballistic reach: the engine keeps its first guess
		return dist/speed
	end
	local angle = 0.5*asin(s) -- Initial angle for the shot (automatic calculates low trajectory)
	if IsHighTrajectory(unitID, unitDefID) then
		angle = HALF_PI - angle
	end
	return dist/(speed*cos(angle))
end

-- The engine never leads a target further than the weapon's leadLimit.
local function GetLeadLimit(unitDefID, weaponNum)
	local weapons = unitWeaponData[unitDefID]
	local data = weapons and weapons[weaponNum]
	return data and data.leadLimit
end

-- Checks whether the shot would land near allies. Moving targets are checked at the
-- predicted impact position (the engine aims there, capped at leadLimit), stationary
-- targets and ground positions at their current position.
-- The engine's actual aim point is not accessible from Lua, so it is approximated from
-- the target's position, velocity and the estimated projectile flight time.
local function IsPositionUnsafe(unitID, weaponNum, radius, tx, tz, vx, vz)
	local allyTeam = spGetUnitAllyTeam(unitID)
	if not allyTeam then
		return false
	end	
	if vx and (vx ~= 0 or vz ~= 0) then
		local ux, _, uz = spGetUnitPosition(unitID)
		if not ux then
			return false
		end
		local dist = sqrt((tx - ux)^2 + (tz - uz)^2)
		local unitDefID = unitDefOf[unitID]
		local frames = GetFlightFrames(unitID, unitDefID, weaponNum, dist)
		local leadX, leadZ = vx*frames, vz*frames
		local leadLimit = GetLeadLimit(unitDefID, weaponNum)
		if leadLimit then
			local leadLength = sqrt(leadX*leadX + leadZ*leadZ)
			if leadLength > leadLimit then
				leadX, leadZ = leadX*leadLimit/leadLength, leadZ*leadLimit/leadLength
			end
		end
		if AlliesNear(tx + leadX, tz + leadZ, radius, allyTeam) then
			return true
		end
	else
		if AlliesNear(tx, tz, radius, allyTeam) then
			return true
		end
	end
	return false
end

local function IsUnitTargetUnsafe(unitID, weaponNum, radius, targetID)
	-- Read the position as the shooter's team sees it, so radar dots include their
	-- position error like the engine's aim point does.
	local tx, _, tz = CallAsTeam(spGetUnitTeam(unitID), spGetUnitPosition, targetID)
	if not tx then
		return false
	end
	local vx, _, vz = spGetUnitVelocity(targetID)
	return IsPositionUnsafe(unitID, weaponNum, radius, tx, tz, vx, vz)
end

local function GetRadius(unitID)
	local state = unitState[unitID]
	return (state and STATE_RADIUS[state]) or 0
end

local function IsInternalCommand(cmdOpts)
	return Spring.Utilities.CheckBit("Friendly Fire Prevention", cmdOpts, CMD_OPT_INTERNAL)
end

local function IsForceFiring(unitID)
	local cmdID, cmdOpts = spGetUnitCurrentCommand(unitID)
	return (cmdID == CMD_ATTACK or cmdID == CMD_AREA_ATTACK) and not IsInternalCommand(cmdOpts)
end

--------------------------------------------------------------------------------
-- Command Handling

local function SetFriendlyFirePreventionState(unitID, state, cmdOptions)
	if not unitState[unitID] then
		return
	end
	state = state or 0
	if cmdOptions and cmdOptions.right then
		state = state - 2
	end
	state = state%STATE_COUNT

	local cmdDescID = spFindUnitCmdDesc(unitID, CMD_FRIENDLY_FIRE_PREVENTION)
	if cmdDescID then
		friendlyFirePreventionCmdDesc.params[1] = state
		spEditUnitCmdDesc(unitID, cmdDescID, {params = friendlyFirePreventionCmdDesc.params})
	end
	unitState[unitID] = state
end

function gadget:AllowCommand_GetWantedCommand()
	return {[CMD_FRIENDLY_FIRE_PREVENTION] = true}
end

function gadget:AllowCommand_GetWantedUnitDefID()
	return true
end

function gadget:AllowCommand(unitID, unitDefID, teamID, cmdID, cmdParams, cmdOptions)
	if cmdID ~= CMD_FRIENDLY_FIRE_PREVENTION then
		return true -- command was not used
	end
	SetFriendlyFirePreventionState(unitID, cmdParams[1], cmdOptions)
	return false -- command was used
end

--------------------------------------------------------------------------------
-- Targeting

-- Vetoes unsafe automatic targets. A nil defPriority means CommandAI is checking
-- a commanded target (e.g. Force Fire), which is always allowed.
function gadget:AllowWeaponTarget(unitID, targetID, attackerWeaponNum, attackerWeaponDefID, defPriority)
	if not (defPriority and targetID) then
		return true, defPriority
	end
	local radius = GetRadius(unitID)
	if radius == 0 then
		return true, defPriority
	end
	if IsUnitTargetUnsafe(unitID, attackerWeaponNum or 1, radius, targetID) then
		return false, defPriority
	end
	return true, defPriority
end

-- Called from script.BlockShot. Returns true if the shot should be blocked.
function GG.FriendlyFirePrevention_CheckBlock(unitID, weaponNum)
	local radius = GetRadius(unitID)
	if radius == 0 or IsForceFiring(unitID) then
		return false
	end
	weaponNum = weaponNum or 1

	local targetType, isUserTarget, target = spGetUnitWeaponTarget(unitID, weaponNum)
	local unsafe = false
	if targetType == 1 then
		unsafe = spValidUnitID(target) and IsUnitTargetUnsafe(unitID, weaponNum, radius, target)
	elseif targetType == 2 and target then
		unsafe = IsPositionUnsafe(unitID, weaponNum, radius, target[1], target[3])
	end
	if not unsafe then
		return false
	end

	-- Drop internal attack commands (e.g. from Proximity Targetting) so the unit can pick another target.
	local cmdID, cmdOpts, cmdTag = spGetUnitCurrentCommand(unitID)
	if cmdID == CMD_ATTACK and IsInternalCommand(cmdOpts) then
		spGiveOrderToUnit(unitID, CMD_REMOVE, cmdTag, 0)
		spUnitWeaponHoldFire(unitID, weaponNum)
	elseif not isUserTarget then
		spUnitWeaponHoldFire(unitID, weaponNum)
	end
	return true
end

-- For gadgets that pick targets themselves.
function GG.FriendlyFirePrevention_IsTargetBlocked(unitID, targetID, weaponNum)
	local radius = GetRadius(unitID)
	if radius == 0 or not spValidUnitID(targetID) then
		return false
	end
	return IsUnitTargetUnsafe(unitID, weaponNum or 1, radius, targetID)
end

function GG.FriendlyFirePrevention_GetRadius(unitID)
	return (unitID and GetRadius(unitID)) or 0
end

function gadget:GameFrame(n)
	if n%CACHE_PERIOD == CACHE_PHASE and next(alliesNearCache) then
		alliesNearCache = {}
	end
end

--------------------------------------------------------------------------------
-- Unit Handling

function gadget:UnitCreated(unitID, unitDefID, teamID)
	local defaultState = defaultStates[unitDefID]
	if not defaultState then
		return
	end
	unitState[unitID] = defaultState
	unitDefOf[unitID] = unitDefID
	friendlyFirePreventionCmdDesc.params[1] = defaultState
	spInsertUnitCmdDesc(unitID, friendlyFirePreventionCmdDesc)
end

function gadget:UnitDestroyed(unitID)
	unitState[unitID] = nil
	unitDefOf[unitID] = nil
end

function gadget:Initialize()
	gadgetHandler:RegisterCMDID(CMD_FRIENDLY_FIRE_PREVENTION)

	-- The engine only calls AllowWeaponTarget for watched weapons.
	for weaponDefID in pairs(watchedWeaponDefs) do
		Script.SetWatchAllowTarget(weaponDefID, true)
	end

	for _, unitID in ipairs(Spring.GetAllUnits()) do
		gadget:UnitCreated(unitID, spGetUnitDefID(unitID), spGetUnitTeam(unitID))
	end
end
