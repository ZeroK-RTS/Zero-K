-- ShieldSphereColorHQHex: linked hex / plasma / organic chicken shield domes (LUPS particle class)
--
-- FILE MAP (search for "SECTION n")
--   1  Config       live uCfg[] sliders, GG hooks
--   2  State        constants and grouped state tables
--   3  GL helpers   textures, FBOs, sky/noise bakes
--   4  Shield prep  hotspots, neighbor packing, per-shield constants
--   5  Pipeline     BeginDraw -> Draw (queue only) -> EndDraw (all rendering)
--   6  Shaders      shield VS/FS, composite, depth resolve, sky bake, noise bake
--   7  Lifecycle    Initialize / Finalize / Create
--
-- FRAME FLOW (EndDraw)
--   UpdateFrameState -> CollectVisibleBuckets -> bake LUTs if stale
--     FBO:    ResolveSceneDepth -> BuildDisjointGroups -> DrawFboGroup (GL_MAX, then composite)
--     no FBO: DrawFallbackNoFbo
--
-- Lua 5.1 allows 60 upvalues per function. Keep state in the grouped tables below;
-- do not split their fields into top-level locals.

local ShieldSphereColorHQHexParticle = {}
ShieldSphereColorHQHexParticle.__index = ShieldSphereColorHQHexParticle

local sphereList = {}
local deferredDepthOK = false

-----------------------------------------------------------------------------------------------------------------
-- SECTION 1: Config (live uCfg[] sliders & GG hooks)
-----------------------------------------------------------------------------------------------------------------

local paramDefs = VFS.Include("LuaRules/Configs/shield_hex_params.lua")
local cfgState = {
	params  = paramDefs.PARAMS,
	byKey   = paramDefs.BY_KEY,
	arr     = {},
	version = 1,
}
for i = 1, #cfgState.params do
	cfgState.arr[i] = cfgState.params[i].default
end

local function CfgValue(key, fallback)
	local p = cfgState.byKey[key]
	return p and cfgState.arr[p.index] or fallback
end

local function SetShieldHexParam(key, val)
	local p = cfgState.byKey[key]
	if not p or type(val) ~= "number" then
		return false
	end
	if val < p.min then val = p.min end
	if val > p.max then val = p.max end
	if p.isInt then
		val = math.floor(val + 0.5)
	end
	cfgState.arr[p.index] = val
	cfgState.version = cfgState.version + 1
	return true
end

local function ResetShieldHexParams()
	local params = cfgState.params
	for i = 1, #params do
		cfgState.arr[i] = params[i].default
	end
	cfgState.version = cfgState.version + 1
end

