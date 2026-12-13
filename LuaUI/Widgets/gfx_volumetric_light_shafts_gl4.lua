function widget:GetInfo()
	return {
		name      = "Volumetric Light Shafts GL4",
		desc      = "Adds localized 3D-depth-occluded volumetric light shafts to Singularity Reactors and Zeniths.",
		author    = "local-dev",
		date      = "2026-12-13",
		license   = "GNU GPL, v2 or later",
		layer     = 1920, -- DrawScreenEffects: after 3D world and particles, before CAS and UI
		enabled   = true,
		depends   = {'gl4'},
	}
end

if not gl.CreateShader or not gl.GetVBO or not gl.GetVAO then
	return
end

--------------------------------------------------------------------------------
-- Imports & Localizations
--------------------------------------------------------------------------------

local LuaShader = VFS.Include("LuaUI/Widgets/Include/LuaShader.lua", nil, VFS.GAME)

local glGetVBO        = gl.GetVBO
local glGetVAO        = gl.GetVAO
local glTexture       = gl.Texture
local glDepthTest     = gl.DepthTest
local glDepthMask     = gl.DepthMask
local glBlending      = gl.Blending
local glCulling       = gl.Culling

local GL_TRIANGLES          = GL.TRIANGLES
local GL_ARRAY_BUFFER       = GL.ARRAY_BUFFER
local GL_ONE                = GL.ONE
local GL_ONE_MINUS_SRC_COLOR = GL.ONE_MINUS_SRC_COLOR

local spGetAllUnits         = Spring.GetAllUnits
local spGetUnitDefID        = Spring.GetUnitDefID
local spGetUnitPosition     = Spring.GetUnitPosition
local spGetUnitIsStunned    = Spring.GetUnitIsStunned
local spIsUnitInView        = Spring.IsUnitInView
local spWorldToScreenCoords = Spring.WorldToScreenCoords
local spGetCameraPosition   = Spring.GetCameraPosition
local spGetCameraDirection  = Spring.GetCameraDirection
local spGetCameraFOV        = Spring.GetCameraFOV
local spGetGameSeconds      = Spring.GetGameSeconds
local spValidUnitID         = Spring.ValidUnitID

local math_tan  = math.tan
local math_rad  = math.rad
local math_sin  = math.sin
local math_min  = math.min
local math_max  = math.max

--------------------------------------------------------------------------------
-- Emitter Specifications (Singularity Reactor & Zenith only)
--------------------------------------------------------------------------------

local UNIT_SPECS = {
	energysingu = {
		yOff      = 58,
		radius    = 205,
		coreR     = 30,
		occlBias  = 16,
		color     = { 1.00, 0.78, 0.24 }, -- warm solar gold
		intensity = 1.05,
		pulseFreq = 1.6,
	},
	zenith = {
		yOff      = 122,
		radius    = 210,
		coreR     = 28,
		occlBias  = 18,
		color     = { 1.00, 0.34, 0.92 }, -- plasma magenta-violet
		intensity = 0.95,
		pulseFreq = 1.3,
	},
}

--------------------------------------------------------------------------------
-- State
--------------------------------------------------------------------------------

local unitDefSpecByID = {}
local trackedUnits    = {} -- [unitID] = spec

local vsx, vsy, vpx, vpy = 1, 1, 0, 0
local quadVAO, quadVBO
local shaftShader
local isActive = false
local strengthMult = 1.0

--------------------------------------------------------------------------------
-- GLSL 420 Shaders (Zero Geometry Shaders, Zero FBOs, Zero Screen Copy)
--------------------------------------------------------------------------------

local vsSrc = [[
#version 420 core
#extension GL_ARB_uniform_buffer_object : require
#extension GL_ARB_shading_language_420pack : require

layout(location = 0) in vec2 aCorner; // [-1, +1]

uniform vec2 uCenterUV;
uniform vec2 uHalfSizeUV;

out vec2 vUV;
out vec2 vLocal;

void main() {
	vLocal = aCorner;
	vUV = uCenterUV + aCorner * uHalfSizeUV;
	gl_Position = vec4(vUV * 2.0 - 1.0, 0.0, 1.0);
}
]]

