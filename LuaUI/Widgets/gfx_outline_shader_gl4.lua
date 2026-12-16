function widget:GetInfo()
	return {
		name      = "Outline Shader GL4",
		desc      = "An interesting way of doing unit outlines",
		author    = "Beherith",
		date      = "2022.03.05",
		license   = "Lua: GNU GPL, v2 or later, GLSL: See shader files",
		layer     = -10, -- Below healthbars, above selected units gl4
		enabled   = true
	}
end

local myvisibleUnits = {} -- table of unitID : unitDefID

local resurrectionHalosVBO = nil
local resurrectionHalosShader = nil
local luaShaderDir = "LuaUI/Widgets/Include/"
local internalDisabled = false

local BAR_COMPAT = Script.IsEngineMinVersion(105, 0, 500)

local unitConf = {}

for unitDefID, ud in pairs(UnitDefs) do
	local xsize, zsize = ud.xsize, ud.zsize
	local scale = math.max(xsize,zsize) * 16
	unitConf[unitDefID] = {
		drawRectX = (ud.customParams.outline_x and tonumber(ud.customParams.outline_x)) or scale,
		drawRectY = (ud.customParams.outline_y and tonumber(ud.customParams.outline_y)) or scale,
		height = (ud.customParams.outline_yoff and tonumber(ud.customParams.outline_yoff)) or (ud.height * 0.5)
	}
	if ud.customParams.outline_sea_x then
		unitConf[unitDefID].seaConfig = {
			drawRectX = (ud.customParams.outline_sea_x and tonumber(ud.customParams.outline_sea_x)) or unitConf[unitDefID].drawRectX,
			drawRectY = (ud.customParams.outline_sea_y and tonumber(ud.customParams.outline_sea_y)) or unitConf[unitDefID].drawRectY,
			height = (ud.customParams.outline_sea_yoff and tonumber(ud.customParams.outline_sea_yoff)) or unitConf[unitDefID].height
		}
	end
end

-----------------------------------------------------------------
-- Configuration Constants
-----------------------------------------------------------------

local STRENGTH_MULT_MIN = 0.1
local STRENGTH_MULT_MAX = 12
local DEFAULT_STRENGTH_MULT = 1
local STRENGTH_MAGIC_NUMBER = 2.2

local SUBTLE_MIN = 50
local SUBTLE_MAX = 3500

local shaderConfig = {
	CLIPTOLERANCE = 2, -- At 1.0 it wont draw at units just outside of view (may pop in), 1.1 is a good safe amount
	--DEBUGEDGES = 1, -- set to non-nil to debug the size of the rectangles
	USEQUATERNIONS = Engine.FeatureSupport.transformsInGL4 and "1" or "0",
}

-----------------------------------------------------------------
-- Configuration
-----------------------------------------------------------------

local overrideDrawBoxes = false

local function PrintDrawBox()
	if overrideDrawBoxes then
		Spring.Echo("=== New Draw Box ===")
		Spring.Echo("outline_x = " .. options.overrideDrawBox_x.value .. ",")
		Spring.Echo("outline_y = " .. options.overrideDrawBox_y.value .. ",")
		Spring.Echo("outline_yoff = " .. options.overrideDrawBox_yoff.value .. ",")
		Spring.SetClipboard("\n\n    outline_x = " .. options.overrideDrawBox_x.value .. [[,
    outline_y = ]] .. options.overrideDrawBox_y.value .. [[,
    outline_yoff = ]] .. options.overrideDrawBox_yoff.value .. [[,]])
	end
end

