function widget:GetInfo()
	return {
		name         = "Shieldball healthbars UI",
		desc         = "Give a healthbar to shieldballs. Version 1.0",
		author       = "dyth68",
		date         = "2024",
		license      = "PD", -- should be compatible with Spring
		layer        = 1001, -- draw beneath Chili (1000)
		enabled      = true
	}
end

local UPDATE_FRAME = 7

local spGetUnitPosition = Spring.GetUnitPosition
local spGetUnitViewPosition = Spring.GetUnitViewPosition
local spWorldToScreenCoords = Spring.WorldToScreenCoords
local spGetUnitShieldState = Spring.GetUnitShieldState
local spGetUnitsInCylinder = Spring.GetUnitsInCylinder
local spGetUnitDefID = Spring.GetUnitDefID
local spGetUnitHealth = Spring.GetUnitHealth
local spGetUnitRulesParam = Spring.GetUnitRulesParam

local shieldUnitDefs = {}
for unitDefID = 1, #UnitDefs do
	if UnitDefs[unitDefID].shieldWeaponDef then
		shieldUnitDefs[unitDefID] = true
	end
end

local shieldBalls = {}
local font = gl.LoadFont("FreeSansBold.otf", 32, 0, 0)

-- Project the units, not the top of the shield dome. The latter can be
-- outside the viewport even when the entire formation is visible.
local function getAnchor(members, vsx, vsy)
	local left, right, top = vsx, 0, 0
	for i = 1, #members do
		local x, y, z = spGetUnitViewPosition(members[i])
		if x then
			local sx, sy, depth = spWorldToScreenCoords(x, y + 32, z)
			if depth > 0 and depth < 1 and sx > 0 and sx < vsx and sy > 0 and sy < vsy then
				left = math.min(left, sx)
				right = math.max(right, sx)
				top = math.max(top, sy)
			end
		end
	end
	if top > 0 then
		return math.floor((left + right) / 2), math.ceil(top)
	end
end

local function drawBar(ball, x, y, halfWidth, scale, allied)
	local left, right = x - halfWidth, x + halfWidth
	gl.Color(0.025, 0.035, 0.065, 0.89)
	gl.Rect(left, y, right, y + 30 * scale)
	local inset = 2 * scale
	left, right = left + inset, right - inset
	gl.Color(0.28, 0.30, 0.37, 1)
	gl.Rect(left, y + inset, right, y + 7 * scale)
	if allied then
		gl.Color(0.36, 0.81, 1, 1)
	else
		gl.Color(1, 0.42, 0.38, 1)
	end
	gl.Rect(left, y + inset, left + (right - left) * ball.fraction, y + 7 * scale)
	gl.Color(1, 1, 1, 1)
	font:Print(ball.text, x, y + 18 * scale, 15 * scale, "cv")
end

