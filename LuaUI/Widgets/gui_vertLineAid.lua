
function widget:GetInfo()
	return {
		name    = "Vertical Line on Radar Dots v2",
		desc    = "Helps you identify enemy air units by adding vertical line on radar dots",
		author  = "msafwan, GoogleFrog",
		date    = "Nov 11, 2012",
		license = "GNU GPL, v2 or later",
		layer   = 20,
		enabled = true,
	}
end

local IterableMap = VFS.Include("LuaRules/Gadgets/Include/IterableMap.lua")

local enemyDots = IterableMap.New()
local enemyDraw = IterableMap.New()
local allyDots = IterableMap.New()
local allyDraw = IterableMap.New()
local myAllyTeamID

local UNDERWATER_THRESHOLD = -20
local VERT_LINE_THRESHOLD = 30
local HIGH_THRESHOLD = 750
local HIGH_UPPER = 700
local HIGH_LOWER = 350
local UPDATE_RATE = 18
local LINE_WIDTH = 1.4

local WARN_TEXTURE  = "icons/kbotexclaim.dds"

local spectating, fullview = Spring.GetSpectatingState()

----------------------------------------------------------------------------
----------------------------------------------------------------------------
-- Unit Handling

local ally_air, ally_water, ally_high, enemy_air, enemy_water, enemy_high
local enemy_air_radar_only, enemy_water_radar_only

local spValidUnitID         = Spring.ValidUnitID
local spGetUnitViewPosition = Spring.GetUnitViewPosition
local spGetGroundHeight     = Spring.GetGroundHeight
local spGetUnitLosState     = Spring.GetUnitLosState
local spGetUnitNoDraw       = Spring.GetUnitNoDraw
local spGetUnitTeam         = Spring.GetUnitTeam
local spGetTeamColor        = Spring.GetTeamColor
local spGetUnitDefID        = Spring.GetUnitDefID
local max                   = math.max
local min                   = math.min
local LOS_INLOS = 1 -- LOS state bit, see rts/Sim/Units/Unit.h

local function GetUnitIcon(unitDefID)
	if not unitDefID then
		return WARN_TEXTURE
	end
	return Spring.Utilities.GetUnitIcon(unitDefID)
end

local wantDrawCache = {}
local function WantDrawUnit(unitDefID)
	if not unitDefID then
		return true -- Fake enemy units are never detectable
	end
	if not wantDrawCache[unitDefID] then
		local ud = UnitDefs[unitDefID]
		if not ud then
			return true
		end
		wantDrawCache[unitDefID] = (ud.customParams.completely_hidden or ud.isImmobile) and 0 or 1
	end
	return (wantDrawCache[unitDefID] == 1)
end

local function GetEnemyDraw(data)
	local airDraw = (data[2] > 0 and data[2] - data[4] > VERT_LINE_THRESHOLD) and enemy_air and ((not enemy_air_radar_only) or (not data[5]))
	local waterDraw = (data[2] < UNDERWATER_THRESHOLD) and enemy_water and ((not enemy_water_radar_only) or (not data[5]))
	local highDraw = (enemy_high and data[9] and data[2] - data[4] > HIGH_LOWER)
	if data[9] and not highDraw then
		data[9] = nil
	elseif enemy_high and data[2] - data[4] > HIGH_THRESHOLD then
		highDraw = true
		data[9] = true
	end
	return airDraw, waterDraw, highDraw
end

local function GetAllyDraw(data)
	local airDraw = (ally_air and (data[2] > 0 and data[2] > data[4] + VERT_LINE_THRESHOLD))
	local waterDraw = ((data[2] < UNDERWATER_THRESHOLD) and ally_water)
	local highDraw = (ally_high and data[9] and data[2] - data[4] > HIGH_LOWER)
	if data[9] and not highDraw then
		data[9] = nil
	elseif ally_high and data[2] - data[4] > HIGH_THRESHOLD then
		highDraw = true
		data[9] = true
	end
	return airDraw, waterDraw, highDraw
end

