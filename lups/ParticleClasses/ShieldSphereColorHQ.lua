-- $Id: ShieldSphereColorHQ.lua 3171 2008-11-06 09:06:29Z det $
-----------------------------------------------------------------------------------------------------------------
-----------------------------------------------------------------------------------------------------------------

local ShieldSphereColorHQParticle = {}
ShieldSphereColorHQParticle.__index = ShieldSphereColorHQParticle

local sphereList = {}
local shieldShader

-- Dome shader uniforms
local methodUniform
local timerUniform
local color1Uniform
local shieldPosUniform
local shieldRechargingNoiseUniform
local shieldSizeUniform
local uvMulUniform
local unitIdUniform
local viewInvUniform
local invProjUniform
local viewGeomUniform
local hasDepthUniform
local isBackPassUniform
local hitPointCountUniform
local hitPointsUniform

local deferredDepthOK = false

-- Tunable shader parameters (grouped in CFG to stay well under Lua's 60-upvalue limit)
local CFG = {
	-- Hotspot, Fresnel rim & airy balanced near/far glass hex lattice
	HOTSPOT_COUNT       = 5,
	HOTSPOT_AURA_PX     = 26.0,
	RIM_WIDE_POWER      = 3.0,
	RIM_WIDE_GAIN       = 0.62,
	RIM_TIGHT_POWER     = 6.0,
	RIM_TIGHT_GAIN      = 1.05,
	BACK_HEX_GAIN       = 0.28,
	BACK_HEX_PX         = 0.60,
	BACK_HEX_FRES_MIN   = 0.55,
	BACK_HEX_FRES_MAX   = 1.00,
	FRONT_HEX_GAIN      = 0.14,
	FRONT_HEX_PX        = 0.60,
	FRONT_HEX_FRES_MIN  = 0.50,
	FRONT_HEX_FRES_MAX  = 1.00,
	GLOW_WIDTH_MULT     = 3.00,
	GLOW_STRENGTH       = 0.15,
	HEX_COLOR_WHITE_MIX = 0.71,

	-- Smooth continuous 60 FPS hex edge electric flow (tangent-space 3D domain warp)
	HEX_JITTER_SPEED    = 1.0,
	HEX_JITTER_FREQ0    = 2.21,
	HEX_JITTER_AMP0     = 0.0217,
	HEX_JITTER_FREQ1    = 4.79,
	HEX_JITTER_AMP1     = 0.0443,
	HEX_JITTER_FREQ2    = 10.50,
	HEX_JITTER_AMP2     = 0.0050,
	HEX_JITTER_AMP2_RIM = 0.0066,
	HEX_JITTER_SHARP    = 0.20,
	HEX_JITTER_RIM_MIN  = 0.48,
	HEX_JITTER_RIM_MAX  = 1.99,

	-- Subtle interior haze & curved $reflection cubemap glass
	HAZE_BASE            = 0.02,
	HAZE_FRES            = 0.05,
	HAZE_COLOR_WHITE_MIX = 0.85,
	GLASS_ENV_GAIN       = 1.01,
	GLASS_ENV_TILT       = -0.19,
	GLASS_FRES_F0        = 0.053,
	GLASS_FRES_POW       = 1.94,
	GLASS_TINT_MIX       = 0.31,
	GLASS_ENV_WHITE      = 0.90,
	GLASS_BOT_START      = 0.26,
	GLASS_BOT_SOFT       = 0.10,
}

-----------------------------------------------------------------------------------------------------------------
-----------------------------------------------------------------------------------------------------------------

function ShieldSphereColorHQParticle.GetInfo()
	return {
		name		= "ShieldSphereColorHQ",
		backup		= "ShieldSphereColor", --// backup class, if this class doesn't work (old cards,ati's,etc.)
		desc		= "High-quality forcefield shield dome with per-fragment Fresnel, seamless 3D hex lattice with ground conduction, hotspot-modulated pixel-bloom ground seam, curved glass reflection, and GL_MAX capped stacking",

		layer		= -23, --// extreme simply z-ordering :x

		--// gfx requirement
		fbo			= false,
		shader		= true,
		rtt			= false,
		ctt			= false,
	}
end

ShieldSphereColorHQParticle.Default = {
	pos				= {0, 0, 0}, -- start pos
	layer			= -23,

	life			= math.huge,

	size			= 10,
	margin			= 1,
	onHitTransitionTime = 10,
	rechargeSpinupTime = 20,
	startOfRechargeDelay = -999999,

	colormap1	= { {0, 0, 0, 0} },
	colormap2	= { {0, 0, 0, 0} },

	repeatEffect = false,
	shieldSize = "large",
}

-- (dx, dy, dz, mag, AoE) x 8
local MAX_POINTS = 8

-----------------------------------------------------------------------------------------------------------------
-----------------------------------------------------------------------------------------------------------------

local glCallList = gl.CallList
local spGetViewGeometry = (Spring.Orig or {}).GetViewGeometry or Spring.GetViewGeometry
local spGetGameSecondsInterpolated = Spring.GetGameSecondsInterpolated

local GL_ONE                   = GL.ONE
local GL_SRC_ALPHA             = GL.SRC_ALPHA
local GL_ONE_MINUS_SRC_ALPHA   = GL.ONE_MINUS_SRC_ALPHA
local GL_GREATER               = GL.GREATER
local GL_RGBA16F_ARB           = 0x881A
local GL_RGBA8                 = 0x8058
local GL_COLOR_ATTACHMENT0_EXT = 0x8CE0
local GL_FUNC_ADD              = GL.FUNC_ADD or 0x8006
local GL_MAX                   = GL.MAX or 0x8008

-- Single table holding offscreen GL_MAX shield FBO state & uniform handles (Lua 5.1 upvalue budget)
local fboState = {
	fbo = nil, tex = nil, w = 0, h = 0,
	active = false, prevFBO = nil, failed = false,
	compShader = nil, compViewGeomLoc = nil, quadList = nil,
	useFboLoc = nil,
	invW = 1, invH = 1, vpx = 0, vpy = 0,
}

local function DestroyShieldFBO()
	if fboState.fbo and gl.DeleteFBO then
		gl.DeleteFBO(fboState.fbo)
	end
	if fboState.tex and gl.DeleteTexture then
		gl.DeleteTexture(fboState.tex)
	end
	fboState.fbo = nil
	fboState.tex = nil
	fboState.w = 0
	fboState.h = 0
end

local function EnsureShieldFBO(vsx, vsy)
	if fboState.failed or not (gl.CreateFBO and gl.RawBindFBO and gl.IsValidFBO and gl.BlendEquation) then
		return false
	end
	if vsx < 16 or vsy < 16 then
		return false
	end
	if fboState.fbo and fboState.w == vsx and fboState.h == vsy then
		return true
	end
	DestroyShieldFBO()

	local texOpts = {
		target = GL.TEXTURE_2D,
		format = GL_RGBA16F_ARB,
		border = false,
		min_filter = GL.NEAREST,
		mag_filter = GL.NEAREST,
		wrap_s = GL.CLAMP_TO_EDGE,
		wrap_t = GL.CLAMP_TO_EDGE,
	}
	local tex = gl.CreateTexture(vsx, vsy, texOpts)
	local fbo = tex and gl.CreateFBO({ color0 = tex, drawbuffers = { GL_COLOR_ATTACHMENT0_EXT } })
	if not (fbo and gl.IsValidFBO(fbo)) then
		if fbo and gl.DeleteFBO then gl.DeleteFBO(fbo) end
		if tex and gl.DeleteTexture then gl.DeleteTexture(tex) end
		texOpts.format = GL_RGBA8
		tex = gl.CreateTexture(vsx, vsy, texOpts)
		fbo = tex and gl.CreateFBO({ color0 = tex, drawbuffers = { GL_COLOR_ATTACHMENT0_EXT } })
	end
	if not (fbo and gl.IsValidFBO(fbo)) then
		if fbo and gl.DeleteFBO then gl.DeleteFBO(fbo) end
		if tex and gl.DeleteTexture then gl.DeleteTexture(tex) end
		fboState.failed = true
		return false
	end

	fboState.fbo = fbo
	fboState.tex = tex
	fboState.w = vsx
	fboState.h = vsy
	return true
end

function ShieldSphereColorHQParticle.ViewResize(vsx, vsy)
	if fboState.w ~= vsx or fboState.h ~= vsy then
		DestroyShieldFBO()
	end
end

function ShieldSphereColorHQParticle:Visible()
	return self.visibleToMyAllyTeam
end

local PACE = 13.33
local lastTexture = ""
local cachedTimer = 0.0
function ShieldSphereColorHQParticle:BeginDraw()
	local vsx, vsy, vpx, vpy = spGetViewGeometry()
	fboState.invW = 1.0 / math.max(vsx or 1, 1)
	fboState.invH = 1.0 / math.max(vsy or 1, 1)
	fboState.vpx  = vpx or 0
	fboState.vpy  = vpy or 0

	local useFbo = deferredDepthOK and fboState.compShader ~= nil and fboState.vpx == 0 and fboState.vpy == 0
		and EnsureShieldFBO(vsx or 0, vsy or 0)

	gl.DepthMask(false)
	if useFbo then
		fboState.prevFBO = gl.RawBindFBO(fboState.fbo)
		fboState.active = true
		gl.Clear(GL.COLOR_BUFFER_BIT, 0, 0, 0, 0)
		gl.DepthTest(false)
		gl.AlphaTest(false)
		gl.BlendEquation(GL_MAX)
		gl.Blending(GL_ONE, GL_ONE)
	else
		fboState.active = false
		gl.Blending(GL_ONE, GL_ONE_MINUS_SRC_ALPHA)
	end

	gl.UseShader(shieldShader)

	cachedTimer = spGetGameSecondsInterpolated() / PACE
	gl.Uniform(timerUniform, cachedTimer)
	gl.UniformMatrix(viewInvUniform, "viewinverse")
	gl.UniformMatrix(invProjUniform, "projectioninverse")
	gl.Uniform(viewGeomUniform, fboState.invW, fboState.invH, fboState.vpx, fboState.vpy)
	if fboState.useFboLoc then
		gl.Uniform(fboState.useFboLoc, fboState.active and 1.0 or 0.0)
	end

	if deferredDepthOK then
		gl.Texture(1, "$map_gbuffer_zvaltex")
		gl.Texture(2, "$model_gbuffer_zvaltex")
		gl.Uniform(hasDepthUniform, 1.0)
	else
		gl.Uniform(hasDepthUniform, 0.0)
	end

	gl.Texture(3, "$reflection")
end

function ShieldSphereColorHQParticle:EndDraw()
	gl.Texture(0, false)
	if deferredDepthOK then
		gl.Texture(1, false)
		gl.Texture(2, false)
	end
	gl.Texture(3, false)
	lastTexture = ""
	gl.Culling(false)

	if fboState.active then
		fboState.active = false
		gl.RawBindFBO(nil, nil, fboState.prevFBO)
		gl.BlendEquation(GL_FUNC_ADD)
		gl.Blending(GL_ONE, GL_ONE_MINUS_SRC_ALPHA)
		gl.DepthTest(false)
		gl.DepthMask(false)
		gl.AlphaTest(false)

		gl.UseShader(fboState.compShader)
		gl.Uniform(fboState.compViewGeomLoc, fboState.invW, fboState.invH, fboState.vpx, fboState.vpy)
		gl.Texture(0, fboState.tex)
		glCallList(fboState.quadList)
		gl.Texture(0, false)
		gl.UseShader(0)

		gl.DepthTest(true)
		gl.AlphaTest(GL_GREATER, 0)
		gl.Blending(GL_SRC_ALPHA, GL_ONE_MINUS_SRC_ALPHA)
	else
		gl.DepthMask(false)
		gl.UseShader(0)
		gl.Blending(GL_SRC_ALPHA, GL_ONE_MINUS_SRC_ALPHA)
	end
end

function ShieldSphereColorHQParticle:Draw()

	gl.Culling(GL.FRONT)
	-- Noise should only vary from 0.0 to 1.0
	local noiseLevel = 0
	if self.rechargeDelay > 0 or self.shieldNoise then
		gl.UniformInt(methodUniform, 2)
		local hitTime = Spring.GetUnitRulesParam(self.unit, "shieldHitFrame") or -999999
		local currTime = Spring.GetGameFrame() + Spring.GetFrameTimeOffset()
		local cooldown = hitTime + (self.rechargeDelay or 0) * 30 - currTime
		if cooldown > 0 and self.rechargeSpinupTime then
			local rampDown = 1.0
			if cooldown < self.rechargeSpinupTime then
				rampDown = cooldown / self.rechargeSpinupTime
			end
			local timeSinceRegenDisabled = currTime - self.startOfRechargeDelay
			local rampUp = 1.0
			if timeSinceRegenDisabled < self.onHitTransitionTime then
				rampUp = timeSinceRegenDisabled / self.onHitTransitionTime
			end
			noiseLevel = rampDown * rampUp
		else
			self.startOfRechargeDelay = currTime
		end
	else
		if not self.texture then
			gl.UniformInt(methodUniform, 0)
		else
			gl.UniformInt(methodUniform, 1)
			if (lastTexture ~= self.texture) then
				gl.Texture(0, self.texture)
				lastTexture = self.texture
			end
		end
	end
	gl.Uniform(shieldRechargingNoiseUniform, noiseLevel + (self.shieldNoise or 0))

	-- After the recharge noise state above, which must update in every pass.
	if not IsShieldSphereInView(self) then
		return
	end

	local col1 = GetShieldColor(self.unit, self)

	local hitTable
	if (GG and GG.GetShieldHitPositions) then --means high quality shield rendering is in place
		hitTable = GG.GetShieldHitPositions(self.unit)
	end

	gl.Uniform(color1Uniform, col1[1], col1[2], col1[3], col1[4])

	local pos = self.pos
	gl.Uniform(shieldPosUniform, pos[1], pos[2], pos[3], 0)

	gl.Uniform(shieldSizeUniform, self.size)
	gl.Uniform(uvMulUniform, self.uvMul)
	gl.UniformInt(unitIdUniform, self.unit)

	if hitTable then
		local hitPointCount = math.min(#hitTable, MAX_POINTS)
		gl.UniformInt(hitPointCountUniform, hitPointCount)

		local hitArray = {}
		if hitPointCount > 0 then
			for i = 1, hitPointCount do
				hitArray[#hitArray + 1] = hitTable[i].dx
				hitArray[#hitArray + 1] = hitTable[i].dy
				hitArray[#hitArray + 1] = hitTable[i].dz
				hitArray[#hitArray + 1] = hitTable[i].mag
				hitArray[#hitArray + 1] = hitTable[i].aoe
			end
		end
		gl.UniformArray(hitPointsUniform, 2, hitArray)
	else
		gl.UniformInt(hitPointCountUniform, 0)
	end

	-- Note: lups/headers/figures.lua DrawSphere winds triangles inward (CW from outside),
	-- so GL.BACK culls the near/front hemisphere (draws back), and GL.FRONT culls the far/back hemisphere (draws front).
	-- Pass 1: Back hemisphere first (far-side pinched ground seam + faint rear silhouette for 3D depth)
	if self.drawBackHQ then
		gl.Culling(GL.BACK)
		gl.Uniform(isBackPassUniform, 1.0)
		glCallList(sphereList[self.shieldSize])
	end

	-- Pass 2: Front hemisphere
	gl.Culling(GL.FRONT)
	gl.Uniform(isBackPassUniform, 0.0)
	glCallList(sphereList[self.shieldSize])
end

-----------------------------------------------------------------------------------------------------------------
-----------------------------------------------------------------------------------------------------------------

local vsCode = [[
____VS_CODE_DEFS_____
	uniform vec4 pos;
	uniform float size;
	uniform mat4 viewMatrixI;

	varying vec3 vWorldNormal;
	varying vec3 vWorldViewDir;
	varying vec3 vViewPos;
	varying vec3 vLocalDir;
	varying float vProjY;

	void main()
	{
		gl_TexCoord[0] = gl_MultiTexCoord0;

		float r = length(gl_Vertex.xyz);
		vec3 unitDir = gl_Vertex.xyz / max(r, 1e-5);

		// Rigid, rock-steady dome (no radial wobble/breathing)
		vec4 localPos = vec4(gl_Vertex.xyz * size + pos.xyz, 1.0);
		vec4 viewPos4 = gl_ModelViewMatrix * localPos;
		gl_Position = gl_ProjectionMatrix * viewPos4;

		vViewPos = viewPos4.xyz;
		vLocalDir = unitDir;
		vProjY = max(abs(gl_ProjectionMatrix[1][1]), 0.1);

		vec3 viewNormal = normalize(gl_NormalMatrix * gl_Normal);
		vec3 viewDir = normalize(-viewPos4.xyz);

		// Transform to true world space (independent of unit heading & map origin)
		vWorldNormal  = normalize((viewMatrixI * vec4(viewNormal, 0.0)).xyz);
		vWorldViewDir = normalize((viewMatrixI * vec4(viewDir, 0.0)).xyz);
	}
]]

local fsCode = [[
____FS_CODE_DEFS_____
	varying vec3 vWorldNormal;
	varying vec3 vWorldViewDir;
	varying vec3 vViewPos;
	varying vec3 vLocalDir;
	varying float vProjY;

	uniform float timer;
	uniform mat4 invProjMatrix;
	uniform vec4 viewGeom;
	uniform float hasDepth;
	uniform float useFBO;
	uniform float isBackPass;

	uniform vec4 color1;

	uniform float size;
	uniform float uvMul;
	uniform float noiseLevel;

	uniform int unitId;
	uniform int hitPointCount;
	uniform float hitPoints[5 * MAX_POINTS];

	uniform sampler2D tex0;
	uniform sampler2D mapDepthTex;
	uniform sampler2D modelDepthTex;
	uniform samplerCube reflectMap;

	uniform int method;

	#define PI 3.141592653589793
	#define HASHSCALE1 443.8975

	float hash11(float p) {
		vec3 p3 = fract(vec3(p) * HASHSCALE1);
		p3 += dot(p3, p3.yzx + 19.19);
		return fract((p3.x + p3.y) * p3.z);
	}

	float hash21(vec2 p) {
		p = fract(p * vec2(123.34, 456.21));
		p += dot(p, p + 45.32);
		return fract(p.x * p.y);
	}

	// Ashima 3D Simplex Noise
	vec3 mod289(vec3 x) { return x - floor(x * (1.0 / 289.0)) * 289.0; }
	vec4 mod289(vec4 x) { return x - floor(x * (1.0 / 289.0)) * 289.0; }
	vec4 permute(vec4 x) { return mod289(((x * 34.0) + 1.0) * x); }
	vec4 taylorInvSqrt(vec4 r) { return 1.79284291400159 - 0.85373472095314 * r; }

	float snoise(vec3 v) {
		const vec2 C = vec2(1.0 / 6.0, 1.0 / 3.0);
		const vec4 D = vec4(0.0, 0.5, 1.0, 2.0);
		vec3 i  = floor(v + dot(v, C.yyy));
		vec3 x0 = v - i + dot(i, C.xxx);
		vec3 g  = step(x0.yzx, x0.xyz);
		vec3 l  = 1.0 - g;
		vec3 i1 = min(g.xyz, l.zxy);
		vec3 i2 = max(g.xyz, l.zxy);
		vec3 x1 = x0 - i1 + C.xxx;
		vec3 x2 = x0 - i2 + C.yyy;
		vec3 x3 = x0 - D.yyy;
		i = mod289(i);
		vec4 p = permute(permute(permute(
			  i.z + vec4(0.0, i1.z, i2.z, 1.0))
			+ i.y + vec4(0.0, i1.y, i2.y, 1.0))
			+ i.x + vec4(0.0, i1.x, i2.x, 1.0));
		float n_ = 0.142857142857;
		vec3 ns = n_ * D.wyz - D.xzx;
		vec4 j = p - 49.0 * floor(p * ns.z * ns.z);
		vec4 x_ = floor(j * ns.z);
		vec4 y_ = floor(j - 7.0 * x_);
		vec4 x = x_ * ns.x + ns.yyyy;
		vec4 y = y_ * ns.x + ns.yyyy;
		vec4 h = 1.0 - abs(x) - abs(y);
		vec4 b0 = vec4(x.xy, y.xy);
		vec4 b1 = vec4(x.zw, y.zw);
		vec4 s0 = floor(b0) * 2.0 + 1.0;
		vec4 s1 = floor(b1) * 2.0 + 1.0;
		vec4 sh = -step(h, vec4(0.0));
		vec4 a0 = b0.xzyw + s0.xzyw * sh.xxyy;
		vec4 a1 = b1.xzyw + s1.xzyw * sh.zzww;
		vec3 p0 = vec3(a0.xy, h.x);
		vec3 p1 = vec3(a0.zw, h.y);
		vec3 p2 = vec3(a1.xy, h.z);
		vec3 p3 = vec3(a1.zw, h.w);
		vec4 norm = taylorInvSqrt(vec4(dot(p0, p0), dot(p1, p1), dot(p2, p2), dot(p3, p3)));
		p0 *= norm.x; p1 *= norm.y; p2 *= norm.z; p3 *= norm.w;
		vec4 m = max(0.6 - vec4(dot(x0, x0), dot(x1, x1), dot(x2, x2), dot(x3, x3)), 0.0);
		m = m * m;
		return 42.0 * dot(m * m, vec4(dot(p0, x0), dot(p1, x1), dot(p2, x2), dot(p3, x3)));
	}

	struct HexSample {
		float line;
		float halo;
		float edgeGlow;
		float vert;
		float cell;
	};

	// Screen-pixel-crisp 2D honeycomb (identical fwidth line & 3x soft halo on both front & back faces)
	// fwOverride > 0 keeps line width constant on domain-warped lightning kinks (no bloated corners).
	// periodX > 0 wraps cell IDs cleanly around 360 deg with zero seam at atan branch cut.
	HexSample HexGrid2D(vec2 uv, float periodX, float fwOverride) {
		const vec2 s = vec2(1.0, 1.7320508);
		vec4 hC = floor(vec4(uv, uv - vec2(0.5, 1.0)) / s.xyxy) + 0.5;
		vec4 h  = vec4(uv - hC.xy * s, uv - (hC.zw + 0.5) * s);
		vec4 best = (dot(h.xy, h.xy) < dot(h.zw, h.zw)) ? vec4(h.xy, hC.xy) : vec4(h.zw, hC.zw + 0.5);
		vec2 p = abs(best.xy);
		float d = max(dot(p, s * 0.5), p.x); // 0 at cell center, 0.5 at exact hex boundary
		float edgeDist = max(0.5 - d, 0.0);

		float fwWarped = length(vec2(dFdx(edgeDist), dFdy(edgeDist)));
		float fwLine = (fwOverride > 0.0) ? clamp(fwWarped, fwOverride * 0.92, fwOverride * 1.25) : max(fwidth(edgeDist), 0.003);
		float edgePxF = edgeDist / fwLine;
		float linePx = (isBackPass > 0.5) ? BACK_HEX_PX : FRONT_HEX_PX;
		float line = 1.0 - smoothstep(max(linePx - 0.5, 0.0), linePx + 0.5, edgePxF);
		float haloT = 1.0 - smoothstep(0.0, linePx * GLOW_WIDTH_MULT, edgePxF);
		float halo = haloT * haloT;

		// Tight 3-pixel plasma sheath & vertex nodes (reused by Layer 1 conduction & hit surges)
		float fw = (fwOverride > 0.0) ? clamp(fwOverride, 0.003, 0.055) : clamp(length(vec2(dFdx(edgeDist), dFdy(edgeDist))), 0.003, 0.055);
		float edgePx = edgeDist / fw;
		float edgeGlow = exp(-edgePx / 3.4);

		float vDist = min(length(p - vec2(0.5, 0.288675)), length(p - vec2(0.0, 0.577350)));
		float vertPx = vDist / fw;
		float vert = exp(-(vertPx * vertPx) / 7.5);

		vec2 cellId = best.zw;
		if (periodX > 0.5) {
			cellId.x = mod(floor(cellId.x * 2.0 + 0.5), periodX * 2.0) * 0.5;
		}
		float cellHash = hash21(cellId);

		HexSample res;
		res.line = line;
		res.halo = halo;
		res.edgeGlow = edgeGlow;
		res.vert = vert;
		res.cell = cellHash;
		return res;
	}

	// Sharp zigzag electric noise component in [-1..1] (blends smooth snoise -> ridged triangle kinks)
	float electricNoise(vec3 p) {
		float n = snoise(p);
		float sharp = 1.0 - 2.0 * abs(n);
		return mix(n, sharp, HEX_JITTER_SHARP);
	}

	// Seamless conformal cylindrical + stereographic zenith-cap hex projection with continuous 60 FPS tangent-space flow
	HexSample SphericalHex(vec3 dir, float nAround, float tSec, float seed, float fres) {
		vec3 ddxD = dFdx(dir);
		vec3 ddyD = dFdy(dir);
		float dDirPx = max(sqrt(0.5 * (dot(ddxD, ddxD) + dot(ddyD, ddyD))), 1e-5);
		float cellPerRad = nAround / (2.0 * PI);

		float tFlow = tSec * HEX_JITTER_SPEED + seed * 31.7;
		float t0 = tFlow * 0.35;
		float t1 = tFlow * 0.85;
		float t2 = tFlow * 1.80;
		float f0 = cellPerRad * HEX_JITTER_FREQ0;
		float f1 = cellPerRad * HEX_JITTER_FREQ1;
		float f2 = cellPerRad * HEX_JITTER_FREQ2;

		float baseProx = pow(1.0 - clamp(dir.y, 0.0, 1.0), 1.9);
		float edgeMask = max(fres, baseProx * 0.92);
		float ampScale = mix(HEX_JITTER_RIM_MIN, HEX_JITTER_RIM_MAX, edgeMask) / max(cellPerRad, 1.0);

		// Screen-space Nyquist filter on high-frequency octave: crisp micro-crackle up close, zero confetti zoomed out
		float w2PxPerPeriod = 1.0 / max(dDirPx * f2 * 0.78, 1e-4);
		float w2AA = smoothstep(3.0, 7.5, w2PxPerPeriod);
		float amp2 = mix(HEX_JITTER_AMP2, HEX_JITTER_AMP2_RIM, edgeMask) * 0.645 * w2AA;

		vec3 w0 = vec3(
			snoise(dir * f0 + vec3(t0, 14.3, 2.7)),
			snoise(dir * f0 + vec3(4.9, t0 * 0.91, 17.9)),
			snoise(dir * f0 + vec3(19.1, 6.3, -t0 * 1.07))
		);
		vec3 w1 = vec3(
			electricNoise(dir * f1 + vec3(t1, 3.1, 7.7)),
			electricNoise(dir * f1 + vec3(11.3, t1 * 0.91, 2.3)),
			electricNoise(dir * f1 + vec3(5.9, 17.1, -t1 * 1.07))
		);
		vec3 w2 = vec3(
			electricNoise(dir * f2 + vec3(-t2 * 1.13, 21.7, 9.1)),
			electricNoise(dir * f2 + vec3(13.9, t2 * 0.97, 4.7)),
			electricNoise(dir * f2 + vec3(2.1, -t2 * 1.09, 19.3))
		);
		// Blend low, mid, and high-frequency tangent-space electric jitter octaves
		vec3 warp = (w0 * HEX_JITTER_AMP0 + w1 * (HEX_JITTER_AMP1 * 0.419) + w2 * amp2) * ampScale;
		warp -= dir * dot(warp, dir);
		vec3 sampleDir = normalize(dir + warp);

		float ySafe = max(sqrt(max(1.0 - clamp(dir.y, -0.92, 0.92) * clamp(dir.y, -0.92, 0.92), 0.04)), 0.25);
		float fwOverride = clamp(dDirPx * cellPerRad * 1.12 / ySafe, 0.004, 0.065);

		float yClamped = clamp(sampleDir.y, -0.92, 0.92);
		float uCyl = (atan(sampleDir.x, sampleDir.z) / (2.0 * PI) + 0.5) * nAround;
		float vCyl = 0.5 * log((1.0 + yClamped) / max(1.0 - yClamped, 1e-4)) * cellPerRad;
		HexSample hCyl = HexGrid2D(vec2(uCyl, vCyl), nAround, fwOverride);

		float capW = smoothstep(0.74, 0.88, abs(sampleDir.y));
		if (capW < 0.001) {
			return hCyl;
		}
		vec2 pCap = vec2(sampleDir.x, sampleDir.z) / (1.0 + abs(sampleDir.y));
		float capScale = nAround * 3.0 / (2.0 * PI);
		float fwCap = clamp(dDirPx * capScale / (1.0 + abs(dir.y)), 0.004, 0.065);
		HexSample hCap = HexGrid2D(pCap * capScale, 0.0, fwCap);

		HexSample blended;
		blended.line     = mix(hCyl.line,     hCap.line,     capW);
		blended.halo     = mix(hCyl.halo,     hCap.halo,     capW);
		blended.edgeGlow = mix(hCyl.edgeGlow, hCap.edgeGlow, capW);
		blended.vert     = mix(hCyl.vert,     hCap.vert,     capW);
		blended.cell     = mix(hCyl.cell,     hCap.cell,     capW);
		return blended;
	}

	// Seamless smooth 1D periodic value noise in [0..1] (zero wrap seam at 2*PI)
	float smoothNoise1DPer(float x, float period, float seedOff) {
		float i0 = mod(floor(x), period);
		float i1 = mod(i0 + 1.0, period);
		float f  = fract(x);
		f = f * f * (3.0 - 2.0 * f);
		return mix(hash11(i0 + seedOff), hash11(i1 + seedOff), f);
	}

	// Seamless 1D periodic angular jagged wave (sharp linear kinks, zero wrap seam)
	float zigzag1DPer(float x, float period, float seedOff) {
		float i0 = mod(floor(x), period);
		float i1 = mod(i0 + 1.0, period);
		float f  = fract(x);
		return mix(hash11(i0 + seedOff), hash11(i1 + seedOff), f) * 2.0 - 1.0;
	}

	float boltWavePer(float ang01, float basePeriod, float phase, float seedOff) {
		float p = ang01 * basePeriod + phase;
		return zigzag1DPer(p, basePeriod, seedOff) * 0.50
		     + zigzag1DPer(p * 2.0, basePeriod * 2.0, seedOff + 17.3) * 0.28
		     + zigzag1DPer(p * 4.0, basePeriod * 4.0, seedOff + 41.9) * 0.15
		     + zigzag1DPer(p * 8.0, basePeriod * 8.0, seedOff + 73.1) * 0.07;
	}

	// Tunable drifting discharge hotspots around perimeter: returns vec2(hotWide [0..1], hotPeak [0..1])
	vec2 EvalHotspots(float ang, float tSec, float seed) {
		float hWide = 0.0;
		float hPeak = 0.0;
		float stepAng = (2.0 * PI) / float(HOTSPOT_COUNT);
		for (int i = 0; i < HOTSPOT_COUNT; ++i) {
			float fi = float(i);
			float baseA = fi * stepAng + seed * 6.283185 + (hash11(fi * 17.3 + seed * 11.0) - 0.5) * stepAng * 0.45;
			float drift = 0.24 * sin(tSec * (0.18 + fi * 0.04) + fi * 2.1 + seed * 19.0);
			float nodeA = baseA + drift;
			// Smooth asymmetric breathing so hotspots swell brightly while leaving clean pinched valleys between them
			float breath = 0.25 + 0.75 * pow(0.5 + 0.5 * sin(tSec * (0.48 + fi * 0.11) + fi * 3.7 + seed * 29.0), 1.6);
			float ca = max(cos(ang - nodeA), 0.0);
			hWide += pow(ca, 14.0) * breath;
			hPeak += pow(ca, 38.0) * breath;
		}
		return vec2(clamp(hWide, 0.0, 1.0), clamp(hPeak, 0.0, 1.0));
	}

	float GetLinearSceneDepth(vec2 screenUV, float depthSample) {
		#ifdef DEPTH_CLIP01
			vec4 ndc = vec4(screenUV * 2.0 - 1.0, depthSample, 1.0);
		#else
			vec4 ndc = vec4(screenUV * 2.0 - 1.0, depthSample * 2.0 - 1.0, 1.0);
		#endif
		vec4 viewP = invProjMatrix * ndc;
		return -viewP.z / max(viewP.w, 1e-6);
	}

	void main(void) {
		// Early deferred scene-depth occlusion test (reused below for ground seam)
		float fragLinZ   = max(-vViewPos.z, 0.01);
		float signedDiff = 1e6;
		bool  hasScene   = false;
		if (hasDepth > 0.5) {
			vec2 screenUV = (gl_FragCoord.xy - viewGeom.zw) * viewGeom.xy;
			float mapD = texture2D(mapDepthTex, screenUV).r;
			float modD = texture2D(modelDepthTex, screenUV).r;
			if (mapD <= 0.00005 || mapD >= 0.99995) { mapD = 1.0; }
			if (modD <= 0.00005 || modD >= 0.99995) { modD = 1.0; }
			float sceneD = min(mapD, modD);
			if (sceneD < 0.99995) {
				float sceneLinZ = GetLinearSceneDepth(screenUV, sceneD);
				signedDiff = sceneLinZ - fragLinZ;
				hasScene = true;
				if (useFBO > 0.5 && signedDiff < -0.15) {
					discard;
				}
			}
		}

		vec3 N = normalize(vWorldNormal);
		vec3 V = normalize(vWorldViewDir);
		vec3 LDir = normalize(vLocalDir);
		float NdotV = abs(dot(N, V));
		float fresnel = clamp(1.0 - NdotV, 0.0, 1.0);
		float seed = hash11(float(unitId));
		float tSec = timer * 13.33;

		// Preserve Zero-K's exact charge-color hue progression (blue -> orchid-magenta -> red, chicken green)
		vec3 rawTint = color1.rgb;
		float rawMax = max(max(rawTint.r, rawTint.g), max(rawTint.b, 0.01));
		vec3 vividTint = clamp(rawTint / rawMax, 0.0, 1.0);
		vec3 bodyCol = mix(vividTint, vec3(1.0), 0.22);
		vec3 edgeCol = mix(vividTint, vec3(1.0), 0.44);
		vec3 hotCore = mix(vividTint, vec3(1.0), 0.80);

		float chargeVis = clamp(color1.a / 0.22, 0.15, 1.30);

		// Unit-local azimuth & drifting discharge hotspots
		float localAng = atan(LDir.z, LDir.x);
		float ang01 = localAng / (2.0 * PI) + 0.5;
		vec2 hot = EvalHotspots(localAng, tSec, seed);
		// Natural Fresnel optical thickening: sides (3:30/8:30 grazing) read busier & brighter than bottom-center (6:00)
		float sideBoost = 0.58 + 0.62 * pow(fresnel, 1.8);
		float hotWide = clamp(hot.x * sideBoost, 0.0, 1.0);
		float hotPeak = clamp(hot.y * sideBoost, 0.0, 1.0);

		// 1. 3D Geodesic Hit Ripples (true spherical distance, zero polar/back distortion)
		float hitEnergy = 0.0;
		float hitWave = 0.0;
		float hitRing = 0.0;
		float hitCore = 0.0;
		for (int i = 0; i < MAX_POINTS; ++i) {
			if (i < hitPointCount) {
				vec3 imp = vec3(hitPoints[5 * i + 0], hitPoints[5 * i + 1], hitPoints[5 * i + 2]);
				float impLen = length(imp);
				float rawAoe = max(hitPoints[5 * i + 4], 0.0);
				if (impLen > 1e-4 && rawAoe > 0.001) {
					vec3 impDir = imp / impLen;
					float angDist = acos(clamp(dot(N, impDir), -1.0, 1.0));
					float mag = hitPoints[5 * i + 3];
					float aoeRad = rawAoe * 5.2;
					if (angDist < aoeRad) {
						float falloff = 1.0 - smoothstep(0.0, aoeRad, angDist);
						float strength = smoothstep(0.0, 0.045, rawAoe) * clamp(mag * 0.38, 0.0, 1.45);
						float ripples = pow(0.5 + 0.5 * sin(angDist * 34.0 - tSec * 18.0), 2.2);
						float spotR = max(aoeRad * 0.25, 0.02);
						float impactSpot = exp(-(angDist * angDist) / (2.0 * spotR * spotR)) * falloff;
						hitEnergy += falloff * strength;
						hitWave   += (falloff * ripples * 1.05 + impactSpot * 0.90) * strength;
						hitRing   += falloff * pow(ripples, 1.6) * strength;
						hitCore   += impactSpot * strength;
					}
				}
			}
		}
		hitEnergy = clamp(hitEnergy, 0.0, 1.50);
		hitWave   = clamp(hitWave, 0.0, 1.65);
		hitRing   = clamp(hitRing, 0.0, 1.50);
		hitCore   = clamp(hitCore, 0.0, 1.35);

		// 2. Seamless Conformal 3D Hexagonal Energy Lattice (~38 hexes around Aegis circumference)
		float nAround = floor(clamp(size * 0.1088, 14.0, 48.0) + 0.5);
		HexSample hexData = SphericalHex(N, nAround, tSec, seed, fresnel);
		float hexLine     = hexData.line;
		float hexHalo     = hexData.halo;
		float hexEdgeGlow = hexData.edgeGlow;
		float hexVert     = hexData.vert;
		float hexCell     = hexData.cell;
		float hexPattern  = (hexLine + hexHalo * GLOW_STRENGTH) * 0.968;

		float cellShimmer = 0.5 + 0.5 * sin(hexCell * 24.0 + tSec * 0.60 + seed * 12.0);

		// 3. Pinched Hotspot-Modulated Ground Seam + 3-Scale Screen-Pixel Bloom
		float seamCore  = 0.0;
		float seamMid   = 0.0;
		float seamAura  = 0.0;
		float splitCore = 0.0;
		float splitGlow = 0.0;
		float baseGrad  = 0.0;
		float baseTight = 0.0;
		float seamScale = clamp(size / 350.0, 0.32, 1.35);

		if (hasScene && signedDiff > -4.0 && signedDiff < 145.0 * seamScale) {
			float depthDiff = max(signedDiff, 0.0);

			// Bottom hex row footprints (world-scaled)
			baseTight = exp(-depthDiff / (24.0 * seamScale));
			baseGrad  = exp(-depthDiff / (62.0 * seamScale));

			// Convert depthDiff into screen pixels (clamped gradient avoids 1px spikes on building edges)
			float approxElmoPerPx = (2.0 * fragLinZ * viewGeom.y) / vProjY;
			float dGrad = clamp(length(vec2(dFdx(depthDiff), dFdy(depthDiff))),
			                    approxElmoPerPx * 0.55, approxElmoPerPx * 3.2);
			float seamPx = depthDiff / max(dGrad, 0.05);

			float zigFast = boltWavePer(ang01, 28.0, tSec * 0.07, seed * 31.0);
			float zigFine = boltWavePer(ang01, 64.0, -tSec * 0.11, seed * 71.0 + 9.0);
			float wobblePx = (zigFast * 1.45 + zigFine * 0.65) * mix(0.45, 1.55, hotWide);
			float dSeamPx = max(seamPx + wobblePx, 0.0);

			float buzz = 0.91 + 0.09 * sin(tSec * 24.0 + localAng * 13.0 + seed * 37.0);

			// 3-scale screen-pixel bloom
			float coreW = mix(0.85, 2.45, hotPeak);
			seamCore = exp(-(dSeamPx * dSeamPx) / (2.0 * coreW * coreW)) * mix(0.55, 1.28, hotPeak) * buzz;
			float midW = mix(2.4, 8.5, hotWide);
			seamMid = exp(-dSeamPx / midW) * mix(0.38, 1.15, hotWide) * buzz;
			float auraW = mix(6.5, HOTSPOT_AURA_PX, hotWide);
			seamAura = exp(-seamPx / auraW) * mix(0.10, 0.72, hotWide);

			// Hairline secondary split filament weaving just above the main contact wire
			float splitWave = 0.5 + 0.5 * boltWavePer(ang01, 22.0, -tSec * 0.08, seed * 43.0 + 3.0);
			float splitOffPx = mix(2.5, 11.5, splitWave * (0.35 + 0.65 * hotWide));
			float splitGate  = smoothstep(-0.10, 0.48, snoise(LDir * 4.5 + vec3(seed * 9.1, tSec * 0.22, -tSec * 0.16)))
			                 * mix(0.28, 1.00, hotWide);
			float dSplitPx = abs(seamPx - splitOffPx);
			splitCore = exp(-(dSplitPx * dSplitPx) / (2.0 * 0.72 * 0.72)) * splitGate;
			splitGlow = exp(-dSplitPx / 2.6) * splitGate;
		}

		// 4. Selective Bottom-Row Hex Edge & Vertex Conduction
		float climbNoise = snoise(LDir * 8.0 + vec3(0.0, -tSec * 1.05, seed * 7.3));
		float cellWave   = 0.42 + 0.36 * sin(hexCell * 25.1 + tSec * 2.1 + seed * 11.0) + 0.44 * climbNoise;
		float cellPath   = smoothstep(0.24, 0.90, cellWave);
		float hotDrive   = 0.06 + 1.15 * hotWide + 0.75 * hotPeak;
		float hexConduct = (baseTight * (0.35 + 0.65 * cellPath) + baseGrad * cellPath * 0.95) * hotDrive;

		// 5. Optional noisy recharge state (method == 2)
		float rechargeFlicker = 1.0;
		if (method == 2) {
			vec3 nv = N * 4.0 + vec3(0.0, -tSec * 0.45, seed * 5.0);
			rechargeFlicker = 0.75 + 0.35 * (1.0 - abs(snoise(nv))) * (1.0 + noiseLevel);
		}

		// 6. Combine into Premultiplied RGBA — Two-layer additive Fresnel rim with organic silhouette variation
		float rimWide  = pow(fresnel, RIM_WIDE_POWER)  * RIM_WIDE_GAIN;
		float rimTight = pow(fresnel, RIM_TIGHT_POWER) * RIM_TIGHT_GAIN;
		float rimNoise     = 0.80 + 0.20 * smoothNoise1DPer(ang01 * 12.0 + tSec * 0.10, 12.0, seed * 23.1);
		float limbElev     = clamp(LDir.y, 0.0, 1.0);
		float heightWeight = mix(1.18, 0.42, smoothstep(0.06, 0.90, limbElev));
		float hotLimbTie   = 1.0 + 0.35 * hotWide * (1.0 - smoothstep(0.10, 0.65, limbElev));
		float rimTightMod  = rimTight * rimNoise * heightWeight * hotLimbTie;
		float rimWideMod   = rimWide  * mix(1.04, 0.84, smoothstep(0.20, 0.95, limbElev));
		float fresnelSoft  = pow(fresnel, 2.5);

		vec3 rimWideCol     = mix(vividTint, vec3(0.92, 0.88, 1.00), 0.16) * 0.96;
		vec3 rimTightCol    = mix(rimWideCol, vec3(1.0), smoothstep(0.75, 0.99, fresnel));
		vec3 HEX_LINE_COLOR = mix(vividTint, vec3(0.93, 0.94, 0.95), HEX_COLOR_WHITE_MIX);

		if (isBackPass > 0.5) {
			vec3 backN = gl_FrontFacing ? -N : N;
			float backF = clamp(1.0 - abs(dot(backN, V)), 0.0, 1.0);
			float backGain = BACK_HEX_GAIN * mix(BACK_HEX_FRES_MIN, BACK_HEX_FRES_MAX, backF);
			vec3 backHexRgb = HEX_LINE_COLOR * (backGain * hexPattern);
			float backCond = hexLine * hexConduct * 0.40;

			vec3 seamRgb = rimWideCol * (rimWideMod * 0.08) + rimTightCol * (rimTightMod * 0.06)
			             + vividTint * (seamAura * 0.72 + seamMid * 0.75 + hexEdgeGlow * hexConduct * 0.22 + splitGlow * 0.62)
			             + edgeCol * (seamAura * 0.32 + seamMid * 0.60 + backCond * 0.55 + splitGlow * 0.34)
			             + hotCore * (seamMid * 0.55 + backCond * 0.42)
			             + vec3(1.0) * (seamCore * 0.92 + splitCore * 0.80);
			seamRgb += edgeCol * (hitWave * (0.22 + 0.55 * hexLine)) + hotCore * (hitCore * 0.45);
			seamRgb = seamRgb / (1.0 + 0.22 * max(seamRgb - vec3(1.15), vec3(0.0)));
			float seamA = clamp((rimWideMod * 0.06 + seamAura * 0.12 + seamMid * 0.16 + splitGlow * 0.08 + hitWave * 0.16) * chargeVis, 0.0, 0.30);

			vec3 rgb = (seamRgb + backHexRgb) * chargeVis * rechargeFlicker;
			float a  = (useFBO > 0.5) ? seamA : max(seamA, step(0.002, max(rgb.r, max(rgb.g, rgb.b))) * 0.005);
			gl_FragColor = vec4(rgb, a);
			return;
		}

		// Front hemisphere
		float glassBase = 0.008;
		float cellGlint = cellShimmer * (0.003 + 0.048 * fresnelSoft + 0.045 * seamAura);

		float frontPattern = hexPattern;
		if (method == 1) {
			float texLuma = texture2D(tex0, gl_TexCoord[0].xy * uvMul).a;
			frontPattern = mix(frontPattern, texLuma * (0.30 + 0.60 * fresnelSoft), 0.55);
		}
		float frontGain = FRONT_HEX_GAIN * mix(FRONT_HEX_FRES_MIN, FRONT_HEX_FRES_MAX, fresnel);
		vec3 frontHexRgb = HEX_LINE_COLOR * (frontGain * frontPattern);

		vec3 hazeCol = mix(vividTint, vec3(0.93, 0.96, 0.95), HAZE_COLOR_WHITE_MIX);
		vec3 hazeRgb = hazeCol * (HAZE_BASE + HAZE_FRES * fresnel);

		float hexEventBoost  = hexLine * (0.14 * seamAura + 1.55 * hitWave);
		float vertEventBoost = hexVert * (1.05 * hitRing);
		float condWire   = hexLine * hexConduct;
		float condSheath = hexEdgeGlow * hexConduct;
		float condVert   = hexVert * hexConduct;

		vec3 baseRgb = bodyCol * (glassBase + cellGlint + hitEnergy * 0.18)
		             + rimWideCol * rimWideMod
		             + rimTightCol * rimTightMod
		             + HEX_LINE_COLOR * (hexEventBoost * 0.98 + vertEventBoost * 0.36)
		             + vividTint * (seamAura * 0.95 + seamMid * 0.92 + condSheath * 0.62 + splitGlow * 0.90 + hexEdgeGlow * hitWave * 0.42)
		             + edgeCol * (seamAura * 0.36 + seamMid * 0.72 + condWire * 0.78 + condSheath * 0.24 + splitGlow * 0.40 + hitRing * (0.48 + 0.95 * hexLine))
		             + hotCore * (seamMid * 0.62 + condWire * 0.85 + condVert * 0.95 + hitCore * (0.55 + 0.90 * hexLine) + hitWave * 0.42 * hexLine)
		             + vec3(1.0) * (seamCore * 1.18 + splitCore * 1.10 + condWire * 0.45 + condVert * 0.72);
		baseRgb = baseRgb / (1.0 + 0.22 * max(baseRgb - vec3(1.18), vec3(0.0)));

		float alpha = clamp((0.008 + rimWideMod * 0.12 + rimTightMod * 0.08 + seamAura * 0.14 + seamMid * 0.16 + splitGlow * 0.08 + condSheath * 0.08 + hitEnergy * 0.20) * chargeVis, 0.0, 0.84);
		vec3 rgb = (baseRgb + frontHexRgb + hazeRgb) * chargeVis * rechargeFlicker;

		// Curved glass reflection ($reflection cubemap + Schlick Fresnel + smooth bottom fade)
		float heightFade = smoothstep(GLASS_BOT_START, min(GLASS_BOT_START + GLASS_BOT_SOFT, 1.0), clamp(LDir.y, 0.0, 1.0));
		vec3 R = reflect(-V, N);
		R = normalize(vec3(R.x, R.y + GLASS_ENV_TILT, R.z));
		vec3 envRaw = textureCube(reflectMap, R).rgb;
		float envLum = dot(envRaw, vec3(0.299, 0.587, 0.114));
		vec3 targetCol = mix(vividTint, vec3(1.0), GLASS_ENV_WHITE);
		vec3 envCol = mix(envRaw, targetCol * (envLum * 1.35 + 0.08), GLASS_TINT_MIX);
		float schlick = GLASS_FRES_F0 + (1.0 - GLASS_FRES_F0) * pow(fresnel, GLASS_FRES_POW);
		float reflW = clamp(schlick * GLASS_ENV_GAIN * chargeVis * heightFade, 0.0, 0.90);

		// Premultiplied OVER (algebraically identical to mix(dst, envCol, reflW) under emissive rgb/alpha)
		rgb   = rgb   + envCol * (reflW * (1.0 - alpha));
		alpha = alpha + reflW  * (1.0 - alpha);
		float outA = (useFBO > 0.5) ? alpha : max(alpha, step(0.002, max(rgb.r, max(rgb.g, rgb.b))) * 0.005);
		gl_FragColor = vec4(rgb, outA);
	}
]]

local compVsCode = [[
#version 120
	void main() {
		gl_Position = vec4(gl_Vertex.xy, 0.0, 1.0);
	}
]]

local compFsCode = [[
#version 120
	uniform sampler2D shieldTex;
	uniform vec4 viewGeom;

	void main() {
		vec2 uv = (gl_FragCoord.xy - viewGeom.zw) * viewGeom.xy;
		vec4 s = texture2D(shieldTex, uv);
		if (s.a < 0.001 && max(s.r, max(s.g, s.b)) < 0.002) {
			discard;
		}
		gl_FragColor = s;
	}
]]

local function ListToString(defs)
	local result = ""
	for _, line in ipairs(defs) do
		result = result .. "\t" .. line .. "\n"
	end
	return result
end

local function AppendCfgDefs(defs, tbl)
	for k, v in pairs(tbl) do
		if k == "HOTSPOT_COUNT" then
			defs[#defs + 1] = string.format("#define %s %d", k, v)
		elseif type(v) == "number" then
			defs[#defs + 1] = string.format("#define %s %.4f", k, v)
		end
	end
end

function ShieldSphereColorHQParticle:Initialize()
	local commonDefs = {
		"#version 120",
	}
	if Platform and Platform.glSupportClipSpaceControl then
		commonDefs[#commonDefs + 1] = "#define DEPTH_CLIP01 1"
	end

	local fsDefs = {
		string.format("#define MAX_POINTS %d", MAX_POINTS),
	}
	AppendCfgDefs(fsDefs, CFG)

	local vsCodeEff = string.gsub(vsCode, "____VS_CODE_DEFS_____", ListToString(commonDefs))
	local fsCodeEff = string.gsub(fsCode, "____FS_CODE_DEFS_____", ListToString(commonDefs) .. ListToString(fsDefs))
	shieldShader = gl.CreateShader({
		vertex = vsCodeEff,
		fragment = fsCodeEff,
		uniformInt = {
			tex0 = 0,
			mapDepthTex = 1,
			modelDepthTex = 2,
			reflectMap = 3,
		},
	})

	local shLog = gl.GetShaderLog()
	if (string.len(shLog or "") > 0) then
		print(PRIO_MAJOR, "LUPS->Shield: shader warnings & errors:\n" .. shLog)
	end
	if (shieldShader == nil) then
		return false
	end

	timerUniform                 = gl.GetUniformLocation(shieldShader, 'timer')
	viewInvUniform               = gl.GetUniformLocation(shieldShader, 'viewMatrixI')
	invProjUniform               = gl.GetUniformLocation(shieldShader, 'invProjMatrix')
	viewGeomUniform              = gl.GetUniformLocation(shieldShader, 'viewGeom')
	hasDepthUniform              = gl.GetUniformLocation(shieldShader, 'hasDepth')
	fboState.useFboLoc           = gl.GetUniformLocation(shieldShader, 'useFBO')
	isBackPassUniform            = gl.GetUniformLocation(shieldShader, 'isBackPass')
	methodUniform                = gl.GetUniformLocation(shieldShader, 'method')

	color1Uniform                = gl.GetUniformLocation(shieldShader, 'color1')
	shieldPosUniform             = gl.GetUniformLocation(shieldShader, 'pos')
	shieldSizeUniform            = gl.GetUniformLocation(shieldShader, 'size')
	shieldRechargingNoiseUniform = gl.GetUniformLocation(shieldShader, 'noiseLevel')
	uvMulUniform                 = gl.GetUniformLocation(shieldShader, 'uvMul')
	unitIdUniform                = gl.GetUniformLocation(shieldShader, 'unitId')

	hitPointCountUniform         = gl.GetUniformLocation(shieldShader, 'hitPointCount')
	hitPointsUniform             = gl.GetUniformLocation(shieldShader, 'hitPoints')

	-- Fullscreen composite shader for GL_MAX capped-stacking offscreen shield FBO
	fboState.compShader = gl.CreateShader({
		vertex = compVsCode,
		fragment = compFsCode,
		uniformInt = {
			shieldTex = 0,
		},
	})
	local compLog = gl.GetShaderLog()
	if (string.len(compLog or "") > 0) then
		print(PRIO_MAJOR, "LUPS->ShieldComposite: shader warnings & errors:\n" .. compLog)
	end
	if fboState.compShader then
		fboState.compViewGeomLoc = gl.GetUniformLocation(fboState.compShader, 'viewGeom')
		fboState.quadList = gl.CreateList(function()
			gl.BeginEnd(GL.QUADS, function()
				gl.Vertex(-1, -1)
				gl.Vertex( 1, -1)
				gl.Vertex( 1,  1)
				gl.Vertex(-1,  1)
			end)
		end)
	end

	deferredDepthOK = (Spring.GetConfigInt("AllowDeferredMapRendering", 1) ~= 0)
		and (Spring.GetConfigInt("AllowDeferredModelRendering", 1) ~= 0)

	sphereList = {
		huge   = gl.CreateList(DrawSphere, 0, 0, 0, 1, 140),
		large  = gl.CreateList(DrawSphere, 0, 0, 0, 1, 60),
		medium = gl.CreateList(DrawSphere, 0, 0, 0, 1, 50),
		small  = gl.CreateList(DrawSphere, 0, 0, 0, 1, 40),
	}
end

function ShieldSphereColorHQParticle:Finalize()
	DestroyShieldFBO()
	if fboState.compShader then
		gl.DeleteShader(fboState.compShader)
		fboState.compShader = nil
	end
	if fboState.quadList then
		gl.DeleteList(fboState.quadList)
		fboState.quadList = nil
	end
	if shieldShader then
		gl.DeleteShader(shieldShader)
	end
	for _, list in pairs(sphereList) do
		gl.DeleteList(list)
	end
end

-----------------------------------------------------------------------------------------------------------------
-----------------------------------------------------------------------------------------------------------------

function ShieldSphereColorHQParticle:CreateParticle()
	self.dieGameFrame = Spring.GetGameFrame() + self.life
	InitShieldColors(self)
end

-----------------------------------------------------------------------------------------------------------------
-----------------------------------------------------------------------------------------------------------------

function ShieldSphereColorHQParticle:Update()
end

-- used if repeatEffect=true;
function ShieldSphereColorHQParticle:ReInitialize()
	self.dieGameFrame = self.dieGameFrame + self.life
end

function ShieldSphereColorHQParticle.Create(Options)
	local newObject = MergeTable(Options, ShieldSphereColorHQParticle.Default)
	setmetatable(newObject, ShieldSphereColorHQParticle)	-- make handle lookup
	newObject:CreateParticle()
	return newObject
end

function ShieldSphereColorHQParticle:Destroy()
end

-----------------------------------------------------------------------------------------------------------------
-----------------------------------------------------------------------------------------------------------------

return ShieldSphereColorHQParticle