options_path = 'Settings/Graphics/Unit Visibility/Outline'
options_order = {'thickness', 'scaleWithHeight', 'functionScaleWithHeight', 'zoomScaleRange', 'scaleRate', 'zoomScaleExponent',  'disableWithUi', 'overrideDrawBox', 'overrideDrawBox_x', 'overrideDrawBox_y', 'overrideDrawBox_yoff'}
options = {
	thickness = {
		name = 'Outline Thickness',
		desc = 'How thick the outline appears around objects',
		type = 'number',
		min = 0.2, max = 5, step = 0.05,
		value = DEFAULT_STRENGTH_MULT,
	},
	scaleWithHeight = {
		name = 'Scale With Distance',
		desc = 'Reduces the screen space width of outlines when zoomed out.',
		type = 'bool',
		value = true,
		noHotkey = true,
	},
	functionScaleWithHeight = {
		name = 'Subtle Scale With Distance',
		desc = 'Reduces the screen space width of outlines when zoomed out, in a subtle way.',
		type = 'bool',
		value = true,
		noHotkey = true,
	},
	zoomScaleRange = {
		name = 'Zoom Scale Minimum',
		desc = 'Minimum outline thickness muliplier when zoomed out.',
		type = 'number',
		min = 0, max = 1, step = 0.01,
		value = 0.4,
	},
	scaleRate = {
		name = 'Outline Scale Rate',
		desc = 'How the outlines change with zoom distance.',
		type = 'number',
		min = 0.2, max = 5, step = 0.05,
		value = STRENGTH_MAGIC_NUMBER,
	},
	zoomScaleExponent = {
		name = 'Zoom Scale Exponent',
		desc = 'Controls the shape of outline width changes at different zoom levels.',
		type = 'number',
		min = 0.1, max = 2, step = 0.05,
		value = 0.7,
	},
	disableWithUi = {
		name = 'Disable with hidden UI',
		desc = 'Toggles outlines with Ctrl+F5.',
		type = 'bool',
		value = true,
		noHotkey = true,
	},
	
	-- Debug
	overrideDrawBox = {
		name = 'Override draw box',
		desc = 'Debug enabling below.',
		type = 'bool',
		value = false,
		advanced = true,
		OnChange = function (self)
			overrideDrawBoxes = self.value
			local selUnits = Spring.GetSelectedUnits()
			if selUnits and selUnits[1] and Spring.GetUnitDefID(selUnits[1]) then
				local unitDefID = Spring.GetUnitDefID(selUnits[1])
				options.overrideDrawBox_x.value = unitConf[unitDefID].drawRectX
				options.overrideDrawBox_y.value = unitConf[unitDefID].drawRectY
				options.overrideDrawBox_yoff.value = unitConf[unitDefID].height
				PrintDrawBox()
			end
			WG.unittrackerapi.initializeAllUnits()
		end,
	},
	overrideDrawBox_x = {
		name = 'Override X',
		type = 'number',
		min = 0, max = 300, step = 5,
		advanced = true,
		value = 100,
		OnChange = function (self)
			WG.unittrackerapi.initializeAllUnits()
			PrintDrawBox()
		end,
	},
	overrideDrawBox_y = {
		name = 'Override Y',
		type = 'number',
		min = 0, max = 300, step = 5,
		advanced = true,
		value = 100,
		OnChange = function (self)
			WG.unittrackerapi.initializeAllUnits()
			PrintDrawBox()
		end,
	},
	overrideDrawBox_yoff = {
		name = 'Override Y Offset',
		type = 'number',
		min = -200, max = 200, step = 5,
		advanced = true,
		value = 0,
		OnChange = function (self)
			WG.unittrackerapi.initializeAllUnits()
			PrintDrawBox()
		end,
	},
}

-----------------------------------------------------------------
-- Zoom Scale Functions
-----------------------------------------------------------------

local function GetZoomScale()
	if not (options.scaleWithHeight.value or options.functionScaleWithHeight.value) then
		return 1
	end
	local cs = Spring.GetCameraState()
	local gy = Spring.GetGroundHeight(cs.px, cs.pz)
	local cameraHeight
	if cs.name == "ta" or cs.name == "spring" then
		cameraHeight = (cs.height or cs.dist) - gy
	else
		cameraHeight = cs.py - gy
	end
	cameraHeight = math.max(1.0, cameraHeight)
	--Spring.Echo("cameraHeight", cameraHeight, options.zoomScaleRange.value)

	if options.functionScaleWithHeight.value then
		if cameraHeight < SUBTLE_MIN then
			return 1
		end
		if cameraHeight > SUBTLE_MAX then
			return options.zoomScaleRange.value
		end
		
		local zoomScale = (math.cos(math.pi*((cameraHeight - SUBTLE_MIN)/(SUBTLE_MAX - SUBTLE_MIN))^options.zoomScaleExponent.value) + 1)/2
		--Spring.Echo("zoomScale", zoomScale)
		return zoomScale*(1 - options.zoomScaleRange.value) + options.zoomScaleRange.value
	end

	local scaleFactor = 250.0 / cameraHeight
	scaleFactor = math.min(math.max(options.zoomScaleRange.value, scaleFactor), 1.0)
	--Spring.Echo("cameraHeight", cameraHeight, "scaleFactor", scaleFactor)
	return scaleFactor