local function UpdateUnit(unitID, data, index, isEnemy)
	if not spValidUnitID(unitID) then
		return true
	end
	local x, y, z = spGetUnitViewPosition(unitID, true)
	data[1] = x
	if not x then
		return true
	end
	data[2] = y
	data[3] = z
	data[4] = max(spGetGroundHeight(x,z), 0)
	if isEnemy then
		-- The raw (number) form of GetUnitLosState does not create a table. The table form has
		-- los = true exactly when the INLOS bit is set (kept by the engine's raw mask) and no los
		-- field otherwise, so data[5] stays true, nil or false (no radar-only option) as before.
		local losState = (enemy_air_radar_only or enemy_water_radar_only) and spGetUnitLosState(unitID, nil, true)
		if losState then
			losState = (losState % 2 == LOS_INLOS) or nil
		end
		data[5] = losState
		if not IterableMap.Get(enemyDraw, unitID) then
			local airDraw, waterDraw, highDraw = GetEnemyDraw(data)
			if airDraw or waterDraw or highDraw then
				local drawData = {}
				IterableMap.Add(enemyDraw, unitID, drawData)
				UpdateUnit(unitID, drawData, false, isEnemy)
			end
		end
	else
		if not IterableMap.Get(allyDraw, unitID) then
			local airDraw, waterDraw, highDraw = GetAllyDraw(data)
			if airDraw or waterDraw or highDraw then
				local drawData = {}
				IterableMap.Add(allyDraw, unitID, drawData)
				UpdateUnit(unitID, drawData, false, isEnemy)
			end
		end
	end
end

----------------------------------------------------------------------------
----------------------------------------------------------------------------
-- Settings

local function UpdateShowSettings()
	ally_air   = ((options.enable_vertical_lines_ally.value == "always") or (options.enable_vertical_lines_ally.value == "air"))
	ally_water = ((options.enable_vertical_lines_ally.value == "always") or (options.enable_vertical_lines_ally.value == "water"))
	ally_high  = options.enable_high.value == "always"

	enemy_high  = options.enable_high.value == "always" or options.enable_high.value == "enemies"
	enemy_air   = (options.enable_vertical_lines_air.value == "always") or (options.enable_vertical_lines_air.value == "radar")
	enemy_water = (options.enable_vertical_lines_water.value == "always") or (options.enable_vertical_lines_water.value == "radar")
	enemy_air_radar_only = (options.enable_vertical_lines_air.value == "radar")
	enemy_water_radar_only = (options.enable_vertical_lines_water.value == "radar")

	IterableMap.Apply(enemyDots, UpdateUnit, true)
	IterableMap.Apply(allyDots, UpdateUnit)
end

options_path = 'Settings/Interface/Height Indicator'
options_order = { 'enable_high', 'high_fly_size', 'ally_high_alpha', 'enable_vertical_lines_air', 'enable_vertical_lines_water', 'enable_vertical_lines_ally' }
options = {
	enable_high = {
		name = 'Show for high up units',
		desc = 'Draw a line for very high up enemies',
		type = 'radioButton',
		value = 'always',
		items = {
			{key ='always', name='All units'},
			{key ='enemies', name='Enemy units'},
			{key ='never',  name='Never'},
		},
		noHotkey = true,
		OnChange = UpdateShowSettings,
	},
	high_fly_size = {
		name = 'High unit icon size',
		type = 'number',
		min = 10, max = 400, step = 5,
		value = 45,
	},
	ally_high_alpha = {
		name = 'Ally high unit opacity',
		type = 'number',
		min = 0, max = 1, step = 0.05,
		value = 0.35,
	},
	enable_vertical_lines_air = {
		name = 'Show for enemy aircraft',
		desc = 'Draw a line perpendicular to the ground for enemy airborne units',
		type = 'radioButton',
		value = 'radar',
		items = {
			{key ='always', name='Always'},
			{key ='radar',  name='In radar, not in sight'},
			{key ='never',  name='Never'},
		},
		noHotkey = true,
		OnChange = UpdateShowSettings,
	},
	enable_vertical_lines_water = {
		name = 'Show for enemy underwater',
		desc = 'Draw a line perpendicular to the surface for enemy submerged units',
		type = 'radioButton',
		value = 'radar',
		items = {
			{key ='always', name='Always'},
			{key ='radar',  name='In radar, not in sight'},
			{key ='never',  name='Never'},
		},
		noHotkey = true,
		OnChange = UpdateShowSettings,
	},
	enable_vertical_lines_ally = {
		name = 'Show for allied units',
		desc = 'Draw the lines for allied units',
		type = 'radioButton',
		value = 'never',
		items = {
			{key ='always', name='Aircraft and Underwater'},
			{key ='air',    name='Aircraft'},
			{key ='water',  name='Underwater'},
			{key ='never',  name='None'},
		},
		noHotkey = true,
		OnChange = UpdateShowSettings,
	},
}
UpdateShowSettings() -- Set {ally,enemy}_{air,water, high} correctly

----------------------------------------------------------------------------
----------------------------------------------------------------------------
-- GL4 Batched Renderer (falls back to batched GL2 if GL4 is unavailable)

local GL_LINES               = GL.LINES
local GL_TRIANGLES           = GL.TRIANGLES
local GL_QUADS               = GL.QUADS
local GL_BACK                = GL.BACK
local GL_SRC_ALPHA           = GL.SRC_ALPHA
local GL_ONE_MINUS_SRC_ALPHA = GL.ONE_MINUS_SRC_ALPHA

local useGL4 = false
local lineShader = nil
local lineTemplateVBO = nil
local lineInstVBO = nil
local lineVAO = nil
local lineCapacity = 0

local quadShader = nil
local quadTemplateVBO = nil
local quadIndexVBO = nil
local quadInstVBO = nil
local quadVAO = nil
local quadCapacity = 0

local LINE_FLOATS = 8 -- vec4(x, yGround, yUnit, z), vec4(r, g, b, a)
local QUAD_FLOATS = 8 -- vec4(x, y, z, size), vec4(r, g, b, a)

local lineVsSrc = [[
#version 420
#extension GL_ARB_uniform_buffer_object : require
#extension GL_ARB_shading_language_420pack : require

layout (location = 0) in float endpointT; // 0 = ground, 1 = unit
layout (location = 1) in vec4 posY;       // x, yGround, yUnit, z
layout (location = 2) in vec4 lineColor;  // r, g, b, a

//__ENGINEUNIFORMBUFFERDEFS__

out vec4 vColor;

void main()
{
	float y = mix(posY.y, posY.z, endpointT);
	gl_Position = cameraViewProj * vec4(posY.x, y, posY.w, 1.0);
	vColor = lineColor;
}
]]

local lineFsSrc = [[
#version 420
#extension GL_ARB_shading_language_420pack : require

in vec4 vColor;
out vec4 fragColor;

void main()
{
	fragColor = vColor;
}
]]

local quadVsSrc = [[
#version 420
#extension GL_ARB_uniform_buffer_object : require
#extension GL_ARB_shading_language_420pack : require

layout (location = 0) in vec4 cornerUV;  // xy: (-1..1, -1..1), zw: uv
layout (location = 1) in vec4 posSize;   // x, y, z, size
layout (location = 2) in vec4 quadColor; // r, g, b, a

//__ENGINEUNIFORMBUFFERDEFS__

out vec2 vUV;
out vec4 vColor;

void main()
{
	vec3 worldPos = vec3(
		posSize.x + cornerUV.x * posSize.w,
		posSize.y,
		posSize.z + cornerUV.y * posSize.w
	);
	gl_Position = cameraViewProj * vec4(worldPos, 1.0);
	vUV = cornerUV.zw;
	vColor = quadColor;
}
]]

local quadFsSrc = [[
#version 420
#extension GL_ARB_shading_language_420pack : require

uniform sampler2D iconTex;

in vec2 vUV;
in vec4 vColor;
out vec4 fragColor;

void main()
{
	fragColor = texture(iconTex, vUV) * vColor;
}
]]

local function ShutdownGL4()
	if lineVAO then lineVAO:Delete(); lineVAO = nil end
	if lineInstVBO then lineInstVBO:Delete(); lineInstVBO = nil end
	if lineTemplateVBO then lineTemplateVBO:Delete(); lineTemplateVBO = nil end
	if lineShader then lineShader:Finalize(); lineShader = nil end
	lineCapacity = 0

	if quadVAO then quadVAO:Delete(); quadVAO = nil end
	if quadInstVBO then quadInstVBO:Delete(); quadInstVBO = nil end
	if quadIndexVBO then quadIndexVBO:Delete(); quadIndexVBO = nil end
	if quadTemplateVBO then quadTemplateVBO:Delete(); quadTemplateVBO = nil end
	if quadShader then quadShader:Finalize(); quadShader = nil end
	quadCapacity = 0

	useGL4 = false
end

local function EnsureLineVBO(needed)
	if needed <= lineCapacity and lineInstVBO and lineVAO then
		return true
	end
	local newCap = max(64, lineCapacity * 2)
	while newCap < needed do
		newCap = newCap * 2
	end
	if lineVAO then lineVAO:Delete(); lineVAO = nil end
	if lineInstVBO then lineInstVBO:Delete(); lineInstVBO = nil end

	lineInstVBO = gl.GetVBO(GL.ARRAY_BUFFER, true)
	if not lineInstVBO then
		return false
	end
	lineInstVBO:Define(newCap, {
		{ id = 1, name = "posY",      size = 4 },
		{ id = 2, name = "lineColor", size = 4 },
	})
	lineVAO = gl.GetVAO()
	if not lineVAO then
		return false
	end
	lineVAO:AttachVertexBuffer(lineTemplateVBO)
	lineVAO:AttachInstanceBuffer(lineInstVBO)
	lineCapacity = newCap
	return true
end

local function EnsureQuadVBO(needed)
	if needed <= quadCapacity and quadInstVBO and quadVAO then
		return true
	end
	local newCap = max(32, quadCapacity * 2)
	while newCap < needed do
		newCap = newCap * 2
	end
	if quadVAO then quadVAO:Delete(); quadVAO = nil end
	if quadInstVBO then quadInstVBO:Delete(); quadInstVBO = nil end

	quadInstVBO = gl.GetVBO(GL.ARRAY_BUFFER, true)
	if not quadInstVBO then
		return false
	end
	quadInstVBO:Define(newCap, {
		{ id = 1, name = "posSize",   size = 4 },
		{ id = 2, name = "quadColor", size = 4 },
	})
	quadVAO = gl.GetVAO()
	if not quadVAO then
		return false
	end
	quadVAO:AttachVertexBuffer(quadTemplateVBO)
	quadVAO:AttachInstanceBuffer(quadInstVBO)
	quadVAO:AttachIndexBuffer(quadIndexVBO)
	quadCapacity = newCap
	return true
end

local function InitGL4()
	if not (Platform and Platform.glHaveGL4 and gl.CreateShader and gl.GetVBO and gl.GetVAO) then
		return false
	end
	local LuaShader = VFS.Include("LuaUI/Widgets/Include/LuaShader.lua")
	if not LuaShader then
		return false
	end

	local eubDefs = LuaShader.GetEngineUniformBufferDefs()

	lineShader = LuaShader({
		vertex = lineVsSrc:gsub("//__ENGINEUNIFORMBUFFERDEFS__", eubDefs),
		fragment = lineFsSrc,
	}, "VertLineAidLineShader GL4")
	if not lineShader or not lineShader:Initialize() then
		ShutdownGL4()
		return false
	end

	quadShader = LuaShader({
		vertex = quadVsSrc:gsub("//__ENGINEUNIFORMBUFFERDEFS__", eubDefs),
		fragment = quadFsSrc,
		uniformInt = { iconTex = 0 },
	}, "VertLineAidQuadShader GL4")
	if not quadShader or not quadShader:Initialize() then
		ShutdownGL4()
		return false
	end

	lineTemplateVBO = gl.GetVBO(GL.ARRAY_BUFFER, false)
	if not lineTemplateVBO then
		ShutdownGL4()
		return false
	end
	lineTemplateVBO:Define(2, { { id = 0, name = "endpointT", size = 1 } })
	lineTemplateVBO:Upload({ 0.0, 1.0 })

	quadTemplateVBO = gl.GetVBO(GL.ARRAY_BUFFER, false)
	quadIndexVBO = gl.GetVBO(GL.ELEMENT_ARRAY_BUFFER, false)
	if not quadTemplateVBO or not quadIndexVBO then
		ShutdownGL4()
		return false
	end
	quadTemplateVBO:Define(4, { { id = 0, name = "cornerUV", size = 4 } })
	quadTemplateVBO:Upload({
		-1.0, -1.0, 0.0, 0.0,
		-1.0,  1.0, 0.0, 1.0,
		 1.0,  1.0, 1.0, 1.0,
		 1.0, -1.0, 1.0, 0.0,
	})
	quadIndexVBO:Define(6)
	quadIndexVBO:Upload({ 0, 1, 2, 0, 2, 3 })

	if not EnsureLineVBO(64) or not EnsureQuadVBO(32) then
		ShutdownGL4()
		return false
	end

	useGL4 = true
	return true
end

----------------------------------------------------------------------------
----------------------------------------------------------------------------
-- Callins

function widget:UnitLeftLos(unitID, unitDefID, unitTeam)
	-- Instant update when passing from LOS into radar
	if not WantDrawUnit(unitDefID) then
		return
	end
	if (Spring.GetUnitAllyTeam(unitID) ~= myAllyTeamID) then
		local data = IterableMap.Get(enemyDots, unitID) or {}
		if not UpdateUnit(unitID, data, false, true) then
			IterableMap.Add(enemyDots, unitID, data)
		end
	end
end

function widget:UnitEnteredLos(unitID, unitTeam)
	widget:UnitLeftLos(unitID, spGetUnitDefID(unitID), unitTeam)
end

function widget:UnitEnteredRadar(unitID, unitTeam)
	widget:UnitLeftLos(unitID, spGetUnitDefID(unitID), unitTeam)
end

function widget:UnitLeftRadar(unitID, unitTeam)
	if not fullview then
		IterableMap.Remove(enemyDots, unitID)
		IterableMap.Remove(enemyDraw, unitID)
	end
end

function widget:UnitDestroyed(unitID, unitTeam)
	IterableMap.Remove(enemyDots, unitID)
	IterableMap.Remove(enemyDraw, unitID)
	IterableMap.Remove(allyDots, unitID)
	IterableMap.Remove(allyDraw, unitID)
end

function widget:UnitCreated(unitID, unitDefID)
	if not WantDrawUnit(unitDefID) then
		return
	end
	local x, y, z = Spring.GetUnitPosition(unitID)
	if not x then
		return
	end
	local r, g, b = spGetTeamColor(spGetUnitTeam(unitID) or Spring.GetGaiaTeamID())
	if (Spring.GetUnitAllyTeam(unitID) == myAllyTeamID) then
		IterableMap.Add(allyDots, unitID, {x, y, z, max(spGetGroundHeight(x,z), 0), true, r, g, b}) -- x, y, z, ground, inlos, r, g, b
	else
		local losState = spGetUnitLosState(unitID, myAllyTeamID)
		IterableMap.Add(enemyDots, unitID, {x, y, z, max(spGetGroundHeight(x,z), 0), losState and losState.los, r, g, b}) -- x, y, z, ground, inlos, r, g, b
	end
end

local function DoFullUnitReload()
	local myAllyTeam = Spring.GetMyAllyTeamID()
	local units = Spring.GetAllUnits()
	enemyDots = IterableMap.New()
	allyDots = IterableMap.New()
	enemyDraw = IterableMap.New()
	allyDraw = IterableMap.New()
	for i = 1, #units do
		local unitID = units[i]
		local unitAllyTeam = Spring.GetUnitAllyTeam(unitID)
		if unitAllyTeam == myAllyTeam then
			widget:UnitCreated(unitID, spGetUnitDefID(unitID))
		else
			widget:UnitEnteredRadar(unitID)
		end
	end
	IterableMap.Apply(allyDots, UpdateUnit)
end

local function UpdateSpec()
	spectating, fullview = Spring.GetSpectatingState()
	myAllyTeamID = Spring.GetMyAllyTeamID()
end

function widget:PlayerChanged(playerID)
	local oldFullview, oldAllyTeamID = fullview, myAllyTeamID
	UpdateSpec()
	if fullview ~= oldFullview or myAllyTeamID ~= oldAllyTeamID then
		DoFullUnitReload()
	end
end

function widget:Initialize()
	UpdateSpec()
	DoFullUnitReload()
	InitGL4()
end

function widget:Shutdown()
	ShutdownGL4()
end

function widget:GameFrame(n)
	IterableMap.ApplyFraction(enemyDots, UPDATE_RATE, n%UPDATE_RATE, UpdateUnit, true)
	IterableMap.ApplyFraction(allyDots, UPDATE_RATE, n%UPDATE_RATE, UpdateUnit)
end

----------------------------------------------------------------------------
----------------------------------------------------------------------------
-- Drawing

local lineBuf = {}
local lineCount = 0

local warningDraw = false
local warningCount = 0
local warningByTex = {}
local quadBuf = {}

local function CollectUnit(unitID, data, index, isEnemy)
	if not (data and data[1]) then
		return true
	end
	if spGetUnitNoDraw(unitID) then
		return true
	end
	UpdateUnit(unitID, data, index, isEnemy, true)
	local airDraw, waterDraw, highDraw
	if isEnemy then
		airDraw, waterDraw, highDraw = GetEnemyDraw(data)
	else
		airDraw, waterDraw, highDraw = GetAllyDraw(data)
	end
	if not (airDraw or waterDraw or highDraw) then
		return true
	end
	local alpha = 1
	local teamID = spGetUnitTeam(unitID)
	if not teamID then
		return true
	end
	local r, g, b = spGetTeamColor(teamID)
	if not (data[1] and r) then
		return false
	end
	if highDraw then
		local warningAlpha = max(0, min(1, (data[2] - data[4] - HIGH_LOWER) / (HIGH_UPPER - HIGH_LOWER)))
		if not warningDraw then
			warningDraw = {}
		end
		warningCount = warningCount + 1
		local entry = warningDraw[warningCount]
		if entry then
			entry[1], entry[2], entry[3], entry[4], entry[5], entry[6], entry[7], entry[8] =
				data[1], data[4], data[3], warningAlpha, spGetUnitDefID(unitID), r, g, b
		else
			warningDraw[warningCount] = {data[1], data[4], data[3], warningAlpha, spGetUnitDefID(unitID), r, g, b}
		end
		if not (airDraw or waterDraw) then
			alpha = warningAlpha
		end
	end
	local base = lineCount * LINE_FLOATS
	lineBuf[base + 1] = data[1]
	lineBuf[base + 2] = data[4]
	lineBuf[base + 3] = data[2]
	lineBuf[base + 4] = data[3]
	lineBuf[base + 5] = r
	lineBuf[base + 6] = g
	lineBuf[base + 7] = b
	lineBuf[base + 8] = alpha
	lineCount = lineCount + 1
end

local function DrawGroundquad(x, y, z, size)
	gl.TexCoord(0, 0)
	gl.Vertex(x - size, y, z - size)
	gl.TexCoord(0, 1)
	gl.Vertex(x - size, y, z + size)
	gl.TexCoord(1, 1)
	gl.Vertex(x + size, y, z + size)
	gl.TexCoord(1, 0)
	gl.Vertex(x + size, y, z - size)
end

local function DrawWarningsLegacy()
	if warningCount == 0 then
		return
	end
	local highFlySize = options.high_fly_size.value
	gl.MatrixMode(GL.TEXTURE)
	gl.Culling(GL_BACK)
	gl.DepthTest(false)
	for i = 1, warningCount do
		local data = warningDraw[i]
		gl.Texture(GetUnitIcon(data[5]))
		gl.Color(data[6] or 1, data[7] or 1, data[8] or 1, 0.65 * data[4])
		gl.PushMatrix()
		gl.BeginEnd(GL_QUADS, DrawGroundquad, data[1], data[2], data[3], highFlySize * (0.5 + 0.5 * data[4]))
		gl.PopMatrix()
	end
	gl.Texture(false)
	gl.DepthTest(false)
	gl.Culling(false)
	gl.PolygonOffset(false)
	gl.MatrixMode(GL.MODELVIEW)
end

local function DrawWarningsGL4()
	if warningCount == 0 then
		return
	end
	local highFlySize = options.high_fly_size.value
	for tex, list in pairs(warningByTex) do
		list.n = 0
	end
	for i = 1, warningCount do
		local data = warningDraw[i]
		local tex = GetUnitIcon(data[5])
		local list = warningByTex[tex]
		if not list then
			list = { n = 0 }
			warningByTex[tex] = list
		end
		local n = list.n + 1
		list.n = n
		list[n] = data
	end

	gl.Culling(GL_BACK)
	gl.DepthTest(false)
	gl.Blending(GL_SRC_ALPHA, GL_ONE_MINUS_SRC_ALPHA)
	quadShader:Activate()

	for tex, list in pairs(warningByTex) do
		local count = list.n
		if count > 0 and EnsureQuadVBO(count) then
			for i = 1, count do
				local d = list[i]
				local base = (i - 1) * QUAD_FLOATS
				quadBuf[base + 1] = d[1]
				quadBuf[base + 2] = d[2]
				quadBuf[base + 3] = d[3]
				quadBuf[base + 4] = highFlySize * (0.5 + 0.5 * d[4])
				quadBuf[base + 5] = d[6] or 1
				quadBuf[base + 6] = d[7] or 1
				quadBuf[base + 7] = d[8] or 1
				quadBuf[base + 8] = 0.65 * d[4]
			end
			quadInstVBO:Upload(quadBuf, nil, 0, 1, count * QUAD_FLOATS)
			gl.Texture(0, tex)
			quadVAO:DrawElements(GL_TRIANGLES, 6, 0, count)
		end
	end

	gl.Texture(0, false)
	quadShader:Deactivate()
	gl.Culling(false)
end

local function DrawLinesLegacyBatch()
	local glColor = gl.Color
	local glVertex = gl.Vertex
	for i = 0, lineCount - 1 do
		local base = i * LINE_FLOATS
		glColor(lineBuf[base + 5], lineBuf[base + 6], lineBuf[base + 7], lineBuf[base + 8])
		glVertex(lineBuf[base + 1], lineBuf[base + 2], lineBuf[base + 4])
		glVertex(lineBuf[base + 1], lineBuf[base + 3], lineBuf[base + 4])
	end
end

function widget:DrawWorld()
	if IterableMap.IsEmpty(enemyDraw) and IterableMap.IsEmpty(allyDraw) then
		return
	end

	lineCount = 0
	warningCount = 0
	IterableMap.Apply(enemyDraw, CollectUnit, true)
	IterableMap.Apply(allyDraw, CollectUnit)

	if lineCount == 0 then
		return
	end

	if useGL4 and EnsureLineVBO(lineCount) then
		lineInstVBO:Upload(lineBuf, nil, 0, 1, lineCount * LINE_FLOATS)
		gl.DepthTest(true)
		gl.Blending(GL_SRC_ALPHA, GL_ONE_MINUS_SRC_ALPHA)
		gl.LineWidth(LINE_WIDTH)
		lineShader:Activate()
		lineVAO:DrawArrays(GL_LINES, 2, 0, lineCount)
		lineShader:Deactivate()
		gl.LineWidth(1.0)
		gl.DepthTest(false)
		DrawWarningsGL4()
	else
		gl.PushAttrib(GL.LINE_BITS)
		gl.DepthTest(true)
		gl.LineWidth(LINE_WIDTH)
		gl.BeginEnd(GL_LINES, DrawLinesLegacyBatch)
		gl.DepthTest(false)
		gl.Color(1, 1, 1, 1)
		gl.PopAttrib()
		DrawWarningsLegacy()
	end
end
