-------------------------------------------------
-- An API wrapper to draw simple graphical primitives at units extremely efficiently
-- License: Lua: GPL V2, GLSL: See shader files
-------------------------------------------------

local DrawPrimitiveAtUnit = {}

local shaderConfig = {
	TRANSPARENCY = 0.2, -- transparency of the stuff drawn
	HEIGHTOFFSET = 1, -- Additional height added to everything
	ANIMATION = 1, -- set to 0 if you dont want animation
	INITIALSIZE = 0.66, -- What size the stuff starts off at when spawned
	GROWTHRATE = 4, -- How fast it grows to full size
	BREATHERATE = 30.0, -- how fast it periodicly grows
	BREATHESIZE = 0.05, -- how much it periodicly grows
	TEAMCOLORIZATION = 1.0, -- not used yet
	CLIPTOLERANCE = 1.1, -- At 1.0 it wont draw at units just outside of view (may pop in), 1.1 is a good safe amount
	USETEXTURE = 1, -- 1 if you want to use textures (atlasses too!) , 0 if not
	BILLBOARD = 0, -- 1 if you want camera facing billboards, 0 is flat on ground
	POST_ANIM = " ", -- what you want to do in the animation post function (glsl snippet, see shader source)
	POST_VERTEX = "v_color = v_color;", -- noop
	POST_GEOMETRY = "gl_Position.z = (gl_Position.z) - 256.0 / (gl_Position.w);",	--"g_uv.zw = dataIn[0].v_parameters.xy;", -- noop
	POST_SHADING = "fragColor.rgba = fragColor.rgba;", -- noop
	MAXVERTICES = 64, -- Max perimeter vertices in the template fan (tris 3, quads 4, corneredrect 8, circle 64)
	USE_CIRCLES = 1, -- set to nil if you dont want circles
	USE_CORNERRECT = 1, -- set to nil if you dont want cornerrect
	USE_TRIANGLES = 1, -- set to nil if you dont want to use tris
	USE_QUADS = 1, -- set to nil if you dont want to use quads
	FULL_ROTATION = 0, -- the primitive is fully rotated in the units plane
	DISCARD = 0, -- Enable alpha threshold to discard fragments below 0.01
	ROTATE_CIRCLES = 1, -- Set to 0 if you dont want circles to be rotated
	PRE_OFFSET = "",
}

local luaShaderDir = "LuaUI/Widgets/Include/"
local LuaShader = VFS.Include(luaShaderDir .. "LuaShader.lua")
if not VFS.Include(luaShaderDir .. "instancevbotable.lua") then
	return
end

local vsSrcPath = "LuaUI/Widgets/Shaders/DrawPrimitiveAtUnit.vert.glsl"
local fsSrcPath = "LuaUI/Widgets/Shaders/DrawPrimitiveAtUnit.frag.glsl"

local shaderSourceCache = {
	vssrcpath = vsSrcPath,
	fssrcpath = fsSrcPath,
	shaderName = "DrawPrimitiveAtUnit",
	uniformInt = {},
	uniformFloat = {
		addRadius = 0.0,
		iconDistance = 20000.0,
	},
	shaderConfig = shaderConfig,
}

local function InitDrawPrimitiveAtUnitShader(customShaderConfig, DPATname)
	local cfg = customShaderConfig or shaderConfig
	shaderSourceCache.uniformInt = cfg.USETEXTURE and { DrawPrimitiveAtUnitTexture = 0 } or {}
	shaderSourceCache.shaderConfig = cfg
	shaderSourceCache.shaderName = DPATname .. "Shader GL4"
	shaderSourceCache.forceupdate = true

	local drawPrimitiveAtUnitShader = LuaShader.CheckShaderUpdates(shaderSourceCache)

	if not drawPrimitiveAtUnitShader then
		Spring.Echo("Failed to compile shader for ", DPATname)
		return nil
	end

	return drawPrimitiveAtUnitShader