local fsSrc = [[
#version 420 core
#extension GL_ARB_uniform_buffer_object : require
#extension GL_ARB_shading_language_420pack : require

//__ENGINEUNIFORMBUFFERDEFS__
//__DEFINES__

#ifndef DEPTH_CLIP01
#define DEPTH_CLIP01 0
#endif

uniform sampler2D mapDepthTex;
uniform sampler2D modelDepthTex;

uniform vec2  uCenterUV;
uniform vec2  uHalfSizeUV;
uniform vec3  uColor;
uniform float uCoreViewZ;     // positive view-space Z distance from camera to 3D emitter core
uniform float uCoreScreenR;   // core radius in normalized local quad space (0..1)
uniform float uOcclBias;      // world elmos depth margin for core self-clearance
uniform float uIntensity;
uniform float uTime;

in vec2 vUV;
in vec2 vLocal;
out vec4 fragColor;

#define NORM2SNORM(v) ((v) * 2.0 - 1.0)

float IGN(vec2 p) {
	return fract(52.9829189 * fract(dot(p, vec2(0.06711056, 0.00583715))));
}

float SampleLinearDist(vec2 uv) {
	float md = textureLod(mapDepthTex, uv, 0.0).r;
	float ud = textureLod(modelDepthTex, uv, 0.0).r;
	float d  = min(md, ud);
	if (d >= 0.99995) {
		return 1e6;
	}
#if (DEPTH_CLIP01 == 1)
	float clipZ = d;
#else
	float clipZ = NORM2SNORM(d);
#endif
	vec4 vp = cameraProjInv * vec4(uv * 2.0 - 1.0, clipZ, 1.0);
	return -(vp.z / vp.w);
}

void main() {
	if (any(lessThan(vUV, vec2(0.001))) || any(greaterThan(vUV, vec2(0.999)))) {
		discard;
	}

	float rLocal = length(vLocal);
	if (rLocal >= 1.0) {
		discard;
	}

	// Smooth radial envelope so the localized quad boundary is completely invisible
	float edgeFade = pow(1.0 - smoothstep(0.08, 1.0, rLocal), 1.90);

	// Subtle organic atmospheric rays, faded inside the core so there is no center pinwheel
	float angle = atan(vLocal.y, vLocal.x);
	float rayModRaw = 0.84
		+ 0.10 * sin(angle * 7.0 + uTime * 0.55)
		+ 0.07 * sin(angle * 13.0 - uTime * 0.95)
		+ 0.05 * cos(angle * 19.0 + uTime * 0.35);
	float rayMod = mix(1.0, rayModRaw, smoothstep(0.10, 0.42, rLocal));

	// Outward 3D-depth-occluded radial shadow-ray march from emitter core (t=1) to pixel (t=0).
	// Uses a low-discrepancy transverse spread across the finite glowing core width so
	// occluders (paddles, spinning rings, foreground striders) cast soft volumetric penumbras
	// instead of razor-sharp pinhole shadow lines.
	const int SAMPLES = 32;
	float jitter = IGN(gl_FragCoord.xy);
	vec2 rayVec = (uCenterUV - vUV);
	float rayLen = max(length(vLocal), 1e-4);
	// Unit perpendicular vector in local quad space, converted to UV space
	vec2 perpLocal = vec2(-vLocal.y, vLocal.x) / rayLen;
	vec2 perpUV = perpLocal * uHalfSizeUV;

	float trans    = 1.0;
	float shaftSum = 0.0;
	float wSum     = 0.0;

	for (int i = 0; i < SAMPLES; ++i) {
		float t = 1.0 - (float(i) + jitter) / float(SAMPLES);

		// Finite area-light cone spread: widens smoothly with distance from core (1 - t)
		// Golden-ratio quasirandom offset gives a smooth, noise-free penumbra across 32 steps
		float lateral = (fract(jitter + float(i) * 0.61803398875) - 0.5) * 2.0;
		float coneWidth = uCoreScreenR * (0.28 + 0.55 * (1.0 - t));
		vec2 sUV = vUV + rayVec * t + perpUV * (lateral * coneWidth);

		if (any(lessThan(sUV, vec2(0.002))) || any(greaterThan(sUV, vec2(0.998)))) {
			break;
		}

		float sDist = SampleLinearDist(sUV);
		float occ = 1.0 - smoothstep(uCoreViewZ - uOcclBias - 24.0, uCoreViewZ - uOcclBias + 10.0, sDist);

		float distToCore = rLocal * (1.0 - t);
		float selfClear = smoothstep(uCoreScreenR * 0.35, uCoreScreenR * 0.95, distToCore);
		trans *= (1.0 - occ * selfClear * 0.24);

		float w = 1.0 - 0.55 * t;
		shaftSum += trans * w;
		wSum += w;
	}

	float rayVis = shaftSum / max(wSum, 1e-4);

	float coreGlow = exp(-rLocal * rLocal * 10.0) * 0.42;
	float beam = (rayVis * edgeFade * rayMod * 0.80 + coreGlow * rayVis) * uIntensity;

	vec3 col = mix(uColor, vec3(1.0, 0.98, 0.95), clamp(coreGlow * 0.85, 0.0, 0.65));

	// Blended via hardware soft-screen (GL_ONE, GL_ONE_MINUS_SRC_COLOR)
	vec3 outCol = clamp(col * beam, 0.0, 0.88);
	fragColor = vec4(outCol, 1.0);
}
]]