end

local function GetThicknessWithZoomScale()
	local strengthMult = options.thickness.value * GetZoomScale() * options.scaleRate.value
	strengthMult = math.max(STRENGTH_MULT_MIN, math.min(STRENGTH_MULT_MAX, strengthMult))
	--Spring.Echo(strengthMult)
	return strengthMult
end

-----------------------------------------------------------------
-- GL4 Backend Stuff
-----------------------------------------------------------------
local DrawPrimitiveAtUnitVBO = nil
local DrawPrimitiveAtUnitShader = nil

local luaShaderDir = "LuaUI/Widgets/Include/"
local LuaShader = VFS.Include(luaShaderDir.."LuaShader.lua")
VFS.Include(luaShaderDir.."instancevbotable.lua")

local vsSrc = [[
#version 420
#extension GL_ARB_uniform_buffer_object : require
#extension GL_ARB_shader_storage_buffer_object : require
#extension GL_ARB_shading_language_420pack: require

#line 5000

layout (location = 0) in vec4 cornerUV;       // xy: quad corner offset (-0.5..0.5), zw: uv (0..1)
layout (location = 1) in vec4 rectSizeHeight; // x: drawRectX, y: drawRectY, z: height offset, w: unused
layout (location = 2) in uvec4 instData;

//__ENGINEUNIFORMBUFFERDEFS__
//__DEFINES__
//__QUATERNIONDEFS__

struct SUniformsBuffer {
    uint composite; //     u8 drawFlag; u8 unused1; u16 id;
    
    uint unused2;
    uint unused3;
    uint unused4;

    float maxHealth;
    float health;
    float unused5;
    float unused6;
    
    vec4 speed;    
    vec4[5] userDefined; //can't use float[20] because float in arrays occupies 4 * float space
};

layout(std140, binding=1) readonly buffer UniformsBuffer {
    SUniformsBuffer uni[];
}; 

#line 10000

uniform float iconDistance;
uniform float expandY;

out DataVS {
	vec2 v_uv;
};

#if USEQUATERNIONS == 0
	layout(std140, binding=0) readonly buffer MatrixBuffer {
		mat4 UnitPieces[];
	};
#endif


bool vertexClipped(vec4 clipspace, float tolerance) {
  return any(lessThan(clipspace.xyz, -clipspace.www * tolerance)) ||
         any(greaterThan(clipspace.xyz, clipspace.www * tolerance));
}

void main()
{
	#if USEQUATERNIONS == 0
		vec3 centerpos = UnitPieces[instData.x][3].xyz;
	#else
		vec3 centerpos = GetModelWorldTransform(instData.x).trSc.xyz;
	#endif

	vec4 clipCenter = cameraViewProj * vec4(centerpos, 1.0);
	float cameraDistance = length(cameraViewInv[3].xyz - centerpos);

	bool culled =
		vertexClipped(clipCenter, CLIPTOLERANCE) ||
		cameraDistance > iconDistance ||
		dot(centerpos, centerpos) < 1.0 || // center at (0,0,0) means matrix is not yet populated
		((uni[instData.y].composite & 0x00000003u) < 1u); // drawFlag == 1 when unit is drawn as full model

	if (culled) {
		gl_Position = vec4(2.0, 2.0, 2.0, 1.0);
		v_uv = vec2(0.0);
		return;
	}

	centerpos.y += rectSizeHeight.z;

	vec3 worldOffset =
		cameraViewInv[0].xyz * (cornerUV.x * rectSizeHeight.x) +
		cameraViewInv[1].xyz * (cornerUV.y * rectSizeHeight.y);

	gl_Position = cameraViewProj * vec4(centerpos + worldOffset, 1.0);
	if (expandY > 0.0) {
		gl_Position.y += sign(cornerUV.y) * (expandY * 2.0 / viewGeometry.y) * gl_Position.w;
		gl_Position.z = 0.5 * gl_Position.w;
	} else {
		gl_Position.z = gl_Position.z - 256.0 / gl_Position.w;
	}
	v_uv = cornerUV.zw;
}
]]