function widget:DrawScreen()
	if Spring.IsGUIHidden() then
		return
	end
	local vsx, vsy = gl.GetViewSizes()
	local scale = math.max(0.9, vsy / 1080)
	local placed = {}
	local myAllyTeam = Spring.GetLocalAllyTeamID()
	for allyTeamID, balls in pairs(shieldBalls) do
		for i = 1, #balls do
			local ball = balls[i]
			local x, top = getAnchor(ball.members, vsx, vsy)
			if x then
				local halfWidth = math.ceil(ball.halfWidth * scale)
				x = math.max(halfWidth, math.min(x, vsx - halfWidth))
				local y = math.ceil(top + 24 * scale)
				-- Avoid covering another group's label when zoomed out.
				local gap = math.ceil(32 * scale)
				local j = 1
				while j <= #placed do
					local other = placed[j]
					if math.abs(x - other.x) < halfWidth + other.width and math.abs(y - other.y) < gap then
						y = other.y + gap
						j = 1
					else
						j = j + 1
					end
				end
				if y + 30 * scale < vsy then
					drawBar(ball, x, y, halfWidth, scale, allyTeamID == myAllyTeam)
					placed[#placed + 1] = {x = x, y = y, width = halfWidth}
				end
			end
		end
	end
end

---------------------------------

local function shieldsAreTouching(a, b)
	local dx, dy, dz = a.x - b.x, a.y - b.y, a.z - b.z
	local radius = a.shieldRadius + b.shieldRadius
	return dx*dx + dy*dy + dz*dz < radius*radius
end

local shieldBallsIdsByTeam = {}
local allShieldUnitsByTeam = {}
local allShieldUnitIDsByTeam = {}

-- A group is a connected set of at least two overlapping shields.
-- Visit each member once, without sorting neighbors by distance.
local function findGroups(units, largestRadius)
	local remaining, groups = {}, {}
	for id in pairs(units) do
		remaining[id] = true
	end
	local first = next(remaining)
	while first do
		local members = {first}
		remaining[first] = nil
		local index = 1
		while index <= #members and next(remaining) do
			local shield = units[members[index]]
			-- Include larger neighbors even when starting from a small shield.
			local nearby = spGetUnitsInCylinder(shield.x, shield.z, shield.shieldRadius + largestRadius)
			for i = 1, #nearby do
				local id = nearby[i]
				if remaining[id] and shieldsAreTouching(shield, units[id]) then
					remaining[id] = nil
					members[#members + 1] = id
				end
			end
			index = index + 1
		end
		if #members > 1 then
			groups[#groups + 1] = members
		end
		first = next(remaining)
	end
	return groups
end

local function updateClustering()
	for _, allyTeamID in pairs(Spring.GetAllyTeamList()) do
		local units, largestRadius = {}, 0
		for _, teamID in pairs(Spring.GetTeamList(allyTeamID)) do
			for unitID in pairs(allShieldUnitIDsByTeam[teamID]) do
				local unitDefID = spGetUnitDefID(unitID)
				if unitDefID and shieldUnitDefs[unitDefID] then
					local _, _, _, _, buildProgress = spGetUnitHealth(unitID)
					if buildProgress == 1 then
						local x, y, z = spGetUnitPosition(unitID)
						if x then
							local wd = WeaponDefs[UnitDefs[unitDefID].shieldWeaponDef]
							largestRadius = math.max(largestRadius, wd.shieldRadius)
							units[unitID] = {
								teamID = teamID,
								weaponDef = wd,
								shieldRadius = wd.shieldRadius,
								x = x, y = y, z = z,
							}
						end
					end
				end
			end
		end
		shieldBallsIdsByTeam[allyTeamID] = findGroups(units, largestRadius)
		allShieldUnitsByTeam[allyTeamID] = units
	end
end

---------------------------------
-- Nominal charge per second. An energy stall can reduce actual income.
local function getUnitShieldRegen(unitID, wd)
	if spGetUnitRulesParam(unitID, "att_shieldDisabled") == 1
			or spGetUnitRulesParam(unitID, "shieldChargeDisabled") == 1
			or (spGetUnitRulesParam(unitID, "shieldRegenTimer") or 0) > 0
			or Spring.GetUnitIsStunned(unitID) then
		return 0
	end

	local cp = wd.customParams
	local override = cp.shield_rate_charge and spGetUnitRulesParam(unitID, "shield_rate_override")
	local rate = override and override * 15 or tonumber(cp.shield_rate or wd.shieldPowerRegen)
	if cp.slow_immune then
		return rate
	end
	-- Shield Charge uses shield attributes, independent of weapon reload speed.
	local slow = math.min(0.5, spGetUnitRulesParam(unitID, "slowState") or 0)
	return rate * (1 - slow) * (spGetUnitRulesParam(unitID, "totalStaticShieldRegen") or 1)
end

---------------------------------

local function hardShieldListUpdate()
	for _, teamID in pairs(Spring.GetTeamList()) do
		local teamUnits = {}
		local teamUnitsSpring = Spring.GetTeamUnits(teamID)
		for _, unitID in pairs(teamUnitsSpring) do
			if shieldUnitDefs[spGetUnitDefID(unitID)] then
				teamUnits[unitID] = true
			end
		end
		allShieldUnitIDsByTeam[teamID] = teamUnits
	end
end

---------------------------------
local function updateCurrentShieldBalls()
	for allyTeamID, clusters in pairs(shieldBallsIdsByTeam) do
		local units = allShieldUnitsByTeam[allyTeamID]
		local balls = {}
		for i = 1, #clusters do
			local members = {}
			local current, total, regen, strongest = 0, 0, 0, 0
			local ids = clusters[i]
			for j = 1, #ids do
				local unitID = ids[j]
				local props = units[unitID]
				-- Removed units can still have a position until the next clustering pass.
				if allShieldUnitIDsByTeam[props.teamID][unitID] and spGetUnitPosition(unitID) then
					local wd = props.weaponDef
					local capacity = wd.shieldPower * (spGetUnitRulesParam(unitID, "totalShieldMaxMult") or 1)
					total = total + capacity
					members[#members + 1] = unitID
					local enabled, power = spGetUnitShieldState(unitID)
					-- Recoil returns numeric 0 for a disabled shield.
					if enabled and enabled ~= 0 and power then
						current = current + power
						strongest = math.max(strongest, power)
						if power < capacity then
							regen = regen + getUnitShieldRegen(unitID, wd)
						end
					end
				end
			end
			if #members > 1 and total > 0 then
				local rate = regen == 0 and "" or string.format("    %.0f/s", regen)
				local text = string.format("%d / %.0f%s    max %d", math.floor(current), total, rate, math.floor(strongest))
				balls[#balls + 1] = {
					members = members,
					text = text,
					halfWidth = math.max(126, font:GetTextWidth(text) * 7.5 + 9),
					fraction = math.max(0, math.min(1, current / total)),
				}
			end
		end
		shieldBalls[allyTeamID] = balls
	end
end

---------------------------------
-- Keeping track of shield units

function widget:UnitCreated(unitID, unitDefID, teamID)
	if unitDefID and shieldUnitDefs[unitDefID] then
		allShieldUnitIDsByTeam[teamID][unitID] = true
	end
end

function widget:UnitDestroyed(unitID, unitDefID, teamID)
	if unitDefID and shieldUnitDefs[unitDefID] then
		allShieldUnitIDsByTeam[teamID][unitID] = nil
	end
end

function widget:UnitGiven(unitID, unitDefID, newTeamID, oldTeamID)
	widget:UnitDestroyed(unitID, unitDefID, oldTeamID)
	widget:UnitCreated(unitID, unitDefID, newTeamID)
end

function widget:UnitTaken(unitID, unitDefID, oldTeamID, newTeamID)
	widget:UnitDestroyed(unitID, unitDefID, oldTeamID)
	widget:UnitCreated(unitID, unitDefID, newTeamID)
end

function widget:UnitEnteredLos(unitID, unitTeam)
	-- Players only get the first two arguments. Full-view spectators
	-- already see every unit and get LOS events for other ally teams.
	if not select(2, Spring.GetSpectatingState()) then
		widget:UnitCreated(unitID, spGetUnitDefID(unitID), unitTeam)
	end
end

function widget:UnitLeftLos(unitID, unitTeam)
	if not select(2, Spring.GetSpectatingState()) then
		allShieldUnitIDsByTeam[unitTeam][unitID] = nil
	end
end

---------------------------------

function widget:GameFrame(n)
	if (n%UPDATE_FRAME==1) then
		updateClustering()
	end
	updateCurrentShieldBalls()
end

local function refreshShields()
	hardShieldListUpdate()
	updateClustering()
	updateCurrentShieldBalls()
end

function widget:Initialize()
	refreshShields()
end

function widget:PlayerChanged(playerID)
	if playerID == Spring.GetMyPlayerID() then
		refreshShields()
	end
end

function widget:Shutdown()
	gl.DeleteFont(font)
end