--------------------------------------------------------------------------------
-- GPU Resource Management & Live Toggle
--------------------------------------------------------------------------------

local function RefreshViewport()
	vsx, vsy, vpx, vpy = (Spring.Orig and Spring.Orig.GetViewGeometry or Spring.GetViewGeometry)()
end

local function RescanUnits()
	trackedUnits = {}
	local allUnits = spGetAllUnits()
	for i = 1, #allUnits do
		local uid = allUnits[i]
		local udid = spGetUnitDefID(uid)
		local spec = udid and unitDefSpecByID[udid]
		if spec then
			local _, _, inbuild = spGetUnitIsStunned(uid)
			if not inbuild then
				trackedUnits[uid] = spec
			end
		end
	end
end

local function DestroyResources()
	if shaftShader then
		shaftShader:Finalize()
		shaftShader = nil
	end
	if quadVAO then
		quadVAO:Delete()
		quadVAO = nil
	end
	if quadVBO then
		quadVBO:Delete()
		quadVBO = nil
	end
end

local function IsSupported()
	return Platform and Platform.glHaveGL4 and LuaShader.isDeferredShadingEnabled and LuaShader.GetAdvShadingActive()
end

local function InitResources()
	if shaftShader and quadVAO then
		return true
	end
	if not IsSupported() then
		return false
	end

	local depthClip01 = (Platform and Platform.glSupportClipSpaceControl) and 1 or 0
	local eubDefs = LuaShader.GetEngineUniformBufferDefs()
	local definesStr = string.format("#define DEPTH_CLIP01 %d\n", depthClip01)

	shaftShader = LuaShader({
		vertex = vsSrc,
		fragment = fsSrc:gsub("//__ENGINEUNIFORMBUFFERDEFS__", eubDefs):gsub("//__DEFINES__", definesStr),
		uniformInt = { mapDepthTex = 0, modelDepthTex = 1 },
	}, "VolumetricLightShaftsGL4")

	if not shaftShader or not shaftShader:Initialize() then
		Spring.Echo("[Volumetric Light Shafts GL4] Failed to compile shader.")
		shaftShader = nil
		return false
	end

	quadVBO = glGetVBO(GL_ARRAY_BUFFER, false)
	if not quadVBO then
		DestroyResources()
		return false
	end
	quadVBO:Define(6, { { id = 0, name = "aCorner", size = 2 } })
	quadVBO:Upload({
		-1, -1,   1, -1,   1,  1,
		-1, -1,   1,  1,  -1,  1,
	})
	quadVAO = glGetVAO()
	if not quadVAO then
		DestroyResources()
		return false
	end
	quadVAO:AttachVertexBuffer(quadVBO)

	RefreshViewport()
	return true