local fsSrc =
[[
#version 420
#extension GL_ARB_uniform_buffer_object : require
#extension GL_ARB_shading_language_420pack: require
//__ENGINEUNIFORMBUFFERDEFS__
//__DEFINES__

#line 30000
uniform float outlineWidth;
in DataVS {
	vec2 v_uv;
};

uniform sampler2D mapDepths;
uniform sampler2D modelDepths;
uniform sampler2D modelMisc;
uniform sampler2D horizDistTex;

// 0 = stencil mark, 1 = single-pass 2D circle (small radius),
// 2 = horizontal 1D nearest-unit pass (into R8 FBO),
// 3 = vertical 1D exact Euclidean distance pass (reads horizDistTex)
uniform int passMode = 0;
out vec4 fragColor;

bool isVisibleUnit(vec2 uv) {
	if (textureLod(modelMisc, uv, 0.0).g > 0.5) {
		return textureLod(mapDepths, uv, 0.0).x > textureLod(modelDepths, uv, 0.0).x;
	}
	return false;
}

void main(void)
{
	if (passMode == 0) {
		fragColor = vec4(1.0);
		return;
	}

	int resolution = int(ceil(outlineWidth)) + 3;
	float sqrtdist = outlineWidth * 1.4241;
	int searchRadius = min(int(ceil(sqrtdist)), resolution);

	vec2 screenUV = gl_FragCoord.xy / viewGeometry.xy;
	vec2 viewGeometryInv = 1.0 / viewGeometry.xy;

	if (passMode == 2) {
		// Exact 1D horizontal nearest-unit distance (0..searchRadius, or 255 if none).
		if (isVisibleUnit(screenUV)) {
			fragColor = vec4(0.0, 0.0, 0.0, 1.0);
			return;
		}
		for (int dx = 1; dx <= searchRadius; dx++) {
			float offX = float(dx) * viewGeometryInv.x;
			if (isVisibleUnit(vec2(screenUV.x - offX, screenUV.y)) ||
			    isVisibleUnit(vec2(screenUV.x + offX, screenUV.y))) {
				fragColor = vec4(float(dx) * (1.0 / 255.0), 0.0, 0.0, 1.0);
				return;
			}
		}
		fragColor = vec4(1.0, 0.0, 0.0, 1.0);
		return;
	}

	float mapdepth = textureLod(mapDepths, screenUV, 0.0).x;
	float modeldepth = textureLod(modelDepths, screenUV, 0.0).x;
	float my_misctexvalue = textureLod(modelMisc, screenUV, 0.0).g;
	float deltadepth = max(mapdepth - modeldepth, 0.0);

	if (deltadepth > 0.0 && my_misctexvalue > 0.5) {
		float nearest = (outlineWidth * 20.0 + 1.0) * (outlineWidth * 20.0 + 1.0);
		vec2 offsets[4] = vec2[4](
			vec2(-viewGeometryInv.x, 0.0),
			vec2( viewGeometryInv.x, 0.0),
			vec2(0.0, -viewGeometryInv.y),
			vec2(0.0,  viewGeometryInv.y)
		);
		for (int i = 0; i < 4; i++) {
			vec2 uv = screenUV + offsets[i];
			if (textureLod(modelMisc, uv, 0.0).g > 0.5) {
				if (textureLod(mapDepths, uv, 0.0).x <= textureLod(modelDepths, uv, 0.0).x) {
					nearest = 1.0;
					break;
				}
			}
		}
		nearest = sqrt(nearest);
		fragColor.rgba = vec4(vec3(0.0), (1.0 - nearest * 1.5 / outlineWidth));
	} else if (passMode == 3) {
		// Exact 1D vertical reduction over horizontal distances:
		// min_{dy} (dx(x, y+dy)^2 + dy^2) == exact 2D min_{dx,dy} (dx^2 + dy^2).
		float maxDistSq = sqrtdist * sqrtdist;
		float dx0 = floor(textureLod(horizDistTex, screenUV, 0.0).r * 255.0 + 0.5);
		float minDistSq = min(maxDistSq, dx0 * dx0);
		for (int dy = 1; dy <= searchRadius; dy++) {
			float dySq = float(dy * dy);
			if (dySq >= minDistSq) break;
			float offY = float(dy) * viewGeometryInv.y;
			float dxU = floor(textureLod(horizDistTex, vec2(screenUV.x, screenUV.y + offY), 0.0).r * 255.0 + 0.5);
			float dxD = floor(textureLod(horizDistTex, vec2(screenUV.x, screenUV.y - offY), 0.0).r * 255.0 + 0.5);
			float dxMin = min(dxU, dxD);
			minDistSq = min(minDistSq, dxMin * dxMin + dySq);
		}
		if (minDistSq >= maxDistSq) {
			fragColor = vec4(0.0);
		} else {
			float nearest = sqrt(minDistSq);
			fragColor.rgba = vec4(vec3(0.0), (1.0 - pow((nearest / sqrtdist), 1 + int(outlineWidth / 2))));
		}
	} else {
		float maxDistSq = sqrtdist * sqrtdist;
		float minDistSq = maxDistSq;
		for (int dx = 0; dx <= searchRadius; dx++) {
			float dxSq = float(dx * dx);
			if (dxSq >= minDistSq) break;
			float offX = float(dx) * viewGeometryInv.x;
			for (int dy = 0; dy <= searchRadius; dy++) {
				if (dx == 0 && dy == 0) continue;
				float distSq = dxSq + float(dy * dy);
				if (distSq >= minDistSq) break;
				float offY = float(dy) * viewGeometryInv.y;
				bool hit = isVisibleUnit(vec2(screenUV.x + offX, screenUV.y + offY));
				if (!hit && dx > 0) {
					hit = isVisibleUnit(vec2(screenUV.x - offX, screenUV.y + offY));
				}
				if (!hit && dy > 0) {
					hit = isVisibleUnit(vec2(screenUV.x + offX, screenUV.y - offY));
				}
				if (!hit && dx > 0 && dy > 0) {
					hit = isVisibleUnit(vec2(screenUV.x - offX, screenUV.y - offY));
				}
				if (hit) {
					minDistSq = distSq;
					break;
				}
			}
		}
		if (minDistSq >= maxDistSq) {
			fragColor = vec4(0.0);
		} else {
			float nearest = sqrt(minDistSq);
			fragColor.rgba = vec4(vec3(0.0), (1.0 - pow((nearest / sqrtdist), 1 + int(outlineWidth / 2))));
		}
	}
	#ifdef DEBUGEDGES
		// For debuging draw size
		if (min(v_uv.x, v_uv.y) < 0.05 || max(v_uv.x, v_uv.y) > 0.95){ // we are on the edges
			fragColor.rgba = vec4(vec2(fract(gl_FragCoord.xy*0.1	)),0.0,  0.7);
		}
	#endif
}
]]

