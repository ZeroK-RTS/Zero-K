-------------------------------------------------------------------------------------
-------------------------------------------------------------------------------------

function widget:GetInfo()
  return {
	name      = "Unit Icons",
	desc      = "v0.033 Shows icons above units",
	author    = "CarRepairer and GoogleFrog",
	date      = "2012-01-28",
	license   = "GNU GPL, v2 or later",
	layer     = -13, -- above gui_name_tags
	enabled   = true,  -- loaded by default?
  }
end

-------------------------------------------------------------------------------------
-------------------------------------------------------------------------------------

local echo = Spring.Echo

local spGetUnitDefID        = Spring.GetUnitDefID
local spIsUnitInView        = Spring.IsUnitInView
local spGetUnitViewPosition = Spring.GetUnitViewPosition
local spGetGameFrame        = Spring.GetGameFrame
local spValidUnitID         = Spring.ValidUnitID
local spGetUnitIsDead       = Spring.GetUnitIsDead
local spGetUnitRulesParam   = Spring.GetUnitRulesParam
local spGetSpectatingState  = Spring.GetSpectatingState
local spGetMyTeamID         = Spring.GetMyTeamID
local spGetMyAllyTeamID     = Spring.GetMyAllyTeamID
local spAreTeamsAllied      = Spring.AreTeamsAllied
local spIsUnitAllied        = Spring.IsUnitAllied
local spIsUnitInLos         = Spring.IsUnitInLos
local spGetTimer            = Spring.GetTimer
local spDiffTimers          = Spring.DiffTimers

local glDepthTest      = gl.DepthTest
local glDepthMask      = gl.DepthMask
local glAlphaTest      = gl.AlphaTest
local glTexture        = gl.Texture
local glTexRect        = gl.TexRect
local glTranslate      = gl.Translate
local glBillboard      = gl.Billboard
local glDrawFuncAtUnit = gl.DrawFuncAtUnit
local glPushMatrix     = gl.PushMatrix
local glPopMatrix      = gl.PopMatrix
local glBlending       = gl.Blending
local glCulling        = gl.Culling

local GL_GREATER             = GL.GREATER
local GL_TRIANGLES           = GL.TRIANGLES
local GL_SRC_ALPHA           = GL.SRC_ALPHA
local GL_ONE_MINUS_SRC_ALPHA = GL.ONE_MINUS_SRC_ALPHA

local min   = math.min
local max   = math.max
local floor = math.floor
local abs   = math.abs

local iconsize = 5
local forRadarIcons = true

----------------------------------------------------------------------------------------
----------------------------------------------------------------------------------------

local ReOrderIconsOnUnits
local CleanupUnitIcons

local _, fullView = spGetSpectatingState()
local myTeamID = spGetMyTeamID()
local myAllyTeamID = spGetMyAllyTeamID()

options_path = 'Settings/Interface/Hovering Icons'
options = {
	iconsize = {
		name = 'Hovering Icon Size',
		type = 'number',
		value = 30, min=10, max = 40,
		OnChange = function(self)
			iconsize = self.value
			if ReOrderIconsOnUnits then
				ReOrderIconsOnUnits()
			end
		end
	},
	forRadarIcons = {
		name = 'Draw on Icons',
		desc = 'Draws state icons when zoomed out.',
		type = 'bool',
		value = true,
		noHotkey = true,
		OnChange = function(self)
			forRadarIcons = self.value
		end
	},
}
options.iconsize.OnChange(options.iconsize)

----------------------------------------------------------------------------------------
----------------------------------------------------------------------------------------

local unitHeights  = {}
local iconOrders = {}
local iconOrders_order = {}

local iconoffset = 26

local iconUnitTexture = {}
local textureData = {}
local textureColors = {}

local hideIcons = {}
local pulseIcons = {}

local startTimer = spGetTimer()

WG.icons = {}

-------------------------------------------------------------------------------------
-- GL4 Instanced Billboard Backend (falls back to legacy GL2 if GL4 is unavailable)
-------------------------------------------------------------------------------------

local useGL4 = false
local iconShader = nil
local sharedQuadVBO = nil
local sharedQuadIBO = nil
local textureVBOs = {} -- [texture] = instanceVBOTable
local anyDirtyVBO = false

