--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function gadget:GetInfo()
	return {
		name    = "Lups Shield",
		desc    = "Draws variable shields for shielded units",
		author  = "GoogleFrog",
		date    = "14 November 2017",
		license = "GNU GPL, v2 or later",
		layer   = 1500, -- Call ShieldPreDamaged after gadgets which change whether interception occurs
		enabled = true,
	}
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local GAMESPEED = Game.gameSpeed
local SHIELDARMORID = 4
local SHIELDARMORIDALT = 0

local proDamDefs = {}
local beamDamDefs = {}

if gadgetHandler:IsSyncedCode() then
	local spSetUnitRulesParam  = Spring.SetUnitRulesParam
	local spGetUnitRulesParam  = Spring.GetUnitRulesParam
	local spGetUnitShieldState = Spring.GetUnitShieldState
	local spGetUnitIsStunned   = Spring.GetUnitIsStunned
	local spGetUnitPosition    = Spring.GetUnitPosition
	local spGetProjectilePos   = Spring.GetProjectilePosition
	local spValidUnitID        = Spring.ValidUnitID
	local INLOS_ACCESS = {inlos = true}
	local gameFrame = 0

	local _, _, _, disableWantedWeapons = VFS.Include("LuaRules/Configs/disarm_defs.lua")

	-- Single place to toggle individual shield pop animation triggers & edge cases
	-- (Master user-facing on/off switch is POP_ENABLED in LuaRules/Configs/shield_hex_params.lua)
	local POP_TRIGGERS = {
		onEmp            = true,  -- any active shield paralyzed by EMP
		onDisarm         = true,  -- any active shield disabled by disarm weapons
		onDeath          = true,  -- any active shield whose unit is destroyed
		onZeroCharge     = true,  -- Funnelweb & Odin's Pavise draining to 0 HP (including Pavise expiry)
		onOtherDisable   = false, -- commander cloak, morphDisable, transport forcedOff, etc.
		skipDeathOnMorph = true,  -- suppress death pop on morph completion (Aegis <-> Aspis, Commander)
	}

	local ZERO_CHARGE_EPS = 0.5
	local ZERO_ARM_FRAC   = 0.02
	local ZERO_ARM_MAX    = 100

	local function GetZeroArmLimit(maxCap)
		return math.min(maxCap * ZERO_ARM_FRAC, ZERO_ARM_MAX)
	end

	local syncShieldDefs = {}
	for unitDefID = 1, #UnitDefs do
		local ud = UnitDefs[unitDefID]
		local cp = ud.customParams
		if cp and cp.shield_radius then
			local shieldWep = ud.shieldWeaponDef and WeaponDefs[ud.shieldWeaponDef]
			local wcp = shieldWep and shieldWep.customParams
			local rechargeDelay = tonumber(cp.shield_recharge_delay) or 0
			local dieOnEmpty = (wcp and wcp.die_on_empty) and true or false
			-- Funnelweb (recharge_delay > 0) and Odin's Pavise (die_on_empty / noisy) also pop at 0 charge;
			-- all other continuously-charging shields pop only on EMP, disarm, or unit death while active.
			local isZeroPop = (rechargeDelay > 0) or dieOnEmpty or (cp.shield_draw_style == "noisy")
			syncShieldDefs[unitDefID] = {
				maxCharge  = math.max(tonumber(cp.shield_power) or 1000, 1),
				emitH      = tonumber(cp.shield_emit_height) or 0,
				isZeroPop  = isZeroPop,
				dieOnEmpty = dieOnEmpty,
			}
		end
	end

	local syncUnits = {}

	local function GetUnitMaxCharge(unitID, def)
		return def.maxCharge * (spGetUnitRulesParam(unitID, "totalShieldMaxMult") or 1)
	end

	local function NormalizeDir(dx, dy, dz)
		if dx and dy and dz then
			local len = math.sqrt(dx * dx + dy * dy + dz * dz)
			if len > 1e-4 then
				return dx / len, dy / len, dz / len
			end
		end
		return 0, 1, 0
	end

	local function RegisterSyncShield(unitID, unitDefID)
		local def = syncShieldDefs[unitDefID]
		if not def then
			return
		end
		local enabled, charge = spGetUnitShieldState(unitID)
		local stunnedOrInbuild, stunned = spGetUnitIsStunned(unitID)
		local disarmed = (spGetUnitRulesParam(unitID, "disarmed") == 1)
		local attDisabled = (spGetUnitRulesParam(unitID, "att_shieldDisabled") == 1)
		local curCharge = charge or 0
		local maxCap = GetUnitMaxCharge(unitID, def)
		local isStunned = stunned and true or false
		local isActive = (enabled and (not stunnedOrInbuild) and (not attDisabled) and curCharge > ZERO_CHARGE_EPS) and true or false
		syncUnits[unitID] = {
			def            = def,
			wasActive      = isActive,
			wasStunned     = isStunned,
			wasDisarmed    = disarmed,
			wasAttDisabled = attDisabled,
			wasArmed       = (isActive and def.isZeroPop and curCharge >= GetZeroArmLimit(maxCap)) and true or false,
			poppedDepleted = false,
			lastCharge     = curCharge,
			lastHitX       = 0, lastHitY = 1, lastHitZ = 0, lastHitFrame = -9999,
			lastDmgX       = 0, lastDmgY = 1, lastDmgZ = 0, lastDmgFrame = -9999,
			lastPopFrame   = -9999,
		}
	end

	local function EmitShieldPop(unitID, data, dx, dy, dz, isOffline)
		if (gameFrame - data.lastPopFrame) < 12 then
			return
		end
		data.lastPopFrame   = gameFrame
		data.wasArmed       = false
		data.poppedDepleted = true
		local nx, ny, nz = NormalizeDir(dx, dy, dz)
		SendToUnsynced("TriggerShieldPopHandler", unitID, nx, ny, nz, isOffline and true or false)
	end

	local function PickBestPopDir(unitID, data, attackerID)
		if (gameFrame - data.lastDmgFrame) <= 15 then
			return data.lastDmgX, data.lastDmgY, data.lastDmgZ
		end
		if attackerID and spValidUnitID(attackerID) then
			local ux, uy, uz = spGetUnitPosition(unitID)
			local ax, ay, az = spGetUnitPosition(attackerID)
			if ux and ax then
				return ax - ux, math.max(ay - (uy + data.def.emitH), 40), az - uz
			end
		end
		if (gameFrame - data.lastHitFrame) <= 45 then
			return data.lastHitX, data.lastHitY, data.lastHitZ
		end
		return 0, 1, 0
	end

	local function RecordDamageDir(unitID, data, projectileID, attackerID)
		local ux, uy, uz = spGetUnitPosition(unitID)
		if not ux then
			return
		end
		local sy = uy + data.def.emitH
		if projectileID and projectileID > 0 then
			local px, py, pz = spGetProjectilePos(projectileID)
			if px then
				data.lastDmgX, data.lastDmgY, data.lastDmgZ = px - ux, py - sy, pz - uz
				data.lastDmgFrame = gameFrame
				return
			end
		end
		if attackerID and spValidUnitID(attackerID) then
			local ax, ay, az = spGetUnitPosition(attackerID)
			if ax then
				data.lastDmgX, data.lastDmgY, data.lastDmgZ = ax - ux, math.max(ay - sy, 40), az - uz
				data.lastDmgFrame = gameFrame
			end
		end
	end

	local function CheckDisablePop(unitID, data, attackerID)
		local _, stunned = spGetUnitIsStunned(unitID)
		local isStunned = stunned and true or false
		local disarmed = (spGetUnitRulesParam(unitID, "disarmed") == 1)
		local attDisabled = (spGetUnitRulesParam(unitID, "att_shieldDisabled") == 1)

		local shouldPop = (POP_TRIGGERS.onEmp and isStunned and (not data.wasStunned))
			or (POP_TRIGGERS.onDisarm and disarmed and (not data.wasDisarmed))
			or (POP_TRIGGERS.onOtherDisable and attDisabled and (not data.wasAttDisabled) and (not isStunned) and (not disarmed))

		if shouldPop and data.wasActive and data.lastCharge > ZERO_CHARGE_EPS and (not data.poppedDepleted) then
			local dx, dy, dz = PickBestPopDir(unitID, data, attackerID)
			EmitShieldPop(unitID, data, dx, dy, dz, true)
			data.wasActive = false
		end
		if isStunned then
			data.wasStunned = true
		end
		if disarmed then
			data.wasDisarmed = true
		end
		if attDisabled then
			data.wasAttDisabled = true
		end
		return isStunned, disarmed, attDisabled
	end

	local function OnShieldHit(unitID, hitX, hitY, hitZ, postCharge, wasPenetrate, proID)
		local data = syncUnits[unitID]
		if not data then
			return
		end
		local ux, uy, uz = spGetUnitPosition(unitID)
		if not ux then
			return
		end
		local sx, sy, sz = ux, uy + data.def.emitH, uz
		local hx, hy, hz = hitX, hitY, hitZ
		if (not hx) and type(proID) == "number" and proID > 0 then
			hx, hy, hz = spGetProjectilePos(proID)
		end
		local dx, dy, dz = 0, 1, 0
		if hx and hy and hz then
			dx, dy, dz = hx - sx, hy - sy, hz - sz
			data.lastHitX, data.lastHitY, data.lastHitZ = dx, dy, dz
			data.lastHitFrame = gameFrame
		end

		if POP_TRIGGERS.onZeroCharge and data.def.isZeroPop and data.wasArmed
			and (not data.poppedDepleted) and (postCharge or 0) <= ZERO_CHARGE_EPS
		then
			EmitShieldPop(unitID, data, dx, dy, dz, false)
		end
		data.lastCharge = postCharge or data.lastCharge
	end
	GG.Lups_OnShieldHit = OnShieldHit

	function gadget:Initialize()
		local allUnits = Spring.GetAllUnits()
		for i = 1, #allUnits do
			local uid = allUnits[i]
			RegisterSyncShield(uid, Spring.GetUnitDefID(uid))
		end
	end

	function gadget:Shutdown()
		if GG.Lups_OnShieldHit == OnShieldHit then
			GG.Lups_OnShieldHit = nil
		end
	end

	function gadget:UnitCreated(unitID, unitDefID)
		RegisterSyncShield(unitID, unitDefID)
	end

	function gadget:UnitFinished(unitID, unitDefID)
		if syncShieldDefs[unitDefID] then
			RegisterSyncShield(unitID, unitDefID)
		end
	end

	function gadget:UnitPreDamaged_GetWantedWeaponDef()
		return disableWantedWeapons
	end

	function gadget:UnitPreDamaged(unitID, unitDefID, unitTeam, damage, paralyzer, weaponDefID, attackerID, attackerDefID, attackerTeam, projectileID)
		local data = syncUnits[unitID]
		if data then
			RecordDamageDir(unitID, data, projectileID, attackerID)
			-- unit_boolean_disable (layer -1) has already applied disarm before layer 1500
			CheckDisablePop(unitID, data, attackerID)
		end
		return damage
	end

	function gadget:UnitDamaged(unitID, unitDefID, unitTeam, damage, paralyzer, weaponDefID, projectileID, attackerID)
		local data = syncUnits[unitID]
		if not data then
			return
		end
		RecordDamageDir(unitID, data, projectileID, attackerID)
		if paralyzer then
			CheckDisablePop(unitID, data, attackerID)
		end
	end

	function gadget:UnitDestroyed(unitID, unitDefID, unitTeam, attackerID)
		local data = syncUnits[unitID]
		if data then
			local wasMorphed = (GG.wasMorphedTo and GG.wasMorphedTo[unitID])
				or spGetUnitRulesParam(unitID, "wasMorphedTo")
			local _, stunned = spGetUnitIsStunned(unitID)
			local disarmed = (spGetUnitRulesParam(unitID, "disarmed") == 1)

			local allowDeathPop = POP_TRIGGERS.onDeath
				and not (POP_TRIGGERS.skipDeathOnMorph and wasMorphed)
			local allowPaviseZeroPop = POP_TRIGGERS.onZeroCharge
				and data.def.dieOnEmpty and data.wasArmed and (not stunned) and (not disarmed)

			if (not data.poppedDepleted)
				and ((allowDeathPop and data.wasActive and data.lastCharge > ZERO_CHARGE_EPS) or allowPaviseZeroPop)
			then
				local dx, dy, dz = PickBestPopDir(unitID, data, attackerID)
				EmitShieldPop(unitID, data, dx, dy, dz, true)
			end
			syncUnits[unitID] = nil
		end
	end

	function gadget:GameFrame(n)
		gameFrame = n
		for unitID, data in pairs(syncUnits) do
			local enabled, charge = spGetUnitShieldState(unitID)
			local stunnedOrInbuild = spGetUnitIsStunned(unitID)
			local isStunned, disarmed, attDisabled = CheckDisablePop(unitID, data, nil)
			local curCharge = charge or 0
			local isActive = (enabled and (not stunnedOrInbuild) and (not attDisabled) and curCharge > ZERO_CHARGE_EPS) and true or false

			if data.def.isZeroPop then
				local maxCap = GetUnitMaxCharge(unitID, data.def)
				if isActive and curCharge >= GetZeroArmLimit(maxCap) then
					data.wasArmed = true
					data.poppedDepleted = false
				elseif POP_TRIGGERS.onZeroCharge and data.wasArmed and (not data.poppedDepleted)
					and (not isStunned) and (not disarmed) and curCharge <= ZERO_CHARGE_EPS
				then
					local dx, dy, dz = PickBestPopDir(unitID, data, nil)
					EmitShieldPop(unitID, data, dx, dy, dz, false)
				end
			elseif isActive then
				data.poppedDepleted = false
			end

			data.wasStunned = isStunned
			data.wasDisarmed = disarmed
			data.wasAttDisabled = attDisabled
			data.wasActive = isActive
			data.lastCharge = curCharge
		end
	end
	
	local function DoShieldDamage(shieldCarrierUnitID, damage, hitX, hitY, hitZ)
		if damage and damage ~= -1 then
			local x, y, z = spGetUnitPosition(shieldCarrierUnitID)
			local dx, dy, dz = hitX - x, hitY - y, hitZ - z
			SendToUnsynced("AddShieldHitDataHandler", gameFrame, shieldCarrierUnitID, damage, dx, dy, dz)
			local data = syncUnits[shieldCarrierUnitID]
			if data then
				data.lastHitX, data.lastHitY, data.lastHitZ = dx, dy - data.def.emitH, dz
				data.lastHitFrame = gameFrame
			end
		end

		spSetUnitRulesParam(shieldCarrierUnitID, "shieldHitFrame", gameFrame, INLOS_ACCESS)
	end
	GG.Lups_DoShieldDamage = DoShieldDamage

	function gadget:ShieldPreDamaged(proID, proOwnerID, shieldEmitterWeaponNum, shieldCarrierUnitID, bounceProjectile, beamEmitterWeaponNum, beamEmitterUnitID, startX, startY, startZ, hitX, hitY, hitZ)
		
		local damage = -1
		if proID and proID ~= -1 then
			local proDefID = Spring.GetProjectileDefID(proID)
			if not proDamDefs[proDefID] then
				wd = WeaponDefs[proDefID]
				if wd then
					proDamDefs[proDefID] = wd.damages[SHIELDARMORID]
					if proDamDefs[proDefID] <= 0.1 then --some stupidity here: llt has 0.0001 dmg in wd.damages[SHIELDARMORID]
						proDamDefs[proDefID] = wd.damages[SHIELDARMORIDALT]
					end
				else
					proDamDefs[proDefID] = -1
				end
			end
			damage = proDamDefs[proDefID]
		end
		
		if beamEmitterUnitID and beamEmitterWeaponNum then
			local unitDefID = Spring.GetUnitDefID(beamEmitterUnitID)
			if not (beamDamDefs[unitDefID] and beamDamDefs[unitDefID][beamEmitterWeaponNum]) then
				beamDamDefs[unitDefID] = beamDamDefs[unitDefID] or {}
				local weaponDefID = UnitDefs[unitDefID].weapons[beamEmitterWeaponNum].weaponDef
				wd = WeaponDefs[weaponDefID]
				if wd then
					beamDamDefs[unitDefID][beamEmitterWeaponNum] = wd.damages[SHIELDARMORID]
					if beamDamDefs[unitDefID][beamEmitterWeaponNum] <= 0.1 then --some stupidity here: llt has 0.0001 dmg in wd.damages[SHIELDARMORID]
						beamDamDefs[unitDefID][beamEmitterWeaponNum] = wd.damages[SHIELDARMORIDALT]
					end
				else
					beamDamDefs[unitDefID][beamEmitterWeaponNum] = -1
				end
			end
			damage = beamDamDefs[unitDefID][beamEmitterWeaponNum]
		end

		DoShieldDamage(shieldCarrierUnitID, damage, hitX, hitY, hitZ)
		return false
	end

	return
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local spGetMyAllyTeamID     = Spring.GetMyAllyTeamID
local spGetSpectatingState  = Spring.GetSpectatingState

