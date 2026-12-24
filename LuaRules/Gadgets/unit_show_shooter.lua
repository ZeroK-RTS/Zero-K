--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function gadget:GetInfo()
	return {
		name     = "Show Shooter and Structure Radar",
		desc     = "Reveals a unit if it shoots its weapon while in air LOS. Also shows structure radar dots permanently (if enabled).",
		author	 = "Google Frog",
		date     = "28 October 2015",
		license	 = "GNU GPL, v2 or later",
		layer    = 0,
		enabled  = true
	}
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

if (not gadgetHandler:IsSyncedCode()) then
	return false
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local GetMovetypeUnitDefID = Spring.Utilities.GetMovetypeUnitDefID

local ALLYTEAM_COUNT = #(Spring.GetAllyTeamList()) - 1 -- Because allyTeams start at 0
local SLOW_UPDATE = 15

local STATIC_SHOW_TIME = 4.5 -- 2.5 seconds
local MOBILE_SHOW_TIME = 4.5 -- 2.5 seconds

local fakeWeapons = {} -- WeaponDefs which are for hax.
local fakeWeaponByNum = {}
local immobileUnit = {} -- Units which are static
local noDecloakUnits = {}
local buildRevealUnitDef = {}
local scoutedStructures = {} -- Structures that are permanent radar dots, by allyTeamID

local setScoutedInGameFrame = false
local pendingBuildRevealUnits = false
local r = {}

local DOT_SCOUTED_STRUCTURES = false
local DOT_ALOS_STRUCTURES = true

for i = 1, #WeaponDefs do
	local wd = WeaponDefs[i]
	if wd.customParams and wd.customParams.bogus then
		fakeWeapons[i] = true
	end
end

for i = 1, #UnitDefs do
	local ud = UnitDefs[i]
	local weapons = ud.weapons
	if weapons then
		for j = 1, #weapons do
			local weaponDefID = weapons[j].weaponDef
			if fakeWeapons[weaponDefID] then
				fakeWeaponByNum[i] = fakeWeaponByNum[i] or {}
				fakeWeaponByNum[i][j] = true
			end
		end
		if Spring.Utilities.tobool(ud.customParams.no_decloak_on_weapon_fire) then
			noDecloakUnits[i] = true
		end
	end
	if ud.customParams.reveal_at_build then
		buildRevealUnitDef[i] = tonumber(ud.customParams.reveal_at_build)
	end
end

-- These are the units which have been revealed and are waiting to be re-hidden
local revealedUnits = {}

for i = 0, ALLYTEAM_COUNT do
	revealedUnits[i] = {}
	scoutedStructures[i] = {}
end

-- Units which have already had their reveal state checked since last slow update.
local firedUnits = {}

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Checks for whether a fired unit should be revealed

local function CheckUnitRevealAllyTeam(unitID, unitDefID, x, z, allyTeamID)
	-- Position check is used because there is no concept of a unit being "in air LOS".
	-- A unit is either revealed or not revealed.
	local aLos = Spring.IsPosInAirLos(x, 0, z, allyTeamID)
	
	-- Only reveal units in air los
	if not aLos then
		return
	end
	if buildRevealUnitDef[unitDefID] or (noDecloakUnits[unitDefID] and Spring.GetUnitIsCloaked(unitID)) then
		return
	end
	
	-- Don't reveal mobile units which are already in LOS because the time is brief and they might move out of LOS
	-- Reveal structures for consistency and so they stay around as radar dots with DOT_ALOS_STRUCTURES
	local immobile = not GetMovetypeUnitDefID(unitDefID)
	local reveal = immobile or not Spring.IsPosInLos(x, 0, z, allyTeamID)
	if reveal then
		revealedUnits[allyTeamID][unitID] = immobile and STATIC_SHOW_TIME or MOBILE_SHOW_TIME
		Spring.SetUnitLosMask(unitID, allyTeamID, 15)  -- Prevents engine slow update from modifying state.
		Spring.SetUnitLosState(unitID, allyTeamID, 15) -- Sets the unit to be fully visible.
	end
	
	-- Immobile reveal still needs to keep the structure as a radar dot
	if DOT_ALOS_STRUCTURES then
		immobileUnit[unitID] = immobile
	end
end

local function CheckUnitRevealing(unitID, unitDefID)
	if not Spring.ValidUnitID(unitID) then
		return
	end
	local unitAllyTeamID = Spring.GetUnitAllyTeam(unitID)
	local x,_,z = Spring.GetUnitPosition(unitID)
	
	-- Check each allyTeam individually for FFA purposes.
	for allyTeamID = 0, ALLYTEAM_COUNT do
		if unitAllyTeamID ~= allyTeamID then
			CheckUnitRevealAllyTeam(unitID, unitDefID, x, z, allyTeamID)
		end
	end
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Detect unit firing

-- ProjectileCreated is present for the few COB script units.
function gadget:ProjectileCreated(proID, proOwnerID, weaponID)
	if proOwnerID and not firedUnits[proOwnerID] and not fakeWeapons[weaponID] then
		CheckUnitRevealing(proOwnerID, Spring.GetUnitDefID(proOwnerID))
		firedUnits[proOwnerID] = true -- Do not check the unit again until the next slow update.
	end
end