local function DumpShieldHexParams()
	local params = cfgState.params
	local lines = { "[ShieldHex] Current visual parameters:" }
	for i = 1, #params do
		local p = params[i]
		local v = cfgState.arr[i]
		local changed = (math.abs(v - p.default) > 1e-6) and " -- modified" or ""
		if p.isInt then
			lines[#lines + 1] = string.format("\t%-22s = %d,%s", p.key, math.floor(v + 0.5), changed)
		else
			lines[#lines + 1] = string.format("\t%-22s = %.4f,%s", p.key, v, changed)
		end
	end
	Spring.Echo(table.concat(lines, "\n"))
end

local function GetShieldHexPopConfig()
	local enabled  = CfgValue("POP_ENABLED", 1) >= 0.5
	local duration = CfgValue("POP_DURATION", 0.50)
	return enabled, duration
end

function ShieldSphereColorHQHexParticle.GetInfo()
	return {
		name		= "ShieldSphereColorHQHex",
		backup		= "ShieldSphereColor", -- fallback when shaders or FBOs are unsupported
		desc		= "High-quality forcefield shield dome (3D hex lattice, roiling plasma, and organic chicken bio-membrane) with per-fragment Fresnel, ground contact seam, per-fragment Air LOS clip, per-allyTeam semi-fused GL_MAX stacking, and collapse animations",

		layer		= -23,

		-- gfx requirements (noiseTex & skyEnvTex LUTs require FBO support)
		fbo			= true,
		shader		= true,
		rtt			= false,
		ctt			= false,
	}
end

ShieldSphereColorHQHexParticle.Default = {
	pos                  = {0, 0, 0},
	layer                = -23,
	life                 = math.huge,
	size                 = 10,
	margin               = 1,
	rechargeDelay        = 0,
	onHitTransitionTime  = 10,
	rechargeSpinupTime   = 20,
	startOfRechargeDelay = -999999,
	isPlasma             = false,
	isOrganic            = false,
	noFuse               = false,
	isPop                = false,
	popStartSec          = 0,
	popDuration          = 0.50,
	colormap1            = { {0, 0, 0, 0} },
	colormap2            = { {0, 0, 0, 0} },
	repeatEffect         = false,
	shieldSize           = "large",
}

-----------------------------------------------------------------------------------------------------------------
-- SECTION 2: State (constants & grouped state tables)
-----------------------------------------------------------------------------------------------------------------

-- Variant index = 0..11: (hasPop ? 6 : 0) + surfOffset (0=hex, 2=plasma, 4=organic) + (isBack ? 1 : 0)
local VARIANT_BACK     = 1
local VARIANT_PLASMA   = 2
local VARIANT_POP      = 6
local LAST_VARIANT     = 11

local MAX_POINTS       = 8    -- hit points: (dx, dy, dz, mag, aoe) each
local MAX_NEIGHBORS    = 32   -- must equal 4 * number of nbrM* uniforms in fsCode
local MAX_HOTSPOTS     = 8    -- (cosA, sinA, breath) each
local UNIFORM_FLOAT    = 2    -- gl.UniformArray type id for float arrays
local CHARGE_ALPHA_REF = 0.22 -- colormap alpha that counts as fully charged

local glCallList = gl.CallList
local spGetViewGeometry = (Spring.Orig or {}).GetViewGeometry or Spring.GetViewGeometry
local spGetGameSecondsInterpolated = Spring.GetGameSecondsInterpolated

local GL_ONE                   = GL.ONE
local GL_SRC_ALPHA             = GL.SRC_ALPHA
local GL_ONE_MINUS_SRC_ALPHA   = GL.ONE_MINUS_SRC_ALPHA
local GL_GREATER               = GL.GREATER
local GL_LEQUAL                = GL.LEQUAL
local GL_ALWAYS                = GL.ALWAYS
local GL_RGBA8                 = 0x8058
local GL_RGBA16F_ARB           = 0x881A
local GL_RG16F                 = 0x822F
local GL_DEPTH_COMPONENT24     = 0x81A6
local GL_COLOR_ATTACHMENT0_EXT = 0x8CE0
local GL_FUNC_ADD              = GL.FUNC_ADD or 0x8006
local GL_MAX                   = GL.MAX or 0x8008

local shaderState = {
	variants = {},
}

local fboState = {
	fbo = nil, tex = nil, depthTex = nil, linTex = nil, depthFbo = nil,
	w = 0, h = 0, failed = false,
	compShader = nil, compViewGeomLoc = nil, quadList = nil,
	depthShader = nil, depthViewGeomLoc = nil, depthProjZLoc = nil,
	skyFbo = nil, skyTex = nil, skyShader = nil, skySunLoc = nil,
	skyFailed = false, skySx = nil, skySy = nil, skySz = nil,
	noiseFbo = nil, noiseTex = nil, noiseShader = nil, noiseFailed = false,
	invW = 1, invH = 1, vpx = 0, vpy = 0, vsx = 1, vsy = 1,
}

-- Per-fragment Air LOS masking state ($info:airlos, enemy shields only)
local airLosState = {
	invMapX = 1.0, invMapZ = 1.0,
	fullView = false, myAllyTeam = -1,
	getSpec = Spring.GetSpectatingState,
	getMyAlly = Spring.GetMyAllyTeamID,
	getUnitAlly = Spring.GetUnitAllyTeam,
}

-- Per-allyTeam deferred batching & 3D semi-fusion state
local fuseState = {
	getSun = gl.GetSun,
	getMatrixData = gl.GetMatrixData,
	getCamPos = Spring.GetCameraPosition,
	scissor = gl.Scissor,
	byAlly = {},
	allyOrder = {},
	listPool = {},
	pool = {},
	poolUsed = 0,
	hitArr = {},
	nbrCand = {}, -- exact-length array for table.sort
	nbrPool = {}, -- reusable records referenced by nbrCand
	varBatches = { [0] = {}, {}, {}, {}, {}, {}, {}, {}, {}, {}, {}, {} },
	bucketRects = {},
	groups = {},
	getUnitViewPos = Spring.GetUnitViewPosition,
	getUnitPos = Spring.GetUnitPosition,
	getUnitMat = Spring.GetUnitTransformMatrix,
	getUnitShieldState = Spring.GetUnitShieldState,
	getUnitIsStunned = Spring.GetUnitIsStunned,
	getUnitRulesParam = Spring.GetUnitRulesParam,
	isSphereInView = Spring.IsSphereInView,
	pushMatrix = gl.PushMatrix,
	popMatrix = gl.PopMatrix,
	translate = gl.Translate,
	sort = table.sort,
}

-- Values constant for one EndDraw; BeginDraw sets useFbo and timeSec
local frameState = {}

local function LuaHash11(p)
	local p3 = (p * 443.8975) % 1.0
	local d = 3.0 * p3 * (p3 + 19.19)
	p3 = p3 + d
	return (2.0 * p3 * p3) % 1.0
end

local function SortBucketKey(a, b)
	local ta, tb = type(a), type(b)
	if ta == tb then
		return a < b
	end
	return ta == "number"
end

local function SortNbrDesc(a, b)
	return a.score > b.score
end

-- Exact screen-space bounding interval along one camera axis for a sphere (Mara & McGuire)
local function AxisBounds(a, d, r, p)
	local l2 = a * a + d * d
	if l2 <= r * r then
		return -1.0, 1.0
	end
	local th = math.atan2(a, d)
	local al = math.asin(r / math.sqrt(l2))
	local lo = math.max(-1.52, math.min(1.52, th - al))
	local hi = math.max(-1.52, math.min(1.52, th + al))
	return math.max(-1.0, math.min(1.0, p * math.tan(lo))),
	       math.max(-1.0, math.min(1.0, p * math.tan(hi)))
end

-----------------------------------------------------------------------------------------------------------------
-- SECTION 3: GL helpers (textures, FBOs, sky/noise bakes)
-----------------------------------------------------------------------------------------------------------------

local function CreateTex2D(w, h, format, filter, wrap)
	return gl.CreateTexture(w, h, {
		target = GL.TEXTURE_2D,
		format = format,
		border = false,
		min_filter = filter,
		mag_filter = filter,
		wrap_s = wrap,
		wrap_t = wrap,
	})
end

local function FreeTexture(tex)
	if tex and gl.DeleteTexture then gl.DeleteTexture(tex) end
end

local function FreeFBO(fbo)
	if fbo and gl.DeleteFBO then gl.DeleteFBO(fbo) end
end

local function FreeShader(prog)
	if prog and gl.DeleteShader then gl.DeleteShader(prog) end
end

-- Returns a complete FBO, or nil with nothing leaked. depthTex is optional.
local function CreateValidFBO(colorTex, depthTex)
	if not colorTex then
		return nil
	end
	local fbo = gl.CreateFBO({
		color0 = colorTex,
		depth = depthTex,
		drawbuffers = { GL_COLOR_ATTACHMENT0_EXT },
	})
	if fbo and gl.IsValidFBO(fbo) then
		return fbo
	end
	FreeFBO(fbo)
	return nil
end

-- State the rest of the LUPS transparent pass expects
local function RestoreLupsState()
	gl.UseShader(0)
	gl.Culling(false)
	gl.DepthMask(false)
	gl.DepthTest(true)
	gl.AlphaTest(GL_GREATER, 0)
	gl.Blending(GL_SRC_ALPHA, GL_ONE_MINUS_SRC_ALPHA)
end

local function DestroyShieldFBO()
	FreeFBO(fboState.fbo)
	FreeFBO(fboState.depthFbo)
	FreeTexture(fboState.tex)
	FreeTexture(fboState.depthTex)
	FreeTexture(fboState.linTex)
	fboState.fbo, fboState.depthFbo = nil, nil
	fboState.tex, fboState.depthTex, fboState.linTex = nil, nil, nil
	fboState.w, fboState.h = 0, 0
end

-- Two FBOs share depthTex: depthFbo writes it once per frame, the shield FBO only tests it.
-- linTex must stay off the shield FBO because the shield shader samples it (feedback loop).
local function CreateDepthTargets(vsx, vsy, colorTex)
	if not fboState.depthShader then
		return nil
	end
	local depthTex = CreateTex2D(vsx, vsy, GL_DEPTH_COMPONENT24, GL.NEAREST, GL.CLAMP_TO_EDGE)
	if not depthTex then
		return nil
	end
	local linTex = CreateTex2D(vsx, vsy, GL_RG16F, GL.NEAREST, GL.CLAMP_TO_EDGE)
	local depthFbo = CreateValidFBO(linTex, depthTex)
	if not depthFbo then
		-- Some older drivers cannot render to RG16F
		FreeTexture(linTex)
		linTex = CreateTex2D(vsx, vsy, GL_RGBA16F_ARB, GL.NEAREST, GL.CLAMP_TO_EDGE)
		depthFbo = CreateValidFBO(linTex, depthTex)
	end
	local fbo = depthFbo and CreateValidFBO(colorTex, depthTex)
	if not fbo then
		FreeFBO(depthFbo)
		FreeTexture(linTex)
		FreeTexture(depthTex)
		return nil
	end
	return fbo, depthFbo, depthTex, linTex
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

	local tex = CreateTex2D(vsx, vsy, GL_RGBA8, GL.NEAREST, GL.CLAMP_TO_EDGE)
	if not tex then
		fboState.failed = true
		return false
	end

	-- Preferred: Early-Z + 1-fetch depth. Otherwise color only; the shader reads the gbuffer depths.
	local fbo, depthFbo, depthTex, linTex = CreateDepthTargets(vsx, vsy, tex)
	fbo = fbo or CreateValidFBO(tex)
	if not fbo then
		FreeTexture(tex)
		fboState.failed = true
		return false
	end

	fboState.fbo, fboState.depthFbo = fbo, depthFbo
	fboState.tex, fboState.depthTex, fboState.linTex = tex, depthTex, linTex
	fboState.w, fboState.h = vsx, vsy
	return true
end

local function DestroySkyEnvFBO()
	FreeFBO(fboState.skyFbo)
	FreeTexture(fboState.skyTex)
	fboState.skyFbo, fboState.skyTex = nil, nil
	fboState.skySx, fboState.skySy, fboState.skySz = nil, nil, nil
end

local function DestroyNoiseTexFBO()
	FreeFBO(fboState.noiseFbo)
	FreeTexture(fboState.noiseTex)
	fboState.noiseFbo, fboState.noiseTex = nil, nil
end

local function CanBake(shader)
	return shader and fboState.quadList and gl.CreateFBO and gl.ActiveFBO and gl.IsValidFBO
end

-- Bakes use gl.ActiveFBO because it sets the viewport to the FBO size (gl.Viewport does not
-- exist in Spring). Screen-size passes use the cheaper gl.RawBindFBO.
local function BakeQuad(fbo, shader, sunLoc, lx, ly, lz)
	gl.ActiveFBO(fbo, function()
		gl.DepthTest(false)
		gl.DepthMask(false)
		gl.AlphaTest(false)
		gl.Blending(false)
		gl.Culling(false)
		gl.UseShader(shader)
		if sunLoc then
			gl.Uniform(sunLoc, lx, ly, lz)
		end
		glCallList(fboState.quadList)
		gl.UseShader(0)
	end)
	RestoreLupsState()
end

-- GL.LINEAR without mipmaps is REQUIRED for both LUTs:
--  * lookups happen after non-uniform returns, where implicit derivatives are undefined
--  * noise UVs jump at every z slice and sky UVs jump at octahedral folds; with mipmaps those
--    jumps would select tiny mips and draw visible seams
local function CreateBakeTarget(size, wrap)
	local tex = CreateTex2D(size, size, GL_RGBA8, GL.LINEAR, wrap)
	local fbo = CreateValidFBO(tex)
	if not fbo then
		FreeTexture(tex)
		return nil
	end
	return tex, fbo
end

local function EnsureSkyEnvBaked(lx, ly, lz)
	if fboState.skyFailed or not CanBake(fboState.skyShader) then
		return false
	end
	if fboState.skyTex and fboState.skySx then
		local diff = math.abs(lx - fboState.skySx) + math.abs(ly - fboState.skySy) + math.abs(lz - fboState.skySz)
		if diff < 0.005 then
			return true
		end
	end
	if not fboState.skyTex then
		fboState.skyTex, fboState.skyFbo = CreateBakeTarget(128, GL.CLAMP_TO_EDGE)
		if not fboState.skyTex then
			fboState.skyFailed = true -- the shader falls back to SkyEnv() per pixel
			return false
		end
	end
	BakeQuad(fboState.skyFbo, fboState.skyShader, fboState.skySunLoc, lx, ly, lz)
	fboState.skySx, fboState.skySy, fboState.skySz = lx, ly, lz
	return true
end

local function EnsureNoiseTexBaked()
	if fboState.noiseTex then
		return true
	end
	if fboState.noiseFailed or not CanBake(fboState.noiseShader) then
		return false
	end
	fboState.noiseTex, fboState.noiseFbo = CreateBakeTarget(256, GL.REPEAT)
	if not fboState.noiseTex then
		fboState.noiseFailed = true
		print(PRIO_MAJOR, "LUPS->ShieldNoiseBake: FBO creation failed, shield noise will be flat")
		return false
	end
	BakeQuad(fboState.noiseFbo, fboState.noiseShader)
	return true
end

function ShieldSphereColorHQHexParticle.ViewResize(vsx, vsy)
	if fboState.w ~= vsx or fboState.h ~= vsy then
		DestroyShieldFBO()
	end
end

function ShieldSphereColorHQHexParticle:Visible()
	return self.visibleToMyAllyTeam
end

-----------------------------------------------------------------------------------------------------------------
-- SECTION 4: Shield prep (per-frame state, hotspots, neighbor packing, per-shield constants)
-----------------------------------------------------------------------------------------------------------------

-- Normalized light direction for the curved-glass sky reflection and specular highlight.
-- The elevation floor keeps the highlight on the upper dome when the map sun is low.
local function ComputeSunLightDir()
	local sx, sy, sz
	if fuseState.getSun then
		sx, sy, sz = fuseState.getSun("pos")
	end
	if not sx or (sx == 0 and sy == 0 and sz == 0) then
		sx, sy, sz = 0.45, 0.80, 0.38
	end
	local horiz = math.sqrt(sx * sx + sz * sz)
	local hx = (horiz > 1e-4) and (sx / horiz) or 0.75
	local hz = (horiz > 1e-4) and (sz / horiz) or 0.66
	local lx, ly, lz = hx * 0.68, math.max(sy, 0.48), hz * 0.68
	local len = math.sqrt(lx * lx + ly * ly + lz * lz)
	return lx / len, ly / len, lz / len
end

local function UpdateFrameState()
	local f = frameState
	f.sunLx, f.sunLy, f.sunLz = ComputeSunLightDir()

	local camX, camY, camZ = fuseState.getCamPos()
	f.camX, f.camY, f.camZ = camX or 0, camY or 0, camZ or 0

	local c1, c2, c3, _, c5, c6, c7, _, c9, c10, c11, _, c13, c14, c15 = fuseState.getMatrixData("camera")
	local p1, _, _, _, _, p6, _, _, p9, p10, p11, p12, _, _, p15, p16 = fuseState.getMatrixData("projection")
	f.c1, f.c5, f.c9,  f.c13 = c1, c5, c9,  c13
	f.c2, f.c6, f.c10, f.c14 = c2, c6, c10, c14
	f.c3, f.c7, f.c11, f.c15 = c3, c7, c11, c15
	f.p1, f.p6 = p1, p6

	-- linearZ = (pZ3 + pZ4 * ndc) / (pZ1 + pZ2 * ndc)
	f.pZ1, f.pZ2, f.pZ3, f.pZ4 = -(p11 or -1.0), p12 or -1.0, -(p15 or -1.0), p16 or 0.0
	f.projY = math.max(math.abs(p6 or 1.0), 0.1)

	-- AxisBounds() is only valid for a symmetric perspective projection
	f.canScissor = f.useFbo and (fuseState.scissor ~= nil) and (c1 ~= nil) and (p1 ~= nil) and (p6 ~= nil)
		and (math.abs(p1) > 1e-4) and (math.abs(p6) > 1e-4)
		and (math.abs(p9 or 0) < 1e-3) and (math.abs(p10 or 0) < 1e-3)
		and (math.abs((p12 or 0) + 1.0) < 1e-3) and (math.abs(p16 or 0) < 1e-3)
	f.useResolvedDepth = f.useFbo and (fboState.depthFbo ~= nil)

	f.hsCount      = math.max(0, math.min(MAX_HOTSPOTS, math.floor(CfgValue("HOTSPOT_COUNT", 6) + 0.5)))
	f.hexSize      = math.max(CfgValue("HEX_SIZE", 1.0), 0.20)
	f.hexSizeSmall = math.max(CfgValue("HEX_SIZE_SMALL", 1.0), 0.20)
	f.nMin         = math.max(CfgValue("HEX_N_AROUND_MIN", 14), 6)
	f.nMax         = math.max(CfgValue("HEX_N_AROUND_MAX", 96), f.nMin)
end

-- Precomputes drifting perimeter discharge hotspots as (cosA, sinA, breath) triples in e.hotArr
local function UpdateHotspots(e)
	local hsCount, tSec, seed = frameState.hsCount, frameState.timeSec, e.seed
	local hotArr = e.hotArr
	if not hotArr then
		hotArr = {}
		e.hotArr = hotArr
	end
	if hsCount == 0 then
		return
	end
	local stepAng = (2.0 * math.pi) / hsCount
	local idx = 0
	for i = 0, hsCount - 1 do
		local baseA = i * stepAng + seed * 6.283185 + (LuaHash11(i * 17.3 + seed * 11.0) - 0.5) * stepAng * 0.45
		local nodeA = baseA + 0.24 * math.sin(tSec * (0.18 + i * 0.04) + i * 2.1 + seed * 19.0)
		local sVal  = 0.5 + 0.5 * math.sin(tSec * (0.48 + i * 0.11) + i * 3.7 + seed * 29.0)
		hotArr[idx + 1] = math.cos(nodeA)
		hotArr[idx + 2] = math.sin(nodeA)
		hotArr[idx + 3] = 0.25 + 0.75 * (sVal ^ 1.6)
		idx = idx + 3
	end
	-- gl.UniformArray uploads #table values, so stale tail entries must go
	for i = #hotArr, idx + 1, -1 do
		hotArr[i] = nil
	end
end

-- Fills fuseState.nbrCand with overlapping shields, ranked by buried surface fraction of e; returns capped count
local function CollectNeighbors(e, allyList, selfIdx)
	local cand, pool = fuseState.nbrCand, fuseState.nbrPool
	local count = 0
	local r = e.size
	local fuseBlend = math.max(5.0, math.min(22.0, r * 0.045))
	for j = 1, #allyList do
		local o = allyList[j]
		if j ~= selfIdx and not o.noFuse then
			local dx, dy, dz = o.cx - e.cx, o.cy - e.cy, o.cz - e.cz
			local distSq = dx * dx + dy * dy + dz * dz
			local sumR = r + o.size
			if distSq < sumR * sumR then
				local dist = math.sqrt(distSq)
				-- Skip smaller shields strictly inside e (outside fuseBlend of e's shell):
				-- they can never bury or intersect e, so keeping them out prevents clusters of
				-- small mobile shields from evicting actual overlapping large domes.
				local strictlyInside = (r > o.size) and (dist + o.size <= r - fuseBlend)
				-- Coincident shields would hide each other; the larger (or lower unitID) one stays visible
				local skipCoincident = (distSq < 4.0) and (
					o.size < r - 1.0 or (math.abs(o.size - r) <= 1.0 and o.unit > e.unit)
				)
				if not strictlyInside and not skipCoincident then
					local score
					if dist + r <= o.size then
						-- o completely encloses e: highest priority
						score = 2.0 + (o.size - dist - r) * 0.001
					elseif dist + o.size > r then
						-- Exact spherical-cap fraction of e's surface buried inside o, in (0, 1)
						score = (o.size * o.size - (r - dist) * (r - dist)) / (4.0 * r * dist)
					else
						-- Non-protruding shield grazing e's inner wall within fuseBlend: lowest priority
						score = -(r - dist - o.size) / fuseBlend
					end
					count = count + 1
					local c = pool[count]
					if not c then
						c = {}
						pool[count] = c
					end
					c.o = o
					c.score = score
					cand[count] = c
				end
			end
		end
	end
	for i = #cand, count + 1, -1 do
		cand[i] = nil
	end
	if count > 1 then
		fuseState.sort(cand, SortNbrDesc)
	end
	return math.min(count, MAX_NEIGHBORS)
end

-- Each mat4 holds 4 neighbors as columns: [0] = cx, [1] = cy, [2] = cz, [3] = radius
local function PackNeighbors(e, allyList, selfIdx)
	e.nbrBlocks = 0
	if e.noFuse or #allyList <= 1 then
		return
	end
	local count = CollectNeighbors(e, allyList, selfIdx)
	if count == 0 then
		return
	end
	local cand = fuseState.nbrCand
	local nbrM = e.nbrM
	if not nbrM then
		nbrM = { {}, {}, {}, {}, {}, {}, {}, {} }
		e.nbrM = nbrM
	end
	e.nbrBlocks = math.ceil(count / 4)
	for b = 1, e.nbrBlocks do
		local m = nbrM[b]
		for slot = 1, 4 do
			local idx = (b - 1) * 4 + slot
			local o = (idx <= count) and cand[idx].o or nil
			m[slot]      = o and o.cx or 0.0
			m[4 + slot]  = o and o.cy or 0.0
			m[8 + slot]  = o and o.cz or 0.0
			m[12 + slot] = o and o.size or -1e6 -- empty slot: distance > 1e6, never the minimum
		end
	end
end

local function PrepareShieldPerDraw(e, allyList, selfIdx)
	local f = frameState
	local size = e.size
	e.seed = LuaHash11(e.unit or 0)

	local tW = math.max(0.0, math.min(1.0, (size - 140.0) / 120.0))
	local largeW = tW * tW * (3.0 - 2.0 * tW)
	local hexSizeEff = f.hexSizeSmall + (f.hexSize - f.hexSizeSmall) * largeW
	local baseNAround = math.max(size * 0.1088, 14.0)
	-- Must be an integer, or the lattice does not close at the longitude wrap
	e.nAround   = math.floor(math.max(f.nMin, math.min(f.nMax, baseNAround / hexSizeEff)) + 0.5)
	e.chargeVis = math.max(0.0, math.min(1.20, e.c4 / CHARGE_ALPHA_REF))
	e.seamScale = math.max(0.32, math.min(1.35, size / 350.0))

	local rawMax = math.max(e.c1, e.c2, e.c3, 0.01)
	e.vr = math.max(0.0, math.min(1.0, e.c1 / rawMax))
	e.vg = math.max(0.0, math.min(1.0, e.c2 / rawMax))
	e.vb = math.max(0.0, math.min(1.0, e.c3 / rawMax))

	UpdateHotspots(e)
	PackNeighbors(e, allyList, selfIdx)
end

-----------------------------------------------------------------------------------------------------------------
-- SECTION 5: Pipeline (BeginDraw -> Draw queue -> EndDraw)
-----------------------------------------------------------------------------------------------------------------

local function BindVariantFrameUniforms(v)
	local loc, f = v.loc, frameState
	gl.UseShader(v.prog)
	if loc.timeSec then gl.Uniform(loc.timeSec, f.timeSec) end
	if loc.projZ then gl.Uniform(loc.projZ, f.pZ1, f.pZ2, f.pZ3, f.pZ4) end
	if loc.camPos then gl.Uniform(loc.camPos, f.camX, f.camY, f.camZ) end
	if loc.projY then gl.Uniform(loc.projY, f.projY) end
	if loc.viewGeom then gl.Uniform(loc.viewGeom, fboState.invW, fboState.invH, fboState.vpx, fboState.vpy) end
	if loc.useFbo then gl.Uniform(loc.useFbo, f.useFbo and 1.0 or 0.0) end
	if loc.useResolvedDepth then gl.Uniform(loc.useResolvedDepth, f.useResolvedDepth and 1.0 or 0.0) end
	if loc.sunL then gl.Uniform(loc.sunL, f.sunLx, f.sunLy, f.sunLz) end
	if loc.hasDepth then gl.Uniform(loc.hasDepth, deferredDepthOK and 1.0 or 0.0) end
	if loc.invMapSize then gl.Uniform(loc.invMapSize, airLosState.invMapX, airLosState.invMapZ) end
	if loc.hasSkyTex then gl.Uniform(loc.hasSkyTex, f.hasSkyTex and 1.0 or 0.0) end
	-- Uniforms persist per program, so sliders are only re-uploaded after a change
	if loc.uCfg and v.cfgVersion ~= cfgState.version then
		gl.UniformArray(loc.uCfg, UNIFORM_FLOAT, cfgState.arr)
		v.cfgVersion = cfgState.version
	end
end

-- Units must match uniformInt in CompileShieldVariant
local function BindShieldTextures()
	if frameState.useResolvedDepth then
		gl.Texture(0, fboState.linTex)
	elseif deferredDepthOK then
		gl.Texture(0, "$map_gbuffer_zvaltex")
		gl.Texture(1, "$model_gbuffer_zvaltex")
	end
	-- $info:los instead of $info:airlos: Recoil's CAirLosTexture::Update() unbinds uploadTex
	-- before its fullscreen pass, so $info:airlos blanks to 0 for 1 sim frame every 30 frames
	-- whenever CMetalExtractionTexture clears GL_TEXTURE0.
	gl.Texture(2, "$info:los")
	if frameState.hasSkyTex then gl.Texture(3, fboState.skyTex) end
	if frameState.hasNoiseTex then gl.Texture(4, fboState.noiseTex) end
end

local function UnbindShieldTextures()
	for unit = 0, 4 do
		gl.Texture(unit, false)
	end
end

local function DrawShieldSinglePass(v, e, isBack)
	local loc = v.loc
	if loc.center then gl.Uniform(loc.center, e.cx, e.cy, e.cz) end
	if loc.size then gl.Uniform(loc.size, e.size) end
	if loc.drawA then gl.Uniform(loc.drawA, e.seed, e.nAround, e.chargeVis, e.seamScale) end
	if loc.vividTint then gl.Uniform(loc.vividTint, e.vr, e.vg, e.vb) end
	if loc.plasmaDisrupt then gl.Uniform(loc.plasmaDisrupt, e.noiseVal or 0.0) end
	if loc.pop then -- only HAS_POP variants have this uniform, and they only receive pop entries
		gl.Uniform(loc.pop, 0.0, 0.0, 0.0, e.popT)
	end
	if loc.airLosMask then
		local maskEnemy = (not airLosState.fullView) and (e.allyKey ~= nil) and (e.allyKey >= 0) and (e.allyKey ~= airLosState.myAllyTeam)
		gl.Uniform(loc.airLosMask, maskEnemy and 1.0 or 0.0)
	end
	if loc.uHot and frameState.hsCount > 0 then
		gl.UniformArray(loc.uHot, UNIFORM_FLOAT, e.hotArr)
	end

	if loc.hitCount then
		local hitTable = e.hitTable
		if hitTable and #hitTable > 0 then
			local hitArr = fuseState.hitArr
			local hLen = 0
			local activeCount = 0
			local nowFrame = frameState.simFrame
			for i = 1, #hitTable do
				if activeCount >= MAX_POINTS then
					break
				end
				local h = hitTable[i]
				local mag, aoe
				local dur = h.durationFrames
				if dur and dur > 0 then
					local age = nowFrame - (h.hitFrame or nowFrame)
					if age < 0 then
						age = 0
					end
					local life = 1.0 - age / dur
					if life > 0 then
						mag = (h.peakMag or h.mag or 0) * life
						aoe = (h.peakAoE or h.aoe or 0) * (0.18 + 0.82 * (life ^ 0.72))
					else
						mag = 0
						aoe = 0
					end
				else
					mag = h.mag or 0
					aoe = h.aoe or 0
				end
				if mag > 0.001 and aoe > 0.001 then
					hitArr[hLen + 1] = h.dx
					hitArr[hLen + 2] = h.dy
					hitArr[hLen + 3] = h.dz
					hitArr[hLen + 4] = mag
					hitArr[hLen + 5] = aoe
					hLen = hLen + 5
					activeCount = activeCount + 1
				end
			end
			gl.UniformInt(loc.hitCount, activeCount)
			if activeCount > 0 and loc.hitPoints then
				for i = #hitArr, hLen + 1, -1 do
					hitArr[i] = nil
				end
				gl.UniformArray(loc.hitPoints, UNIFORM_FLOAT, hitArr)
			end
		else
			gl.UniformInt(loc.hitCount, 0)
		end
	end

	if loc.nbrBlocks then
		local blocks = e.nbrBlocks or 0
		gl.UniformInt(loc.nbrBlocks, blocks)
		if blocks > 0 then
			local nbrM = e.nbrM
			for b = 1, blocks do
				local mLoc = loc.nbrM[b]
				if mLoc then
					local m = nbrM[b]
					gl.UniformMatrix(mLoc,
						m[1], m[2], m[3], m[4],
						m[5], m[6], m[7], m[8],
						m[9], m[10], m[11], m[12],
						m[13], m[14], m[15], m[16])
				end
			end
		end
	end

	-- DrawSphere (lups/headers/figures.lua) winds triangles clockwise seen from OUTSIDE, so the
	-- near hemisphere is back-facing. GL.BACK leaves the FAR half, GL.FRONT the NEAR half.
	fuseState.pushMatrix()
	fuseState.translate(e.cx, e.cy, e.cz)
	gl.Culling(isBack and GL.BACK or GL.FRONT)
	glCallList(sphereList[e.shieldSize])
	fuseState.popMatrix()
end

-- Screen rect of a sphere, padded 6 px for AA and rounding
local function ProjectSphereRect(cx, cy, cz, r)
	local f = frameState
	local vsx, vsy = fboState.vsx, fboState.vsy
	local d = -(f.c3 * cx + f.c7 * cy + f.c11 * cz + f.c15)
	if d <= r + 1.0 then -- camera inside or touching the sphere
		return 0, 0, vsx, vsy
	end
	local vx = f.c1 * cx + f.c5 * cy + f.c9  * cz + f.c13
	local vy = f.c2 * cx + f.c6 * cy + f.c10 * cz + f.c14
	local nx0, nx1 = AxisBounds(vx, d, r, f.p1)
	local ny0, ny1 = AxisBounds(vy, d, r, f.p6)
	return math.floor((nx0 * 0.5 + 0.5) * vsx) - 6,
	       math.floor((ny0 * 0.5 + 0.5) * vsy) - 6,
	       math.ceil((nx1 * 0.5 + 0.5) * vsx) + 6,
	       math.ceil((ny1 * 0.5 + 0.5) * vsy) + 6
end

-- Prepares visible shields and fills fuseState.bucketRects[1..n]; returns n
local function CollectVisibleBuckets()
	local canScissor = frameState.canScissor
	local allyOrder, byAlly, bucketRects = fuseState.allyOrder, fuseState.byAlly, fuseState.bucketRects
	local vsx, vsy = fboState.vsx, fboState.vsy
	local count = 0
	for a = 1, #allyOrder do
		local allyList = byAlly[allyOrder[a]]
		local hasVisible = false
		local x0, y0, x1, y1 = vsx, vsy, 0, 0
		if allyList then
			for i = 1, #allyList do
				local e = allyList[i]
				if e.inView then
					hasVisible = true
					PrepareShieldPerDraw(e, allyList, i)
					if canScissor then
						local sx0, sy0, sx1, sy1 = ProjectSphereRect(e.cx, e.cy, e.cz, e.size)
						x0, y0 = math.min(x0, sx0), math.min(y0, sy0)
						x1, y1 = math.max(x1, sx1), math.max(y1, sy1)
					end
				end
			end
		end
		if hasVisible then
			if canScissor then
				x0, y0 = math.max(x0, 0), math.max(y0, 0)
				x1, y1 = math.min(x1, vsx), math.min(y1, vsy)
			else
				x0, y0, x1, y1 = 0, 0, vsx, vsy
			end
			if x1 > x0 and y1 > y0 then
				count = count + 1
				local b = bucketRects[count]
				if not b then
					b = {}
					bucketRects[count] = b
				end
				b.allyList = allyList
				b.x0, b.y0, b.x1, b.y1 = x0, y0, x1, y1
				b.w, b.h = x1 - x0, y1 - y0
			end
		end
	end
	return count
end

-- Writes nearest scene depth once, over the union of all visible buckets:
-- depthTex for hardware Early-Z, linTex for the 1-fetch linear depth read
local function ResolveSceneDepth(visCount)
	local f, bucketRects = frameState, fuseState.bucketRects
	local x0, y0, x1, y1 = fboState.vsx, fboState.vsy, 0, 0
	for i = 1, visCount do
		local b = bucketRects[i]
		x0, y0 = math.min(x0, b.x0), math.min(y0, b.y0)
		x1, y1 = math.max(x1, b.x1), math.max(y1, b.y1)
	end

	local prevFBO = gl.RawBindFBO(fboState.depthFbo)
	if f.canScissor then
		fuseState.scissor(x0, y0, x1 - x0, y1 - y0)
	end
	gl.DepthTest(GL_ALWAYS) -- the test must be enabled for depth writes to happen
	gl.DepthMask(true)
	gl.Blending(false)
	gl.AlphaTest(false)
	gl.Culling(false)
	gl.UseShader(fboState.depthShader)
	if fboState.depthViewGeomLoc then
		gl.Uniform(fboState.depthViewGeomLoc, fboState.invW, fboState.invH, fboState.vpx, fboState.vpy)
	end
	if fboState.depthProjZLoc then
		gl.Uniform(fboState.depthProjZLoc, f.pZ1, f.pZ2, f.pZ3, f.pZ4)
	end
	gl.Texture(0, "$map_gbuffer_zvaltex")
	gl.Texture(1, "$model_gbuffer_zvaltex")
	glCallList(fboState.quadList)
	gl.Texture(0, false)
	gl.Texture(1, false)
	gl.UseShader(0)
	gl.DepthMask(false)
	gl.DepthTest(GL_LEQUAL) -- gl.DepthTest(true) would keep GL_ALWAYS; reset the function here
	gl.DepthTest(false)
	if f.canScissor then
		fuseState.scissor(false)
	end
	gl.RawBindFBO(nil, nil, prevFBO)
end

local function OverlapsGroup(b, g)
	for i = 1, g.n do
		local o = g[i]
		if b.x0 < o.x1 and b.x1 > o.x0 and b.y0 < o.y1 and b.y1 > o.y0 then
			return true
		end
	end
	return false
end

-- Buckets with disjoint rects cannot mix under GL_MAX, so they share one clear/bind/composite.
-- NOTE: first-fit may reorder overlapping buckets relative to allyOrder.
local function BuildDisjointGroups(visCount)
	local bucketRects, groups = fuseState.bucketRects, fuseState.groups
	local groupCount = 0
	for i = 1, visCount do
		local b = bucketRects[i]
		local target = 1
		while target <= groupCount and OverlapsGroup(b, groups[target]) do
			target = target + 1
		end
		local g = groups[target]
		if not g then
			g = {}
			groups[target] = g
		end
		if target > groupCount then
			groupCount = target
			g.n = 0
		end
		g.n = g.n + 1
		g[g.n] = b
	end
	return groupCount
end

local function SurfaceVariant(e)
	local surf = e.isOrganic and (VARIANT_PLASMA * 2) or (e.isPlasma and VARIANT_PLASMA or 0)
	return surf + (e.popT and VARIANT_POP or 0)
end

-- GL_MAX is order-independent, so passes can be sorted by shader to minimize program switches
local function DrawBucketBatched(allyList)
	local varBatches, variants = fuseState.varBatches, shaderState.variants
	for vIdx = 0, LAST_VARIANT do
		local batch = varBatches[vIdx]
		for k = #batch, 1, -1 do
			batch[k] = nil
		end
	end
	for i = 1, #allyList do
		local e = allyList[i]
		if e.inView then
			local front = SurfaceVariant(e)
			if e.drawBackHQ then
				local backBatch = varBatches[front + VARIANT_BACK]
				backBatch[#backBatch + 1] = e
			end
			local frontBatch = varBatches[front]
			frontBatch[#frontBatch + 1] = e
		end
	end
	for vIdx = 0, LAST_VARIANT do
		local batch = varBatches[vIdx]
		if #batch > 0 then
			local v = variants[vIdx]
			local isBack = (vIdx % 2 == VARIANT_BACK)
			BindVariantFrameUniforms(v)
			for i = 1, #batch do
				DrawShieldSinglePass(v, batch[i], isBack)
			end
		end
	end
end

local function CompositeGroup(g)
	local canScissor = frameState.canScissor
	gl.BlendEquation(GL_FUNC_ADD)
	gl.Blending(GL_ONE, GL_ONE_MINUS_SRC_ALPHA) -- premultiplied alpha
	gl.DepthTest(false)
	gl.DepthMask(false)
	gl.AlphaTest(false)
	gl.UseShader(fboState.compShader)
	if fboState.compViewGeomLoc then
		gl.Uniform(fboState.compViewGeomLoc, fboState.invW, fboState.invH, fboState.vpx, fboState.vpy)
	end
	gl.Texture(0, fboState.tex)
	for i = 1, g.n do
		local b = g[i]
		if canScissor then
			fuseState.scissor(b.x0, b.y0, b.w, b.h)
		end
		glCallList(fboState.quadList)
	end
	if canScissor then
		fuseState.scissor(false)
	end
	gl.Texture(0, false)
	gl.UseShader(0)
end

local function DrawFboGroup(g)
	local f = frameState
	gl.DepthMask(false)
	local prevFBO = gl.RawBindFBO(fboState.fbo)
	-- Unscissored: a full clear can use the GPU's fast-clear path (and avoids a tile load on TBDR).
	-- Color only: depthTex holds the resolved scene depth that later groups still need.
	gl.Clear(GL.COLOR_BUFFER_BIT, 0, 0, 0, 0)
	gl.DepthTest(f.useResolvedDepth and GL_LEQUAL or false)
	gl.AlphaTest(false)
	gl.BlendEquation(GL_MAX)
	gl.Blending(GL_ONE, GL_ONE)

	BindShieldTextures()
	for i = 1, g.n do
		local b = g[i]
		if f.canScissor then
			fuseState.scissor(b.x0, b.y0, b.w, b.h)
		end
		DrawBucketBatched(b.allyList)
	end
	if f.canScissor then
		fuseState.scissor(false)
	end
	UnbindShieldTextures()
	gl.Culling(false)
	gl.RawBindFBO(nil, nil, prevFBO)

	CompositeGroup(g)
end

-- Draws straight to the screen. Alpha blending is order-dependent, so no variant batching:
-- each shield draws its back hemisphere, then its front.
local function DrawFallbackNoFbo(visCount)
	local variants, bucketRects = shaderState.variants, fuseState.bucketRects
	gl.DepthMask(false)
	gl.DepthTest(true)          -- occlusion relies on this; the shader only clips in FBO mode
	gl.AlphaTest(GL_GREATER, 0) -- rejects vec4(0.0) early-outs
	gl.Blending(GL_ONE, GL_ONE_MINUS_SRC_ALPHA)
	BindShieldTextures()
	local boundIdx = -1
	for bi = 1, visCount do
		local allyList = bucketRects[bi].allyList
		for i = 1, #allyList do
			local e = allyList[i]
			if e.inView then
				local front = SurfaceVariant(e)
				local first = e.drawBackHQ and (front + VARIANT_BACK) or front
				for vIdx = first, front, -1 do -- back (if any), then front
					local v = variants[vIdx]
					if boundIdx ~= vIdx then
						BindVariantFrameUniforms(v)
						boundIdx = vIdx
					end
					DrawShieldSinglePass(v, e, vIdx ~= front)
				end
			end
		end
	end
	UnbindShieldTextures()
end

function ShieldSphereColorHQHexParticle:BeginDraw()
	local vsx, vsy, vpx, vpy = spGetViewGeometry()
	fboState.vsx  = math.max(vsx or 1, 1)
	fboState.vsy  = math.max(vsy or 1, 1)
	fboState.invW = 1.0 / fboState.vsx
	fboState.invH = 1.0 / fboState.vsy
	fboState.vpx  = vpx or 0
	fboState.vpy  = vpy or 0

	frameState.useFbo = deferredDepthOK and fboState.compShader ~= nil and fboState.vpx == 0 and fboState.vpy == 0
		and EnsureShieldFBO(vsx or 0, vsy or 0)
	frameState.timeSec = spGetGameSecondsInterpolated()
	frameState.simFrame = frameState.timeSec * (Game.gameSpeed or 30)

	local _, fullView = airLosState.getSpec()
	airLosState.fullView = fullView and true or false
	airLosState.myAllyTeam = airLosState.getMyAlly() or -1

	-- Reset per-frame buckets and recycle temporary string-keyed (noFuse/pop) lists so byAlly never leaks
	fuseState.poolUsed = 0
	local byAlly, allyOrder, listPool = fuseState.byAlly, fuseState.allyOrder, fuseState.listPool
	for i = 1, #allyOrder do
		local key = allyOrder[i]
		local list = byAlly[key]
		if list then
			for j = #list, 1, -1 do
				list[j] = nil
			end
			if type(key) == "string" then
				byAlly[key] = nil
				listPool[#listPool + 1] = list
			end
		end
		allyOrder[i] = nil
	end

	gl.DepthMask(false)
end

function ShieldSphereColorHQHexParticle:EndDraw()
	local allyOrder = fuseState.allyOrder
	if #allyOrder == 0 then
		gl.DepthMask(false)
		gl.Culling(false)
		return
	end
	if #allyOrder > 1 then
		fuseState.sort(allyOrder, SortBucketKey) -- stable composite order between frames
	end

	local f = frameState
	UpdateFrameState()
	local visCount = CollectVisibleBuckets()
	if visCount > 0 then
		f.hasSkyTex   = EnsureSkyEnvBaked(f.sunLx, f.sunLy, f.sunLz)
		f.hasNoiseTex = EnsureNoiseTexBaked()
		if f.useFbo then
			if f.useResolvedDepth then
				ResolveSceneDepth(visCount)
			end
			for gi = 1, BuildDisjointGroups(visCount) do
				DrawFboGroup(fuseState.groups[gi])
			end
		else
			DrawFallbackNoFbo(visCount)
		end
	end
	RestoreLupsState()
end

-- Entries are recycled every frame: Draw() must set every field the renderer reads
local function AcquireDrawEntry()
	local n = fuseState.poolUsed + 1
	fuseState.poolUsed = n
	local e = fuseState.pool[n]
	if not e then
		e = {}
		fuseState.pool[n] = e
	end
	return e
end

local function GetOrAllocBucket(key)
	local byAlly = fuseState.byAlly
	local list = byAlly[key]
	if not list then
		local listPool = fuseState.listPool
		local pLen = #listPool
		if pLen > 0 then
			list = listPool[pLen]
			listPool[pLen] = nil
		else
			list = {}
		end
		byAlly[key] = list
	end
	if #list == 0 then
		fuseState.allyOrder[#fuseState.allyOrder + 1] = key
	end
	return list
end

function ShieldSphereColorHQHexParticle:Draw()
	-- Freestanding multi-spot shield pop tear particle (world-space, short-lived)
	if self.isPop then
		local nowSec = frameState.timeSec
		local dur = math.max(self.popDuration or 0.95, 0.05)
		local popT = (nowSec - (self.popStartSec or nowSec)) / dur
		if popT > 1.0 then
			return
		end
		if popT < 0.0 then
			popT = 0.0
		end
		local pos = self.pos
		local cx, cy, cz = pos[1], pos[2], pos[3]
		if not fuseState.isSphereInView(cx, cy, cz, self.size) then
			return
		end

		local e = AcquireDrawEntry()
		local col = self.popColor
		e.cx, e.cy, e.cz = cx, cy, cz
		e.size       = self.size
		e.unit       = self.popSeedUnit or 0
		e.allyKey    = self.allyKey
		e.inView     = true
		e.isPlasma   = self.isPlasma
		e.isOrganic  = self.isOrganic
		e.noFuse     = true
		e.c1, e.c2, e.c3, e.c4 = col[1], col[2], col[3], col[4]
		e.noiseVal   = self.isPlasma and ((self.popNoiseBase or 0.0) + math.min(popT / 0.30, 1.0) * 0.75) or 0.0
		e.shieldSize = self.shieldSize
		e.drawBackHQ = self.drawBackHQ
		e.hitTable   = nil
		e.popT       = popT

		local list = GetOrAllocBucket("pop_" .. tostring(self.popSerial or 0))
		list[#list + 1] = e
		return
	end

	-- Invisible when disabled, EMPed/disarmed, or at zero charge
	local shEnabled, shCharge = fuseState.getUnitShieldState(self.unit)
	local stunnedOrInbuild = fuseState.getUnitIsStunned(self.unit)
	if (not shEnabled) or stunnedOrInbuild or (shCharge or 0) <= 0 or fuseState.getUnitRulesParam(self.unit, "att_shieldDisabled") == 1 then
		return
	end

	-- Update Funnelweb / Odin disruption noise state every pass (even when frustum-culled)
	local noiseVal = 0.0
	if self.isPlasma then
		if (self.rechargeDelay or 0) > 0 then
			local hitTime  = fuseState.getUnitRulesParam(self.unit, "shieldHitFrame") or -999999
			local currTime = Spring.GetGameFrame() + Spring.GetFrameTimeOffset()
			local cooldown = hitTime + self.rechargeDelay * 30 - currTime
			if cooldown > 0 and self.rechargeSpinupTime then
				local rampDown = (cooldown < self.rechargeSpinupTime) and (cooldown / self.rechargeSpinupTime) or 1.0
				local elapsed  = currTime - self.startOfRechargeDelay
				local rampUp   = (elapsed < self.onHitTransitionTime) and (elapsed / self.onHitTransitionTime) or 1.0
				noiseVal = rampDown * rampUp
			else
				self.startOfRechargeDelay = currTime
			end
		end
		noiseVal = noiseVal + (self.shieldNoise or 0)
	end
	self.lastNoiseVal = noiseVal -- read by LuaRules/Gadgets/lups_shield.lua when spawning a pop tear

	local ux, uy, uz = fuseState.getUnitViewPos(self.unit)
	if not ux then
		ux, uy, uz = fuseState.getUnitPos(self.unit)
	end
	if not ux then
		return
	end

	local pos = self.pos
	local px, py, pz = pos[1], pos[2], pos[3]
	local cx, cy, cz = ux, uy, uz
	if px ~= 0 or py ~= 0 or pz ~= 0 then
		local m1, m2, m3, _, m5, m6, m7, _, m9, m10, m11 = fuseState.getUnitMat(self.unit)
		if m1 then
			cx = ux + m1 * px + m5 * py + m9  * pz
			cy = uy + m2 * px + m6 * py + m10 * pz
			cz = uz + m3 * px + m7 * py + m11 * pz
		else
			cx, cy, cz = ux + px, uy + py, uz + pz
		end
	end
	self.lastCx, self.lastCy, self.lastCz = cx, cy, cz -- read by lups_shield.lua for pop tear placement

	local inView = IsShieldSphereInView(self)
	local allyKey = (self.unit and airLosState.getUnitAlly(self.unit)) or -1
	-- Unlinked noFuse shields get their own string key so they never merge or collide with allyKey/pop keys
	local bucketKey = self.noFuse and ("nf_" .. tostring(self.unit or 0)) or allyKey

	-- Queue into per-bucket list (off-screen linked shields still participate in neighbor fusion so panning never pops)
	local e = AcquireDrawEntry()
	e.cx, e.cy, e.cz = cx, cy, cz
	e.size     = self.size
	e.unit     = self.unit
	e.allyKey  = allyKey
	e.inView    = inView
	e.isPlasma  = self.isPlasma
	e.isOrganic = self.isOrganic
	e.noFuse    = self.noFuse
	e.popT     = nil

	if inView then
		-- Suppress GetShieldColor's unscaled 2-frame whole-dome hit flash (prevents rapid light fire
		-- from blinking the entire dome). Note: hitResposeMult is the shared LUPS field spelling.
		local prevHitResp = self.hitResposeMult
		self.hitResposeMult = 0
		local col1 = GetShieldColor(self.unit, self)
		self.hitResposeMult = prevHitResp

		local c4 = col1[4]
		-- Normalize high-alpha shield colormaps (Funnelweb 0.80 / custom organic -> CHARGE_ALPHA_REF scale)
		if (self.isPlasma or self.isOrganic) and self.colormap1 and self.colormap1[1] and (self.colormap1[1][4] or 0) > 0.35 then
			c4 = c4 * (CHARGE_ALPHA_REF / self.colormap1[1][4]) * 0.85
		else
			c4 = c4 * 0.90
		end
		local lc = self.lastColor -- read by lups_shield.lua for pop tear color
		if not lc then
			self.lastColor = { col1[1], col1[2], col1[3], c4 }
		else
			lc[1], lc[2], lc[3], lc[4] = col1[1], col1[2], col1[3], c4
		end
		e.c1, e.c2, e.c3, e.c4 = col1[1], col1[2], col1[3], c4
		e.noiseVal   = noiseVal
		e.shieldSize = self.shieldSize
		e.drawBackHQ = self.drawBackHQ
		e.hitTable   = (GG and GG.GetShieldHitPositions) and GG.GetShieldHitPositions(self.unit) or nil
	end

	local list = GetOrAllocBucket(bucketKey)
	list[#list + 1] = e
end

-----------------------------------------------------------------------------------------------------------------
-- SECTION 6: Shaders (shared GLSL chunks, shield VS/FS, composite, depth resolve, sky & noise bakes)
-----------------------------------------------------------------------------------------------------------------

-- Shared scene-depth decoding (needs mapDepthTex, modelDepthTex, projZParams declared above the splice point)
local sceneDepthGlsl = [[
	// Packed linear depth (RG16F): R = floor(lin / 16), G = lin - 16 * R.
	// FP16 is exact for integers up to 2048 and has 1/128 steps in [8, 16), so the pair keeps
	// 1/128 elmo precision up to 32768 elmos. A single FP16 channel would be off by up to 16.
	// Sky stores R = 32768 (524288 elmos); readers treat anything >= LIN_SKY_MIN as sky.
	#define LIN_SKY_HI  32768.0
	#define LIN_SKY_MIN 400000.0

	// Texels the deferred pass never wrote read as 0 or 1; treat both as "no geometry"
	float SanitizeDepth(float d) {
		return (d <= 0.00005 || d >= 0.99995) ? 1.0 : d;
	}

	float NearestSceneDepth(vec2 uv) {
		return min(SanitizeDepth(texture2D(mapDepthTex, uv).r),
		           SanitizeDepth(texture2D(modelDepthTex, uv).r));
	}

	float LinearizeDepth(float d) {
		#ifdef DEPTH_CLIP01
			float ndc = d;
		#else
			float ndc = d * 2.0 - 1.0;
		#endif
		return (projZParams.z + projZParams.w * ndc) / max(projZParams.x + projZParams.y * ndc, 1e-6);
	}
]]

-- Shared procedural sky dome (includer defines SKY_NOISE(p, offset): simplex in the baker, noiseTex in runtime fallback)
local skyEnvGlsl = [[
	vec3 SkyEnv(vec3 dir, vec3 sunL) {
		float y = clamp(dir.y, -1.0, 1.0);
		float h = (y - 0.16) / 0.26;
		float horizBand = exp(-h * h); // not pow(h, 2.0): undefined in GLSL for h < 0
		float upperSky  = smoothstep(-0.08, 0.72, y);

		vec3 cloudP = vec3(dir.x, dir.y * 1.45, dir.z) / max(abs(y) + 0.38, 0.38);
		float c1 = SKY_NOISE(cloudP * 1.35, vec3(4.2, 1.7, 8.9));
		float c2 = SKY_NOISE(cloudP * 2.65, vec3(11.4, 3.1, 2.3));
		float clouds = smoothstep(0.02, 0.68, c1 * 0.68 + c2 * 0.32) * smoothstep(-0.02, 0.28, y);

		float sunDot  = max(dot(dir, sunL), 0.0001);
		float sunHalo = pow(sunDot, 7.0)  * 0.32;
		float sunCore = pow(sunDot, 34.0) * 0.95;

		vec3 env = mix(vec3(0.18, 0.24, 0.34), vec3(0.42, 0.62, 0.92), upperSky);
		env = mix(env, vec3(0.86, 0.93, 1.00), clamp(horizBand * 0.72, 0.0, 1.0));
		env = mix(env, vec3(0.98, 0.99, 1.00), clamp(clouds * 0.62, 0.0, 0.75));
		return env + vec3(1.00, 0.98, 0.92) * (sunHalo + sunCore);
	}
]]

local vsCode = [[
____VS_CODE_DEFS_____
	// Shield VS: Lua translates the modelview to the shield center
	uniform float size;
	#if SURF_ORGANIC
	uniform float uTimeSec;
	uniform vec4 uDrawA;
	#if HAS_POP
	uniform vec4 popParams;
	varying vec3 vObjPos;
	#else
	varying float vBreath;
	#endif
	#endif
	varying vec3 vLocalDir;
	varying float vFragLinZ;

	void main() {
		vec3 dir = gl_Vertex.xyz / max(length(gl_Vertex.xyz), 1e-5);
		vLocalDir = dir;
		#if SURF_ORGANIC
		float seed = uDrawA.x;
		float t = uTimeSec;
		// Gentle living membrane breathing / peristaltic swell (matches legacy chicken sizeDrift feel)
		float breath = 1.0
			+ 0.0080 * sin(t * 1.75 + dir.y * 5.2 + seed * 6.28318)
			+ 0.0060 * sin(t * 1.15 + dir.x * 4.4 - dir.z * 3.9 + seed * 13.7)
			+ 0.0038 * cos(t * 2.40 - dir.y * 7.8 + dir.x * 3.2 + seed * 21.1);
		vec3 posObj = gl_Vertex.xyz * (size * breath);
		#if HAS_POP
		{
			// Organic gravitational deflation: the crown sags, buckles, and slumps downward as it falls apart
			float pt = clamp(popParams.w, 0.0, 1.0);
			float sag = pt * pt;
			float topW = smoothstep(-0.08, 0.88, dir.y);
			float buckle = 1.0
				+ 0.34 * sin(dir.x * 5.5 + dir.z * 4.7 + seed * 11.3)
				+ 0.22 * cos(dir.z * 8.2 - dir.x * 6.1 + pt * 3.8);
			posObj.y -= size * (0.38 * sag * topW * clamp(buckle, 0.45, 1.48));
			posObj.xz *= (1.0 - 0.16 * sag * topW);
			vObjPos = posObj;
		}
		#else
		vBreath = breath;
		#endif
		vec4 viewPos = gl_ModelViewMatrix * vec4(posObj, 1.0);
		#else
		vec4 viewPos = gl_ModelViewMatrix * vec4(gl_Vertex.xyz * size, 1.0);
		#endif
		gl_Position = gl_ProjectionMatrix * viewPos;
		vFragLinZ = -viewPos.z;
	}
]]

local fsCode = [[
____FS_CODE_DEFS_____
	varying vec3 vLocalDir;
	varying float vFragLinZ;
	#if SURF_ORGANIC
	#if HAS_POP
	varying vec3 vObjPos;
	#else
	varying float vBreath;
	#endif
	#endif

	uniform float uTimeSec;
	uniform vec4 projZParams;
	uniform vec3 uCamPos;
	uniform float uProjY;
	uniform vec4 viewGeom;
	uniform vec2 invMapSize;
	uniform float useAirLosMask;
	uniform float hasDepth;
	uniform float useResolvedDepth;
	uniform float useFBO;
	uniform float plasmaDisrupt;
	uniform vec4 popParams;    // w = popT (0..1 top-down collapse; HAS_POP only)
	uniform vec3 uSunL;
	uniform float uCfg[CFG_COUNT];

	uniform vec3 uCenter;
	uniform vec4 uDrawA;       // x = seed, y = nAround, z = chargeVis, w = seamScale
	uniform vec3 uVividTint;
	uniform float size;

	uniform int hitPointCount;
	uniform float hitPoints[5 * MAX_POINTS];
	uniform float uHot[3 * MAX_HOTSPOTS]; // (cosA, sinA, breath) x MAX_HOTSPOTS precomputed in Lua
	uniform int nbrBlocks;
	uniform mat4 nbrM0;
	uniform mat4 nbrM1;
	uniform mat4 nbrM2;
	uniform mat4 nbrM3;
	uniform mat4 nbrM4;
	uniform mat4 nbrM5;
	uniform mat4 nbrM6;
	uniform mat4 nbrM7;

	uniform sampler2D mapDepthTex;
	uniform sampler2D modelDepthTex;
	uniform sampler2D airLosTex;
	uniform sampler2D skyEnvTex;
	uniform sampler2D noiseTex;
	uniform float hasSkyTex;

	#define PI          3.141592653589793
	#define HASHSCALE1  443.8975
	#define VNOISE_FREQ 1.45 // matches value-noise feature scale to the original 3D simplex noise

]] .. sceneDepthGlsl .. [[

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

	// 3D value noise in [-1..1] from a 2D texture. Slice z is the same 2D hash field shifted by
	// (37, 17) * z. The baker stores slice z in R/B and slice z+1 in G/A (two independent fields),
	// so one bilinear fetch plus one mix() gives trilinear noise for both fields.
	// (37, 17) must match noiseBakeFsCode. The texture must stay GL.LINEAR + GL.REPEAT, no mipmaps.
	vec2 vnoise2(vec3 p) {
		vec3 i = floor(p);
		vec3 f = p - i;
		f = f * f * (3.0 - 2.0 * f);
		vec2 uv = (i.xy + f.xy + mod(i.z, 256.0) * vec2(37.0, 17.0) + 0.5) * (1.0 / 256.0);
		vec4 t = texture2D(noiseTex, uv);
		return mix(t.rb, t.ga, f.z) * 2.0 - 1.0;
	}

	float vnoise1(vec3 p) {
		return vnoise2(p).x;
	}

	float ElmoPerPx(float linZ) {
		return (2.0 * linZ * viewGeom.y) / uProjY;
	}

	struct ImpactSample {
		vec3  warp;
		float hex;
		float sheath;
		float core;
		float fill;
	};

	// 3D geodesic inward-pulsing impact ripple: pulls the hex/plasma/organic grid inward
	// (matching legacy ShieldSphereColorHQ's ripple feel) inside a monotonically shrinking envelope.
	ImpactSample EvalImpactFlash(vec3 N, float tSec) {
		ImpactSample r = ImpactSample(vec3(0.0), 0.0, 0.0, 0.0, 0.0);
		if (hitPointCount <= 0) {
			return r;
		}
		float radMult  = max(HIT_RADIUS_MULT, 0.1);
		float decPow   = max(HIT_DECAY_POW, 0.25);
		float warpGain = max(HIT_WARP_GAIN, 0.0);
		float invPeriod = 1.0 / max(HIT_RIPPLE_PERIOD, 0.25);
		for (int i = 0; i < MAX_POINTS; ++i) {
			if (i >= hitPointCount) {
				break;
			}
			vec3 imp = vec3(hitPoints[5 * i + 0], hitPoints[5 * i + 1], hitPoints[5 * i + 2]);
			float impLen = length(imp);
			float rawAoe = max(hitPoints[5 * i + 4], 0.0);
			if (impLen > 1e-4 && rawAoe > 0.001) {
				vec3 impDir = imp / impLen;
				float cosA = clamp(dot(N, impDir), -1.0, 1.0);
				float angDist = acos(cosA);
				float mag = max(hitPoints[5 * i + 3], 0.0);
				float aoeRad = rawAoe * radMult;
				if (angDist < aoeRad) {
					float u = angDist / aoeRad;
					float magMult = 1.0 - smoothstep(0.0, 1.0, u);
					float magNorm = clamp(mag * 0.333333, 0.0, 1.35);
					// Positive +tSec makes wave crests travel inward toward impDir; +tangDir pulls the sampled grid inward
					float wave = 0.5 + 0.5 * sin((angDist * 26.0 + tSec * 12.0) * invPeriod);
					vec3 tang = N - impDir * cosA;
					float tangLen = length(tang);
					if (tangLen > 1e-4 && warpGain > 0.001) {
						float warpStr = pow(max(magNorm, 0.0001), 0.75);
						float disp = (u * magMult) * (0.25 + 0.75 * wave) * aoeRad * 1.15 * warpGain * warpStr;
						r.warp += (tang / tangLen) * min(disp, 0.36);
					}
					float strength = pow(max(magNorm, 0.0001), decPow);
					float env = magMult * (0.68 + 0.32 * wave);
					float coreSpot = exp(-(u * u) / (2.0 * 0.24 * 0.24)) * magMult;
					r.hex    += env * strength;
					r.sheath += (env * 0.75 + coreSpot * 0.30) * strength;
					r.core   += coreSpot * strength;
					r.fill   += (magMult * magMult * 0.35 + coreSpot * 0.35) * strength;
				}
			}
		}
		float wLen = length(r.warp);
		if (wLen > 0.42) {
			r.warp *= (0.42 / wLen);
		}
		r.hex    = clamp(r.hex,    0.0, 1.65);
		r.sheath = clamp(r.sheath, 0.0, 1.65);
		r.core   = clamp(r.core,   0.0, 1.10);
		r.fill   = clamp(r.fill,   0.0, 0.90);
		return r;
	}

	// 4 sphere SDFs at once. Columns: m[0] = cx, m[1] = cy, m[2] = cz, m[3] = radius.
	// Called with four named uniforms, not a mat4 array: GLSL 1.20 drivers handle
	// dynamic matrix-array indexing poorly.
	void EvalNbrBlock(mat4 m, vec3 P, inout float minSd, inout vec3 winC) {
		vec4 dx = vec4(P.x) - m[0];
		vec4 dy = vec4(P.y) - m[1];
		vec4 dz = vec4(P.z) - m[2];
		vec4 sd = sqrt(dx * dx + dy * dy + dz * dz) - m[3];
		float m01 = min(sd.x, sd.y);
		float m23 = min(sd.z, sd.w);
		float bm  = min(m01, m23);
		if (bm < minSd) {
			minSd = bm;
			vec3 c01 = (sd.x <= sd.y) ? vec3(m[0].x, m[1].x, m[2].x) : vec3(m[0].y, m[1].y, m[2].y);
			vec3 c23 = (sd.z <= sd.w) ? vec3(m[0].z, m[1].z, m[2].z) : vec3(m[0].w, m[1].w, m[2].w);
			winC = (m01 <= m23) ? c01 : c23;
		}
	}

	struct FuseSample {
		float minSd;    // signed distance to nearest neighbor surface (< 0 = buried)
		float extMask;  // 0 = buried, 1 = exterior
		float joinCore;
		float joinMid;
		float joinAura;
		float joinProx;
	};

	FuseSample EvalFusion(vec3 P, vec3 N, vec3 dPdx, vec3 dPdy, float fragLinZ, float fuseBlend, float seamScale, float joinHeight, float tSec) {
		FuseSample r = FuseSample(1e6, 1.0, 0.0, 0.0, 0.0, 0.0);
		if (nbrBlocks <= 0) {
			return r;
		}

		// Once buried deeper than satD, every consumer of minSd is saturated and later blocks
		// cannot change the result. satD stays >= the join range (90 * seamScale) and
		// >= 4 * fuseBlend (the warpDetail LOD in main). Lua sorts highest-coverage neighbors first.
		float satD = max(4.0 * fuseBlend, 90.0 * seamScale);
		vec3 winC = vec3(0.0);
		EvalNbrBlock(nbrM0, P, r.minSd, winC);
		if (nbrBlocks > 1 && r.minSd >= -satD) { EvalNbrBlock(nbrM1, P, r.minSd, winC); }
		if (nbrBlocks > 2 && r.minSd >= -satD) { EvalNbrBlock(nbrM2, P, r.minSd, winC); }
		if (nbrBlocks > 3 && r.minSd >= -satD) { EvalNbrBlock(nbrM3, P, r.minSd, winC); }
		if (nbrBlocks > 4 && r.minSd >= -satD) { EvalNbrBlock(nbrM4, P, r.minSd, winC); }
		if (nbrBlocks > 5 && r.minSd >= -satD) { EvalNbrBlock(nbrM5, P, r.minSd, winC); }
		if (nbrBlocks > 6 && r.minSd >= -satD) { EvalNbrBlock(nbrM6, P, r.minSd, winC); }
		if (nbrBlocks > 7 && r.minSd >= -satD) { EvalNbrBlock(nbrM7, P, r.minSd, winC); }

		r.extMask = smoothstep(-fuseBlend, fuseBlend, r.minSd);

		// Interior walls (minSd < 0) drop junction seam strength rapidly to 0 so buried domes sitting
		// near an outer shield wall stay at internal-shield strength instead of lighting up as a weld.
		float joinExtMask = smoothstep(-fuseBlend * 0.30, 0.5, r.minSd);
		#if SURF_PLASMA || SURF_ORGANIC
		float joinGainCfg = FUSE_ALT_JOIN_GAIN;
		#else
		float joinGainCfg = FUSE_JOIN_GAIN;
		#endif
		float sdAbs = abs(r.minSd);
		if (joinExtMask > 0.002 && sdAbs < 90.0 * seamScale && joinGainCfg > 0.001) {
			// Analytic gradient: dFdx(minSd) would be undefined after the early returns in main
			float elmoPerPx = ElmoPerPx(fragLinZ);
			vec3 winN = normalize(P - winC);
			// Fade out grazing/colocated intersections where nearly concentric domes would smear across the shell
			float cosAng = abs(dot(N, winN));
			float sinAng = sqrt(max(1.0 - cosAng * cosAng, 0.0));
			float angleFade = smoothstep(0.24, 0.62, sinAng);
			float heightT = smoothstep(0.0, max(FUSE_JOIN_HEIGHT_RANGE, 10.0), joinHeight);
			float heightFade = mix(1.0, 1.0 - clamp(FUSE_JOIN_HEIGHT_FADE, 0.0, 1.0), heightT);
			float jScale = joinGainCfg * joinExtMask * angleFade * heightFade;
			if (jScale > 0.001) {
				float rawSdGrad = length(vec2(dot(winN, dPdx), dot(winN, dPdy)));
				float sdGrad = clamp(rawSdGrad, elmoPerPx * 0.55, elmoPerPx * 3.5);
				float joinPx = sdAbs / max(sdGrad, 0.05);

				float jPulse = 0.78 + 0.22 * sin(P.y * 0.045 - tSec * 3.8 + vnoise1(P * (0.025 * VNOISE_FREQ)) * 4.0);
				if (joinPx < 28.0) {
					float jWob = vnoise1((P * 0.045 + vec3(0.0, -tSec * 0.85, 0.0)) * VNOISE_FREQ) * 0.85
					           + vnoise1((P * 0.11  + vec3(tSec * 0.65, 3.1, -tSec * 0.45)) * VNOISE_FREQ) * 0.35;
					float dJoinPx = max(joinPx + jWob, 0.0);
					#if SURF_ORGANIC
					r.joinCore = exp(-(dJoinPx * dJoinPx) / (2.0 * 1.95 * 1.95)) * jPulse * jScale * 0.72;
					r.joinMid  = exp(-dJoinPx / 7.5) * jPulse * jScale * 1.05;
					#else
					r.joinCore = exp(-(dJoinPx * dJoinPx) / (2.0 * 1.55 * 1.55)) * jPulse * jScale;
					r.joinMid  = exp(-dJoinPx / 5.2) * jPulse * jScale;
					#endif
				}
				r.joinAura = exp(-joinPx / 12.0) * (0.55 + 0.45 * jPulse) * jScale;
				r.joinProx = exp(-sdAbs / (26.0 * seamScale)) * jPulse * jScale;
			}
		}
		return r;
	}

	struct HexSample {
		float line;
		float halo;
		float edgeGlow;
		float vert;
		float cell;
		float dCell;      // >= 0: cell intact, < 0: cell torn open (HAS_POP only)
		float seamDist;   // UV distance to nearest exposed hex-tear edge
		float seamDistPx; // screen-pixel distance to nearest exposed hex-tear edge
	};

	#if HAS_POP
	vec3 EnergyGlow(float intensity, vec3 hue) {
		return vec3(1.0) - exp(-hue * max(intensity, 0.0));
	}
	#endif

	#if !SURF_PLASMA && !SURF_ORGANIC
	// Wrap longitude so cells on both sides of the +-PI seam share one ID (IDs are half-integers).
	// periodX = 0 for the polar cap, which does not wrap.
	vec2 WrapCellId(vec2 cellId, float periodX) {
		if (periodX > 0.5) {
			cellId.x = mod(floor(cellId.x * 2.0 + 0.5), periodX * 2.0) * 0.5;
		}
		return cellId;
	}

	HexSample EmptyHex() {
		HexSample h;
		h.line       = 0.0;
		h.halo       = 0.0;
		h.edgeGlow   = 0.0;
		h.vert       = 0.0;
		h.cell       = 0.5;
		h.dCell      = 10.0;
		h.seamDist   = 10.0;
		h.seamDistPx = 1000.0;
		return h;
	}

	// Note: edgeGlow is intentionally NOT AA-faded; it only fires on ground conduction,
	// impacts, and fusion weld seams where a soft glow stays readable at medium zoom.
	HexSample ScaleHexAA(HexSample h, float aaFade) {
		h.line *= aaFade;
		h.halo *= aaFade;
		h.vert *= aaFade;
		return h;
	}

	#if HAS_POP
	vec3 CylUVToDir(vec2 uv, float nAround) {
		float cellPerRad = nAround / (2.0 * PI);
		float lon = (uv.x / nAround - 0.5) * (2.0 * PI);
		float t   = clamp(uv.y / cellPerRad, -2.5, 2.5);
		float e2t = exp(2.0 * t);
		float y   = (e2t - 1.0) / (e2t + 1.0);
		float rc  = sqrt(max(1.0 - y * y, 0.0));
		return vec3(sin(lon) * rc, y, cos(lon) * rc);
	}

	vec3 CapUVToDir(vec2 uv, float capScale, float ySign) {
		vec2 p = uv / capScale;
		float r2 = dot(p, p);
		float inv = 1.0 / (1.0 + r2);
		return normalize(vec3(2.0 * p.x * inv, ySign * (1.0 - r2) * inv, 2.0 * p.y * inv));
	}

	// Top-down tear front value of a cell: crown (y=1 -> 0) opens first and unzips downward to ground (y=0 -> 1)
	float CellTearVal(vec2 cellId, float periodX, bool isCap, float nAround, float capScale, float ySign, float seed, float jitterSpan) {
		vec2 uv = cellId * vec2(1.0, 1.7320508);
		vec3 cellDir = isCap ? CapUVToDir(uv, capScale, ySign) : CylUVToDir(uv, nAround);
		float heightField = 1.0 - clamp(cellDir.y, -0.25, 1.0);
		float lopsided = (cellDir.x * cos(seed * 6.28318) + cellDir.z * sin(seed * 6.28318)) * 0.07;
		return heightField + lopsided + (hash21(WrapCellId(cellId, periodX)) - 0.5) * jitterSpan;
	}

	float CheckTearEdge(vec2 pLocal, vec2 axis, vec2 idStep, vec2 cellId, bool alive, float tearAngle,
	                    float periodX, bool isCap, float nAround, float capScale, float ySign, float seed, float jitterSpan) {
		float proj = dot(pLocal, axis);
		float sgn  = (proj >= 0.0) ? 1.0 : -1.0;
		vec2 nbId  = cellId + idStep * sgn;
		bool nbAlive = (CellTearVal(nbId, periodX, isCap, nAround, capScale, ySign, seed, jitterSpan) >= tearAngle);
		return (nbAlive != alive) ? max(0.5 - abs(proj), 0.0) : 10.0;
	}
	#endif

	// Screen-pixel-crisp 2D honeycomb (zero dFdx/dFdy inside branches; event-only sheath/vert & back-pass cellHash gated)
	HexSample HexGrid2D(vec2 uv, float periodX, float fwOverride, bool isCap, float nAround, float capScale, float ySign, float seed, float tearAngle, float jitterSpan, bool needEvents) {
		const vec2 s = vec2(1.0, 1.7320508);
		vec4 hC = floor(vec4(uv, uv - vec2(0.5, 1.0)) / s.xyxy) + 0.5;
		vec4 h  = vec4(uv - hC.xy * s, uv - (hC.zw + 0.5) * s);
		vec4 best = (dot(h.xy, h.xy) < dot(h.zw, h.zw)) ? vec4(h.xy, hC.xy) : vec4(h.zw, hC.zw + 0.5);
		vec2 pLocal = best.xy;
		vec2 p = abs(pLocal);
		float d = max(dot(p, s * 0.5), p.x); // 0 at cell center, 0.5 at exact hex boundary
		float edgeDist = max(0.5 - d, 0.0);

		float fwLine = fwOverride * 1.05;
		float edgePxF = edgeDist / fwLine;
		#if IS_BACK_PASS
		float linePx = BACK_HEX_PX;
		#else
		float linePx = FRONT_HEX_PX;
		#endif
		float line = 1.0 - smoothstep(max(linePx - 0.5, 0.0), linePx + 0.5, edgePxF);
		float haloT = 1.0 - smoothstep(0.0, max(linePx * GLOW_WIDTH_MULT, 0.01), edgePxF);
		float halo = haloT * haloT;

		// Tight 3-pixel plasma sheath & vertex nodes (only evaluated when conduction, impacts, weld seam, or pop tear needs them)
		float edgeGlow = 0.0;
		float vert = 0.0;
		#if HAS_POP
		bool evalEventTerms = true;
		#else
		bool evalEventTerms = needEvents;
		#endif
		if (evalEventTerms) {
			float fwMin = max(HEX_AA_FW_MIN, 0.001);
			float fwMax = max(HEX_AA_FW_MAX, fwMin + 0.005);
			float fw = clamp(fwOverride, fwMin, fwMax);
			float edgePx = edgeDist / fw;
			edgeGlow = exp(-edgePx / 3.4);

			float vDist = min(length(p - vec2(0.5, 0.288675)), length(p - vec2(0.0, 0.577350)));
			float vertPx = vDist / fw;
			vert = exp(-(vertPx * vertPx) / 7.5);
		}

		vec2 cellId = best.zw;
		float cellHash = 0.5;
		#if !IS_BACK_PASS
		bool needCellHash = true;
		#else
		bool needCellHash = needEvents;
		#endif
		if (needCellHash) {
			cellHash = hash21(WrapCellId(cellId, periodX));
		}

		HexSample res = EmptyHex();
		res.line     = line;
		res.halo     = halo;
		res.edgeGlow = edgeGlow;
		res.vert     = vert;
		res.cell     = cellHash;

		#if HAS_POP
		{
			float dCell = CellTearVal(cellId, periodX, isCap, nAround, capScale, ySign, seed, jitterSpan) - tearAngle;
			res.dCell = dCell;
			bool alive = (dCell >= 0.0);

			float minSeam = CheckTearEdge(pLocal, vec2( 1.0, 0.0),       vec2( 1.0, 0.0), cellId, alive, tearAngle, periodX, isCap, nAround, capScale, ySign, seed, jitterSpan);
			minSeam = min(minSeam, CheckTearEdge(pLocal, vec2( 0.5, 0.8660254), vec2( 0.5, 0.5), cellId, alive, tearAngle, periodX, isCap, nAround, capScale, ySign, seed, jitterSpan));
			minSeam = min(minSeam, CheckTearEdge(pLocal, vec2(-0.5, 0.8660254), vec2(-0.5, 0.5), cellId, alive, tearAngle, periodX, isCap, nAround, capScale, ySign, seed, jitterSpan));

			res.seamDist   = minSeam;
			res.seamDistPx = minSeam / max(fwLine, 0.003);
		}
		#endif
		return res;
	}

	HexSample EvalCapHex(vec3 sampleDir, float fwRawCap, float fwMin, float fwMax, float aaFadeStart, float aaFadeEnd,
	                     float nAround, float capScale, float ySign, float seed, float tearAngle, float jitterSpan, bool needEvents) {
		vec2 pCap = vec2(sampleDir.x, sampleDir.z) / (1.0 + abs(sampleDir.y));
		float fwCap = clamp(fwRawCap, fwMin, fwMax);
		float aaFadeCap = 1.0 - smoothstep(aaFadeStart, aaFadeEnd, fwRawCap);
		return ScaleHexAA(HexGrid2D(pCap * capScale, 0.0, fwCap, true, nAround, capScale, ySign, seed, tearAngle, jitterSpan, needEvents), aaFadeCap);
	}

	#if !IS_BACK_PASS
	// Sharp 2-channel zigzag electric noise in [-1..1] (1 texture fetch for both tangent axes)
	vec2 electricNoise2(vec3 p) {
		vec2 n = vnoise2(p);
		vec2 sharp = 1.0 - 2.0 * abs(n);
		return mix(n, sharp, HEX_JITTER_SHARP);
	}
	#endif

	// Seamless conformal cylindrical + stereographic zenith-cap hex projection with continuous 60 FPS tangent-space flow
	HexSample SphericalHex(vec3 dir, float dDirPx, float nAround, float tSec, float seed, float fres, float tearAngle, float jitterSpan, bool needEvents, float warpDetail) {
		float cellPerRad = nAround / (2.0 * PI);
		float capScale = nAround * 3.0 / (2.0 * PI);

		float fwMin = max(HEX_AA_FW_MIN, 0.001);
		float fwMax = max(HEX_AA_FW_MAX, fwMin + 0.005);
		float aaFadeStart = clamp(HEX_AA_FADE_START, 0.01, 0.90);
		float aaFadeEnd   = max(HEX_AA_FADE_END, aaFadeStart + 0.02);

		float yC    = clamp(dir.y, -0.92, 0.92);
		float ySafe = sqrt(1.0 - yC * yC);
		float fwRawCyl = dDirPx * cellPerRad * 1.12 / ySafe;
		float fwRawCap = dDirPx * capScale / (1.0 + abs(dir.y));

		// Skip all hex noise and grid math when hexes have completely faded out at strategic zoom
		#if !HAS_POP
		if (min(fwRawCyl, fwRawCap) >= aaFadeEnd) {
			return EmptyHex();
		}
		#endif

		float tFlow = tSec * HEX_JITTER_SPEED + seed * 31.7;
		float t0 = tFlow * 0.35;
		float f0 = cellPerRad * HEX_JITTER_FREQ0;

		float baseProx = pow(1.0 - clamp(dir.y, 0.0, 1.0), 1.9);
		float edgeMask = max(fres, baseProx * 0.92);
		float ampScale = mix(HEX_JITTER_RIM_MIN, HEX_JITTER_RIM_MAX, edgeMask) / max(cellPerRad, 1.0);

		// Branchless Pixar orthonormal tangent basis (smooth across entire upper dome; south-pole singularity is underground)
		float inv1py = 1.0 / max(1.0 + dir.y, 0.05);
		vec3 tangU = vec3(1.0 - dir.x * dir.x * inv1py, -dir.x, -dir.x * dir.z * inv1py);
		vec3 tangV = vec3(-dir.x * dir.z * inv1py, -dir.z, 1.0 - dir.z * dir.z * inv1py);

		// 2D tangent-space jitter (1 noiseTex fetch per octave; back pass & deeply buried walls use 1-octave flow)
		vec2 warp2 = vec2(0.0);
		if (HEX_JITTER_AMP0 > 0.0001) {
			vec2 w0 = vnoise2(dir * (f0 * VNOISE_FREQ) + vec3(t0, t0 * 0.91, 2.7));
			warp2 += w0 * HEX_JITTER_AMP0;
		}
		#if !IS_BACK_PASS
		if (warpDetail > 0.004) {
			float amp1 = HEX_JITTER_AMP1 * 0.419 * warpDetail;
			if (amp1 > 0.0001) {
				float t1 = tFlow * 0.85;
				float f1 = cellPerRad * HEX_JITTER_FREQ1;
				vec2 w1 = electricNoise2(dir * (f1 * VNOISE_FREQ) + vec3(t1, t1 * 0.91, 7.7));
				warp2 += w1 * amp1;
			}
			float f2 = cellPerRad * HEX_JITTER_FREQ2;
			float w2PxPerPeriod = 1.0 / max(dDirPx * f2 * 0.78, 1e-4);
			float w2AA = smoothstep(3.0, 7.5, w2PxPerPeriod);
			float amp2 = mix(HEX_JITTER_AMP2, HEX_JITTER_AMP2_RIM, edgeMask) * 0.645 * w2AA * warpDetail;
			float amp2Px = (amp2 * ampScale * cellPerRad) / max(min(fwRawCyl, fwRawCap), 0.001);
			amp2 *= smoothstep(0.15, 0.35, amp2Px);
			if (amp2 > 0.0001) {
				float t2 = tFlow * 1.80;
				vec2 w2 = electricNoise2(dir * (f2 * VNOISE_FREQ) + vec3(-t2 * 1.13, t2 * 0.97, 9.1));
				warp2 += w2 * amp2;
			}
		}
		#endif
		vec3 warp = (tangU * warp2.x + tangV * warp2.y) * ampScale;
		vec3 sampleDir = normalize(dir + warp);
		float ySign = (sampleDir.y >= 0.0) ? 1.0 : -1.0;

		#if HAS_POP
		float capW = smoothstep(0.84, 0.92, abs(sampleDir.y));
		#else
		float capW = smoothstep(0.74, 0.88, abs(sampleDir.y));
		#endif

		// Skip cylinder projection entirely at the dome zenith cap (~22% of top-down projected dome area)
		if (capW > 0.999) {
			return EvalCapHex(sampleDir, fwRawCap, fwMin, fwMax, aaFadeStart, aaFadeEnd,
			                  nAround, capScale, ySign, seed, tearAngle, jitterSpan, needEvents);
		}

		float fwOverride = clamp(fwRawCyl, fwMin, fwMax);
		float aaFadeCyl = 1.0 - smoothstep(aaFadeStart, aaFadeEnd, fwRawCyl);
		float yClamped = clamp(sampleDir.y, -0.92, 0.92);
		float uCyl = (atan(sampleDir.x, sampleDir.z) / (2.0 * PI) + 0.5) * nAround;
		float vCyl = 0.5 * log((1.0 + yClamped) / max(1.0 - yClamped, 1e-4)) * cellPerRad;

		HexSample hCyl = ScaleHexAA(HexGrid2D(vec2(uCyl, vCyl), nAround, fwOverride, false, nAround, capScale, ySign, seed, tearAngle, jitterSpan, needEvents), aaFadeCyl);
		if (capW < 0.001) {
			return hCyl;
		}
		HexSample hCap = EvalCapHex(sampleDir, fwRawCap, fwMin, fwMax, aaFadeStart, aaFadeEnd,
		                            nAround, capScale, ySign, seed, tearAngle, jitterSpan, needEvents);

		HexSample blended;
		blended.line     = mix(hCyl.line,     hCap.line,     capW);
		blended.halo     = mix(hCyl.halo,     hCap.halo,     capW);
		blended.edgeGlow = mix(hCyl.edgeGlow, hCap.edgeGlow, capW);
		blended.vert     = mix(hCyl.vert,     hCap.vert,     capW);
		blended.cell     = mix(hCyl.cell,     hCap.cell,     capW);
		#if HAS_POP
		if (capW > 0.5) {
			blended.dCell      = hCap.dCell;
			blended.seamDist   = hCap.seamDist;
			blended.seamDistPx = hCap.seamDistPx;
		} else {
			blended.dCell      = hCyl.dCell;
			blended.seamDist   = hCyl.seamDist;
			blended.seamDistPx = hCyl.seamDistPx;
		}
		#else
		blended.dCell      = 10.0;
		blended.seamDist   = 10.0;
		blended.seamDistPx = 1000.0;
		#endif
		return blended;
	}
	#endif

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

	#if SURF_PLASMA
	// Seamless 3D roiling plasma ribbons for unlinked shields (Funnelweb & Odin's Pavise, no hexagons).
	// Calm state (disrupt == 0): smooth flowing caustic/ribbon currents.
	// Disrupted/no-charge state (disrupt -> 1+): turbulent high-frequency distortion & crackling static break up the smooth lines.
	vec3 RoilingPlasma(vec3 dir, float tSec, float seed, float disrupt) {
		float dAmt = clamp(disrupt, 0.0, 1.35);
		float tPl  = tSec * PLASMA_FLOW_SPEED;

		// Smooth slow-rolling domain warp (2 texture fetches for 3 channels)
		vec3 pFlow = dir * (PLASMA_SCALE * 0.88 * VNOISE_FREQ) + vec3(seed * 7.1, -tPl * 0.22, seed * 13.7);
		vec3 flowWarp = vec3(vnoise2(pFlow), vnoise1(pFlow + vec3(2.1, 7.4, 4.3)));

		// Turbulent disruption warp (zero when calm; roils & crackles in place with zero upward drift)
		vec3 turbWarp = vec3(0.0);
		float hfStatic = 0.0;
		if (dAmt > 0.01) {
			float turbScale = PLASMA_DISRUPT_FREQ * 0.624 * VNOISE_FREQ;
			vec3 pTurbA = dir * turbScale + vec3(seed * 19.3 + sin(tPl * 1.15) * 1.25, cos(tPl * 0.93) * 0.55, seed * 7.3 + cos(tPl * 1.07) * 1.25);
			vec3 pTurbB = dir * turbScale + vec3(2.6 - sin(tPl * 0.97) * 1.10, 8.3 - cos(tPl * 1.11) * 0.55, 6.2 + sin(tPl * 0.89) * 1.10);
			turbWarp = vec3(vnoise2(pTurbA), vnoise1(pTurbB));
			vec3 pHf1 = (dir * PLASMA_DISRUPT_FREQ + turbWarp * 0.70 + vec3(tPl * 0.85, sin(tPl * 1.40) * 0.35, -tPl * 0.75 + seed * 23.0)) * VNOISE_FREQ;
			vec3 pHf2 = (dir * (PLASMA_DISRUPT_FREQ * 1.6) + vec3(-tPl * 0.95, cos(tPl * 1.25) * 0.35, tPl * 0.80 + seed * 5.7)) * VNOISE_FREQ;
			float hf1 = 1.0 - abs(vnoise1(pHf1));
			float hf2 = vnoise1(pHf2);
			float buzz = 0.84 + 0.16 * sin(tPl * 22.0 + hf2 * 5.0 + seed * 41.0);
			hfStatic = (pow(clamp(hf1, 0.0001, 1.0), 4.0) * (0.72 + 0.40 * hf2) + max(hf2, 0.0) * 0.16) * buzz * clamp(dAmt, 0.0, 1.0);
		}

		vec3 pMain = dir * PLASMA_SCALE + flowWarp * PLASMA_WARP_AMP + turbWarp * (PLASMA_DISRUPT_WARP * dAmt) + vec3(0.0, -tPl * 0.28, seed * 11.3);
		float r1 = clamp(1.0 - abs(vnoise1(pMain * VNOISE_FREQ) * 1.12), 0.0001, 1.0);
		float r2 = clamp(1.0 - abs(vnoise1((pMain * 1.65 + vec3(3.7, -tPl * 0.20, 8.1)) * VNOISE_FREQ) * 1.12), 0.0001, 1.0);

		float sharpCalm = max(PLASMA_LINE_SHARP, 0.5);
		float linePow1 = mix(sharpCalm, max(sharpCalm * 0.79, 0.5), clamp(dAmt, 0.0, 1.0));
		float linePow2 = mix(sharpCalm + 0.8, max((sharpCalm + 0.8) * 0.74, 0.5), clamp(dAmt, 0.0, 1.0));
		float lines = pow(r1, linePow1) * 1.05 + pow(r2, linePow2) * 0.52;
		float veil  = pow(r1, 1.6) * PLASMA_VEIL_GAIN + pow(r2, 2.0) * (PLASMA_VEIL_GAIN * 0.46);
		float staticScaled = hfStatic * PLASMA_DISRUPT_GAIN;
		float totalLine = clamp(lines + staticScaled, 0.0, 1.80);
		return vec3(totalLine, veil + staticScaled * 0.36, staticScaled);
	}
	#endif

	#if SURF_ORGANIC
	vec2 hash22(vec2 p) {
		vec3 p3 = fract(vec3(p.xyx) * vec3(0.1031, 0.1030, 0.0973));
		p3 += dot(p3, p3.yzx + 33.33);
		return fract((p3.xx + p3.yz) * p3.zy);
	}

	struct OrganicSample {
		float vein;      // crisp curved cellular vein centerline
		float halo;      // soft bioluminescent vein halo
		float edgeGlow;  // membrane thickening near cell walls
		float node;      // glowing triple-junction sap droplet
		float cellRim;   // alveolar cell concavity gradient
		float cellHash;  // per-cell random phase in [0..1]
		vec3  bump;      // 3D tangent-space outward pillow vector for wet specular glint
	};

	OrganicSample EmptyOrganic() {
		OrganicSample s;
		s.vein     = 0.0;
		s.halo     = 0.0;
		s.edgeGlow = 0.0;
		s.node     = 0.0;
		s.cellRim  = 0.0;
		s.cellHash = 0.5;
		s.bump     = vec3(0.0);
		return s;
	}

	// Exact-border animated 2D Voronoi cellular membrane (uniform-width curved veins + webbed triple junctions)
	OrganicSample Voronoi2D(vec2 uv, float periodX, float fwOverride, float tSec, float seed, vec3 axisU, vec3 axisV) {
		vec2 iCell = floor(uv);
		vec2 fCell = fract(uv);
		float tAnim = tSec * 0.42 + seed * 19.3;

		vec2  mr    = vec2(0.0);
		vec2  mg    = vec2(0.0);
		vec2  bestC = vec2(0.0);
		float md    = 8.0;
		for (int oy = -1; oy <= 1; ++oy) {
			for (int ox = -1; ox <= 1; ++ox) {
				vec2 g  = vec2(float(ox), float(oy));
				vec2 nc = iCell + g;
				vec2 hc = (periodX > 0.5) ? vec2(mod(floor(nc.x + 0.5), periodX), nc.y) : nc;
				vec2 o  = hash22(hc + vec2(seed * 17.0, seed * 31.0));
				o = 0.5 + 0.36 * sin(tAnim + 6.283185 * o);
				vec2 r  = g + o - fCell;
				float d = dot(r, r);
				if (d < md) {
					md    = d;
					mr    = r;
					mg    = g;
					bestC = hc;
				}
			}
		}

		float dEdge1 = 8.0;
		float dEdge2 = 8.0;
		for (int oy = -1; oy <= 1; ++oy) {
			for (int ox = -1; ox <= 1; ++ox) {
				vec2 g  = mg + vec2(float(ox), float(oy));
				vec2 nc = iCell + g;
				vec2 hc = (periodX > 0.5) ? vec2(mod(floor(nc.x + 0.5), periodX), nc.y) : nc;
				vec2 o  = hash22(hc + vec2(seed * 17.0, seed * 31.0));
				o = 0.5 + 0.36 * sin(tAnim + 6.283185 * o);
				vec2 r  = g + o - fCell;
				vec2 diff = r - mr;
				float diffLen2 = dot(diff, diff);
				if (diffLen2 > 0.00001) {
					float d = dot(0.5 * (mr + r), diff * inversesqrt(diffLen2));
					if (d < dEdge1) {
						dEdge2 = dEdge1;
						dEdge1 = d;
					} else if (d < dEdge2) {
						dEdge2 = d;
					}
				}
			}
		}

		float edgeDist = max(dEdge1, 0.0);
		float nodeDist = length(vec2(edgeDist, max(dEdge2, 0.0)));
		// Organic vein filleting: veins flare naturally where 3 cells meet (insect wing / fungal hyphae)
		float fillet = 1.0 + 0.90 * exp(-nodeDist / 0.12);
		float fwLine = max(fwOverride * 1.05, 0.002);
		float edgePx = edgeDist / fwLine;
		#if IS_BACK_PASS
		float veinPx = 1.15 * fillet;
		#else
		float veinPx = 1.25 * fillet;
		#endif
		float vein     = 1.0 - smoothstep(max(veinPx - 0.55, 0.0), veinPx + 0.70, edgePx);
		float haloT    = 1.0 - smoothstep(0.0, max(veinPx * 4.4, 0.01), edgePx);
		float halo     = haloT * haloT;
		float edgeGlow = exp(-edgeDist / 0.14);
		float node     = exp(-(nodeDist * nodeDist) / (2.0 * 0.072 * 0.072));
		float cellRim  = exp(-edgeDist / 0.19);
		float cellHash = hash21(bestC + vec2(seed * 13.0, 5.7));

		OrganicSample s;
		s.vein     = vein;
		s.halo     = halo;
		s.edgeGlow = edgeGlow;
		s.node     = node;
		s.cellRim  = cellRim;
		s.cellHash = cellHash;
		s.bump     = axisU * (-mr.x) + axisV * (-mr.y);
		return s;
	}

	OrganicSample ScaleOrganicAA(OrganicSample s, float aaFade) {
		s.vein *= aaFade;
		s.halo *= aaFade;
		s.node *= aaFade;
		return s;
	}

	OrganicSample EvalCapOrganic(vec3 sampleDir, float fwRawCap, float fwMin, float fwMax, float aaFadeStart, float aaFadeEnd, float capScale, float tSec, float seed) {
		vec2 pCap = vec2(sampleDir.x, sampleDir.z) / (1.0 + abs(sampleDir.y));
		float fwCap = clamp(fwRawCap, fwMin, fwMax);
		float aaFadeCap = 1.0 - smoothstep(aaFadeStart, aaFadeEnd, fwRawCap);
		vec3 pU = normalize(vec3(1.0, 0.0, 0.0) - sampleDir * sampleDir.x + vec3(0.0, 1e-4, 0.0));
		vec3 pV = normalize(vec3(0.0, 0.0, 1.0) - sampleDir * sampleDir.z + vec3(0.0, 1e-4, 0.0));
		return ScaleOrganicAA(Voronoi2D(pCap * capScale, 0.0, fwCap, tSec, seed + 0.37, pU, pV), aaFadeCap);
	}

	// Seamless spherical biological Voronoi tissue (curved domain-warped organic chambers, zero UV seams)
	OrganicSample SphericalOrganic(vec3 dir, float dDirPx, float nAround, float tSec, float seed) {
		float nOrg       = max(floor(nAround * 0.62 + 0.5), 10.0);
		float cellPerRad = nOrg / (2.0 * PI);
		float capScale   = nOrg * 3.0 / (2.0 * PI);

		float fwMin = max(HEX_AA_FW_MIN, 0.002);
		float fwMax = max(HEX_AA_FW_MAX, fwMin + 0.005);
		float aaFadeStart = 0.22;
		float aaFadeEnd   = 0.44;

		float yC    = clamp(dir.y, -0.92, 0.92);
		float ySafe = sqrt(1.0 - yC * yC);
		float fwRawCyl = dDirPx * cellPerRad * 1.12 / ySafe;
		float fwRawCap = dDirPx * capScale / (1.0 + abs(dir.y));

		#if !HAS_POP
		if (min(fwRawCyl, fwRawCap) >= aaFadeEnd) {
			return EmptyOrganic();
		}
		#endif

		float inv1py = 1.0 / max(1.0 + dir.y, 0.05);
		vec3 tangU = vec3(1.0 - dir.x * dir.x * inv1py, -dir.x, -dir.x * dir.z * inv1py);
		vec3 tangV = vec3(-dir.x * dir.z * inv1py, -dir.z, 1.0 - dir.z * dir.z * inv1py);

		// Smooth fluid tangent warp bends polygonal Voronoi bisectors into curved sinewy veins
		float tOrg = tSec * 0.30 + seed * 17.3;
		vec2 w0 = vnoise2(dir * (cellPerRad * 1.30 * VNOISE_FREQ) + vec3(tOrg * 0.42, -tOrg * 0.35, 3.1));
		vec2 w1 = vnoise2(dir * (cellPerRad * 2.95 * VNOISE_FREQ) + vec3(-tOrg * 0.58, tOrg * 0.48, 8.7));
		vec2 warp2 = w0 * 0.21 + w1 * 0.07;
		vec3 sampleDir = normalize(dir + (tangU * warp2.x + tangV * warp2.y) / max(cellPerRad, 1.0));

		float capW = smoothstep(0.72, 0.88, abs(sampleDir.y));
		if (capW > 0.999) {
			return EvalCapOrganic(sampleDir, fwRawCap, fwMin, fwMax, aaFadeStart, aaFadeEnd, capScale, tSec, seed);
		}

		float fwOverride = clamp(fwRawCyl, fwMin, fwMax);
		float aaFadeCyl = 1.0 - smoothstep(aaFadeStart, aaFadeEnd, fwRawCyl);
		float yClamped = clamp(sampleDir.y, -0.92, 0.92);
		float uCyl = (atan(sampleDir.x, sampleDir.z) / (2.0 * PI) + 0.5) * nOrg;
		float vCyl = 0.5 * log((1.0 + yClamped) / max(1.0 - yClamped, 1e-4)) * cellPerRad;
		vec3 cU = normalize(vec3(sampleDir.z, 0.0, -sampleDir.x) + vec3(1e-4, 0.0, 0.0));
		vec3 cV = normalize(cross(sampleDir, cU));

		OrganicSample sCyl = ScaleOrganicAA(Voronoi2D(vec2(uCyl, vCyl), nOrg, fwOverride, tSec, seed, cU, cV), aaFadeCyl);
		if (capW < 0.001) {
			return sCyl;
		}
		OrganicSample sCap = EvalCapOrganic(sampleDir, fwRawCap, fwMin, fwMax, aaFadeStart, aaFadeEnd, capScale, tSec, seed);

		OrganicSample blended;
		blended.vein     = mix(sCyl.vein,     sCap.vein,     capW);
		blended.halo     = mix(sCyl.halo,     sCap.halo,     capW);
		blended.edgeGlow = mix(sCyl.edgeGlow, sCap.edgeGlow, capW);
		blended.node     = mix(sCyl.node,     sCap.node,     capW);
		blended.cellRim  = mix(sCyl.cellRim,  sCap.cellRim,  capW);
		blended.cellHash = mix(sCyl.cellHash, sCap.cellHash, capW);
		blended.bump     = mix(sCyl.bump,     sCap.bump,     capW);
		return blended;
	}
	#endif

	// Tunable drifting discharge hotspots around perimeter (nodes precomputed in Lua into uHot[])
	vec2 EvalHotspots(vec3 LDir) {
		int hsCount = HOTSPOT_COUNT;
		if (hsCount <= 0) {
			return vec2(0.0);
		}
		vec2 az = LDir.xz / max(length(LDir.xz), 1e-4);
		float hWide = 0.0;
		float hPeak = 0.0;
		for (int i = 0; i < MAX_HOTSPOTS; ++i) {
			if (i >= hsCount) {
				break;
			}
			float ca = max(dot(az, vec2(uHot[3 * i + 0], uHot[3 * i + 1])), 0.0);
			float breath = uHot[3 * i + 2];
			float ca2 = ca * ca;
			float ca4 = ca2 * ca2;
			float ca8 = ca4 * ca4;
			float ca16 = ca8 * ca8;
			float ca32 = ca16 * ca16;
			hWide += (ca8 * ca4 * ca2) * breath;
			hPeak += (ca32 * ca4 * ca2) * breath;
		}
		return vec2(clamp(hWide, 0.0, 1.0), clamp(hPeak, 0.0, 1.0));
	}

	#if !IS_BACK_PASS
	#define SKY_NOISE(p, o) vnoise1((p) * VNOISE_FREQ + (o))
]] .. skyEnvGlsl .. [[

	vec2 OctUV(vec3 d) {
		vec2 p = d.xz / (abs(d.x) + abs(d.y) + abs(d.z));
		if (d.y < 0.0) {
			vec2 sgn = vec2(p.x >= 0.0 ? 1.0 : -1.0, p.y >= 0.0 ? 1.0 : -1.0);
			p = (1.0 - abs(p.yx)) * sgn;
		}
		return p * 0.5 + 0.5;
	}
	#endif

	void main(void) {
		// Hoist vLocalDir derivatives before any early return so early-outs never corrupt screen-space AA
		vec3 dLdx = dFdx(vLocalDir);
		vec3 dLdy = dFdy(vLocalDir);
		float dDirPx = max(sqrt(0.5 * (dot(dLdx, dLdx) + dot(dLdy, dLdy))), 1e-5);
		vec3 dPdx = dLdx * size;
		vec3 dPdy = dLdy * size;

		vec3 N = normalize(vLocalDir);
		#if SURF_ORGANIC
		#if HAS_POP
		vec3 P = uCenter + vObjPos;
		#else
		vec3 P = uCenter + N * (size * vBreath);
		#endif
		#else
		// Exact camera-ray / mathematical-sphere intersection removes polygon chord offset so
		// intersecting spheres meet on the exact same 3D circle with zero doubled seam line.
		vec3 P = uCenter + N * size;
		{
			vec3 pChord = uCenter + vLocalDir * size;
			vec3 rayD = normalize(pChord - uCamPos);
			vec3 oc = uCamPos - uCenter;
			float b = dot(oc, rayD);
			float c = dot(oc, oc) - size * size;
			float disc = b * b - c;
			if (disc >= 0.0) {
				float h = sqrt(disc);
				#if IS_BACK_PASS
				float tHit = -b + h;
				#else
				float tHit = -b - h;
				#endif
				if (tHit > 0.0) {
					P = uCamPos + rayD * tHit;
					N = (P - uCenter) / max(size, 1e-4);
				}
			}
		}
		#endif

		// Per-fragment Air LOS clip for enemy shields (early-out before depth/hex/noise math)
		float airLosMask = 1.0;
		if (useAirLosMask > 0.5) {
			vec2 airLosUV = clamp(P.xz * invMapSize, vec2(0.0), vec2(1.0));
			float airLos = texture2D(airLosTex, airLosUV).r;
			airLosMask = smoothstep(0.05, 0.75, airLos);
			if (airLosMask < 0.002) {
				gl_FragColor = vec4(0.0);
				return;
			}
		}

		// Early scene-depth occlusion test (1-fetch packed FP16 depth in FBO path; true early return)
		float fragLinZ   = max(vFragLinZ, 0.01);
		float signedDiff = 1e6;
		bool  hasScene   = false;
		float rawDepthGrad = 0.0;
		if (hasDepth > 0.5) {
			vec2 screenUV = (gl_FragCoord.xy - viewGeom.zw) * viewGeom.xy;
			if (useResolvedDepth > 0.5) {
				vec2 packedLin = texture2D(mapDepthTex, screenUV).rg;
				float sceneLinZ = dot(packedLin, vec2(16.0, 1.0));
				if (sceneLinZ < LIN_SKY_MIN) {
					signedDiff = sceneLinZ - fragLinZ;
					hasScene = true;
				}
			} else {
				float sceneD = NearestSceneDepth(screenUV);
				if (sceneD < 0.99995) {
					signedDiff = LinearizeDepth(sceneD) - fragLinZ;
					hasScene = true;
				}
			}
			// Computed before the occlusion return below. (Air LOS can still return earlier, which
			// is invisible because airLosMask ~ 0 at the LOS edge.)
			float clampedSD = clamp(signedDiff, -10.0, 200.0);
			rawDepthGrad = length(vec2(dFdx(clampedSD), dFdy(clampedSD)));
			if (useFBO > 0.5 && signedDiff < -0.15) {
				gl_FragColor = vec4(0.0);
				return;
			}
		}

		#if HAS_POP
		float popT = popParams.w;
		#endif

		vec3 V = normalize(uCamPos - P);
		float NdotV   = abs(dot(N, V));
		float fresnel = clamp(1.0 - NdotV, 0.0, 1.0);
		float fSafe   = max(fresnel, 0.0001);
		float seed      = uDrawA.x;
		float nAround   = uDrawA.y;
		float chargeVis = uDrawA.z;
		float seamScale = uDrawA.w;
		float tSec      = uTimeSec;

		vec3 vividTint = uVividTint;
		vec3 bodyCol   = mix(vividTint, vec3(1.0), 0.22);
		vec3 edgeCol   = mix(vividTint, vec3(1.0), 0.44);
		vec3 hotCore   = mix(vividTint, vec3(1.0), 0.80);

		// 1. 3D Geodesic Inward Impact Ripple
		ImpactSample hit = EvalImpactFlash(N, tSec);

		// 2. True 3D semi-fusion FIRST (enables buried seam/conduction gating & buried hex warp LOD)
		float fuseBlend = clamp(size * 0.045, 5.0, 22.0);
		float joinHeight = hasScene ? max(signedDiff, 0.0) * max(V.y, 0.15) : max(P.y - uCenter.y, 0.0);
		FuseSample fuse = EvalFusion(P, N, dPdx, dPdy, fragLinZ, fuseBlend, seamScale, joinHeight, tSec);

		#if SURF_PLASMA || SURF_ORGANIC
		float seamCoreMask     = mix(FUSE_ALT_SEAM_INT,      1.0, fuse.extMask);
		float seamGlowMask     = mix(FUSE_ALT_SEAM_INT,      1.0, fuse.extMask);
		float hexFuseMask      = mix(FUSE_ALT_SURF_INT,      1.0, fuse.extMask);
		float hazeFuseMask     = mix(FUSE_ALT_HAZE_INT,      1.0, fuse.extMask);
		float glassFuseMask    = mix(FUSE_ALT_GLASS_INT,     1.0, fuse.extMask);
		float rimTightFuseMask = mix(FUSE_ALT_RIM_TIGHT_INT, 1.0, fuse.extMask);
		float rimWideFuseMask  = mix(FUSE_ALT_RIM_WIDE_INT,  1.0, fuse.extMask);
		#else
		// Small mobile shields (Thug, Convict, Felon, Comm) can keep stronger internal edge, ground,
		// and glass sheen visibility when nested inside large area domes without cluttering large stacks.
		float smallMask   = 1.0 - smoothstep(130.0, 240.0, size);
		float smallBoost  = smallMask * clamp(FUSE_SMALL_INT_BOOST, 0.0, 1.0);
		float intSeamCore = mix(FUSE_SEAM_CORE_INT, 1.0,  smallBoost * 0.55);
		float intSeamGlow = mix(FUSE_SEAM_GLOW_INT, 1.0,  smallBoost * 0.55);
		float intRimTight = mix(FUSE_RIM_TIGHT_INT, 1.0,  smallBoost * 0.55);
		float intRimWide  = mix(FUSE_RIM_WIDE_INT,  1.0,  smallBoost * 0.35);
		float intGlass    = mix(FUSE_GLASS_INT,     0.65, smallBoost * 0.50);

		float seamCoreMask     = mix(intSeamCore,   1.0, fuse.extMask);
		float seamGlowMask     = mix(intSeamGlow,   1.0, fuse.extMask);
		float hexFuseMask      = mix(FUSE_HEX_INT,  1.0, fuse.extMask);
		float hazeFuseMask     = mix(FUSE_HAZE_INT, 1.0, fuse.extMask);
		float glassFuseMask    = mix(intGlass,      1.0, fuse.extMask);
		float rimTightFuseMask = mix(intRimTight,   1.0, fuse.extMask);
		float rimWideFuseMask  = mix(intRimWide,    1.0, fuse.extMask);
		#endif

		float groundHexProx = 0.0;
		#if !SURF_PLASMA && !SURF_ORGANIC
		if (hasScene && signedDiff > -4.0 && fuse.extMask > 0.002 && GROUND_HEX_GAIN > 0.001) {
			float gHexRange = max(GROUND_HEX_RANGE, 4.0) * seamScale;
			groundHexProx = exp(-max(signedDiff, 0.0) / gHexRange) * fuse.extMask;
		}
		#endif

		// 3. Gated Rim Noise, Azimuth atan, Hotspots & Buried-Aware Ground Seam
		float rimTight = pow(fSafe, max(RIM_TIGHT_POWER, 0.1)) * RIM_TIGHT_GAIN;
		bool  needRim        = (rimTight * rimTightFuseMask * chargeVis) > 0.004;
		bool  inGroundBand   = (hasScene && signedDiff > -4.0 && signedDiff < 145.0 * seamScale);
		bool  needSeamGlow   = (seamGlowMask > 0.004);
		bool  needGroundWork = inGroundBand && (needSeamGlow || seamCoreMask > 0.004);

		float localAng = 0.0;
		float ang01    = 0.0;
		if (needGroundWork || needRim) {
			localAng = atan(N.z, N.x);
			ang01 = localAng * (0.5 / PI) + 0.5;
		}
		float rimNoise = needRim ? (0.80 + 0.20 * smoothNoise1DPer(ang01 * 12.0 + tSec * 0.10, 12.0, seed * 23.1)) : 0.90;

		float hotWide = 0.0;
		float hotPeak = 0.0;
		if (needGroundWork || (needRim && N.y < 0.65)) {
			vec2 hot = EvalHotspots(N);
			float sideBoost = 0.58 + 0.62 * pow(fresnel, 1.8);
			hotWide = clamp(hot.x * sideBoost, 0.0, 1.0);
			hotPeak = clamp(hot.y * sideBoost, 0.0, 1.0);
		}

		float seamCore  = 0.0;
		float seamMid   = 0.0;
		float seamAura  = 0.0;
		float splitCore = 0.0;
		float splitGlow = 0.0;
		float baseGrad  = 0.0;
		float baseTight = 0.0;

		if (needGroundWork) {
			float depthDiff = max(signedDiff, 0.0);

			if (needSeamGlow) {
				baseTight = exp(-depthDiff / (24.0 * seamScale));
				baseGrad  = exp(-depthDiff / (62.0 * seamScale));
			}

			float elmoPerPx = ElmoPerPx(fragLinZ);
			float dGrad  = clamp(rawDepthGrad, elmoPerPx * 0.55, elmoPerPx * 3.2);
			float seamPx = depthDiff / max(dGrad, 0.05);

			if (needSeamGlow) {
				float auraW = mix(6.5, max(HOTSPOT_AURA_PX, 1.0), hotWide);
				seamAura = exp(-seamPx / auraW) * mix(0.10, 0.72, hotWide);
			}

			if (seamPx < 75.0) {
				float gWidth = max(GROUND_SEAM_WIDTH, 0.25);
				#if SURF_ORGANIC
				// Smooth oozing bioluminescent ground meniscus & fungal mist (no jagged electric lightning)
				float orgWave  = vnoise1((N * 5.2 + vec3(seed * 7.1, -tSec * 0.28, tSec * 0.22)) * VNOISE_FREQ) * 2.8
				               + vnoise1((N * 11.5 + vec3(-tSec * 0.38, seed * 11.3, 2.5)) * VNOISE_FREQ) * 1.0;
				float dSeamPx  = max(seamPx + orgWave * mix(0.55, 1.35, hotWide), 0.0);
				float bioPulse = 0.84 + 0.16 * sin(tSec * 2.6 + localAng * 5.0 + seed * 19.0);
				float coreW    = mix(gWidth * 0.85, gWidth * 1.60, hotPeak);
				seamCore = exp(-(dSeamPx * dSeamPx) / (2.0 * coreW * coreW)) * mix(0.42, 0.90, hotPeak) * bioPulse;
				if (needSeamGlow) {
					float midW = mix(gWidth * 2.4, max(gWidth * 4.8, 11.5), hotWide);
					seamMid = exp(-dSeamPx / midW) * mix(0.46, 1.15, hotWide) * bioPulse;
					float mistGate = smoothstep(-0.15, 0.55, vnoise1((N * 3.8 + vec3(seed * 9.1, -tSec * 0.35, tSec * 0.18)) * VNOISE_FREQ))
					               * mix(0.35, 1.00, hotWide);
					splitGlow = exp(-max(seamPx - 4.0, 0.0) / 7.5) * mistGate * 0.62;
				}
				#else
				float zigFast  = boltWavePer(ang01, 28.0, tSec * 0.07, seed * 31.0);
				float zigFine  = boltWavePer(ang01, 64.0, -tSec * 0.11, seed * 71.0 + 9.0);
				float wobblePx = (zigFast * 1.45 + zigFine * 0.65) * mix(0.35, 1.45, hotWide);
				float dSeamPx  = max(seamPx + wobblePx, 0.0);

				float buzz  = 0.91 + 0.09 * sin(tSec * 24.0 + localAng * 13.0 + seed * 37.0);
				float coreW = mix(gWidth, gWidth * 1.65, hotPeak);
				seamCore = exp(-(dSeamPx * dSeamPx) / (2.0 * coreW * coreW)) * mix(0.55, 1.20, hotPeak) * buzz;
				if (needSeamGlow) {
					float midW = mix(gWidth * 3.0, max(gWidth * 4.5, 9.5), hotWide);
					seamMid = exp(-dSeamPx / midW) * mix(0.42, 1.15, hotWide) * buzz;
				}

				float splitWave  = 0.5 + 0.5 * boltWavePer(ang01, 22.0, -tSec * 0.08, seed * 43.0 + 3.0);
				float splitOffPx = mix(2.5, 11.5, splitWave * (0.35 + 0.65 * hotWide));
				float splitGate  = smoothstep(-0.10, 0.48, vnoise1((N * 4.5 + vec3(seed * 9.1, tSec * 0.22, -tSec * 0.16)) * VNOISE_FREQ))
				                 * mix(0.08, 1.00, hotWide);
				float dSplitPx = abs(seamPx - splitOffPx);
				splitCore = exp(-(dSplitPx * dSplitPx) / (2.0 * 0.85 * 0.85)) * splitGate;
				if (needSeamGlow) {
					splitGlow = exp(-dSplitPx / 3.0) * splitGate;
				}
				#endif
			}
		}

		float gGain = max(GROUND_SEAM_GAIN, 0.0);
		seamCore  *= seamCoreMask * gGain;
		splitCore *= seamCoreMask * gGain;
		seamMid   *= seamGlowMask * gGain;
		seamAura  *= seamGlowMask * gGain;
		splitGlow *= seamGlowMask * gGain;

		// 4. Surface pattern LAST: seamless 3D hex lattice (with event gating & buried warp LOD) OR roiling 3D plasma
		float hexLine       = 0.0;
		float hexHalo       = 0.0;
		float hexEdgeGlow   = 0.0;
		float hexVert       = 0.0;
		float hexCell       = 0.5;
		float hexPattern    = 0.0;
		float cellShimmer   = 0.0;
		float plasmaLine    = 0.0;
		float plasmaStatic  = 0.0;
		float hexDCell      = 10.0;
		float hexSeamDist   = 10.0;
		float hexSeamDistPx = 1000.0;
		#if SURF_ORGANIC
		float orgCellRim    = 0.0;
		float orgMicroVein  = 0.0;
		float orgSapPulse   = 1.0;
		vec3  orgBump       = vec3(0.0);
		#endif

		bool needHexEvents = (baseGrad > 0.001 || baseTight > 0.001) || (hit.hex > 0.001) || (hit.sheath > 0.001) || (fuse.joinProx > 0.002);
		vec3 hitN = (dot(hit.warp, hit.warp) > 1e-8) ? normalize(N + hit.warp) : N;

		#if SURF_PLASMA
		{
			vec3 pl      = RoilingPlasma(hitN, tSec, seed, plasmaDisrupt);
			plasmaLine   = pl.x;
			plasmaStatic = pl.z;
			hexPattern   = pl.x * 0.72 + pl.y * 0.38;
			hexLine      = clamp(pl.x * 0.85, 0.0, 1.0);
			hexEdgeGlow  = clamp(pl.y * 1.4,  0.0, 1.0);
			cellShimmer  = clamp(pl.y * 1.5,  0.0, 1.0);
		}
		#elif SURF_ORGANIC
		{
			OrganicSample org = SphericalOrganic(hitN, dDirPx, nAround, tSec, seed);
			hexLine      = org.vein;
			hexHalo      = org.halo;
			hexEdgeGlow  = org.edgeGlow;
			hexVert      = org.node;
			hexCell      = org.cellHash;
			orgCellRim   = org.cellRim;
			orgBump      = org.bump;

			// Peristaltic bioluminescent sap wave pulsing upward through the cellular vein network
			float flowN  = vnoise1(N * (4.2 * VNOISE_FREQ) + vec3(seed * 7.1, -tSec * 0.55, seed * 11.3));
			orgSapPulse  = 0.74 + 0.26 * sin(tSec * 2.2 - N.y * 8.5 + org.cellHash * 6.28318 + flowN * 3.2);
			float microR = clamp(1.0 - abs(vnoise1(N * (11.0 * VNOISE_FREQ) + vec3(seed * 5.3, -tSec * 0.22, tSec * 0.16))), 0.0001, 1.0);
			orgMicroVein = pow(microR, 7.0) * (1.0 - org.vein * 0.65) * 0.38;
			hexPattern   = (org.vein * orgSapPulse + org.halo * 0.28 + orgMicroVein) * 1.05;
			#if !IS_BACK_PASS
			float cytoN  = 0.5 + 0.5 * vnoise1(N * (6.5 * VNOISE_FREQ) + vec3(seed * 3.7, -tSec * 0.26, tSec * 0.21));
			cellShimmer  = clamp(org.cellRim * 0.65 + cytoN * 0.35, 0.0, 1.0);
			#endif
		}
		#else
		{
			float jitterSpan = 9.0 / max(nAround, 8.0);
			#if HAS_POP
			float tearAngleHex = mix(-0.35 * jitterSpan - 0.08, 1.28 + 0.55 * jitterSpan + 0.08, smoothstep(0.0, 0.94, max(popT, 0.0)));
			#else
			float tearAngleHex = 0.0;
			#endif
			float warpDetail = (nbrBlocks > 0) ? max(smoothstep(-4.0 * fuseBlend, -fuseBlend, fuse.minSd), smoothstep(0.55, 0.90, FUSE_HEX_INT)) : 1.0;
			HexSample hexData = SphericalHex(hitN, dDirPx, nAround, tSec, seed, fresnel, tearAngleHex, jitterSpan, needHexEvents, warpDetail);
			hexLine       = hexData.line;
			hexHalo       = hexData.halo;
			hexEdgeGlow   = hexData.edgeGlow;
			hexVert       = hexData.vert;
			hexCell       = hexData.cell;
			hexDCell      = hexData.dCell;
			hexSeamDist   = hexData.seamDist;
			hexSeamDistPx = hexData.seamDistPx;
			hexPattern    = (hexLine + hexHalo * GLOW_STRENGTH) * 0.968;
			#if !IS_BACK_PASS
			cellShimmer   = 0.5 + 0.5 * sin(hexCell * 24.0 + tSec * 0.60 + seed * 12.0);
			#endif
		}
		#endif

		// 5. Top-down containment-failure tear (compiled only into HAS_POP variants)
		float popShellKeep = 1.0;
		vec3  popAddRgb    = vec3(0.0);
		#if HAS_POP
		{
			float tClamp      = clamp(popT, 0.0, 1.0);
			float tailFade    = 1.0 - smoothstep(0.82, 0.99, tClamp);
			// Progressive transparency across the collapse so the dying dome fades gently instead of staying opaque
			float ageFade     = pow(max(1.0 - tClamp, 0.0001), 1.15) * tailFade;
			float seamFade    = smoothstep(0.0, 0.07, tClamp) * pow(max(1.0 - tClamp, 0.0001), 0.90) * tailFade;
			// Scale seam brightness by live dome visibility so faint shields (e.g. Pavise) stay subtle
			float popVisScale = clamp(chargeVis, 0.25, 1.0);
			vec3  energyHue   = mix(vividTint, vec3(1.0), 0.14);

			#if SURF_PLASMA
			{
				// Top-down plasma collapse: opens at the crown and cascades downward with roiling drapery noise
				float heightField = 1.0 - clamp(N.y, -0.25, 1.0);
				float lopsided = (N.x * cos(seed * 6.28318) + N.z * sin(seed * 6.28318)) * 0.07;
				float tearAngle = mix(-0.18, 1.46, smoothstep(0.0, 0.94, tClamp));
				float ripN = vnoise1(vec3(N.x * 4.5, N.y * 2.2 + tClamp * 1.4, N.z * 4.5) * VNOISE_FREQ + vec3(seed * 7.1, 0.0, 3.1)) * 0.19
				           + vnoise1(vec3(N.x * 11.0, N.y * 5.0 + tClamp * 2.6, N.z * 11.0) * VNOISE_FREQ + vec3(4.1, 0.0, 1.7)) * 0.06;
				float dTear = (heightField + lopsided + ripN) - tearAngle;
				if (dTear < -0.26) {
					gl_FragColor = vec4(0.0);
					return;
				}
				popShellKeep = smoothstep(-0.015, 0.045, dTear) * ageFade;
				float coreDist = dTear - 0.020;
				float lipCore  = exp(-(coreDist * coreDist) / (2.0 * 0.026 * 0.026));
				float lipHalo  = exp(-abs(dTear - 0.015) / 0.11) * smoothstep(-0.09, 0.02, dTear);
				float wakeN    = 0.5 + 0.5 * vnoise1(N * (15.0 * VNOISE_FREQ) + vec3(0.0, -tClamp * 5.0, 2.3));
				float wake     = smoothstep(-0.24, -0.01, dTear) * (1.0 - smoothstep(-0.01, 0.04, dTear))
				               * pow(wakeN, 1.6);
				float lipEnergy = (lipCore * 0.52 + lipHalo * 0.20 + hexLine * lipHalo * 0.22 + wake * 0.18) * POP_SEAM_GAIN * popVisScale;
				popAddRgb = EnergyGlow(lipEnergy, energyHue) * (0.85 + 0.15 * lipCore) * seamFade;
			}
			#elif SURF_ORGANIC
			{
				// Organic top-down unraveling: the deflating membrane tears open at the crown
				// and sloughs downward in ragged hanging curtains, broken vein strands, and falling droplets
				float heightField = 1.0 - clamp(N.y, -0.25, 1.0);
				// Vertically stretched drapery noise -> uneven hanging lobes & sagging shreds (zero pole seam)
				float drape1 = vnoise1(vec3(N.x * 4.2, N.y * 1.6 + tClamp * 0.85, N.z * 4.2) * VNOISE_FREQ + vec3(seed * 7.1, 0.0, seed * 13.3));
				float drape2 = vnoise1(vec3(N.x * 9.8, N.y * 3.0 + tClamp * 1.45, N.z * 9.8) * VNOISE_FREQ + vec3(3.1, 1.7, 8.7));
				float lopsided = (N.x * cos(seed * 6.28318) + N.z * sin(seed * 6.28318)) * 0.06;
				float cellWeak = (hexCell - 0.5) * 0.17;
				float veinResist = clamp(hexLine * 0.75 + hexEdgeGlow * 0.35 + hexVert * 0.45, 0.0, 1.0) * 0.15;

				// Starts immediately at the crown and cascades naturally down to the ground
				float fallCurve = smoothstep(0.0, 0.95, tClamp);
				float tearSweep = mix(-0.22, 1.52, fallCurve);
				float dFilm = (heightField + drape1 * 0.21 + drape2 * 0.075 + cellWeak + veinResist + lopsided) - tearSweep;

				if (dFilm < -0.42) {
					gl_FragColor = vec4(0.0);
					return;
				}

				popShellKeep = smoothstep(-0.020, 0.055, dFilm) * ageFade;

				// Crisp delicate wet-membrane curled edge (no pre-tear glow blobs, no plasma burn)
				float rimDist = dFilm - 0.012;
				float wetEdge = exp(-(rimDist * rimDist) / (2.0 * 0.018 * 0.018)) * smoothstep(0.055, 0.010, dFilm);
				float wetHalo = exp(-abs(dFilm - 0.008) / 0.055) * smoothstep(-0.05, 0.015, dFilm) * smoothstep(0.08, 0.01, dFilm);

				// Tattered cellular vein skeleton & falling sap/mucus droplets breaking apart behind the tear
				float wakeMask   = smoothstep(-0.40, -0.005, dFilm) * (1.0 - smoothstep(-0.005, 0.045, dFilm));
				float shredN     = 0.5 + 0.5 * vnoise1(vec3(N.x * 11.0, N.y * 5.5 + tClamp * 4.2, N.z * 11.0) * VNOISE_FREQ + vec3(seed * 5.3, 1.9, 7.1));
				float strandKeep = smoothstep(0.16, 0.66, shredN + (dFilm + 0.22) * 1.1);
				float veinStrands = wakeMask * strandKeep * (hexLine * 0.95 + hexVert * 1.15 + hexHalo * 0.24);

				// Tiny bioluminescent droplets drifting downward (+popT on Y moves 3D noise downward)
				float dropField = 0.5 + 0.5 * vnoise1(vec3(N.x * 22.0, N.y * 13.0 + tClamp * 7.8, N.z * 22.0) * VNOISE_FREQ + vec3(2.3, 0.0, 9.7));
				float droplets  = wakeMask * pow(clamp(dropField, 0.0001, 1.0), 4.6) * 0.95;

				// Soft olive-chartreuse wet tissue hue (organic & subdued, never blinding white)
				vec3 tissueHue = mix(vividTint, vec3(0.86, 0.96, 0.52), 0.32);
				vec3 dropHue   = mix(vividTint, vec3(0.95, 1.00, 0.72), 0.56);
				float edgeAmt  = (wetEdge * 0.42 + wetHalo * 0.14) * POP_SEAM_GAIN * popVisScale;
				popAddRgb = (tissueHue * (edgeAmt + veinStrands * 0.85) + dropHue * droplets) * seamFade;
			}
			#else
			{
				bool alive = (hexDCell >= 0.0);
				float crackle = 0.82 + 0.26 * (0.5 + 0.5 * vnoise1(N * (24.0 * VNOISE_FREQ) + vec3(0.0, tClamp * 10.0, 3.7)));
				float seamCoreHex = exp(-(hexSeamDistPx * hexSeamDistPx) / (2.0 * 2.1 * 2.1)) * crackle;
				float seamMidHex  = exp(-hexSeamDist / 0.095) * crackle;
				float seamHaloHex = exp(-hexSeamDist / 0.24);

				if (!alive) {
					if (hexSeamDist > 0.42 && hexDCell < -0.10) {
						gl_FragColor = vec4(0.0);
						return;
					}
					popShellKeep = 0.0;
					float outerE    = seamCoreHex * 0.65 + seamMidHex * 0.32 + seamHaloHex * 0.12;
					float trailFade = smoothstep(-0.10, 0.0, hexDCell);
					float trailWire = (hexLine * 0.50 + hexEdgeGlow * 0.20) * trailFade * 0.45;
					float totalOut  = (outerE + trailWire) * POP_SEAM_GAIN * popVisScale;
					if (totalOut * seamFade < 0.004) {
						gl_FragColor = vec4(0.0);
						return;
					}
					popAddRgb = EnergyGlow(totalOut, energyHue) * (0.88 + 0.12 * seamCoreHex) * seamFade;
				} else {
					popShellKeep = ageFade;
					float edgeEnergy = seamCoreHex * 0.72 + seamMidHex * 0.36 + seamHaloHex * 0.14;
					float nearFront  = exp(-hexDCell / 0.14);
					float frontEdges = nearFront * (hexLine * 0.55 + hexEdgeGlow * 0.22);
					float preUnzip   = exp(-hexDCell / 0.045) * 0.10;
					float totalIn    = (edgeEnergy + frontEdges + preUnzip) * POP_SEAM_GAIN * popVisScale;
					popAddRgb = EnergyGlow(totalIn, energyHue) * (0.88 + 0.12 * seamCoreHex) * seamFade;
				}
			}
			#endif
		}
		#endif

		// 6. Selective Bottom-Row Conduction (skipped on buried walls where seamGlowMask ~ 0 or in empty hex interiors)
		float hexConduct = 0.0;
		if (needSeamGlow && (baseGrad > 0.001 || baseTight > 0.001) && max(hexLine, max(hexEdgeGlow, hexVert)) > 0.004) {
			float climbNoise = vnoise1((N * 8.0 + vec3(0.0, -tSec * 1.05, seed * 7.3)) * VNOISE_FREQ);
			#if SURF_PLASMA
			float cellWave   = 0.35 + 0.55 * plasmaLine + 0.35 * climbNoise;
			#else
			float cellWave   = 0.42 + 0.36 * sin(hexCell * 25.1 + tSec * 2.1 + seed * 11.0) + 0.44 * climbNoise;
			#endif
			float cellPath   = smoothstep(0.24, 0.90, cellWave);
			float hotDrive   = 0.06 + 1.15 * hotWide + 0.75 * hotPeak;
			hexConduct = (baseTight * (0.35 + 0.65 * cellPath) + baseGrad * cellPath * 0.95) * hotDrive * seamGlowMask;
		}

		// 7. Final Premultiplied RGBA — Two-layer additive Fresnel rim + surface + static curved-glass reflection
		float rimWide      = pow(fSafe, max(RIM_WIDE_POWER, 0.1)) * RIM_WIDE_GAIN;
		float limbElev     = clamp(N.y, 0.0, 1.0);
		float heightWeight = mix(1.18, 0.42, smoothstep(0.06, 0.90, limbElev));
		float hotLimbTie   = 1.0 + 0.35 * hotWide * (1.0 - smoothstep(0.10, 0.65, limbElev));
		float rimTightMod  = rimTight * rimNoise * heightWeight * hotLimbTie * rimTightFuseMask;
		float rimWideMod   = rimWide  * mix(1.04, 0.84, smoothstep(0.20, 0.95, limbElev)) * rimWideFuseMask;

		#if SURF_ORGANIC
		vec3 rimWideCol  = mix(vividTint, vec3(0.94, 1.00, 0.74), 0.16) * 0.96;
		vec3 rimTightCol = mix(rimWideCol, vec3(0.98, 1.00, 0.86), smoothstep(0.75, 0.99, fresnel) * mix(0.50, 1.0, fuse.extMask));
		vec3 hexLineCol  = mix(vividTint, vec3(0.95, 1.00, 0.68), 0.46);
		vec3 orgNodeCol  = mix(vividTint, vec3(1.00, 1.00, 0.82), 0.72);
		#else
		vec3 rimWideCol  = mix(vividTint, vec3(0.92, 0.88, 1.00), 0.16) * 0.96;
		vec3 rimTightCol = mix(rimWideCol, vec3(1.0), smoothstep(0.75, 0.99, fresnel) * mix(0.50, 1.0, fuse.extMask));
		vec3 hexLineCol  = mix(vividTint, vec3(0.93, 0.94, 0.95), HEX_COLOR_WHITE_MIX);
		#endif

		vec3 groundCoreCol = mix(edgeCol, vec3(1.0), clamp(GROUND_SEAM_WHITE, 0.0, 1.0));
		#if IS_BACK_PASS
		{
			float backGain = BACK_HEX_GAIN * mix(BACK_HEX_FRES_MIN, BACK_HEX_FRES_MAX, fresnel) * hexFuseMask;
			#if SURF_PLASMA
			vec3 backHexRgb = mix(edgeCol, hexLineCol, 0.55) * (backGain * hexPattern * PLASMA_BACK_GAIN) + vec3(1.0) * (plasmaStatic * 0.19 * fresnel * hexFuseMask);
			#elif SURF_ORGANIC
			vec3 backHexRgb = hexLineCol * (backGain * hexPattern * 1.25) + orgNodeCol * (backGain * hexVert * 0.65 * orgSapPulse);
			#else
			vec3 backHexRgb = hexLineCol * ((backGain + GROUND_HEX_GAIN * 0.65 * groundHexProx) * hexPattern);
			#endif
			float backCond = hexLine * hexConduct * 0.40;

			#if SURF_PLASMA || SURF_ORGANIC
			float backJoinMask = FUSE_ALT_RIM_TIGHT_INT;
			#else
			float backJoinMask = FUSE_RIM_TIGHT_INT;
			#endif
			vec3 seamRgb = rimWideCol * (rimWideMod * 0.08) + rimTightCol * (rimTightMod * 0.06)
			             + vividTint * (seamAura * 0.72 + seamMid * 0.75 + hexEdgeGlow * hexConduct * 0.22 + splitGlow * 0.62 + fuse.joinAura * 0.26 * backJoinMask)
			             + edgeCol * (seamAura * 0.32 + seamMid * 0.60 + backCond * 0.55 + splitGlow * 0.34 + (fuse.joinMid * 0.34 + hexLine * fuse.joinProx * 0.28) * backJoinMask)
			             + hotCore * (seamMid * 0.55 + backCond * 0.42 + fuse.joinMid * 0.22 * backJoinMask)
			             #if SURF_ORGANIC
			             + vec3(0.95, 1.00, 0.72) * (seamCore * 0.85 + fuse.joinCore * 0.24 * backJoinMask);
			             #else
			             + groundCoreCol * (seamCore * 0.84 + splitCore * 0.74)
			             + vec3(1.0) * (fuse.joinCore * 0.38 * backJoinMask);
			             #endif
			seamRgb += vividTint * (hit.fill * 0.10 * HIT_CORE_GAIN + hit.sheath * hexEdgeGlow * 0.32 * HIT_HEX_GAIN)
			         + edgeCol * (hit.hex * (hexLine * 0.52 + hexHalo * 0.18) * HIT_HEX_GAIN + hit.core * 0.14 * HIT_CORE_GAIN)
			         + hotCore * (hit.hex * hexLine * 0.24 * HIT_HEX_GAIN + hit.core * 0.08 * HIT_CORE_GAIN);
			seamRgb = seamRgb / (1.0 + 0.22 * max(seamRgb - vec3(1.15), vec3(0.0)));
			float seamA = clamp((rimWideMod * 0.06 + seamAura * 0.12 + seamMid * 0.16 + splitGlow * 0.08 + fuse.joinMid * 0.06 * backJoinMask + hit.fill * 0.08 * HIT_CORE_GAIN) * chargeVis, 0.0, 0.30) * popShellKeep * airLosMask;

			vec3 rgb = ((seamRgb + backHexRgb) * chargeVis * popShellKeep + popAddRgb * 0.48) * airLosMask;
			float a  = (useFBO > 0.5) ? seamA : max(seamA, step(0.002, max(rgb.r, max(rgb.g, rgb.b))) * 0.005);
			gl_FragColor = vec4(rgb, a);
		}
		#else
		{
			float fresnelSoft = fresnel * fresnel * sqrt(fresnel);
			float glassBase   = 0.008 * hazeFuseMask;
			float cellGlint   = cellShimmer * (0.003 + 0.048 * fresnelSoft + 0.045 * seamAura) * hazeFuseMask;

			float frontGain = FRONT_HEX_GAIN * mix(FRONT_HEX_FRES_MIN, FRONT_HEX_FRES_MAX, fresnel) * hexFuseMask;
			#if SURF_PLASMA
			vec3 frontHexRgb = mix(bodyCol, hexLineCol, 0.45) * (frontGain * hexPattern * PLASMA_FRONT_GAIN) + hotCore * (plasmaStatic * (0.22 + 0.30 * fresnel) * hexFuseMask);
			#elif SURF_ORGANIC
			vec3 frontHexRgb = hexLineCol * (frontGain * hexPattern * 1.45)
			                 + orgNodeCol * (frontGain * hexVert * 0.95 * orgSapPulse)
			                 + vividTint  * (orgCellRim * 0.055 * mix(0.45, 1.0, fresnel) * hazeFuseMask);
			#else
			vec3 frontHexRgb = hexLineCol * ((frontGain + GROUND_HEX_GAIN * groundHexProx) * hexPattern);
			#endif

			vec3 hazeCol = mix(vividTint, vec3(0.93, 0.96, 0.95), HAZE_COLOR_WHITE_MIX);
			vec3 hazeRgb = hazeCol * ((HAZE_BASE + HAZE_FRES * fresnel) * hazeFuseMask);

			float hexEventBoost  = hexLine * (0.14 * seamAura + 0.88 * hit.hex * HIT_HEX_GAIN);
			float vertEventBoost = hexVert * (0.72 * hit.hex * HIT_HEX_GAIN);
			float condWire   = hexLine * hexConduct;
			float condSheath = hexEdgeGlow * hexConduct;
			float condVert   = hexVert * hexConduct;
			float joinHex    = hexLine * fuse.joinProx * 0.85;
			float joinVert   = hexVert * fuse.joinProx * 0.65;

			vec3 baseRgb = bodyCol * (glassBase + cellGlint + hit.fill * 0.08 * HIT_CORE_GAIN)
			             + rimWideCol * rimWideMod
			             + rimTightCol * rimTightMod
			             + hexLineCol * (hexEventBoost * 0.92 + vertEventBoost * 0.48)
			             + vividTint * (seamAura * 0.95 + seamMid * 0.92 + condSheath * 0.62 + splitGlow * 0.90 + fuse.joinAura * 0.56 + hit.fill * 0.16 * HIT_CORE_GAIN + hexEdgeGlow * (hit.sheath * 0.62 * HIT_HEX_GAIN + fuse.joinProx * 0.35))
			             + edgeCol * (seamAura * 0.36 + seamMid * 0.72 + condWire * 0.78 + condSheath * 0.24 + splitGlow * 0.40 + fuse.joinMid * 0.64 + joinHex + hit.core * 0.22 * HIT_CORE_GAIN + hit.hex * (hexLine * 0.62 + hexHalo * 0.22) * HIT_HEX_GAIN)
			             + hotCore * (seamMid * 0.62 + condWire * 0.85 + condVert * 0.95 + fuse.joinMid * 0.48 + joinVert + hit.core * 0.14 * HIT_CORE_GAIN + hit.hex * (hexLine * 0.36 + hexVert * 0.32) * HIT_HEX_GAIN)
			             #if SURF_ORGANIC
			             + vec3(0.95, 1.00, 0.72) * (seamCore * 1.05 + fuse.joinCore * 0.48 + condWire * 0.42 + condVert * 0.68);
			             #else
			             + groundCoreCol * (seamCore * 1.04 + splitCore * 0.96)
			             + vec3(1.0) * (fuse.joinCore * 0.84 + condWire * 0.45 + condVert * 0.72);
			             #endif
			baseRgb = baseRgb / (1.0 + 0.22 * max(baseRgb - vec3(1.18), vec3(0.0)));

			float alpha = clamp((0.008 * hazeFuseMask + rimWideMod * 0.12 + rimTightMod * 0.08 + seamAura * 0.14 + seamMid * 0.16 + splitGlow * 0.08 + condSheath * 0.08 + fuse.joinAura * 0.06 + fuse.joinMid * 0.10 + hit.fill * 0.10 * HIT_CORE_GAIN) * chargeVis, 0.0, 0.84) * popShellKeep;
			vec3 rgb = (baseRgb + frontHexRgb + hazeRgb) * chargeVis * popShellKeep + popAddRgb;

			// Static procedural curved-glass sky reflection (or pillowed wet bio-sheen for organic chicken shields)
			if (glassFuseMask > 0.002 && popShellKeep > 0.002 && (GLASS_SHEEN_GAIN > 0.001 || GLASS_SPEC_GAIN > 0.001)) {
				float botStart   = clamp(GLASS_BOT_START, 0.0, 0.82);
				float heightFade = smoothstep(botStart, min(botStart + 0.16, 1.0), clamp(N.y, 0.0, 1.0));
				if (heightFade > 0.002) {
					#if SURF_ORGANIC
					// Pillowed wet mucus/chitin specular & subtle soap-bubble iridescence across individual bio-cells
					vec3  Nwet = normalize(N + orgBump * 0.28);
					float fWet = clamp(1.0 - abs(dot(Nwet, V)), 0.0001, 1.0);
					float wetFres = 0.03 + 0.97 * pow(fWet, 2.50);
					vec3  H    = normalize(uSunL + V * 0.55);
					float nh   = max(dot(Nwet, H), 0.0);
					float nh2  = nh * nh;
					float nh4  = nh2 * nh2;
					float nh8  = nh4 * nh4;
					float wetSharp = (nh8 * nh8 * nh8 * nh4) * 0.95;
					float wetBroad = (nh4 * nh2) * 0.34;

					// Subtle iridescent oil-film shift (aqua-emerald glint when charged green, warm amber when low)
					float healthyG = clamp((vividTint.g - 0.45) * 1.8, 0.0, 1.0);
					float iridWave = 0.5 + 0.5 * sin(fWet * 7.5 + N.y * 4.5 + orgCellRim * 2.5 - tSec * 0.45);
					vec3  iridTint = mix(mix(vividTint, vec3(0.95, 1.00, 0.65), 0.45),
					                     vec3(0.36, 0.98, 0.82), iridWave * 0.46 * healthyG);
					vec3  wetCol   = mix(iridTint, vec3(0.98, 1.00, 0.92), clamp(wetSharp * 1.15 + 0.28, 0.0, 0.94));
					float wetW     = clamp((wetFres * 0.44 * GLASS_SHEEN_GAIN + (wetSharp + wetBroad) * (0.45 + 0.55 * wetFres) * GLASS_SPEC_GAIN) * chargeVis * heightFade * glassFuseMask * popShellKeep, 0.0, 0.72);
					rgb   += wetCol * (wetW * (1.0 - alpha));
					alpha += wetW   * 0.52 * (1.0 - alpha);
					#else
					float schlick = GLASS_FRES_F0 + (1.0 - GLASS_FRES_F0) * pow(fSafe, max(GLASS_FRES_POW, 0.1));

					// Pitch-damped reflection vector (OctUV is scale-invariant, so no second normalize needed)
					vec3 R    = reflect(-V, N);
					vec3 envR = normalize(mix(N, R, 0.55));
					envR.y   -= 0.14;

					vec3 envRaw;
					float envLum;
					if (hasSkyTex > 0.5) {
						vec4 skySample = texture2D(skyEnvTex, OctUV(envR)) * 2.0;
						envRaw = skySample.rgb;
						envLum = skySample.a;
					} else {
						envRaw = SkyEnv(normalize(envR), uSunL);
						envLum = dot(envRaw, vec3(0.299, 0.587, 0.114));
					}
					vec3 tintCol = mix(vividTint, vec3(1.0), 0.78);
					vec3 envCol  = mix(envRaw, tintCol * (envLum * 1.25 + 0.08), clamp(GLASS_TINT_MIX, 0.0, 1.0));

					vec3 H    = normalize(uSunL + V * 0.55);
					float nh  = max(dot(N, H), 0.0);
					float nh2 = nh * nh;
					float nh4 = nh2 * nh2;
					float nh8 = nh4 * nh4;
					float specLobe = (nh8 * nh8 * nh8) * 0.45 + nh8 * 0.18;
					float reflW = clamp((schlick * GLASS_SHEEN_GAIN + specLobe * (0.35 + 0.65 * schlick) * GLASS_SPEC_GAIN) * chargeVis * heightFade * glassFuseMask * popShellKeep, 0.0, 0.78);

					rgb   += envCol * (reflW * (1.0 - alpha));
					alpha += reflW  * (1.0 - alpha);
					#endif
				}
			}

			rgb   *= airLosMask;
			alpha *= airLosMask;
			float outA = (useFBO > 0.5) ? alpha : max(alpha, step(0.002, max(rgb.r, max(rgb.g, rgb.b))) * 0.005);
			gl_FragColor = vec4(rgb, outA);
		}
		#endif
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

local skyBakeFsCode = [[
#version 120
	uniform vec3 uSunL;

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

	#define SKY_NOISE(p, o) snoise((p) + (o))
]] .. skyEnvGlsl .. [[

	void main() {
		// Octahedral 128x128 sky LUT (zero atan/asin on lookup; luminance stored in .a)
		vec2 oct = (gl_FragCoord.xy / 128.0) * 2.0 - 1.0;
		vec3 dir = vec3(oct.x, 1.0 - abs(oct.x) - abs(oct.y), oct.y);
		if (dir.y < 0.0) {
			vec2 sgn = vec2(dir.x >= 0.0 ? 1.0 : -1.0, dir.z >= 0.0 ? 1.0 : -1.0);
			dir.xz = (1.0 - abs(dir.zx)) * sgn;
		}
		dir = normalize(dir);

		vec3 env = SkyEnv(dir, uSunL);
		float envLum = dot(env, vec3(0.299, 0.587, 0.114));
		// Stored at half scale so RGBA8 holds HDR up to 2.0; the shield FS multiplies by 2.
		// Luminance goes in .a so the tint mix needs no extra dot().
		gl_FragColor = vec4(clamp(env * 0.5, 0.0, 1.0), clamp(envLum * 0.5, 0.0, 1.0));
	}
]]

local depthResolveFsCode = [[
____DEPTH_CODE_DEFS_____
	uniform sampler2D mapDepthTex;
	uniform sampler2D modelDepthTex;
	uniform vec4 viewGeom;
	uniform vec4 projZParams;

]] .. sceneDepthGlsl .. [[

	void main() {
		vec2 uv = (gl_FragCoord.xy - viewGeom.zw) * viewGeom.xy;
		float d = NearestSceneDepth(uv);
		if (d >= 0.99995) {
			gl_FragDepth = 1.0;
			gl_FragColor = vec4(LIN_SKY_HI, 0.0, 0.0, 0.0);
			return;
		}
		float lin = LinearizeDepth(d);

		// Early-Z is only a coarse reject; the exact cut is "signedDiff < -0.15" in the shield FS.
		// Push depth farther (constant + distance-proportional, covering D24 and interpolation
		// error) so hardware never rejects a fragment the exact test would keep.
		float b = lin + 0.5 + lin * 0.001;
		float n = (projZParams.z - b * projZParams.x) / (b * projZParams.y - projZParams.w);
		#ifdef DEPTH_CLIP01
			gl_FragDepth = clamp(n, 0.0, 1.0);
		#else
			gl_FragDepth = clamp(n * 0.5 + 0.5, 0.0, 1.0);
		#endif

		float hi = floor(lin * (1.0 / 16.0));
		gl_FragColor = vec4(hi, lin - hi * 16.0, 0.0, 0.0);
	}
]]

local noiseBakeFsCode = [[
#version 120
	float hash21n(vec2 c, float s) {
		c = mod(c, 256.0);
		vec3 p = fract(vec3(c.xyx) * vec3(0.1031, 0.1030, 0.0973) + s);
		p += dot(p, p.yzx + 33.33);
		return fract((p.x + p.y) * p.z);
	}

	void main() {
		vec2 c = floor(gl_FragCoord.xy);
		vec2 o = vec2(37.0, 17.0); // must match vnoise2() in fsCode
		gl_FragColor = vec4(
			hash21n(c,     0.0),
			hash21n(c + o, 0.0),
			hash21n(c,     0.37),
			hash21n(c + o, 0.37)
		);
	}
]]

-----------------------------------------------------------------------------------------------------------------
-- SECTION 7: Lifecycle (Initialize / Finalize / Create)
-----------------------------------------------------------------------------------------------------------------

local function ListToString(defs)
	local result = ""
	for _, line in ipairs(defs) do
		result = result .. "\t" .. line .. "\n"
	end
	return result
end

local function AppendCfgDefs(defs, params)
	defs[#defs + 1] = string.format("#define CFG_COUNT %d", #params)
	for i = 1, #params do
		local p = params[i]
		if p.isInt then
			defs[#defs + 1] = string.format("#define %s int(uCfg[%d] + 0.5)", p.key, i - 1)
		else
			defs[#defs + 1] = string.format("#define %s uCfg[%d]", p.key, i - 1)
		end
	end
end

local function GetLoc(prog, name)
	local l = gl.GetUniformLocation(prog, name)
	return (l and l >= 0) and l or nil
end

local function CompileShader(label, def)
	local prog = gl.CreateShader(def)
	local shLog = gl.GetShaderLog()
	if shLog and shLog ~= "" then
		print(PRIO_MAJOR, "LUPS->" .. label .. ": shader warnings & errors:\n" .. shLog)
	end
	return prog
end

local function CompileShieldVariant(baseVsHeader, baseFsHeader, isBack, isPlasma, isOrganic, hasPop)
	local surfDefs = "\t#define SURF_PLASMA "  .. (isPlasma and "1" or "0") .. "\n"
		.. "\t#define SURF_ORGANIC " .. (isOrganic and "1" or "0") .. "\n"
		.. "\t#define HAS_POP "      .. (hasPop and "1" or "0") .. "\n"
	local vsCodeEff = string.gsub(vsCode, "____VS_CODE_DEFS_____", baseVsHeader .. surfDefs)
	local varHeader = baseFsHeader
		.. "\t#define IS_BACK_PASS " .. (isBack and "1" or "0") .. "\n"
		.. surfDefs
	local fsCodeEff = string.gsub(fsCode, "____FS_CODE_DEFS_____", varHeader)
	local surfTag = isOrganic and "O" or (isPlasma and "P" or "H")
	local label = "ShieldHex[" .. (isBack and "B" or "F") .. surfTag .. (hasPop and "T" or "S") .. "]"
	local prog = CompileShader(label, {
		vertex = vsCodeEff,
		fragment = fsCodeEff,
		uniformInt = {
			mapDepthTex   = 0,
			modelDepthTex = 1,
			airLosTex     = 2,
			skyEnvTex     = 3,
			noiseTex      = 4,
		},
	})
	if not prog then
		return nil
	end
	return {
		prog = prog,
		cfgVersion = -1,
		loc = {
			timeSec          = GetLoc(prog, 'uTimeSec'),
			projZ            = GetLoc(prog, 'projZParams'),
			camPos           = GetLoc(prog, 'uCamPos'),
			projY            = GetLoc(prog, 'uProjY'),
			viewGeom         = GetLoc(prog, 'viewGeom'),
			hasDepth         = GetLoc(prog, 'hasDepth'),
			useResolvedDepth = GetLoc(prog, 'useResolvedDepth'),
			useFbo           = GetLoc(prog, 'useFBO'),
			hasSkyTex        = GetLoc(prog, 'hasSkyTex'),
			center           = GetLoc(prog, 'uCenter'),
			size             = GetLoc(prog, 'size'),
			drawA            = GetLoc(prog, 'uDrawA'),
			vividTint        = GetLoc(prog, 'uVividTint'),
			sunL             = GetLoc(prog, 'uSunL'),
			plasmaDisrupt    = GetLoc(prog, 'plasmaDisrupt'),
			pop              = GetLoc(prog, 'popParams'),
			invMapSize       = GetLoc(prog, 'invMapSize'),
			airLosMask       = GetLoc(prog, 'useAirLosMask'),
			uHot             = GetLoc(prog, 'uHot'),
			hitCount         = GetLoc(prog, 'hitPointCount'),
			hitPoints        = GetLoc(prog, 'hitPoints'),
			nbrBlocks        = GetLoc(prog, 'nbrBlocks'),
			nbrM = {
				GetLoc(prog, 'nbrM0'),
				GetLoc(prog, 'nbrM1'),
				GetLoc(prog, 'nbrM2'),
				GetLoc(prog, 'nbrM3'),
				GetLoc(prog, 'nbrM4'),
				GetLoc(prog, 'nbrM5'),
				GetLoc(prog, 'nbrM6'),
				GetLoc(prog, 'nbrM7'),
			},
			uCfg             = GetLoc(prog, 'uCfg'),
		},
	}
end

function ShieldSphereColorHQHexParticle:Initialize()
	local commonDefs = { "#version 120" }
	if Platform and Platform.glSupportClipSpaceControl then
		commonDefs[#commonDefs + 1] = "#define DEPTH_CLIP01 1"
	end

	local fsDefs = {
		string.format("#define MAX_POINTS %d", MAX_POINTS),
		string.format("#define MAX_HOTSPOTS %d", MAX_HOTSPOTS),
	}
	AppendCfgDefs(fsDefs, cfgState.params)

	local baseVsHeader = ListToString(commonDefs)
	local baseFsHeader = baseVsHeader .. ListToString(fsDefs)

	local variants = shaderState.variants
	for vIdx = 0, LAST_VARIANT do
		local isBack    = (vIdx % 2 == VARIANT_BACK)
		local hasPop    = (vIdx >= VARIANT_POP)
		local surfIdx   = math.floor((vIdx % VARIANT_POP) / 2)
		local isPlasma  = (surfIdx == 1)
		local isOrganic = (surfIdx == 2)
		local v = CompileShieldVariant(baseVsHeader, baseFsHeader, isBack, isPlasma, isOrganic, hasPop)
		if not v then
			for k = 0, vIdx - 1 do
				if variants[k] then
					FreeShader(variants[k].prog)
				end
				variants[k] = nil
			end
			return false
		end
		variants[vIdx] = v
	end

	airLosState.invMapX = 1.0 / math.max((Game and Game.mapSizeX) or 1, 1)
	airLosState.invMapZ = 1.0 / math.max((Game and Game.mapSizeZ) or 1, 1)

	-- Apply any overrides sent before Initialize() and publish live tuning hooks
	if GG then
		if GG.ShieldHexOverrides then
			for k, v in pairs(GG.ShieldHexOverrides) do
				SetShieldHexParam(k, v)
			end
		end
		GG.SetShieldHexParam     = SetShieldHexParam
		GG.ResetShieldHexParams  = ResetShieldHexParams
		GG.DumpShieldHexParams   = DumpShieldHexParams
		GG.GetShieldHexPopConfig = GetShieldHexPopConfig
	end

	-- Needed by composite, depth resolve, AND both bakes: never make this depend on one shader
	fboState.quadList = gl.CreateList(function()
		gl.BeginEnd(GL.QUADS, function()
			gl.Vertex(-1, -1)
			gl.Vertex( 1, -1)
			gl.Vertex( 1,  1)
			gl.Vertex(-1,  1)
		end)
	end)

	fboState.compShader = CompileShader("ShieldComposite", {
		vertex = compVsCode,
		fragment = compFsCode,
		uniformInt = { shieldTex = 0 },
	})
	if fboState.compShader then
		fboState.compViewGeomLoc = GetLoc(fboState.compShader, 'viewGeom')
	end

	local depthFsEff = string.gsub(depthResolveFsCode, "____DEPTH_CODE_DEFS_____", ListToString(commonDefs))
	fboState.depthShader = CompileShader("ShieldDepthResolve", {
		vertex = compVsCode,
		fragment = depthFsEff,
		uniformInt = { mapDepthTex = 0, modelDepthTex = 1 },
	})
	if fboState.depthShader then
		fboState.depthViewGeomLoc = GetLoc(fboState.depthShader, 'viewGeom')
		fboState.depthProjZLoc    = GetLoc(fboState.depthShader, 'projZParams')
	end

	fboState.skyShader = CompileShader("ShieldSkyBake", {
		vertex = compVsCode,
		fragment = skyBakeFsCode,
	})
	if fboState.skyShader then
		fboState.skySunLoc = GetLoc(fboState.skyShader, 'uSunL')
	end

	fboState.noiseShader = CompileShader("ShieldNoiseBake", {
		vertex = compVsCode,
		fragment = noiseBakeFsCode,
	})

	deferredDepthOK = (Spring.GetConfigInt("AllowDeferredMapRendering", 1) ~= 0)
		and (Spring.GetConfigInt("AllowDeferredModelRendering", 1) ~= 0)

	sphereList = {
		huge   = gl.CreateList(DrawSphere, 0, 0, 0, 1, 64),
		large  = gl.CreateList(DrawSphere, 0, 0, 0, 1, 44),
		medium = gl.CreateList(DrawSphere, 0, 0, 0, 1, 36),
		small  = gl.CreateList(DrawSphere, 0, 0, 0, 1, 28),
	}
end

function ShieldSphereColorHQHexParticle:Finalize()
	if GG then
		if GG.SetShieldHexParam == SetShieldHexParam then GG.SetShieldHexParam = nil end
		if GG.ResetShieldHexParams == ResetShieldHexParams then GG.ResetShieldHexParams = nil end
		if GG.DumpShieldHexParams == DumpShieldHexParams then GG.DumpShieldHexParams = nil end
		if GG.GetShieldHexPopConfig == GetShieldHexPopConfig then GG.GetShieldHexPopConfig = nil end
	end
	DestroyShieldFBO()
	DestroySkyEnvFBO()
	DestroyNoiseTexFBO()
	FreeShader(fboState.depthShader); fboState.depthShader = nil
	FreeShader(fboState.noiseShader); fboState.noiseShader = nil
	FreeShader(fboState.skyShader);   fboState.skyShader   = nil
	FreeShader(fboState.compShader);  fboState.compShader  = nil
	if fboState.quadList then
		gl.DeleteList(fboState.quadList)
		fboState.quadList = nil
	end
	local variants = shaderState.variants
	for vIdx = 0, LAST_VARIANT do
		if variants[vIdx] then
			FreeShader(variants[vIdx].prog)
		end
		variants[vIdx] = nil
	end
	for _, list in pairs(sphereList) do
		gl.DeleteList(list)
	end
	sphereList = {}
end

function ShieldSphereColorHQHexParticle:CreateParticle()
	self.dieGameFrame = Spring.GetGameFrame() + self.life
	InitShieldColors(self)
end

function ShieldSphereColorHQHexParticle:Update()
end

-- used if repeatEffect=true
function ShieldSphereColorHQHexParticle:ReInitialize()
	self.dieGameFrame = self.dieGameFrame + self.life
end

function ShieldSphereColorHQHexParticle.Create(Options)
	local newObject = MergeTable(Options, ShieldSphereColorHQHexParticle.Default)
	setmetatable(newObject, ShieldSphereColorHQHexParticle)
	newObject:CreateParticle()
	return newObject
end

function ShieldSphereColorHQHexParticle:Destroy()
end

return ShieldSphereColorHQHexParticle
