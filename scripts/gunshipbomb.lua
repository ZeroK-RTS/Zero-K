
-- by Chris Mackey
include "constants.lua"

--pieces
local base = piece "base"
local missile = piece "missile"
local exhaust = piece "exhaust"
local l_wing = piece "l_wing"
local l_fan = piece "l_fan"
local l_fan_mount = piece "l_fan_mount"
local r_wing = piece "r_wing"
local r_fan = piece "r_fan"
local r_fan_mount = piece "r_fan_mount"

local smokePiece = { base, l_wing, r_wing }

local SIG_BURROW = 1
local SIG_HAXY_HAX = 2
local newlyCreated = true
local burrowed = false

local PREDICT_FRAMES = 25
local PREDICT_SPEED_CAP = 2.8
local WEAPON_NUM = 1

local bombDefID = WeaponDefNames["gunshipbomb_gunshipbomb_bomb"].id
local bombGravity = -WeaponDefs[bombDefID].customParams.mygravity

local function UnBurrow()
	Signal(SIG_BURROW)
	Spin(r_fan, y_axis, math.rad(1500), math.rad(80))
	Spin(l_fan, y_axis, math.rad(-1500), math.rad(80))
	Turn(base, x_axis, 0, 5)
	Turn(l_wing, x_axis, 0, 5)
	Turn(r_wing, x_axis, 0, 5)
	Move(base, y_axis, 0, 10)
	Sleep(500)
	Show(exhaust)
end

local function Burrow()
	Signal(SIG_BURROW)
	SetSignalMask(SIG_BURROW)
	StopSpin(r_fan, y_axis, math.rad(40))
	StopSpin(l_fan, y_axis, math.rad(40))
	
	local x,y,z = Spring.GetUnitPosition(unitID)
	local height = math.max(Spring.GetGroundHeight(x,z) or 0, 0)
	
	Move(base, y_axis, 3, 12)
	while height + 35 < y do
		Sleep(500)
		x,y,z = Spring.GetUnitPosition(unitID)
		height = math.max(Spring.GetGroundHeight(x,z) or 0, 0)
	end
	Hide(exhaust)

	Turn(base, x_axis, math.rad(-90), 5)
	Turn(l_wing, x_axis, math.rad(90), 5)
	Turn(r_wing, x_axis, math.rad(90), 5)
	Move(base, y_axis, 8, 10)
	Sleep(600)
	
	local x,y,z, speed = Spring.GetUnitVelocity(unitID)
	if speed > 0.01 then
		local ux, uy, uz = Spring.GetUnitPosition(unitID)
		if uy > 0.01 + Spring.GetGroundHeight(ux, uz) then
			UnBurrow()
		end
	end
end

local function GetWeaponTargetPos(num, distanceLimit)
	local cmdID, cmdOpts, cmdTag, cps_1, cps_2, cps_3 = Spring.GetUnitCurrentCommand(unitID)
	if cmdID ~= CMD.ATTACK then
		return false
	end
	if cps_3 then
		return cps_1, cps_2, cps_3, false, false
	end
	if (not Spring.ValidUnitID(cps_1)) then
		return
	end
	local distance = (distanceLimit and Spring.GetUnitSeparation(unitID, cps_1, true))
	if distanceLimit and distance > distanceLimit then
		return false
	end
	local _,_,_, _,_,_, tx, ty, tz = CallAsTeam(Spring.GetUnitTeam(unitID),
		function () return Spring.GetUnitPosition(cps_1, true, true) end)
	return tx, ty, tz, cps_1, distance
	-- The following would be superior, but GetUnitWeaponTarget returns 0 in script.Killed
	--local targetType, _, target = Spring.GetUnitWeaponTarget(unitID, num)
	--if targetType == 2 and target then
	--	return target[1], target[2], target[3]
	--end
	--if targetType == 1 and target then
	--	local _,_,_, _,_,_, tx, ty, tz = CallAsTeam(Spring.GetUnitTeam(unitID),
	--		function () return Spring.GetUnitPosition(target, true, true) end)
	--	return tx, ty, tz
	--end
	--return false