function gadget:ScriptFireWeapon(unitID, unitDefID, weaponNum)
	if unitID and not firedUnits[unitID] and not (fakeWeaponByNum[unitDefID] and fakeWeaponByNum[unitDefID][weaponNum]) then
		CheckUnitRevealing(unitID, unitDefID)
		firedUnits[unitID] = true -- Do not check the unit again until the next slow update.
	end
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Build Reveal

local function CheckBuildRevealUnit(index)
	local unitID = pendingBuildRevealUnits[index]
	if Spring.ValidUnitID(unitID) then
		local _, _, _, _, buildProgress = Spring.GetUnitHealth(unitID)
		if buildProgress >= buildRevealUnitDef[Spring.GetUnitDefID(unitID)] then
			Spring.SetUnitAlwaysVisible(unitID, true)
		else
			return false
		end
	end
	pendingBuildRevealUnits[index] = pendingBuildRevealUnits[#pendingBuildRevealUnits]
	pendingBuildRevealUnits[#pendingBuildRevealUnits] = nil
	return true
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Updates

local function UpdateRevealedUnit(unitID, allyTeamID)
	if DOT_SCOUTED_STRUCTURES and scoutedStructures[allyTeamID][unitID] then
		Spring.SetUnitLosMask(unitID, allyTeamID, 10)
		revealedUnits[allyTeamID][unitID] = nil
		return
	end
	if DOT_ALOS_STRUCTURES and immobileUnit[unitID] then
		local x,_,z = Spring.GetUnitPosition(unitID)
		if not x then
			return false
		end
		local state = Spring.GetUnitLosState(unitID, allyTeamID)
		local aLos = Spring.IsPosInAirLos(x, 0, z, allyTeamID)
		-- only freeze the radar bit when it is on, never lock a structure out of radar
		if aLos and state and state.radar then
			Spring.SetUnitLosMask(unitID, allyTeamID, 10) -- Show as a radar dot
			revealedUnits[allyTeamID][unitID] = 1 -- Update next slow update
			return
		end
	end
	Spring.SetUnitLosMask(unitID, allyTeamID, 0) -- Releasing mask reverts LOS to engine control.
	revealedUnits[allyTeamID][unitID] = nil
end

local function RevealedUnitTimeout(n)
	if n%SLOW_UPDATE == 0 then
		for allyTeamID = 0, ALLYTEAM_COUNT do
			for unitID, data in pairs(revealedUnits[allyTeamID]) do
				if data > 1 then
					revealedUnits[allyTeamID][unitID] = data - 1
				else
					UpdateRevealedUnit(unitID, allyTeamID)
				end
			end
		end
	end
end

local function ClearFiredUnits(n)
	if n%SLOW_UPDATE == 1 then
		firedUnits = {}
	end
end

if DOT_SCOUTED_STRUCTURES then
	function gadget:UnitEnteredLos(unitID, unitTeam, allyTeamID, unitDefID)
		if unitDefID and not GetMovetypeUnitDefID(unitDefID) and not scoutedStructures[allyTeamID][unitID] then
			setScoutedInGameFrame = setScoutedInGameFrame or {}
			setScoutedInGameFrame[#setScoutedInGameFrame + 1] = {allyTeamID, unitID}
			scoutedStructures[allyTeamID][unitID] = true
		end
	end
end

function gadget:GameFrame(n)
	ClearFiredUnits(n)
	RevealedUnitTimeout(n)
	if pendingBuildRevealUnits and n%84 == 0 then
		local i = 1
		while i <= #pendingBuildRevealUnits do
			if not CheckBuildRevealUnit(i) then
				i = i + 1
			end
		end
	end
	if setScoutedInGameFrame then
		for i = 1, #setScoutedInGameFrame do
			local allyTeamID, unitID = setScoutedInGameFrame[i][1], setScoutedInGameFrame[i][2]
			if Spring.ValidUnitID(unitID) then
				Spring.SetUnitLosMask(unitID, allyTeamID, 2)
			end
		end
		setScoutedInGameFrame = false
	end
end

function gadget:UnitDestroyed(unitID, unitDefID)
	immobileUnit[unitID] = nil
	for allyTeamID = 0, ALLYTEAM_COUNT do
		scoutedStructures[allyTeamID][unitID] = nil
	end
end

function gadget:UnitCreated(unitID, unitDefID)
	if not buildRevealUnitDef[unitDefID] then
		return
	end
	pendingBuildRevealUnits = pendingBuildRevealUnits or {}
	pendingBuildRevealUnits[#pendingBuildRevealUnits + 1] = unitID
	CheckBuildRevealUnit(#pendingBuildRevealUnits)
end

-- TODO Replace SetWatchProjectile with a notifier in LUS.Shot or LUS.BlockShot. Perhaps this could be added to unit_script.lua.
function gadget:Initialize()
	for weaponID, wd in pairs(WeaponDefs) do
		if wd.customParams and wd.customParams.is_unit_weapon and wd.customParams.cob_weapon then
			if Script.SetWatchProjectile then
				Script.SetWatchProjectile(weaponID, true)
			else
				Script.SetWatchWeapon(weaponID, true)
			end
		end
	end
	
	local units = Spring.GetAllUnits()
	for i = 1, #units do
		local unitID = units[i]
		local unitDefID = Spring.GetUnitDefID(unitID)
		gadget:UnitCreated(unitID, unitDefID)
	end
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