local function hello()
	Spring.SendCommands{"luaui disablewidget Outline No Shader"}
end

local function goodbye(reason)
	Spring.Echo("DrawPrimitiveAtUnits GL4 widget exiting with reason: "..reason)
	Spring.Echo("Using fallback unit outlines")
	Spring.SendCommands{"luaui enablewidget Outline No Shader"}
	internalDisabled = true -- Don't actually disable widget, because we want to check compat on each load.
end

local function InitDrawPrimitiveAtUnit(modifiedShaderConf, DPATname)
	local engineUniformBufferDefs = LuaShader.GetEngineUniformBufferDefs()
	local quaternionDefs = LuaShader.GetQuaternionDefs()
	local definesStr = LuaShader.CreateShaderDefinesString(modifiedShaderConf)
	local vertexSrc = vsSrc:gsub("//__ENGINEUNIFORMBUFFERDEFS__", engineUniformBufferDefs)
		:gsub("//__QUATERNIONDEFS__", quaternionDefs)
		:gsub("//__DEFINES__", definesStr)
	local fragmentSrc = fsSrc:gsub("//__ENGINEUNIFORMBUFFERDEFS__", engineUniformBufferDefs)
		:gsub("//__DEFINES__", definesStr)

	DrawPrimitiveAtUnitShader = LuaShader(
		{
			vertex = vertexSrc,
			fragment = fragmentSrc,
			uniformInt = {
				mapDepths = 1,
				modelDepths = 2,
				modelMisc = 3,
				horizDistTex = 4,
				passMode = 0,
			},
			uniformFloat = {
				iconDistance = 1,
				outlineWidth = 1,
				expandY = 0,
			},
		},
		DPATname .. "Shader GL4"
	)
	local shaderCompiled = DrawPrimitiveAtUnitShader:Initialize()
	if not shaderCompiled then
		goodbye("Failed to compile ".. DPATname .." GL4 ")
		return
	end

	local quadVBO = gl.GetVBO(GL.ARRAY_BUFFER, false)
	if quadVBO == nil then
		DrawPrimitiveAtUnitShader:Finalize()
		goodbye("Failed to create quadVBO")
		return
	end
	quadVBO:Define(4, {
		{id = 0, name = 'cornerUV', size = 4},
	})
	quadVBO:Upload({
		 0.5,  0.5, 0.0, 1.0,
		 0.5, -0.5, 0.0, 0.0,
		-0.5,  0.5, 1.0, 1.0,
		-0.5, -0.5, 1.0, 0.0,
	})

	local quadIndexVBO = gl.GetVBO(GL.ELEMENT_ARRAY_BUFFER, false)
	if quadIndexVBO == nil then
		quadVBO:Delete()
		DrawPrimitiveAtUnitShader:Finalize()
		goodbye("Failed to create quadIndexVBO")
		return
	end
	quadIndexVBO:Define(6)
	quadIndexVBO:Upload({0, 1, 2, 2, 1, 3})

	DrawPrimitiveAtUnitVBO = makeInstanceVBOTable(
		{
			{id = 1, name = 'rectSizeHeight', size = 4},
			{id = 2, name = 'instData', size = 4, type = GL.UNSIGNED_INT},
		},
		64, -- maxelements
		DPATname .. "VBO", -- name
		2   -- unitIDattribID (instData)
	)
	if DrawPrimitiveAtUnitVBO == nil then
		quadVBO:Delete()
		quadIndexVBO:Delete()
		DrawPrimitiveAtUnitShader:Finalize()
		goodbye("Failed to create DrawPrimitiveAtUnitVBO")
		return
	end

	local DrawPrimitiveAtUnitVAO = makeVAOandAttach(quadVBO, DrawPrimitiveAtUnitVBO.instanceVBO, quadIndexVBO)
	if DrawPrimitiveAtUnitVAO == nil then
		quadVBO:Delete()
		quadIndexVBO:Delete()
		DrawPrimitiveAtUnitVBO:Delete()
		DrawPrimitiveAtUnitShader:Finalize()
		goodbye("Failed to create DrawPrimitiveAtUnitVAO")
		return
	end

	-- Anchor the static quad buffers on the instance table so Lua GC cannot
	-- finalize them while the VAO is alive and resizeInstanceVBOTable()
	-- reattaches them when growing past maxElements.
	DrawPrimitiveAtUnitVBO.vertexVBO = quadVBO
	DrawPrimitiveAtUnitVBO.indexVBO = quadIndexVBO
	DrawPrimitiveAtUnitVBO.VAO = DrawPrimitiveAtUnitVAO
	return DrawPrimitiveAtUnitVBO, DrawPrimitiveAtUnitShader
