include "constants.lua"

local base = piece 'base'
local arm1 = piece 'arm1'
local arm2 = piece 'arm2'
local turret = piece 'turret'
local firepoint = piece 'firepoint'

local spGetUnitBasePosition = Spring.GetUnitBasePosition
local spGetGroundHeight = Spring.GetGroundHeight
local spGetUnitPosition = Spring.GetUnitPosition
local spPlaySoundFile = Spring.PlaySoundFile

local waterFire = false

local smokePiece = {base}

-- Signal definitions
local SIG_AIM = 2

local function Bob(rot, y_base)
	while true do
		Turn(base, x_axis, math.rad(10) * math.random() - math.rad(5) + rot   , math.rad(1) * math.random() + math.rad(1))
		Turn(base, z_axis, math.rad(10) * math.random() - math.rad(5)         , math.rad(1) * math.random() + math.rad(1))
		Move(base, y_axis, -2           * math.random() + y_base              , 0.15        * math.random())
		Sleep(2000)
		Turn(base, x_axis, math.rad(10) * math.random() - math.rad(5) + rot   , math.rad(1) * math.random() + math.rad(1))
		Turn(base, z_axis, math.rad(10) * math.random() - math.rad(5)         , math.rad(1) * math.random() + math.rad(1))
		Move(base, y_axis, -2           * math.random() + y_base              , 0.15        * math.random())
		Sleep(1000)
	end
end

function script.Create()
	local x,_,z = spGetUnitBasePosition(unitID)
	local y = spGetGroundHeight(x,z)
	if y > 0 then
		Turn(arm1, z_axis, math.rad(-70), math.rad(80))
		Turn(arm2, z_axis, math.rad(70), math.rad(80))
		Move(base, y_axis, 20, 25)
		-- Raise the hit volume and aim point too (15 in the unit def + 20).
		Spring.SetUnitRulesParam(unitID, "midpos_override", 35)
		Spring.SetUnitRulesParam(unitID, "aimpos_override", 35)
	elseif y > -19 then
		StartThread(Bob, 0, 0)
	else
		waterFire = true
		StartThread(Bob, math.rad(180), 48)
		Turn(base, x_axis, math.rad(180))
		Move(base, y_axis, 48)
		Turn(arm1, x_axis, math.rad(180))
		Turn(arm2, x_axis, math.rad(180))
		--Turn(turret, x_axis, 0)
	end
	StartThread(GG.Script.SmokeUnit, unitID, smokePiece)
end

function script.AimWeapon(num, heading, pitch)
	Signal(SIG_AIM)
	SetSignalMask(SIG_AIM)
	if waterFire then
		Turn(turret, y_axis, math.pi - heading, math.rad(120))
	else
		Turn(turret, y_axis, heading, math.rad(120))
	end
	WaitForTurn(turret, y_axis)
	return true
end

function script.FireWeapon(num)
	local px, py, pz = spGetUnitPosition(unitID)
	if waterFire then
		spPlaySoundFile("sounds/weapon/torpedo.wav", 10, px, py, pz, "battle")
	else
		spPlaySoundFile("sounds/weapon/torp_land.wav", 10, px, py, pz, "battle")
	end
end

function script.AimFromWeapon(num)
	if waterFire then
		return base
	else
		return turret
	end
end

function script.QueryWeapon(num)
	return firepoint
end

function script.Killed(recentDamage, maxHealth)
		local severity = recentDamage/maxHealth
	if severity <= .25 then
		Explode(base, SFX.NONE)
		Explode(firepoint, SFX.NONE)
		Explode(arm1, SFX.NONE)
		Explode(turret, SFX.NONE)
		return 1
	elseif severity <= .50 then
		Explode(base, SFX.NONE)
		Explode(firepoint, SFX.FALL)
		Explode(arm2, SFX.SHATTER)
		Explode(turret, SFX.FALL)
		return 1
	elseif severity <= .99 then
		Explode(base, SFX.NONE)
		Explode(firepoint, SFX.FALL + SFX.SMOKE + SFX.FIRE + SFX.EXPLODE)
		Explode(arm1, SFX.SHATTER)
		Explode(turret, SFX.FALL + SFX.SMOKE + SFX.FIRE + SFX.EXPLODE)
		return 2
	else
			Explode(base, SFX.NONE)
			Explode(firepoint, SFX.FALL + SFX.SMOKE + SFX.FIRE + SFX.EXPLODE)
			Explode(arm2, SFX.SHATTER + SFX.EXPLODE)
			Explode(turret, SFX.FALL + SFX.SMOKE + SFX.FIRE + SFX.EXPLODE)
			return 2
		end
end