end

local wantEnabled = true

local function ApplyOptions()
	if wantEnabled and strengthMult > 0 then
		if not InitResources() then
			isActive = false
			widgetHandler:RemoveCallIn("DrawScreenEffects")
			widgetHandler:RemoveCallIn("ViewResize")
			return
		end
		if not isActive then
			isActive = true
			RefreshViewport()
			RescanUnits()
			widgetHandler:UpdateCallIn("DrawScreenEffects")
			widgetHandler:UpdateCallIn("ViewResize")
		end
	else
		isActive = false
		widgetHandler:RemoveCallIn("DrawScreenEffects")
		widgetHandler:RemoveCallIn("ViewResize")
	end
end

--------------------------------------------------------------------------------
-- EPIC Menu Options (Live toggle, default ON, no restart required)
--------------------------------------------------------------------------------

options_path = 'Settings/Graphics/Effects'
options_order = { 'enable_light_shafts', 'light_shaft_strength' }
options = {
	enable_light_shafts = {
		name = 'Volumetric Light Shafts (Singularity & Zenith)',
		desc = 'Renders 3D-occluded radial light shafts around Singularity Reactors and Zeniths. Zero cost when none are on screen; toggles live without restarting.',
		type = 'bool',
		value = true,
		OnChange = function(self)
			wantEnabled = self.value
			ApplyOptions()
		end,
		noHotkey = true,
		update_on_the_fly = true,
	},
	light_shaft_strength = {
		name = 'Light Shaft Intensity',
		desc = 'Brightness multiplier for Singularity Reactor and Zenith volumetric light shafts.',
		type = 'number',
		value = 1.0,
		min = 0.25,
		max = 1.50,
		step = 0.05,
		OnChange = function(self)
			strengthMult = self.value
			ApplyOptions()
		end,
		noHotkey = true,
		update_on_the_fly = true,
	},
}

--------------------------------------------------------------------------------
-- Unit Tracking Callins
--------------------------------------------------------------------------------

local function TrackUnit(unitID, unitDefID)
	local spec = unitDefID and unitDefSpecByID[unitDefID]
	if spec then
		trackedUnits[unitID] = spec
	end
end

function widget:UnitFinished(unitID, unitDefID)
	TrackUnit(unitID, unitDefID)
end

function widget:UnitGiven(unitID, unitDefID)
	TrackUnit(unitID, unitDefID)
end

function widget:UnitEnteredLos(unitID)
	local udid = spGetUnitDefID(unitID)
	if udid then
		local _, _, inbuild = spGetUnitIsStunned(unitID)
		if not inbuild then
			TrackUnit(unitID, udid)
		end
	end
end

function widget:UnitLeftLos(unitID)
	trackedUnits[unitID] = nil
end

function widget:UnitDestroyed(unitID)
	trackedUnits[unitID] = nil
end

function widget:PlayerChanged()
	if isActive then
		RescanUnits()
	end
end

--------------------------------------------------------------------------------
-- Lifecycle & Rendering
--------------------------------------------------------------------------------

function widget:Initialize()
	if not IsSupported() then
		widgetHandler:RemoveWidget()
		return
	end

	for name, spec in pairs(UNIT_SPECS) do
		local ud = UnitDefNames[name]
		if ud then
			unitDefSpecByID[ud.id] = spec
		end
	end

	wantEnabled = options.enable_light_shafts.value
	strengthMult = options.light_shaft_strength.value
	RescanUnits()
	ApplyOptions()
end

function widget:Shutdown()
	isActive = false
	trackedUnits = {}
	DestroyResources()
end

function widget:ViewResize()
	RefreshViewport()