end

local function ThrowBomb()
	if not Spring.ValidUnitID(unitID) then
		return
	end
	local _, stunned, inbuild = Spring.GetUnitIsStunned(unitID)
	if inbuild then
		return
	end
	local vx, vy, vz = Spring.GetUnitVelocity(unitID)
	if not vz then
		return
	end
	local px, py, pz = Spring.GetUnitPosition(unitID)
	if not stunned then -- Vertical launch adjustment is an ability, so not availible while stunned.
		local tx, ty, tz = GetWeaponTargetPos(WEAPON_NUM)
		if tx then
			local horDist = math.sqrt((px - tx)*(px - tx) + (pz - tz)*(pz - tz))
			local horSpeed = math.max(0.1, math.sqrt(vx*vx + vz*vz))
			local horFrames = horDist/horSpeed
			local vertPrediction = py + horFrames*vy + 0.5 * bombGravity*horFrames*horFrames
			--Spring.Echo("bombGravity", horDist, horSpeed, horFrames)
			--Spring.Echo("prediction", py - vertPrediction, py - ty)
			local extraVelocityRequired = (ty - vertPrediction) / horFrames
			vy = vy + math.max(-0.5, math.min(0.5, extraVelocityRequired))
		end
	end
	local params = {
		pos = {px, py, pz},
		speed = {vx, vy, vz},
		team = Spring.GetUnitTeam(unitID),
		owner = unitID,
		ttl = 300,
		gravity = bombGravity,
	}
	local projectileCount = (Spring.GetUnitRulesParam(unitID, "projectilesMult") or 1)
	for i = 1, projectileCount do
		Spring.SpawnProjectile(bombDefID, params)
	end
end

function Detonate() -- Giving an order causes recursion.
	GG.QueueUnitDescruction(unitID)
end

local function BurrowThread()
	--[[ Ideally this would use events instead of polling,
	     but gunships don't receive Skidding events so hurling
	     it via gravguns would let it keep cloaked.

	     Note that the animation is still tied to events because
	     they produce better looks (transitions happen in flight). ]]
	local attempts = 0
	while true do
		local x,y,z, speed = Spring.GetUnitVelocity(unitID)
		burrowed = false
		if speed < 3.5 then
			local ux, uy, uz = Spring.GetUnitPosition(unitID)
			local height = uy - math.max(0, Spring.GetGroundHeight(ux, uz))
			if height < 12 then
				burrowed = true
			elseif height < 40 then
				local wantLand = select(4, Spring.GetUnitStates(unitID, false, false, true))
				if wantLand then
					local isIdle = Spring.GetUnitCommandCount(unitID) == 0
					if isIdle then
						Spring.AddUnitImpulse(unitID, 0, -2, 0)
					end
				end
			end
		end
		if burrowed then -- and (select(4, Spring.GetUnitVelocity(unitID)) or 0.1) < 0.1 then
			GG.SetWantedCloaked(unitID, 1)
		else
			GG.SetWantedCloaked(unitID, 0)
		end
		if newlyCreated then
			if burrowed then
				StartThread(Burrow)
			else
				StartThread(UnBurrow)
			end
			newlyCreated = nil
		end

		Sleep(200)
	end
end

function script.Create()
	Turn(l_fan_mount, z_axis, math.rad(-12))
	Turn(r_fan_mount, z_axis, math.rad(12))
	GG.Attributes.SetRangeUpdater(unitID, true) -- Do not allow range changes.
	StartThread(GG.Script.SmokeUnit, unitID, smokePiece)
	Hide(exhaust)
	while Spring.GetUnitIsStunned(unitID) do
		Sleep(100)
	end
	StartThread(BurrowThread)
end

function script.StartMoving()
	StartThread(UnBurrow)
end

function script.Deactivate()
	if Spring.MoveCtrl.GetTag(unitID) ~= nil then
		return -- Do not burrow on pad
	end
	StartThread(Burrow)
end