local iconVsSrc = [[
#version 420
#extension GL_ARB_uniform_buffer_object : require
#extension GL_ARB_shader_storage_buffer_object : require
#extension GL_ARB_shading_language_420pack : require

layout (location = 0) in vec4 cornerUV;  // xy: corner (-0.5..0.5, 0..1), zw: uv
layout (location = 1) in vec4 iconGeom;  // x: slotOffset, y: yshift*heightMult, z: pulseFlag, w: unused
layout (location = 2) in vec4 iconColor; // rgba tint
layout (location = 3) in uvec4 instData; // engine unit transform/uniforms indices

//__ENGINEUNIFORMBUFFERDEFS__

struct SUniformsBuffer {
	uint composite; // u8 drawFlag; u8 unused1; u16 id;
	uint unused2;
	uint unused3;
	uint unused4;
	float maxHealth;
	float health;
	float unused5;
	float unused6;
	vec4 drawPos;
	vec4 speed;
	vec4[4] userDefined;
};

layout(std140, binding = 1) readonly buffer UniformsBuffer {
	SUniformsBuffer uni[];
};

uniform float iconSize;
uniform float yBaseOffset;
uniform int drawFlagMask;

out DataVS {
	vec2 vUV;
	vec4 vColor;
};

void main()
{
	uint drawFlag = uni[instData.y].composite & 0x000000FFu;
	if ((drawFlag & uint(drawFlagMask)) == 0u) {
		gl_Position = vec4(2.0, 2.0, 2.0, 1.0);
		vUV = vec2(0.0);
		vColor = vec4(0.0);
		return;
	}

	vec3 basePos = uni[instData.y].drawPos.xyz;
	basePos.y += iconGeom.y;

	float localX = (iconGeom.x + cornerUV.x) * iconSize;
	float localY = yBaseOffset + cornerUV.y * iconSize;

	vec3 worldPos = basePos
		+ cameraViewInv[0].xyz * localX
		+ cameraViewInv[1].xyz * localY;

	gl_Position = cameraViewProj * vec4(worldPos, 1.0);
	vUV = cornerUV.zw;
	if (iconGeom.z > 0.5) {
		float iconFade = min(abs(mod(timeInfo.y * 30.0, 60.0) - 20.0) / 20.0, 1.0);
		vColor = vec4(1.0, 1.0, 1.0, iconFade);
	} else {
		vColor = iconColor;
	}
}
]]

local iconFsSrc = [[
#version 420
#extension GL_ARB_shading_language_420pack : require

uniform sampler2D iconTex;

in DataVS {
	vec2 vUV;
	vec4 vColor;
};

out vec4 fragColor;

void main()
{
	vec4 col = texture(iconTex, vUV) * vColor;
	if (col.a <= 0.001) {
		discard;
	}
	fragColor = col;
}
]]

local function MakeInstanceKey(iconName, unitID)
	return iconName .. ":" .. unitID
end

local function GetOrCreateTextureVBO(texture)
	local vbo = textureVBOs[texture]
	if vbo then
		return vbo
	end
	vbo = makeInstanceVBOTable(
		{
			{ id = 1, name = "iconGeom",  size = 4 },
			{ id = 2, name = "iconColor", size = 4 },
			{ id = 3, name = "instData",  size = 4, type = GL.UNSIGNED_INT },
		},
		64,
		"UnitIconsVBO_" .. texture,
		3
	)
	if not vbo then
		return nil
	end
	local vao = makeVAOandAttach(sharedQuadVBO, vbo.instanceVBO, sharedQuadIBO)
	if not vao then
		vbo:Delete()
		return nil
	end
	vbo.vertexVBO = sharedQuadVBO
	vbo.indexVBO = sharedQuadIBO
	vbo.VAO = vao
	vbo.debugZombies = false
	textureVBOs[texture] = vbo
	return vbo
end

local function RemoveGL4IconInstance(texture, iconName, unitID)
	if not useGL4 then
		return
	end
	local vbo = textureVBOs[texture]
	if not vbo then
		return
	end
	local key = MakeInstanceKey(iconName, unitID)
	if vbo.instanceIDtoIndex[key] then
		popElementInstance(vbo, key, true)
		anyDirtyVBO = true
	end
end

local function IsUnitAliveAndValid(unitID)
	return unitID ~= nil and spValidUnitID(unitID) == true and spGetUnitIsDead(unitID) ~= true
end