end

function widget:DrawScreenEffects()
	if not isActive or not shaftShader or not quadVAO then
		return
	end

	-- Fast zero-cost early-out when no Singularity Reactors or Zeniths exist
	if not next(trackedUnits) then
		return
	end

	local camX, camY, camZ = spGetCameraPosition()
	local cdx, cdy, cdz = spGetCameraDirection()
	if not camX or not cdx then
		return
	end

	local now = spGetGameSeconds()
	local aspect = vsx / math_max(vsy, 1)
	local fov = spGetCameraFOV() or 45
	local fovFactor = 0.5 / math_max(math_tan(math_rad(fov) * 0.5), 0.1)

	local emitters = {}

	for unitID, spec in pairs(trackedUnits) do
		if not spValidUnitID(unitID) then
			trackedUnits[unitID] = nil
		elseif spIsUnitInView(unitID) then
			local stunned, _, inbuild = spGetUnitIsStunned(unitID)
			if not stunned and not inbuild then
				local x, y, z = spGetUnitPosition(unitID)
				if x then
					local wx, wy, wz = x, y + spec.yOff, z
					local dx, dy, dz = wx - camX, wy - camY, wz - camZ
					local viewZ = dx * cdx + dy * cdy + dz * cdz

					if viewZ > 20 and viewZ < 3800 then
						local px, py, pz = spWorldToScreenCoords(wx, wy, wz)
						if px and pz and pz > 0.0 and pz < 1.0 then
							local u = (px - vpx) / vsx
							local v = (py - vpy) / vsy

							local halfH = math_min((spec.radius / viewZ) * fovFactor, 0.55)
							local halfW = math_min(halfH / aspect, 0.55)

							if (u + halfW >= 0.0) and (u - halfW <= 1.0) and (v + halfH >= 0.0) and (v - halfH <= 1.0) then
								-- Smooth fade before tactical icon zoom distance
								local zoomFade = 1.0 - math_max(0.0, math_min(1.0, (viewZ - 1900.0) / 1400.0))
								if zoomFade > 0.01 then
									local pulse = 0.90 + 0.10 * math_sin(now * spec.pulseFreq + unitID)
									emitters[#emitters + 1] = {
										u = u,
										v = v,
										halfW = halfW,
										halfH = halfH,
										r = spec.color[1],
										g = spec.color[2],
										b = spec.color[3],
										coreViewZ = viewZ,
										coreScreenR = math_max(0.08, math_min(0.45, spec.coreR / spec.radius)),
										occlBias = spec.occlBias,
										intensity = spec.intensity * strengthMult * pulse * zoomFade,
									}
								end
							end
						end
					end
				end
			end
		end
	end

	-- 0 emitters visible on screen -> 0.00 ms GPU cost
	if #emitters == 0 then
		return
	end

	glDepthTest(false)
	glDepthMask(false)
	glCulling(false)
	glBlending(GL_ONE, GL_ONE_MINUS_SRC_COLOR)

	shaftShader:Activate()
	shaftShader:SetUniform("uTime", now)
	glTexture(0, "$map_gbuffer_zvaltex")
	glTexture(1, "$model_gbuffer_zvaltex")

	for i = 1, #emitters do
		local em = emitters[i]
		shaftShader:SetUniform("uCenterUV", em.u, em.v)
		shaftShader:SetUniform("uHalfSizeUV", em.halfW, em.halfH)
		shaftShader:SetUniform("uColor", em.r, em.g, em.b)
		shaftShader:SetUniform("uCoreViewZ", em.coreViewZ)
		shaftShader:SetUniform("uCoreScreenR", em.coreScreenR)
		shaftShader:SetUniform("uOcclBias", em.occlBias)
		shaftShader:SetUniform("uIntensity", em.intensity)
		quadVAO:DrawArrays(GL_TRIANGLES, 6)
	end

	glTexture(0, false)
	glTexture(1, false)
	shaftShader:Deactivate()
	glBlending("alpha")
end