function script.StopMoving()
	StartThread(Burrow)
end

function Pad_StartMoving()
	script.StartMoving()
end

function Pad_StopMoving()
	Hide(exhaust)
	StopSpin(r_fan, y_axis, math.rad(40))
	StopSpin(l_fan, y_axis, math.rad(40))
end

function script.QueryWeapon(num)
	return missile
end

local function HaxyHaxThread()
	-- The engine seems to force gunships upwards when their velocity predicts that they are going
	-- to hit a cliff. Unfortunately the engine doesn't seem to care about where the move goal is,
	-- so gunships told to move to the base of a cliff get forced up before coming back down. This
	-- affects Locust, giving it a delay of 1-2s as it flies out of weapon range and then back
	-- down. But it is worse for Blastwing as it makes anything with a cliff to its back
	-- effectively invulnerable, as there is no command that can be given to stop Blastwing flying
	-- up and overshooting in the cliff.
	-- Hence the haxy hax thread. Blastwings that are detected doing this are forced back down with
	-- impulse. It most likely breaks some edge case.
	Signal(SIG_HAXY_HAX)
	SetSignalMask(SIG_HAXY_HAX)
	for i = 1, 15 do
		local vx, vy, vz, tSpeed = Spring.GetUnitVelocity(unitID, true)
		if vy > 0.2 then
			Spring.AddUnitImpulse(unitID, 0, -0.5, 0)
		end
		Sleep(33)
	end
end

function script.AimFromWeapon(num)
	local _,_,_,speed = Spring.GetUnitVelocity(unitID)
	if speed then
		local range = (math.max(10, math.min(200, speed * Game.gameSpeed - 30)) / 200)*160
		Spring.SetUnitWeaponState(unitID, WEAPON_NUM, "range", range)
		Spring.SetUnitMaxRange(unitID, range)
	end
	
	-- Gunship move goals towards their target update infrequently (about 1Hz?),
	-- enough for Blastwing to aim sideways and miss consistently.
	local tx, ty, tz, targetID, distance = GetWeaponTargetPos(WEAPON_NUM, 600)
	if tx then
		if targetID then
			local vx, vy, vz, tSpeed = Spring.GetUnitVelocity(targetID, true)
			if vx and tSpeed then
				if tSpeed > PREDICT_SPEED_CAP then
					local mult = PREDICT_SPEED_CAP / tSpeed
					vx, vy, vz = vx*mult, vy*mult, vz*mult
				end
				tx, ty, tz = tx + vx*PREDICT_FRAMES, ty + vy*PREDICT_FRAMES, tz + vz*PREDICT_FRAMES
			end
		end
		local ux, uy, uz = Spring.GetUnitPosition(unitID)
		if ty < uy + 5 then
			if not distance then
				local dx, dy, dz = tx - ux, ty - uy, tz - uz
				distance = math.sqrt(dx*dx + dy*dy + dz*dz)
			end
			if distance < 500 then
				StartThread(HaxyHaxThread)
			end
		end
		Spring.SetUnitMoveGoal(unitID, tx, ty, tz)
	end
	return missile
end

function script.AimWeapon(num, heading, pitch)
	return true
end

function script.BlockShot(num, targetID)
	Detonate()
	--Spring.Utilities.UnitEcho(unitID, "D")
	return true
end

function script.Killed(recentDamage, maxHealth)
	ThrowBomb()
	Explode(base, SFX.FALL + SFX.EXPLODE + SFX.FIRE + SFX.SMOKE)
	Explode(l_wing, SFX.FALL + SFX.EXPLODE)
	Explode(r_wing, SFX.FALL + SFX.EXPLODE)
	
	--Explode(l_fan, SFX.EXPLODE)
	--Explode(r_fan, SFX.EXPLODE)
	
	local severity = recentDamage / maxHealth
	if (severity <= 0.5) or ((Spring.GetUnitMoveTypeData(unitID).aircraftState or "") == "crashing") then
		return 1 -- corpsetype
	else
		return 2 -- corpsetype
	end
end