end

function widget:VisibleUnitAdded(unitID, unitDefID, unitTeam)
	if internalDisabled then
		return
	end
	myvisibleUnits[unitID] = unitDefID
	local unitData = unitConf[unitDefID]
	if unitData.seaConfig then
		local x, _, z = Spring.GetUnitPosition(unitID)
		if Spring.GetGroundHeight(x, z) < 0 then
			unitData = unitData.seaConfig
		end
	end
	
	pushElementInstance(
		resurrectionHalosVBO, -- push into this Instance VBO Table
		{
			(overrideDrawBoxes and options.overrideDrawBox_x.value) or unitData.drawRectX,
			(overrideDrawBoxes and options.overrideDrawBox_y.value) or unitData.drawRectY,
			(overrideDrawBoxes and options.overrideDrawBox_yoff.value) or unitData.height,
			0, -- padding
			0, 0, 0, 0 -- instData, populated by unitID binding
		},
		unitID, -- this is the key inside the VBO TAble,
		true, -- update existing element
		nil, -- noupload, dont use unless you know what you are doing
		unitID -- last one should be UNITID?
	)
end

function widget:VisibleUnitsChanged(extVisibleUnits, extNumVisibleUnits)
	if internalDisabled then
		return
	end
	clearInstanceTable(resurrectionHalosVBO)
	for unitID, unitDefID in pairs(extVisibleUnits) do 
		widget:VisibleUnitAdded(unitID, unitDefID, Spring.GetUnitTeam(unitID))
	end
end