local IterableMap = VFS.Include("LuaRules/Gadgets/Include/IterableMap.lua")

local shieldUnitDefs

local Lups
local LupsAddParticles
local LOS_UPDATE_PERIOD = 10
local HIT_UPDATE_PERIOD = 2

local highEnoughQuality = false

local hitUpdateNeeded = false

local myAllyTeamID = spGetMyAllyTeamID()

local shieldUnits = IterableMap.New()

local function GetVisibleSearch(x, z, search)
	if not x then
		return false
	end
	for i = 1, #search do
		if Spring.IsPosInAirLos(x + search[i][1], 0, z + search[i][2], myAllyTeamID) then
			return true
		end
	end
	return false
end

local function UpdateVisibility(unitID, unitData, unitVisible, forceUpdate)
	unitVisible = unitVisible or (myAllyTeamID == unitData.allyTeamID)
	if not unitVisible then
		local ux,_,uz = Spring.GetUnitPosition(unitID)
		unitVisible = GetVisibleSearch(ux, uz, unitData.search)
	end

	if unitVisible == unitData.unitVisible and not forceUpdate then
		return
	end
	unitData.unitVisible = unitVisible

	for i = 1, #unitData.fxTable do
		local fxID = unitData.fxTable[i]
		local fx = Lups.GetParticles(fxID)
		fx.visibleToMyAllyTeam = unitVisible
	end