local function PruneInvalidUnitsInVBO(vbo)
	local indextoUnitID = vbo.indextoUnitID
	if not indextoUnitID then
		return false
	end
	local beforeUsed = vbo.usedElements
	local staleUnits
	for i = 1, beforeUsed do
		local uid = indextoUnitID[i]
		if not IsUnitAliveAndValid(uid) and uid ~= nil then
			staleUnits = staleUnits or {}
			staleUnits[uid] = true
		end
	end
	if staleUnits then
		for uid in pairs(staleUnits) do
			CleanupUnitIcons(uid)
		end
	end
	for i = vbo.usedElements, 1, -1 do
		local uid = indextoUnitID[i]
		if not IsUnitAliveAndValid(uid) then
			local key = vbo.indextoInstanceID[i]
			if key then
				popElementInstance(vbo, key, true)
				anyDirtyVBO = true
			end
		end
	end
	return vbo.usedElements < beforeUsed
end

local function UpsertGL4IconInstance(texture, iconName, unitID, slotOffset)
	if not useGL4 then
		return
	end
	local yshift = unitHeights[unitID]
	if not yshift or not IsUnitAliveAndValid(unitID) then
		RemoveGL4IconInstance(texture, iconName, unitID)
		return
	end
	local vbo = GetOrCreateTextureVBO(texture)
	if not vbo then
		return
	end
	if (vbo.usedElements + 1) >= vbo.maxElements then
		PruneInvalidUnitsInVBO(vbo)
	end
	local heightMult = spGetUnitRulesParam(unitID, "currentModelScale") or 1
	local textureColor = textureColors[unitID] and textureColors[unitID][iconName]
	local r, g, b, a = 1, 1, 1, 1
	local pulseFlag = 0
	if textureColor then
		r = textureColor[1] or 1
		g = textureColor[2] or 1
		b = textureColor[3] or 1
		a = textureColor[4] or 1
	elseif pulseIcons[iconName] then
		pulseFlag = 1
	end
	local key = MakeInstanceKey(iconName, unitID)
	pushElementInstance(
		vbo,
		{
			slotOffset, yshift * heightMult, pulseFlag, 0,
			r, g, b, a,
			0, 0, 0, 0,
		},
		key,
		true,
		true,
		unitID
	)
	anyDirtyVBO = true
end

local function RebuildAllGL4VBOs()
	if not useGL4 then
		return
	end
	for _, vbo in pairs(textureVBOs) do
		clearInstanceTable(vbo)
	end
	for texture, curTextureData in pairs(textureData) do
		for iconName, units in pairs(curTextureData) do
			if not hideIcons[iconName] then
				for unitID, xshift in pairs(units) do
					if xshift and unitHeights[unitID] and IsUnitAliveAndValid(unitID) then
						UpsertGL4IconInstance(texture, iconName, unitID, xshift / iconsize)
					end
				end
			end
		end
	end
end

local function ShutdownGL4()
	for texture, vbo in pairs(textureVBOs) do
		-- Shared quad buffers are deleted once below.
		vbo.vertexVBO = nil
		vbo.indexVBO = nil
		vbo:Delete()
		textureVBOs[texture] = nil
	end
	if sharedQuadVBO then
		sharedQuadVBO:Delete()
		sharedQuadVBO = nil
	end
	if sharedQuadIBO then
		sharedQuadIBO:Delete()
		sharedQuadIBO = nil
	end
	if iconShader then
		iconShader:Finalize()
		iconShader = nil
	end
	useGL4 = false
	anyDirtyVBO = false
end

local function InitGL4()
	if not (Platform and Platform.glHaveGL4 and gl.CreateShader and gl.GetVBO and gl.GetVAO) then
		return false
	end

	local luaShaderDir = "LuaUI/Widgets/Include/"
	local LuaShader = VFS.Include(luaShaderDir .. "LuaShader.lua")
	if not LuaShader or not VFS.Include(luaShaderDir .. "instancevbotable.lua") then
		return false
	end

	local engineUniformBufferDefs = LuaShader.GetEngineUniformBufferDefs()
	local vsSrc = iconVsSrc:gsub("//__ENGINEUNIFORMBUFFERDEFS__", engineUniformBufferDefs)

	iconShader = LuaShader({
		vertex = vsSrc,
		fragment = iconFsSrc,
		uniformInt = {
			iconTex = 0,
			drawFlagMask = 139,
		},
		uniformFloat = {
			iconSize = iconsize,
			yBaseOffset = -5.0,
		},
	}, "UnitIconsShader GL4")

	if not iconShader or not iconShader:Initialize() then
		iconShader = nil
		return false
	end

	sharedQuadVBO = gl.GetVBO(GL.ARRAY_BUFFER, false)
	if not sharedQuadVBO then
		ShutdownGL4()
		return false
	end
	sharedQuadVBO:Define(4, {
		{ id = 0, name = "cornerUV", size = 4 },
	})
	-- Matches gl.TexRect(xshift - iconsize*0.5, yBase, xshift + iconsize*0.5, yBase + iconsize)
	sharedQuadVBO:Upload({
		-0.5, 0.0, 0.0, 1.0,
		 0.5, 0.0, 1.0, 1.0,
		 0.5, 1.0, 1.0, 0.0,
		-0.5, 1.0, 0.0, 0.0,
	})

	sharedQuadIBO = gl.GetVBO(GL.ELEMENT_ARRAY_BUFFER, false)
	if not sharedQuadIBO then
		ShutdownGL4()
		return false
	end
	sharedQuadIBO:Define(6)
	sharedQuadIBO:Upload({ 0, 1, 2, 0, 2, 3 })

	useGL4 = true
	RebuildAllGL4VBOs()
	return true