end

local function InitDrawPrimitiveAtUnitVBO(DPATname, maxVertices)
	local numSlots = math.max(maxVertices or shaderConfig.MAXVERTICES or 64, 8)

	local templateVBO = gl.GetVBO(GL.ARRAY_BUFFER, false)
	if templateVBO == nil then
		Spring.Echo("Failed to create templateVBO for ", DPATname)
		return nil
	end
	templateVBO:Define(numSlots, { { id = 0, name = 'vinfo', size = 1 } })
	local vertexData = {}
	for s = 0, numSlots - 1 do
		vertexData[s + 1] = s
	end
	templateVBO:Upload(vertexData)

	local indexData = {}
	for i = 1, numSlots - 2 do -- triangle fan from slot 0
		indexData[#indexData + 1] = 0
		indexData[#indexData + 1] = i
		indexData[#indexData + 1] = i + 1
	end
	local indexVBO = gl.GetVBO(GL.ELEMENT_ARRAY_BUFFER, false)
	if indexVBO == nil then
		templateVBO:Delete()
		Spring.Echo("Failed to create indexVBO for ", DPATname)
		return nil
	end
	indexVBO:Define(#indexData)
	indexVBO:Upload(indexData)

	local drawPrimitiveAtUnitVBO = makeInstanceVBOTable(
		{
			{ id = 1, name = 'lengthwidthcorner', size = 4 },
			{ id = 2, name = 'teamID',            size = 1, type = GL.UNSIGNED_INT },
			{ id = 3, name = 'numvertices',       size = 1, type = GL.UNSIGNED_INT },
			{ id = 4, name = 'parameters',        size = 4 },
			{ id = 5, name = 'uvoffsets',         size = 4 },
			{ id = 6, name = 'instData',          size = 4, type = GL.UNSIGNED_INT },
		},
		64,          -- maxelements
		DPATname .. "VBO", -- name
		6            -- unitIDattribID (instData)
	)
	if drawPrimitiveAtUnitVBO == nil then
		templateVBO:Delete()
		indexVBO:Delete()
		Spring.Echo("Failed to create drawPrimitiveAtUnitVBO for ", DPATname)
		return nil
	end

	local drawPrimitiveAtUnitVAO = makeVAOandAttach(templateVBO, drawPrimitiveAtUnitVBO.instanceVBO, indexVBO)
	if drawPrimitiveAtUnitVAO == nil then
		templateVBO:Delete()
		indexVBO:Delete()
		drawPrimitiveAtUnitVBO:Delete()
		Spring.Echo("Failed to create drawPrimitiveAtUnitVAO for ", DPATname)
		return nil
	end

	-- Anchor template buffers on the instance table so Lua GC cannot collect them
	-- while the VAO is alive and resizeInstanceVBOTable() reattaches them when
	-- growing past maxElements.
	drawPrimitiveAtUnitVBO.vertexVBO = templateVBO
	drawPrimitiveAtUnitVBO.indexVBO = indexVBO
	drawPrimitiveAtUnitVBO.indexCount = #indexData
	drawPrimitiveAtUnitVBO.VAO = drawPrimitiveAtUnitVAO

	return drawPrimitiveAtUnitVBO
end

local function InitDrawPrimitiveAtUnit(customShaderConfig, DPATname)
	-- Convenience method for typical case
	local maxVertices = customShaderConfig and customShaderConfig.MAXVERTICES
	return InitDrawPrimitiveAtUnitVBO(DPATname, maxVertices), InitDrawPrimitiveAtUnitShader(customShaderConfig, DPATname)
end

return {
	InitDrawPrimitiveAtUnit = InitDrawPrimitiveAtUnit,
	InitDrawPrimitiveAtUnitShader = InitDrawPrimitiveAtUnitShader,
	InitDrawPrimitiveAtUnitVBO = InitDrawPrimitiveAtUnitVBO,
	shaderConfig = shaderConfig
}