function widget:VisibleUnitRemoved(unitID)
	if internalDisabled then
		return
	end
	if resurrectionHalosVBO.instanceIDtoIndex[unitID] then 
		popElementInstance(resurrectionHalosVBO, unitID)
		myvisibleUnits[unitID] = nil
	end
end

local GL_ALWAYS             = GL.ALWAYS
local GL_EQUAL              = GL.EQUAL
local GL_LESS               = GL.LESS
local GL_KEEP               = 0x1E00 --GL.KEEP
local GL_REPLACE            = GL.REPLACE
local GL_DECR               = 0x1E03
local GL_R8                 = 0x8229
local GL_DEPTH_COMPONENT24  = 0x81A6
local GL_COLOR_ATTACHMENT0  = 0x8CE0

local useStencil = true
local STENCILOPPASS = GL_DECR -- KEEP OR DECR
local SEPARABLE_MIN_RADIUS = 5

local horizDistTex = nil
local horizDepthTex = nil
local horizFBO = nil
local fboWidth = 0
local fboHeight = 0
local fboFailed = false

local function DeleteHorizFBO()
	if horizFBO then
		gl.DeleteFBO(horizFBO)
		horizFBO = nil
	end
	if horizDistTex then
		gl.DeleteTexture(horizDistTex)
		horizDistTex = nil
	end
	if horizDepthTex then
		gl.DeleteTexture(horizDepthTex)
		horizDepthTex = nil
	end
	fboWidth = 0
	fboHeight = 0
end

local function EnsureHorizFBO()
	if fboFailed or not gl.CreateFBO or not gl.ActiveFBO then
		return false
	end
	local vsx, vsy = gl.GetViewSizes()
	if vsx <= 0 or vsy <= 0 then
		return false
	end
	if horizFBO and fboWidth == vsx and fboHeight == vsy then
		return true
	end
	DeleteHorizFBO()
	horizDistTex = gl.CreateTexture(vsx, vsy, {
		format = GL_R8,
		border = false,
		min_filter = GL.NEAREST,
		mag_filter = GL.NEAREST,
		wrap_s = GL.CLAMP_TO_EDGE,
		wrap_t = GL.CLAMP_TO_EDGE,
	})
	horizDepthTex = gl.CreateTexture(vsx, vsy, {
		format = GL_DEPTH_COMPONENT24,
		border = false,
		min_filter = GL.NEAREST,
		mag_filter = GL.NEAREST,
		wrap_s = GL.CLAMP_TO_EDGE,
		wrap_t = GL.CLAMP_TO_EDGE,
	})
	if not horizDistTex or not horizDepthTex then
		DeleteHorizFBO()
		fboFailed = true
		return false
	end
	horizFBO = gl.CreateFBO({
		color0 = horizDistTex,
		depth = horizDepthTex,
		drawbuffers = { GL_COLOR_ATTACHMENT0 },
	})
	if not horizFBO or not gl.IsValidFBO(horizFBO) then
		DeleteHorizFBO()
		fboFailed = true
		return false
	end
	fboWidth = vsx
	fboHeight = vsy
	return true
end

local function DrawHorizPass(expandY)
	gl.ColorMask(true, true, true, true)
	gl.DepthMask(true)
	gl.Clear(GL.COLOR_BUFFER_BIT, 1.0, 0.0, 0.0, 1.0)
	gl.Clear(GL.DEPTH_BUFFER_BIT)

	gl.Blending(false)
	gl.StencilTest(false)
	-- All quads write constant clip depth (0.5 * w) with GL.LESS so hardware
	-- early-Z deduplicates overlapping quads in a single draw call.
	gl.DepthTest(GL_LESS)

	resurrectionHalosShader:SetUniform("expandY", expandY)
	resurrectionHalosShader:SetUniformInt("passMode", 2)
	resurrectionHalosVBO.VAO:DrawElements(GL.TRIANGLES, 6, 0, resurrectionHalosVBO.usedElements)
end