end

local function AddUnit(unitID, unitDefID)
	local def = shieldUnitDefs[unitDefID]
	local defFx = def.fx
	local fxTable = {}
	local hexFxID = nil
	for i = 1, #defFx do
		local fx = defFx[i]
		local options = Spring.Utilities.CopyTable(fx.options)
		options.unit = unitID
		options.shieldCapacity = def.shieldCapacity
		local fxID = LupsAddParticles(fx.class, options)
		if fxID ~= -1 then
			fxTable[#fxTable + 1] = fxID
			if fx.class == "ShieldSphereColorHQHex" then
				hexFxID = fxID
			end
		end
	end

	local unitData = {
		unitDefID   = unitDefID,
		search      = def.search,
		capacity    = math.max(1, def.damageMultShieldCapacity),
		decayFactor = def.decayFactor,
		radius      = def.shieldRadius,
		fxTable     = fxTable,
		hexFxID     = hexFxID,
		allyTeamID  = Spring.GetUnitAllyTeam(unitID)
	}

	if highEnoughQuality then
		unitData.shieldPos  = def.shieldPos
		unitData.hitData = {}
		unitData.needsUpdate = false
	end

	IterableMap.Add(shieldUnits, unitID, unitData)

	local _, fullview = spGetSpectatingState()
	UpdateVisibility(unitID, unitData, fullview, true)
end

local function RemoveUnit(unitID)
	local unitData = IterableMap.Get(shieldUnits, unitID)
	if unitData then
		for i = 1, #unitData.fxTable do
			local fxID = unitData.fxTable[i]
			Lups.RemoveParticles(fxID)
		end
		IterableMap.Remove(shieldUnits, unitID)
	end
end

local PI = math.pi

local function cart2spherical(dx, dy, dz)
	local r = math.sqrt(dx*dx + dy*dy + dz*dz)
	if r == 0 then
		return 0, 0, 0
	end
	local theta = math.acos(dz / r)
	local phi = math.atan2(dy, dx)
	return r, theta, phi
end

local function spherical2cart(r, theta, phi)
	local dx = r * math.sin(theta) * math.cos(phi)
	local dy = r * math.sin(theta) * math.sin(phi)
	local dz = r * math.cos(theta)
	return dx, dy, dz
end

local AOE_MIN = 0.04
local AOE_MAX = 0.15

local LOG10 = math.log(10)

local BIASLOG = 2.5
local LOGMUL = AOE_MAX / BIASLOG

local function GetMagAoE(dmg, capacity, first)
	local ratio = dmg / capacity
	local aoe = (BIASLOG + math.log(ratio)/LOG10) * LOGMUL
	aoe = math.max(0, aoe)

	local mag = 3.0

	return mag, aoe
end

local AOE_SAME_SPOT = (AOE_MIN + AOE_MAX) / 2

local function DoAddShieldHitData(unitData, hitFrame, dmg, theta, phi)
	local hitData = unitData.hitData
	local found = false
	--Spring.Echo(unitData.unitID, "#hitData", #hitData)
	--Spring.Utilities.TableEcho(hitData)
	for _, hitInfo in ipairs(hitData) do
		if hitInfo then
			local dist = math.sqrt( ((hitInfo.theta - theta)/PI)^2 + ((hitInfo.phi - phi)/PI)^2  )
			--Spring.Echo("dist", dist, AOE_SAME_SPOT)
			if dist <= AOE_SAME_SPOT then
				found = true
				hitInfo.theta = (theta * dmg + hitInfo.theta * hitInfo.dmg)/(dmg + hitInfo.dmg)
				hitInfo.phi = (phi * dmg + hitInfo.phi * hitInfo.dmg)/(dmg + hitInfo.dmg)
				hitInfo.dmg = dmg + hitInfo.dmg

				--Spring.Echo("AOE_SAME_SPOT", unitData.unitID, hitInfo.dmg)

				local mag, aoe = GetMagAoE(hitInfo.dmg, unitData.capacity)
				hitInfo.mag, hitInfo.aoe = mag, aoe

				local dx, dy, dz = spherical2cart(unitData.radius, hitInfo.theta, hitInfo.phi)
				hitInfo.dx, hitInfo.dy, hitInfo.dz = dx, dy, dz
				--break
			end
		end
	end

	if not found then
		local mag, aoe = GetMagAoE(dmg, unitData.capacity)
		--Spring.Echo("DoAddShieldHitData", dmg, aoe, mag)
		local dx, dy, dz = spherical2cart(unitData.radius, theta, phi)
		table.insert(hitData, {
			hitFrame = hitFrame,
			dmg = dmg,
			theta = theta,
			phi = phi,
			mag = mag,
			aoe = aoe,
			dx = dx,
			dy = dy,
			dz = dz,
		})
	end
	hitUpdateNeeded = true
	unitData.needsUpdate = true
end

local MIN_DAMAGE = 1

local function GetShieldHitPositions(unitID)
	local unitData = IterableMap.Get(shieldUnits, unitID)
	return (((unitData and unitData.hitData) and unitData.hitData) or nil)
end

local function ProcessHitTable(unitData, gameFrame)
	unitData.needsUpdate = false
	local hitData = unitData.hitData

	--apply decay over time first
	for i = #hitData, 1, -1 do
		local hitInfo = hitData[i]
		if hitInfo then
			local mult = math.exp(-unitData.decayFactor*(gameFrame - hitInfo.hitFrame))
			--Spring.Echo(gameFrame, hitInfo.dmg, mult, hitInfo.dmg * mult)
			hitInfo.dmg = hitInfo.dmg * mult
			hitInfo.hitFrame = gameFrame

			local mag, aoe = GetMagAoE(hitInfo.dmg, unitData.capacity)

			hitInfo.mag = mag
			hitInfo.aoe = aoe

			if hitInfo.dmg <= MIN_DAMAGE then
			--if hitInfo.aoe <= 0 then
				--Spring.Echo("MIN_DAMAGE", tostring(unitData), i, hitInfo.dmg)
				table.remove(hitData, i)
				hitInfo = nil
			else
				unitData.needsUpdate = true
			end
		end
	end
	if unitData.needsUpdate then
		hitUpdateNeeded = true
		table.sort(hitData, function(a, b) return (((a and b) and a.dmg > b.dmg) or false) end)
	end
	return unitData.needsUpdate
end

local function AddShieldHitData(_, hitFrame, unitID, dmg, dx, dy, dz)
	-- a hit without positive damage shows nothing, and merging two of them divides 0 by 0
	if not (dmg > 0) then
		return
	end
	local unitData = IterableMap.Get(shieldUnits, unitID)
	if unitData and unitData.hitData then
		--Spring.Echo(hitFrame, unitID, dmg)
		local rdx, rdy, rdz = dx - unitData.shieldPos[1], dy - unitData.shieldPos[2], dz - unitData.shieldPos[3]
		local _, theta, phi = cart2spherical(rdx, rdy, rdz)
		DoAddShieldHitData(unitData, hitFrame, dmg, theta, phi)
	end
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local popSerial = 0

local function TriggerShieldPop(_, unitID, dx, dy, dz, isOffline)
	if not (highEnoughQuality and Lups and LupsAddParticles) then
		return
	end
	local popEnabled, popDur = true, 0.65
	if GG and GG.GetShieldHexPopConfig then
		popEnabled, popDur = GG.GetShieldHexPopConfig()
	end
	if not popEnabled then
		return
	end

	local unitData = IterableMap.Get(shieldUnits, unitID)
	if not (unitData and unitData.unitVisible and unitData.hexFxID) then
		return
	end

	local fx = Lups.GetParticles(unitData.hexFxID)
	if not fx then
		return
	end

	local cx, cy, cz = fx.lastCx, fx.lastCy, fx.lastCz
	if not cx then
		local ux, uy, uz = Spring.GetUnitViewPosition(unitID)
		if not ux then
			ux, uy, uz = Spring.GetUnitPosition(unitID)
		end
		if not ux then
			return
		end
		local pos = fx.pos or {0, 0, 0}
		cx, cy, cz = ux + pos[1], uy + pos[2], uz + pos[3]
	end

	local c1, c2, c3, c4
	if fx.lastColor then
		c1, c2, c3, c4 = fx.lastColor[1], fx.lastColor[2], fx.lastColor[3], fx.lastColor[4]
	elseif fx.colormap1 and fx.colormap1[2] then
		local c = fx.colormap1[2]
		c1, c2, c3, c4 = c[1], c[2], c[3], c[4]
	else
		c1, c2, c3, c4 = 1.0, 0.15, 0.15, 0.14
	end
	-- Preserve exact live dome alpha so transition into tear has zero whole-dome flash
	-- (the incandescent tear seam itself renders at full brightness independent of chargeVis)
	c4 = math.max(c4 or 0.12, 0.04)

	-- Use deterministic sim time (GetGameFrame / GAMESPEED) for popStartSec so Recoil's
	-- GetGameSecondsInterpolated() frame-offset jitter during sim ticks never pushes popStartSec into the future
	local nowSec = Spring.GetGameFrame() / GAMESPEED
	if not isOffline then
		-- Hide live shell only while the directional tear plays; once cleared, faint dim-red shell returns if charge > 0
		fx.popHideUntil = nowSec + popDur * 0.72
	end

	popSerial = (popSerial % 4096) + 1
	LupsAddParticles("ShieldSphereColorHQHex", {
		isPop               = true,
		popSerial           = popSerial,
		popStartSec         = nowSec,
		popDuration         = popDur,
		popColor            = { c1, c2, c3, c4 },
		popNoiseBase        = fx.lastNoiseVal or 0.0,
		popSeedUnit         = unitID,
		impDir              = { dx or 0, dy or 1, dz or 0 },
		allyKey             = unitData.allyTeamID,
		visibleToMyAllyTeam = true,
		pos                 = { cx, cy, cz },
		size                = fx.size,
		radius              = fx.radius,
		shieldSize          = fx.shieldSize,
		drawBackHQ          = fx.drawBackHQ,
		isPlasma            = fx.isPlasma,
		noFuse              = true,
		layer               = fx.layer,
		life                = math.ceil(popDur * GAMESPEED) + 4,
		repeatEffect        = false,
		onActive            = false,
	})
end

function gadget:UnitDestroyed(unitID, unitDefID, unitTeam)
	RemoveUnit(unitID)
end

function gadget:UnitCreated(unitID, unitDefID, unitTeam)
	if shieldUnitDefs[unitDefID] then
		AddUnit(unitID, unitDefID)
	end
end

function gadget:UnitGiven(unitID, unitDefID, newTeam, oldTeam)
	-- UnitTaken runs before the engine changes the unit's allyteam
	local unitData = IterableMap.Get(shieldUnits, unitID)
	if unitData then
		unitData.allyTeamID = Spring.GetUnitAllyTeam(unitID)
	end
end

function gadget:PlayerChanged()
	myAllyTeamID = spGetMyAllyTeamID()
end

function gadget:GameFrame(n)
	if highEnoughQuality and hitUpdateNeeded and (n % HIT_UPDATE_PERIOD == 0) then
		hitUpdateNeeded = false
		for unitID, unitData in IterableMap.Iterator(shieldUnits) do
			if unitData and unitData.hitData then
				--Spring.Echo(n, unitID, unitData.unitID)
				local phtRes = ProcessHitTable(unitData, n)
				hitUpdateNeeded = hitUpdateNeeded or phtRes
			end
		end
	end

	if n % LOS_UPDATE_PERIOD == 0 then
		local _, fullview = spGetSpectatingState()
		for unitID, unitData in IterableMap.Iterator(shieldUnits) do
			UpdateVisibility(unitID, unitData, fullview)
		end
	end
end

local function ShieldHexCmd(cmd, line, words, playerID)
	if playerID ~= Spring.GetMyPlayerID() then
		return
	end
	local sub = (words and words[1]) or ""
	if sub == "set" then
		local key = words[2]
		local val = tonumber(words[3])
		if key and val then
			GG.ShieldHexOverrides = GG.ShieldHexOverrides or {}
			GG.ShieldHexOverrides[key] = val
			if GG.SetShieldHexParam then
				GG.SetShieldHexParam(key, val)
			end
		end
	elseif sub == "reset" then
		GG.ShieldHexOverrides = nil
		if GG.ResetShieldHexParams then
			GG.ResetShieldHexParams()
		end
	elseif sub == "dump" then
		if GG.DumpShieldHexParams then
			GG.DumpShieldHexParams()
		end
	end
end

function gadget:Initialize(n)
	if (not Lups) then
		Lups = GG.Lups
		LupsAddParticles = Lups.AddParticles
	end

	shieldUnitDefs = include("LuaRules/Configs/lups_shield_fxs.lua")
	highEnoughQuality = (Lups.Config.quality or 2) >= 3 --Require High(or Ultra?) quality to render hit positions
	--highEnoughQuality = false

	if highEnoughQuality then
		gadgetHandler:AddSyncAction("AddShieldHitDataHandler", AddShieldHitData)
		gadgetHandler:AddSyncAction("TriggerShieldPopHandler", TriggerShieldPop)
		GG.GetShieldHitPositions = GetShieldHitPositions
	end
	gadgetHandler:AddChatAction("shieldhex", ShieldHexCmd)

	local allUnits = Spring.GetAllUnits()
	for i = 1, #allUnits do
		local unitID = allUnits[i]
		local unitDefID = Spring.GetUnitDefID(unitID)
		gadget:UnitCreated(unitID, unitDefID)
	end
end

function gadget:Shutdown()
	gadgetHandler:RemoveChatAction("shieldhex")
	if highEnoughQuality then
		gadgetHandler:RemoveSyncAction("AddShieldHitDataHandler", AddShieldHitData)
		gadgetHandler:RemoveSyncAction("TriggerShieldPopHandler", TriggerShieldPop)
		GG.GetShieldHitPositions = nil
	end

	local allUnits = Spring.GetAllUnits()
	for i = 1, #allUnits do
		local unitID = allUnits[i]
		local unitDefID = Spring.GetUnitDefID(unitID)
		gadget:UnitDestroyed(unitID, unitDefID)
	end
end