end

-------------------------------------------------------------------------------------
-------------------------------------------------------------------------------------

local function OrderIcons()
	iconOrders_order = {}
	for iconName, _ in pairs(iconOrders) do
		iconOrders_order[#iconOrders_order+1] = iconName
	end
	table.sort(iconOrders_order, function(a,b)
		return iconOrders[ a ] < iconOrders[ b ]
	end)
end

local function OrderIconsOnUnit(unitID)
	local iconCount = 0
	for i = 1, #iconOrders_order do
		local iconName = iconOrders_order[i]
		if (not hideIcons[iconName]) and iconUnitTexture[iconName] and iconUnitTexture[iconName][unitID] then
			iconCount = iconCount + 1
		end
	end
	local slotOffset = 0.5 - iconCount * 0.5

	for i = 1, #iconOrders_order do
		local iconName = iconOrders_order[i]
		local texture = iconUnitTexture[iconName] and iconUnitTexture[iconName][unitID]
		if texture then
			if hideIcons[iconName] then
				textureData[texture][iconName][unitID] = nil
				RemoveGL4IconInstance(texture, iconName, unitID)
			else
				textureData[texture][iconName][unitID] = slotOffset * iconsize
				UpsertGL4IconInstance(texture, iconName, unitID, slotOffset)
				slotOffset = slotOffset + 1
			end
		end
	end
end

local function SetOrder(iconName, order)
	iconOrders[iconName] = order
	OrderIcons()
end

ReOrderIconsOnUnits = function()
	local units = Spring.GetAllUnits()
	for i = 1, #units do
		OrderIconsOnUnit(units[i])
	end
end

function WG.icons.SetDisplay( iconName, show )
	local hide = (not show) or nil
	local curHide = hideIcons[iconName]
	if curHide ~= hide then
		hideIcons[iconName] = hide
		if hide and iconUnitTexture[iconName] then
			for unitID, texture in pairs(iconUnitTexture[iconName]) do
				if textureData[texture] and textureData[texture][iconName] then
					textureData[texture][iconName][unitID] = nil
				end
				RemoveGL4IconInstance(texture, iconName, unitID)
			end
		end
		ReOrderIconsOnUnits()
	end
end

function WG.icons.SetOrder( iconName, order )
	SetOrder(iconName, order)
end

function WG.icons.SetPulse( iconName, pulse )
	local prev = pulseIcons[iconName]
	pulseIcons[iconName] = pulse
	if useGL4 and prev ~= pulse and iconUnitTexture[iconName] and not hideIcons[iconName] then
		for unitID, texture in pairs(iconUnitTexture[iconName]) do
			local xshift = textureData[texture] and textureData[texture][iconName] and textureData[texture][iconName][unitID]
			if xshift then
				UpsertGL4IconInstance(texture, iconName, unitID, xshift / iconsize)
			end
		end
	end
end

function WG.icons.SetUnitIcon(unitID, data)
	local iconName = data.name
	local texture = data.texture
	local color = data.color

	if not iconOrders[iconName] then
		SetOrder(iconName, math.huge)
	end

	local oldTexture = iconUnitTexture[iconName] and iconUnitTexture[iconName][unitID]
	if oldTexture then
		textureData[oldTexture][iconName][unitID] = nil
		RemoveGL4IconInstance(oldTexture, iconName, unitID)

		iconUnitTexture[iconName][unitID] = nil
		if (not hideIcons[iconName]) then
			OrderIconsOnUnit(unitID)
		end
	end
	if not texture then
		return
	end

	if not textureData[texture] then
		textureData[texture] = {}
	end
	if not textureData[texture][iconName] then
		textureData[texture][iconName] = {}
	end
	textureData[texture][iconName][unitID] = 0

	if color then
		if not textureColors[unitID] then
			textureColors[unitID] = {}
		end
		textureColors[unitID][iconName] = color
	end

	if not iconUnitTexture[iconName] then
		iconUnitTexture[iconName] = {}
	end
	iconUnitTexture[iconName][unitID] = texture

	if not unitHeights[unitID] then
		local ud = UnitDefs[spGetUnitDefID(unitID)]
		if (ud == nil) then
			unitHeights[unitID] = nil
		else
			unitHeights[unitID] = Spring.GetUnitHeight(unitID) + iconoffset + (tonumber(ud.customParams.health_bar_height) or 0)
		end
	end

	OrderIconsOnUnit(unitID)
end

-------------------------------------------------------------------------------------
-------------------------------------------------------------------------------------

CleanupUnitIcons = function(unitID)
	unitHeights[unitID] = nil
	textureColors[unitID] = nil
	for iconName, unitTextures in pairs(iconUnitTexture) do
		local tex = unitTextures[unitID]
		if tex then
			if textureData[tex] and textureData[tex][iconName] then
				textureData[tex][iconName][unitID] = nil
			end
			RemoveGL4IconInstance(tex, iconName, unitID)
			unitTextures[unitID] = nil
		end
	end
end

local function IsEnemyForLocalView(unitTeam, allyTeam)
	if fullView then
		return false
	end
	if allyTeam and allyTeam ~= myAllyTeamID then
		return false
	end
	if unitTeam and spAreTeamsAllied(unitTeam, myTeamID) then
		return false
	end
	return true
end

function widget:UnitDestroyed(unitID, unitDefID, unitTeam)
	CleanupUnitIcons(unitID)
end

function widget:RenderUnitDestroyed(unitID, unitDefID, unitTeam)
	CleanupUnitIcons(unitID)
end

function widget:UnitLeftLos(unitID, unitTeam, allyTeam)
	if IsEnemyForLocalView(unitTeam, allyTeam) then
		CleanupUnitIcons(unitID)
	end
end

function widget:UnitLeftRadar(unitID, unitTeam, allyTeam)
	if IsEnemyForLocalView(unitTeam, allyTeam) and not spIsUnitInLos(unitID, myAllyTeamID) then
		CleanupUnitIcons(unitID)
	end
end

function widget:UnitTaken(unitID, unitDefID, oldTeam, newTeam)
	if not fullView and (not newTeam or not spAreTeamsAllied(newTeam, myTeamID)) and not spIsUnitInLos(unitID, myAllyTeamID) then
		CleanupUnitIcons(unitID)
	end
end

function widget:PlayerChanged()
	local _, newFullView = spGetSpectatingState()
	fullView = newFullView
	myTeamID = spGetMyTeamID()
	myAllyTeamID = spGetMyAllyTeamID()

	local stale
	for unitID in pairs(unitHeights) do
		if not IsUnitAliveAndValid(unitID) or (not fullView and not spIsUnitAllied(unitID) and not spIsUnitInLos(unitID, myAllyTeamID)) then
			stale = stale or {}
			stale[#stale + 1] = unitID
		end
	end
	if stale then
		for i = 1, #stale do
			CleanupUnitIcons(stale[i])
		end
	end
end

-------------------------------------------------------------------------------------
-------------------------------------------------------------------------------------

local function DrawFuncAtUnitIcon2(unitID, xshift, yshift)
	local heightMult = spGetUnitRulesParam(unitID, "currentModelScale") or 1
	local x,y,z = spGetUnitViewPosition(unitID)
	glPushMatrix()
		glTranslate(x,y,z)
		glTranslate(0,yshift*heightMult,0)
		glBillboard()
		glTexRect(xshift -iconsize*0.5, -5, xshift + iconsize*0.5, iconsize-5)
	glPopMatrix()
end

local function DrawUnitFunc(unitID, xshift, yshift)
	local heightMult = spGetUnitRulesParam(unitID, "currentModelScale") or 1
	glTranslate(0,yshift*heightMult,0)
	glBillboard()
	glTexRect(xshift - iconsize*0.5, -9, xshift + iconsize*0.5, iconsize-9)
end

local function DrawWorldFuncLegacy()
	if Spring.IsGUIHidden() then
		return
	end

	if (next(unitHeights) == nil) then
		return -- avoid unnecessary GL calls
	end

	local iconFade = min(abs(((spDiffTimers(spGetTimer(), startTimer) * 30) % 60) - 20) / 20, 1)

	gl.Color(1,1,1,1)
	glDepthMask(true)
	glDepthTest(true)
	glAlphaTest(GL_GREATER, 0.001)

	for texture, curTextureData in pairs(textureData) do
		for iconName, units in pairs(curTextureData) do
			glTexture(texture)
			for unitID,xshift in pairs(units) do
				local textureColor = textureColors[unitID] and textureColors[unitID][iconName]
				if textureColor then
					gl.Color( textureColor )
				elseif pulseIcons[iconName] then
					gl.Color( 1,1,1,iconFade )
				end

				local unitInView = spIsUnitInView(unitID)
				if unitInView and xshift and unitHeights and unitHeights[unitID] then
					if forRadarIcons then
						DrawFuncAtUnitIcon2(unitID, xshift, unitHeights[unitID])
					else
						glDrawFuncAtUnit(unitID, false, DrawUnitFunc, unitID, xshift,unitHeights[unitID])
					end
				end

				if textureColor or pulseIcons[iconName] then
					gl.Color(1,1,1,1)
				end
			end
		end
	end

	glTexture(false)

	glAlphaTest(false)
	glDepthTest(false)
	glDepthMask(false)
end

local function FlushDirtyVBOs()
	if not anyDirtyVBO then
		return
	end
	local pruned
	repeat
		pruned = false
		for _, vbo in pairs(textureVBOs) do
			if vbo.dirty and vbo.usedElements > 0 then
				if PruneInvalidUnitsInVBO(vbo) then
					pruned = true
				end
			end
		end
	until not pruned

	for _, vbo in pairs(textureVBOs) do
		if vbo.dirty then
			if vbo.usedElements > 0 then
				uploadAllElements(vbo)
			else
				vbo.dirty = false
			end
		end
	end
	anyDirtyVBO = false
end

local function DrawWorldFuncGL4(isRefraction)
	if Spring.IsGUIHidden() then
		return
	end

	if (next(unitHeights) == nil) then
		return
	end

	FlushDirtyVBOs()

	local hasAny = false
	for _, vbo in pairs(textureVBOs) do
		if vbo.usedElements > 0 then
			hasAny = true
			break
		end
	end
	if not hasAny then
		return
	end

	glDepthMask(true)
	glDepthTest(true)
	glCulling(false)
	glBlending(GL_SRC_ALPHA, GL_ONE_MINUS_SRC_ALPHA)

	iconShader:Activate()
	iconShader:SetUniform("iconSize", iconsize)
	iconShader:SetUniform("yBaseOffset", forRadarIcons and -5.0 or -9.0)
	-- SO_OPAQUE_FLAG (1) | SO_ALPHAF_FLAG (2) | SO_REFRAC_FLAG (8) | SO_DRICON_FLAG (128)
	local mask
	if forRadarIcons then
		mask = 139
	else
		mask = isRefraction and 11 or 3
	end
	iconShader:SetUniformInt("drawFlagMask", mask)

	for texture, vbo in pairs(textureVBOs) do
		if vbo.usedElements > 0 and glTexture(0, texture) then
			vbo.VAO:DrawElements(GL_TRIANGLES, 6, 0, vbo.usedElements)
		end
	end

	glTexture(0, false)
	iconShader:Deactivate()

	glDepthTest(false)
	glDepthMask(false)
end

function widget:DrawWorld()
	if useGL4 then
		DrawWorldFuncGL4(false)
	else
		DrawWorldFuncLegacy()
	end
end

function widget:DrawWorldRefraction()
	if useGL4 then
		DrawWorldFuncGL4(true)
	else
		DrawWorldFuncLegacy()
	end
end

function widget:Initialize()
	local _, newFullView = spGetSpectatingState()
	fullView = newFullView
	myTeamID = spGetMyTeamID()
	myAllyTeamID = spGetMyAllyTeamID()
	InitGL4()
end

function widget:Shutdown()
	ShutdownGL4()
	for texture,_ in pairs(textureData) do
		gl.DeleteTexture(texture)
	end
end

-------------------------------------------------------------------------------------
-------------------------------------------------------------------------------------