function widget:DrawWorld()
	if (options.disableWithUi.value and Spring.IsGUIHidden()) or internalDisabled then
		return
	end

	if resurrectionHalosVBO.usedElements > 0 then
		local outlineWidth = GetThicknessWithZoomScale()
		local searchRadius = math.min(math.ceil(outlineWidth * 1.4241), math.ceil(outlineWidth) + 3)
		local useSeparable = useStencil and (searchRadius >= SEPARABLE_MIN_RADIUS) and EnsureHorizFBO()

		gl.Texture(1, "$map_gbuffer_zvaltex")
		gl.Texture(2, "$model_gbuffer_zvaltex")
		gl.Texture(3, "$model_gbuffer_misctex")
		resurrectionHalosShader:Activate()
		resurrectionHalosShader:SetUniform("iconDistance", 99999)
		resurrectionHalosShader:SetUniform("outlineWidth", outlineWidth)

		if useSeparable then
			gl.ActiveFBO(horizFBO, DrawHorizPass, searchRadius + 1)
			gl.Texture(4, horizDistTex)
		end

		resurrectionHalosShader:SetUniform("expandY", 0.0)

		if useStencil then -- https://learnopengl.com/Advanced-OpenGL/Stencil-testing
			gl.DepthMask(false)
			
			-- FIRST PASS:
			gl.Blending(GL.SRC_ALPHA, GL.ONE_MINUS_SRC_ALPHA)
			gl.ColorMask(false, false, false, false) -- disable writing to all but stencil
			gl.StencilTest(true) -- enable stencil test
			gl.DepthTest(false) -- dont do depth testing either
			
			gl.StencilFunc(GL_ALWAYS, 1, 1) -- Always Passes, 1 Bit Plane, 1 As Mask
			gl.StencilOp(GL_KEEP, GL_KEEP, GL_REPLACE) -- Set The Stencil Buffer To 1 Where Draw Any Polygon
			
			resurrectionHalosShader:SetUniformInt("passMode", 0)
			resurrectionHalosVBO.VAO:DrawElements(GL.TRIANGLES, 6, 0, resurrectionHalosVBO.usedElements)
		
			-- SECOND PASS
			gl.ColorMask(true, true, true, true)
		
			gl.StencilFunc(GL_EQUAL, 1, 1)
			gl.StencilOp(GL_KEEP, STENCILOPPASS, STENCILOPPASS)
			resurrectionHalosShader:SetUniformInt("passMode", useSeparable and 3 or 1)
			resurrectionHalosVBO.VAO:DrawElements(GL.TRIANGLES, 6, 0, resurrectionHalosVBO.usedElements)
		else
			gl.DepthTest(false)
			gl.DepthMask(false)
			resurrectionHalosShader:SetUniformInt("passMode", 1)
			resurrectionHalosVBO.VAO:DrawElements(GL.TRIANGLES, 6, 0, resurrectionHalosVBO.usedElements)
		end
		
		gl.Clear(GL.STENCIL_BUFFER_BIT)
		resurrectionHalosShader:Deactivate()
		if useSeparable then
			gl.Texture(4, false)
		end
		gl.Texture(1, false)
		gl.Texture(2, false)
		gl.Texture(3, false)
		
		gl.StencilTest(false)
	end
end

function widget:ViewResize()
	fboFailed = false
	if horizFBO then
		EnsureHorizFBO()
	end
end

function widget:Initialize()
	if not (LuaShader.isDeferredShadingEnabled and LuaShader.GetAdvShadingActive() and BAR_COMPAT and Platform.glHaveGL4) then
		goodbye("Adv shading not enabled")
		return
	end
	resurrectionHalosVBO, resurrectionHalosShader = InitDrawPrimitiveAtUnit(shaderConfig, "ResurrectionHalos")
	if not resurrectionHalosVBO then
		return
	end
	
	if WG['unittrackerapi'] and WG['unittrackerapi'].visibleUnits then 
		local visibleUnits =  WG['unittrackerapi'].visibleUnits
		for unitID, unitDefID in pairs(visibleUnits) do 
			widget:VisibleUnitAdded(unitID, unitDefID)
		end
	end
	hello()
end

function widget:Shutdown()
	DeleteHorizFBO()
	if resurrectionHalosVBO then
		if resurrectionHalosVBO.vertexVBO then
			resurrectionHalosVBO.vertexVBO:Delete()
			resurrectionHalosVBO.vertexVBO = nil
		end
		if resurrectionHalosVBO.indexVBO then
			resurrectionHalosVBO.indexVBO:Delete()
			resurrectionHalosVBO.indexVBO = nil
		end
		resurrectionHalosVBO:Delete()
		resurrectionHalosVBO = nil
	end
	if resurrectionHalosShader then
		resurrectionHalosShader:Finalize()
		resurrectionHalosShader = nil
	end
end
