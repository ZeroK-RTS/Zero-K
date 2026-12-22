-- $Id: ShieldSphereColorHQ.lua 3171 2008-11-06 09:06:29Z det $
-----------------------------------------------------------------------------------------------------------------
-----------------------------------------------------------------------------------------------------------------

local ShieldSphereColorHQHexParticle = {}
ShieldSphereColorHQHexParticle.__index = ShieldSphereColorHQHexParticle

local sphereList = {}
local shieldShader

-- Dome shader uniforms
local timerUniform
local color1Uniform
local shieldPosUniform
local shieldSizeUniform
local unitIdUniform
local viewInvUniform
local invProjUniform
local viewGeomUniform
local hasDepthUniform
local isBackPassUniform
local hitPointCountUniform
local hitPointsUniform

local deferredDepthOK = false

-- Shared tunable visual parameters (live GLSL uCfg[] uniforms; single upvalue table for Lua 5.1 budget)
local paramDefs = VFS.Include("LuaRules/Configs/shield_hex_params.lua")
local cfgState = {
	params = paramDefs.PARAMS,
	byKey  = paramDefs.BY_KEY,
	arr    = {},
	loc    = nil,
}
for i = 1, #cfgState.params do
	cfgState.arr[i] = cfgState.params[i].default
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
	return true
end

local function ResetShieldHexParams()
	local params = cfgState.params
	for i = 1, #params do
		cfgState.arr[i] = params[i].default
	end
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
	local pEn  = cfgState.byKey.POP_ENABLED
	local pDur = cfgState.byKey.POP_DURATION
	local enabled  = (not pEn)  or (cfgState.arr[pEn.index]  >= 0.5)
	local duration = (pDur and cfgState.arr[pDur.index]) or 0.65
	return enabled, duration
end

-----------------------------------------------------------------------------------------------------------------
-----------------------------------------------------------------------------------------------------------------

function ShieldSphereColorHQHexParticle.GetInfo()
	return {
		name		= "ShieldSphereColorHQHex",
		backup		= "ShieldSphereColor", --// backup class, if this class doesn't work (old cards,ati's,etc.)
		desc		= "High-quality linked hex forcefield shield dome with per-fragment Fresnel, seamless 3D hex lattice with ground conduction, hotspot-modulated pixel-bloom ground seam, static curved glass sheen, per-fragment Air LOS clip, and per-allyTeam semi-fused GL_MAX stacking",

		layer		= -23, --// extreme simply z-ordering :x

		--// gfx requirement
		fbo			= false,
		shader		= true,
		rtt			= false,
		ctt			= false,
	}
end

ShieldSphereColorHQHexParticle.Default = {
	pos				= {0, 0, 0}, -- start pos
	layer			= -23,

	life			= math.huge,

	size			= 10,
	margin			= 1,
	rechargeDelay       = 0,
	onHitTransitionTime = 10,
	rechargeSpinupTime  = 20,
	startOfRechargeDelay = -999999,
	isPlasma            = false,
	noFuse              = false,
	isPop               = false,
	popStartSec         = 0,
	popDuration         = 0.65,

	colormap1	= { {0, 0, 0, 0} },
	colormap2	= { {0, 0, 0, 0} },

	repeatEffect = false,
	shieldSize = "large",
}

-- (dx, dy, dz, mag, AoE) x 8
local MAX_POINTS = 8
-- (cx, cy, cz, radius) x 16 overlapping same-allyTeam shields for 3D semi-fusion
local MAX_NEIGHBORS = 16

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

-- Per-fragment Air LOS masking state ($info:airlos, enemy shields only)
local airLosState = {
	invMapX = 1.0, invMapZ = 1.0,
	invMapSizeLoc = nil, maskLoc = nil,
	fullView = false, myAllyTeam = -1,
	getSpec = Spring.GetSpectatingState,
	getMyAlly = Spring.GetMyAllyTeamID,
	getUnitAlly = Spring.GetUnitAllyTeam,
}

-- Per-allyTeam deferred batching & 3D semi-fusion state (grouped for Lua 5.1 upvalue budget)
local fuseState = {
	countLoc = nil,
	neighborsLoc = nil,
	plasmaLoc = nil,
	popLoc = nil,
	sunDirLoc = nil,
	getSun = gl.GetSun,
	useFbo = false,
	byAlly = {},
	allyOrder = {},
	pool = {},
	poolUsed = 0,
	hitArr = {},
	nbrArr = {},
	nbrCand = {},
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

function ShieldSphereColorHQHexParticle.ViewResize(vsx, vsy)
	if fboState.w ~= vsx or fboState.h ~= vsy then
		DestroyShieldFBO()
	end
end

function ShieldSphereColorHQHexParticle:Visible()
	return self.visibleToMyAllyTeam
end

local PACE = 13.33
local cachedTimer = 0.0

local function SortNbrDesc(a, b)
	return a.score > b.score
end

local function DrawQueuedShield(e, allyList, selfIdx)
	gl.Uniform(color1Uniform, e.c1, e.c2, e.c3, e.c4)
	gl.Uniform(shieldPosUniform, 0, 0, 0, 0)
	gl.Uniform(shieldSizeUniform, e.size)
	gl.UniformInt(unitIdUniform, e.unit or 0)
	if fuseState.plasmaLoc then
		gl.Uniform(fuseState.plasmaLoc, e.isPlasma and 1.0 or 0.0, e.noiseVal or 0.0)
	end
	if fuseState.popLoc then
		if e.popT and e.popT >= 0.0 then
			gl.Uniform(fuseState.popLoc, e.impX or 0.0, e.impY or 1.0, e.impZ or 0.0, e.popT)
		else
			gl.Uniform(fuseState.popLoc, 0.0, 1.0, 0.0, -1.0)
		end
	end

	if airLosState.maskLoc then
		local maskEnemy = (not airLosState.fullView) and (e.allyKey ~= nil) and (e.allyKey >= 0) and (e.allyKey ~= airLosState.myAllyTeam)
		gl.Uniform(airLosState.maskLoc, maskEnemy and 1.0 or 0.0)
	end

	local hitTable = e.hitTable
	if hitTable then
		local hitPointCount = math.min(#hitTable, MAX_POINTS)
		gl.UniformInt(hitPointCountUniform, hitPointCount)
		if hitPointCount > 0 then
			local hitArr = fuseState.hitArr
			local hLen = 0
			for i = 1, hitPointCount do
				local h = hitTable[i]
				hitArr[hLen + 1] = h.dx
				hitArr[hLen + 2] = h.dy
				hitArr[hLen + 3] = h.dz
				hitArr[hLen + 4] = h.mag
				hitArr[hLen + 5] = h.aoe
				hLen = hLen + 5
			end
			for i = #hitArr, hLen + 1, -1 do
				hitArr[i] = nil
			end
			gl.UniformArray(hitPointsUniform, 2, hitArr)
		end
	else
		gl.UniformInt(hitPointCountUniform, 0)
	end

	-- Collect overlapping same-allyTeam neighbors for true 3D semi-fusion (skipped for noFuse unlinked shields)
	if fuseState.countLoc then
		if e.noFuse or #allyList <= 1 then
			gl.UniformInt(fuseState.countLoc, 0)
		else
			local cx, cy, cz, r = e.cx, e.cy, e.cz, e.size
			local cand = fuseState.nbrCand
			local candCount = 0
			for j = 1, #allyList do
				if j ~= selfIdx then
					local o = allyList[j]
					if not o.noFuse then
						local dx = o.cx - cx
						local dy = o.cy - cy
						local dz = o.cz - cz
						local distSq = dx * dx + dy * dy + dz * dz
						local sumR = r + o.size
						if distSq < sumR * sumR then
							-- Coincident-shield tie-break so one identical stacked shield stays on the exterior
							local skipCoincident = (distSq < 4.0) and (
								o.size < r - 1.0 or (math.abs(o.size - r) <= 1.0 and o.unit > e.unit)
							)
							if not skipCoincident then
								candCount = candCount + 1
								local c = cand[candCount]
								if not c then
									c = {}
									cand[candCount] = c
								end
								c.o = o
								c.score = o.size - math.sqrt(distSq)
							end
						end
					end
				end
			end
			for i = #cand, candCount + 1, -1 do
				cand[i] = nil
			end
			if candCount > MAX_NEIGHBORS then
				fuseState.sort(cand, SortNbrDesc)
				candCount = MAX_NEIGHBORS
			end
			gl.UniformInt(fuseState.countLoc, candCount)
			if candCount > 0 and fuseState.neighborsLoc then
				local nbrArr = fuseState.nbrArr
				local nLen = 0
				for k = 1, candCount do
					local o = cand[k].o
					nbrArr[nLen + 1] = o.cx
					nbrArr[nLen + 2] = o.cy
					nbrArr[nLen + 3] = o.cz
					nbrArr[nLen + 4] = o.size
					nLen = nLen + 4
				end
				for i = #nbrArr, nLen + 1, -1 do
					nbrArr[i] = nil
				end
				gl.UniformArray(fuseState.neighborsLoc, 2, nbrArr)
			end
		end
	end

	-- Render sphere centered at exact world-space (cx, cy, cz) so vWorldPos matches neighbors[]
	-- Note: lups/headers/figures.lua DrawSphere winds triangles inward (CW from outside),
	-- so GL.BACK culls the near/front hemisphere (draws back), and GL.FRONT culls the far/back hemisphere (draws front).
	fuseState.pushMatrix()
	fuseState.translate(e.cx, e.cy, e.cz)
	if e.drawBackHQ then
		gl.Culling(GL.BACK)
		gl.Uniform(isBackPassUniform, 1.0)
		glCallList(sphereList[e.shieldSize])
	end
	gl.Culling(GL.FRONT)
	gl.Uniform(isBackPassUniform, 0.0)
	glCallList(sphereList[e.shieldSize])
	fuseState.popMatrix()
end

function ShieldSphereColorHQHexParticle:BeginDraw()
	local vsx, vsy, vpx, vpy = spGetViewGeometry()
	fboState.invW = 1.0 / math.max(vsx or 1, 1)
	fboState.invH = 1.0 / math.max(vsy or 1, 1)
	fboState.vpx  = vpx or 0
	fboState.vpy  = vpy or 0

	fuseState.useFbo = deferredDepthOK and fboState.compShader ~= nil and fboState.vpx == 0 and fboState.vpy == 0
		and EnsureShieldFBO(vsx or 0, vsy or 0)

	cachedTimer = spGetGameSecondsInterpolated() / PACE

	local _, fullView = airLosState.getSpec()
	airLosState.fullView = fullView and true or false
	airLosState.myAllyTeam = airLosState.getMyAlly() or -1

	-- Reset per-frame allyTeam buckets (reuse list tables to avoid GC churn)
	fuseState.poolUsed = 0
	local byAlly = fuseState.byAlly
	local allyOrder = fuseState.allyOrder
	for i = 1, #allyOrder do
		local list = byAlly[allyOrder[i]]
		if list then
			for j = #list, 1, -1 do
				list[j] = nil
			end
		end
		allyOrder[i] = nil
	end

	gl.DepthMask(false)
end

function ShieldSphereColorHQHexParticle:EndDraw()
	local allyOrder = fuseState.allyOrder
	local numAllies = #allyOrder
	if numAllies == 0 then
		gl.DepthMask(false)
		gl.Culling(false)
		return
	end

	if numAllies > 1 then
		fuseState.sort(allyOrder)
	end

	local byAlly = fuseState.byAlly
	local useFbo = fuseState.useFbo

	for a = 1, numAllies do
		local allyKey = allyOrder[a]
		local allyList = byAlly[allyKey]
		local hasVisible = false
		if allyList then
			for i = 1, #allyList do
				if allyList[i].inView then
					hasVisible = true
					break
				end
			end
		end

		if hasVisible then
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
			gl.Uniform(timerUniform, cachedTimer)
			gl.UniformMatrix(viewInvUniform, "viewinverse")
			gl.UniformMatrix(invProjUniform, "projectioninverse")
			gl.Uniform(viewGeomUniform, fboState.invW, fboState.invH, fboState.vpx, fboState.vpy)
			if fboState.useFboLoc then
				gl.Uniform(fboState.useFboLoc, fboState.active and 1.0 or 0.0)
			end
			if cfgState.loc then
				gl.UniformArray(cfgState.loc, 2, cfgState.arr)
			end
			if fuseState.sunDirLoc then
				local sx, sy, sz
				if fuseState.getSun then
					sx, sy, sz = fuseState.getSun("pos")
				end
				if not sx or (sx == 0 and sy == 0 and sz == 0) then
					sx, sy, sz = 0.45, 0.80, 0.38
				end
				gl.Uniform(fuseState.sunDirLoc, sx, sy, sz)
			end

			if deferredDepthOK then
				gl.Texture(0, "$map_gbuffer_zvaltex")
				gl.Texture(1, "$model_gbuffer_zvaltex")
				gl.Uniform(hasDepthUniform, 1.0)
			else
				gl.Uniform(hasDepthUniform, 0.0)
			end
			gl.Texture(2, "$info:airlos")
			if airLosState.invMapSizeLoc then
				gl.Uniform(airLosState.invMapSizeLoc, airLosState.invMapX, airLosState.invMapZ)
			end

			for i = 1, #allyList do
				local e = allyList[i]
				if e.inView then
					DrawQueuedShield(e, allyList, i)
				end
			end

			if deferredDepthOK then
				gl.Texture(0, false)
				gl.Texture(1, false)
			end
			gl.Texture(2, false)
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
			end
		end
	end

	-- Restore standard LUPS transparent-pass OpenGL state
	gl.UseShader(0)
	gl.DepthMask(false)
	gl.DepthTest(true)
	gl.AlphaTest(GL_GREATER, 0)
	gl.Blending(GL_SRC_ALPHA, GL_ONE_MINUS_SRC_ALPHA)
end

function ShieldSphereColorHQHexParticle:Draw()
	-- Freestanding directional shield pop tear particle (world-space, short-lived)
	if self.isPop then
		local nowSec = spGetGameSecondsInterpolated()
		local dur = math.max(self.popDuration or 0.65, 0.05)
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

		local popBucket = 20000 + (self.popSerial or 0)
		fuseState.poolUsed = fuseState.poolUsed + 1
		local e = fuseState.pool[fuseState.poolUsed]
		if not e then
			e = {}
			fuseState.pool[fuseState.poolUsed] = e
		end

		local col = self.popColor
		local imp = self.impDir
		e.cx = cx
		e.cy = cy
		e.cz = cz
		e.size = self.size
		e.unit = self.popSeedUnit or 0
		e.allyKey = self.allyKey
		e.inView = true
		e.isPlasma = self.isPlasma
		e.noFuse = true
		e.c1 = col[1]
		e.c2 = col[2]
		e.c3 = col[3]
		e.c4 = col[4]
		e.noiseVal = self.isPlasma and ((self.popNoiseBase or 0.0) + math.min(popT / 0.30, 1.0) * 0.75) or 0.0
		e.shieldSize = self.shieldSize
		e.drawBackHQ = self.drawBackHQ
		e.hitTable = nil
		e.popT = popT
		e.impX = imp[1]
		e.impY = imp[2]
		e.impZ = imp[3]

		local list = fuseState.byAlly[popBucket]
		if not list then
			list = {}
			fuseState.byAlly[popBucket] = list
		end
		if #list == 0 then
			fuseState.allyOrder[#fuseState.allyOrder + 1] = popBucket
		end
		list[#list + 1] = e
		return
	end

	-- Completely invisible when disabled, EMPed/disarmed, or at zero charge;
	-- whenever operational and charge > 0, remain visible
	local shEnabled, shCharge = fuseState.getUnitShieldState(self.unit)
	local stunnedOrInbuild = fuseState.getUnitIsStunned(self.unit)
	local curCharge = shCharge or 0
	if (not shEnabled) or stunnedOrInbuild or curCharge <= 0 or fuseState.getUnitRulesParam(self.unit, "att_shieldDisabled") == 1 then
		return
	end

	-- Update Funnelweb / Odin disruption noise state every pass (even when frustum-culled)
	local noiseVal = 0.0
	if self.isPlasma then
		if (self.rechargeDelay or 0) > 0 then
			local hitTime = fuseState.getUnitRulesParam(self.unit, "shieldHitFrame") or -999999
			local currTime = Spring.GetGameFrame() + Spring.GetFrameTimeOffset()
			local cooldown = hitTime + self.rechargeDelay * 30 - currTime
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
				noiseVal = rampDown * rampUp
			else
				self.startOfRechargeDelay = currTime
			end
		end
		noiseVal = noiseVal + (self.shieldNoise or 0)
	end
	self.lastNoiseVal = noiseVal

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
	self.lastCx, self.lastCy, self.lastCz = cx, cy, cz

	local inView = IsShieldSphereInView(self)
	local allyKey = (self.unit and airLosState.getUnitAlly(self.unit)) or -1
	-- Unlinked noFuse shields get their own bucket so they never merge or GL_MAX-blend into linked shields
	local bucketKey = self.noFuse and (10000 + (self.unit or 0)) or allyKey

	-- Queue into per-bucket list (off-screen linked shields still participate in neighbor fusion so panning never pops)
	fuseState.poolUsed = fuseState.poolUsed + 1
	local e = fuseState.pool[fuseState.poolUsed]
	if not e then
		e = {}
		fuseState.pool[fuseState.poolUsed] = e
	end

	e.cx = cx
	e.cy = cy
	e.cz = cz
	e.size = self.size
	e.unit = self.unit
	e.allyKey = allyKey
	e.inView = inView
	e.isPlasma = self.isPlasma
	e.noFuse = self.noFuse
	e.popT = nil

	if inView then
		-- Suppress GetShieldColor's unscaled 2-frame whole-dome hit flash (prevents rapid light fire like Glaive from blinking the entire dome)
		local prevHitResp = self.hitResposeMult
		self.hitResposeMult = 0
		local col1 = GetShieldColor(self.unit, self)
		self.hitResposeMult = prevHitResp

		local c4 = col1[4]
		-- Normalize high-alpha >10k shield colormaps (Funnelweb 0.80 -> 0.22 scale) and apply per-family brightness balance
		if self.isPlasma and self.colormap1 and self.colormap1[1] and (self.colormap1[1][4] or 0) > 0.35 then
			c4 = c4 * (0.22 / self.colormap1[1][4]) * 0.80
		else
			c4 = c4 * 0.90
		end
		local lc = self.lastColor
		if not lc then
			lc = { col1[1], col1[2], col1[3], c4 }
			self.lastColor = lc
		else
			lc[1], lc[2], lc[3], lc[4] = col1[1], col1[2], col1[3], c4
		end
		e.c1 = col1[1]
		e.c2 = col1[2]
		e.c3 = col1[3]
		e.c4 = c4
		e.noiseVal = noiseVal
		e.shieldSize = self.shieldSize
		e.drawBackHQ = self.drawBackHQ
		e.hitTable = (GG and GG.GetShieldHitPositions) and GG.GetShieldHitPositions(self.unit) or nil
	end

	local list = fuseState.byAlly[bucketKey]
	if not list then
		list = {}
		fuseState.byAlly[bucketKey] = list
	end
	if #list == 0 then
		fuseState.allyOrder[#fuseState.allyOrder + 1] = bucketKey
	end
	list[#list + 1] = e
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
	varying vec3 vWorldPos;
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
		vWorldPos = (viewMatrixI * viewPos4).xyz;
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
	varying vec3 vWorldPos;
	varying float vProjY;

	uniform float timer;
	uniform mat4 invProjMatrix;
	uniform vec4 viewGeom;
	uniform vec2 invMapSize;
	uniform float useAirLosMask;
	uniform float hasDepth;
	uniform float useFBO;
	uniform float isBackPass;
	uniform vec2 plasmaParams; // x = isPlasma (Funnelweb/Pavise, no hexes), y = disrupt noise level
	uniform vec4 popParams;    // xyz = normalized fatal impact direction, w = popT (<0 intact, 0..1 tearing)
	uniform vec3 sunDir;
	uniform float uCfg[CFG_COUNT];

	uniform vec4 color1;

	uniform float size;

	uniform int unitId;
	uniform int hitPointCount;
	uniform float hitPoints[5 * MAX_POINTS];
	uniform int neighborCount;
	uniform float neighbors[4 * MAX_NEIGHBORS];

	uniform sampler2D mapDepthTex;
	uniform sampler2D modelDepthTex;
	uniform sampler2D airLosTex;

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
		float dCell;      // >= 0: cell intact, < 0: cell torn open (only populated when popParams.w >= 0)
		float seamDist;   // UV distance to nearest exposed hex-tear edge
		float seamDistPx; // screen-pixel distance to nearest exposed hex-tear edge
	};

	vec3 EnergyGlow(float intensity, vec3 hue) {
		return vec3(1.0) - exp(-hue * max(intensity, 0.0));
	}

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

	float EvalCellTearVal(vec2 cellId, vec3 cellDir, float periodX, float jitterSpan, vec3 popDir) {
		vec2 cid = cellId;
		if (periodX > 0.5) {
			cid.x = mod(floor(cid.x * 2.0 + 0.5), periodX * 2.0) * 0.5;
		}
		float cHash = hash21(cid);
		float ang = acos(clamp(dot(cellDir, popDir), -1.0, 1.0));
		return ang + (cHash - 0.5) * jitterSpan;
	}

	// Screen-pixel-crisp 2D honeycomb (identical fwidth line & 3x soft halo on both front & back faces)
	// fwOverride > 0 keeps line width constant on domain-warped lightning kinks (no bloated corners).
	// periodX > 0 wraps cell IDs cleanly around 360 deg with zero seam at atan branch cut.
	// When evalTear is true (popParams.w >= 0), also evaluates exact 120-deg hex-edge tear boundaries.
	HexSample HexGrid2D(vec2 uv, float periodX, float fwOverride, bool evalTear, bool isCap, float nAround, float capScale, float ySign, float tearAngle, float jitterSpan, vec3 popDir) {
		const vec2 s = vec2(1.0, 1.7320508);
		vec4 hC = floor(vec4(uv, uv - vec2(0.5, 1.0)) / s.xyxy) + 0.5;
		vec4 h  = vec4(uv - hC.xy * s, uv - (hC.zw + 0.5) * s);
		vec4 best = (dot(h.xy, h.xy) < dot(h.zw, h.zw)) ? vec4(h.xy, hC.xy) : vec4(h.zw, hC.zw + 0.5);
		vec2 pLocal = best.xy;
		vec2 p = abs(pLocal);
		float d = max(dot(p, s * 0.5), p.x); // 0 at cell center, 0.5 at exact hex boundary
		float edgeDist = max(0.5 - d, 0.0);

		float fwWarped = length(vec2(dFdx(edgeDist), dFdy(edgeDist)));
		float fwLine = (fwOverride > 0.0) ? clamp(fwWarped, fwOverride * 0.92, fwOverride * 1.25) : max(fwidth(edgeDist), 0.003);
		float edgePxF = edgeDist / fwLine;
		float linePx = (isBackPass > 0.5) ? BACK_HEX_PX : FRONT_HEX_PX;
		float line = 1.0 - smoothstep(max(linePx - 0.5, 0.0), linePx + 0.5, edgePxF);
		float haloT = 1.0 - smoothstep(0.0, max(linePx * GLOW_WIDTH_MULT, 0.01), edgePxF);
		float halo = haloT * haloT;

		// Tight 3-pixel plasma sheath & vertex nodes (reused by Layer 1 conduction & hit surges)
		float fwMin = max(HEX_AA_FW_MIN, 0.001);
		float fwMax = max(HEX_AA_FW_MAX, fwMin + 0.005);
		float fw = (fwOverride > 0.0) ? clamp(fwOverride, fwMin, fwMax) : clamp(length(vec2(dFdx(edgeDist), dFdy(edgeDist))), fwMin, fwMax);
		float edgePx = edgeDist / fw;
		float edgeGlow = exp(-edgePx / 3.4);

		float vDist = min(length(p - vec2(0.5, 0.288675)), length(p - vec2(0.0, 0.577350)));
		float vertPx = vDist / fw;
		float vert = exp(-(vertPx * vertPx) / 7.5);

		vec2 cellId = best.zw;
		vec2 cidWrapped = cellId;
		if (periodX > 0.5) {
			cidWrapped.x = mod(floor(cidWrapped.x * 2.0 + 0.5), periodX * 2.0) * 0.5;
		}
		float cellHash = hash21(cidWrapped);

		HexSample res;
		res.line = line;
		res.halo = halo;
		res.edgeGlow = edgeGlow;
		res.vert = vert;
		res.cell = cellHash;
		res.dCell = 10.0;
		res.seamDist = 10.0;
		res.seamDistPx = 1000.0;

		if (evalTear) {
			vec3 cDir = isCap ? CapUVToDir(cellId * s, capScale, ySign) : CylUVToDir(cellId * s, nAround);
			float dCell = EvalCellTearVal(cellId, cDir, periodX, jitterSpan, popDir) - tearAngle;
			res.dCell = dCell;
			bool alive = (dCell >= 0.0);

			vec2 n0 = vec2(1.0, 0.0);
			vec2 n1 = vec2(0.5, 0.8660254);
			vec2 n2 = vec2(-0.5, 0.8660254);
			float minSeam = 10.0;

			{
				float proj = dot(pLocal, n0);
				float sgn  = (proj >= 0.0) ? 1.0 : -1.0;
				float eD   = max(0.5 - abs(proj), 0.0);
				vec2 nbId  = cellId + vec2(sgn, 0.0);
				vec3 nbDir = isCap ? CapUVToDir(nbId * s, capScale, ySign) : CylUVToDir(nbId * s, nAround);
				bool nbAlive = (EvalCellTearVal(nbId, nbDir, periodX, jitterSpan, popDir) >= tearAngle);
				if (nbAlive != alive) { minSeam = min(minSeam, eD); }
			}
			{
				float proj = dot(pLocal, n1);
				float sgn  = (proj >= 0.0) ? 1.0 : -1.0;
				float eD   = max(0.5 - abs(proj), 0.0);
				vec2 nbId  = cellId + vec2(0.5 * sgn, 0.5 * sgn);
				vec3 nbDir = isCap ? CapUVToDir(nbId * s, capScale, ySign) : CylUVToDir(nbId * s, nAround);
				bool nbAlive = (EvalCellTearVal(nbId, nbDir, periodX, jitterSpan, popDir) >= tearAngle);
				if (nbAlive != alive) { minSeam = min(minSeam, eD); }
			}
			{
				float proj = dot(pLocal, n2);
				float sgn  = (proj >= 0.0) ? 1.0 : -1.0;
				float eD   = max(0.5 - abs(proj), 0.0);
				vec2 nbId  = cellId + vec2(-0.5 * sgn, 0.5 * sgn);
				vec3 nbDir = isCap ? CapUVToDir(nbId * s, capScale, ySign) : CylUVToDir(nbId * s, nAround);
				bool nbAlive = (EvalCellTearVal(nbId, nbDir, periodX, jitterSpan, popDir) >= tearAngle);
				if (nbAlive != alive) { minSeam = min(minSeam, eD); }
			}

			res.seamDist   = minSeam;
			res.seamDistPx = minSeam / max(fwLine, 0.003);
		}
		return res;
	}

	// Sharp zigzag electric noise component in [-1..1] (blends smooth snoise -> ridged triangle kinks)
	float electricNoise(vec3 p) {
		float n = snoise(p);
		float sharp = 1.0 - 2.0 * abs(n);
		return mix(n, sharp, HEX_JITTER_SHARP);
	}

	// Seamless conformal cylindrical + stereographic zenith-cap hex projection with continuous 60 FPS tangent-space flow
	HexSample SphericalHex(vec3 dir, float nAround, float tSec, float seed, float fres, bool evalTear, float tearAngle, float jitterSpan, vec3 popDir) {
		vec3 ddxD = dFdx(dir);
		vec3 ddyD = dFdy(dir);
		float dDirPx = max(sqrt(0.5 * (dot(ddxD, ddxD) + dot(ddyD, ddyD))), 1e-5);
		float cellPerRad = nAround / (2.0 * PI);
		float capScale = nAround * 3.0 / (2.0 * PI);

		float fwMin = max(HEX_AA_FW_MIN, 0.001);
		float fwMax = max(HEX_AA_FW_MAX, fwMin + 0.005);
		float aaFadeStart = clamp(HEX_AA_FADE_START, 0.01, 0.90);
		float aaFadeEnd   = max(HEX_AA_FADE_END, aaFadeStart + 0.02);

		float ySafe = max(sqrt(max(1.0 - clamp(dir.y, -0.92, 0.92) * clamp(dir.y, -0.92, 0.92), 0.04)), 0.25);
		float fwRawCyl = dDirPx * cellPerRad * 1.12 / ySafe;
		float fwRawCap = dDirPx * capScale / (1.0 + abs(dir.y));

		// Skip all hex noise and grid math when hexes have completely faded out at strategic zoom
		if (!evalTear && min(fwRawCyl, fwRawCap) >= aaFadeEnd) {
			HexSample empty;
			empty.line       = 0.0;
			empty.halo       = 0.0;
			empty.edgeGlow   = 0.0;
			empty.vert       = 0.0;
			empty.cell       = 0.5;
			empty.dCell      = 10.0;
			empty.seamDist   = 10.0;
			empty.seamDistPx = 1000.0;
			return empty;
		}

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

		vec3 warp = vec3(0.0);
		if (HEX_JITTER_AMP0 > 0.0001) {
			vec3 w0 = vec3(
				snoise(dir * f0 + vec3(t0, 14.3, 2.7)),
				snoise(dir * f0 + vec3(4.9, t0 * 0.91, 17.9)),
				snoise(dir * f0 + vec3(19.1, 6.3, -t0 * 1.07))
			);
			warp += w0 * HEX_JITTER_AMP0;
		}
		if (HEX_JITTER_AMP1 > 0.0001) {
			vec3 w1 = vec3(
				electricNoise(dir * f1 + vec3(t1, 3.1, 7.7)),
				electricNoise(dir * f1 + vec3(11.3, t1 * 0.91, 2.3)),
				electricNoise(dir * f1 + vec3(5.9, 17.1, -t1 * 1.07))
			);
			warp += w1 * (HEX_JITTER_AMP1 * 0.419);
		}
		if (amp2 > 0.0001) {
			vec3 w2 = vec3(
				electricNoise(dir * f2 + vec3(-t2 * 1.13, 21.7, 9.1)),
				electricNoise(dir * f2 + vec3(13.9, t2 * 0.97, 4.7)),
				electricNoise(dir * f2 + vec3(2.1, -t2 * 1.09, 19.3))
			);
			warp += w2 * amp2;
		}
		// Blend low, mid, and high-frequency tangent-space electric jitter octaves
		warp *= ampScale;
		warp -= dir * dot(warp, dir);
		vec3 sampleDir = normalize(dir + warp);

		float fwOverride = clamp(fwRawCyl, fwMin, fwMax);
		float aaFadeCyl = 1.0 - smoothstep(aaFadeStart, aaFadeEnd, fwRawCyl);

		float yClamped = clamp(sampleDir.y, -0.92, 0.92);
		float uCyl = (atan(sampleDir.x, sampleDir.z) / (2.0 * PI) + 0.5) * nAround;
		float vCyl = 0.5 * log((1.0 + yClamped) / max(1.0 - yClamped, 1e-4)) * cellPerRad;
		float ySign = (sampleDir.y >= 0.0) ? 1.0 : -1.0;

		HexSample hCyl = HexGrid2D(vec2(uCyl, vCyl), nAround, fwOverride, evalTear, false, nAround, capScale, ySign, tearAngle, jitterSpan, popDir);
		hCyl.line *= aaFadeCyl;
		hCyl.halo *= aaFadeCyl;
		hCyl.vert *= aaFadeCyl;

		float capW = evalTear ? smoothstep(0.84, 0.92, abs(sampleDir.y)) : smoothstep(0.74, 0.88, abs(sampleDir.y));
		if (capW < 0.001) {
			return hCyl;
		}
		vec2 pCap = vec2(sampleDir.x, sampleDir.z) / (1.0 + abs(sampleDir.y));
		float fwCap = clamp(fwRawCap, fwMin, fwMax);
		float aaFadeCap = 1.0 - smoothstep(aaFadeStart, aaFadeEnd, fwRawCap);
		HexSample hCap = HexGrid2D(pCap * capScale, 0.0, fwCap, evalTear, true, nAround, capScale, ySign, tearAngle, jitterSpan, popDir);
		hCap.line *= aaFadeCap;
		hCap.halo *= aaFadeCap;
		hCap.vert *= aaFadeCap;

		HexSample blended;
		blended.line     = mix(hCyl.line,     hCap.line,     capW);
		blended.halo     = mix(hCyl.halo,     hCap.halo,     capW);
		blended.edgeGlow = mix(hCyl.edgeGlow, hCap.edgeGlow, capW);
		blended.vert     = mix(hCyl.vert,     hCap.vert,     capW);
		blended.cell     = mix(hCyl.cell,     hCap.cell,     capW);
		if (capW > 0.5) {
			blended.dCell      = hCap.dCell;
			blended.seamDist   = hCap.seamDist;
			blended.seamDistPx = hCap.seamDistPx;
		} else {
			blended.dCell      = hCyl.dCell;
			blended.seamDist   = hCyl.seamDist;
			blended.seamDistPx = hCyl.seamDistPx;
		}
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

	// Seamless 3D roiling plasma ribbons for unlinked shields (Funnelweb & Odin's Pavise, no hexagons).
	// Calm state (disrupt == 0): smooth flowing caustic/ribbon currents.
	// Disrupted/no-charge state (disrupt -> 1+): turbulent high-frequency distortion & crackling static break up the smooth lines.
	vec3 RoilingPlasma(vec3 dir, float tSec, float seed, float disrupt) {
		float dAmt = clamp(disrupt, 0.0, 1.35);
		float tPl  = tSec * PLASMA_FLOW_SPEED;

		// Smooth slow-rolling domain warp
		vec3 pFlow = dir * (PLASMA_SCALE * 0.88) + vec3(seed * 7.1, -tPl * 0.22, seed * 13.7);
		vec3 flowWarp = vec3(
			snoise(pFlow),
			snoise(pFlow + vec3(5.2, 1.3, 2.8)),
			snoise(pFlow + vec3(2.1, 7.4, 4.3))
		);

		// Turbulent disruption warp (zero when calm; kinks & breaks up smooth ribbons when recharge is disrupted)
		vec3 turbWarp = vec3(0.0);
		float hfStatic = 0.0;
		if (dAmt > 0.01) {
			float turbScale = PLASMA_DISRUPT_FREQ * 0.624;
			vec3 pTurb = dir * turbScale + vec3(seed * 19.3, -tPl * 1.75, tPl * 0.88);
			turbWarp = vec3(
				snoise(pTurb),
				snoise(pTurb + vec3(9.1, 3.7, 1.4)),
				snoise(pTurb + vec3(2.6, 8.3, 6.2))
			);
			float hf1 = 1.0 - abs(snoise(dir * PLASMA_DISRUPT_FREQ + turbWarp * 0.70 + vec3(0.0, -tPl * 2.5, seed * 23.0)));
			float hf2 = snoise(dir * (PLASMA_DISRUPT_FREQ * 1.6) + vec3(tPl * 3.0, -tPl * 2.2, seed * 5.7));
			float buzz = 0.84 + 0.16 * sin(tPl * 26.0 + dir.y * 14.0 + seed * 41.0);
			hfStatic = (pow(clamp(hf1, 0.0001, 1.0), 4.0) * (0.72 + 0.40 * hf2) + max(hf2, 0.0) * 0.16) * buzz * clamp(dAmt, 0.0, 1.0);
		}

		vec3 pMain = dir * PLASMA_SCALE + flowWarp * PLASMA_WARP_AMP + turbWarp * (PLASMA_DISRUPT_WARP * dAmt) + vec3(0.0, -tPl * 0.28, seed * 11.3);
		float r1 = clamp(1.0 - abs(snoise(pMain)), 0.0001, 1.0);
		float r2 = clamp(1.0 - abs(snoise(pMain * 1.65 + vec3(3.7, -tPl * 0.20, 8.1))), 0.0001, 1.0);

		// Calm: clearly readable smooth flowing ribbons; Disrupted: noisy warped breakup + crackling static filaments
		float sharpCalm = max(PLASMA_LINE_SHARP, 0.5);
		float linePow1 = mix(sharpCalm, max(sharpCalm * 0.79, 0.5), clamp(dAmt, 0.0, 1.0));
		float linePow2 = mix(sharpCalm + 0.8, max((sharpCalm + 0.8) * 0.74, 0.5), clamp(dAmt, 0.0, 1.0));
		float lines = pow(r1, linePow1) * 1.05 + pow(r2, linePow2) * 0.52;
		float veil  = pow(r1, 1.6) * PLASMA_VEIL_GAIN + pow(r2, 2.0) * (PLASMA_VEIL_GAIN * 0.46);
		float staticScaled = hfStatic * PLASMA_DISRUPT_GAIN;
		float totalLine = clamp(lines + staticScaled, 0.0, 1.80);
		return vec3(totalLine, veil + staticScaled * 0.36, staticScaled);
	}

	// Tunable drifting discharge hotspots around perimeter: returns vec2(hotWide [0..1], hotPeak [0..1])
	vec2 EvalHotspots(float ang, float tSec, float seed) {
		int hsCount = HOTSPOT_COUNT;
		if (hsCount <= 0) {
			return vec2(0.0);
		}
		float hWide = 0.0;
		float hPeak = 0.0;
		float stepAng = (2.0 * PI) / float(hsCount);
		for (int i = 0; i < 8; ++i) {
			if (i >= hsCount) {
				break;
			}
			float fi = float(i);
			float baseA = fi * stepAng + seed * 6.283185 + (hash11(fi * 17.3 + seed * 11.0) - 0.5) * stepAng * 0.45;
			float drift = 0.24 * sin(tSec * (0.18 + fi * 0.04) + fi * 2.1 + seed * 19.0);
			float nodeA = baseA + drift;
			// Smooth asymmetric breathing so hotspots swell brightly while leaving clean pinched valleys between them
			float breath = 0.25 + 0.75 * pow(0.5 + 0.5 * sin(tSec * (0.48 + fi * 0.11) + fi * 3.7 + seed * 29.0), 1.6);
			float ca = max(cos(ang - nodeA), 0.0);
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

	// Procedural static sky-dome environment for curved glass reflection (zero terrain/mountains, zero cubemap lag)
	vec3 StaticSkyEnv(vec3 dir, vec3 sunL) {
		float y = clamp(dir.y, -1.0, 1.0);
		float horizBand = exp(-pow((y - 0.16) / 0.26, 2.0));
		float upperSky  = smoothstep(-0.08, 0.72, y);

		// Soft static high-altitude cloud wisps projected across the sky dome (low-frequency, smooth during camera pitch)
		vec3 cloudP = vec3(dir.x, dir.y * 1.45, dir.z) / max(abs(y) + 0.38, 0.38);
		float c1 = snoise(cloudP * 1.35 + vec3(4.2, 1.7, 8.9));
		float c2 = snoise(cloudP * 2.65 + vec3(11.4, 3.1, 2.3));
		float clouds = smoothstep(0.02, 0.68, c1 * 0.68 + c2 * 0.32) * smoothstep(-0.02, 0.28, y);

		float sunDot  = max(dot(dir, sunL), 0.0);
		float sunHalo = pow(max(sunDot, 0.0001), 7.0)  * 0.32;
		float sunCore = pow(max(sunDot, 0.0001), 34.0) * 0.95;

		vec3 zenithCol = vec3(0.42, 0.62, 0.92);
		vec3 horizCol  = vec3(0.86, 0.93, 1.00);
		vec3 cloudCol  = vec3(0.98, 0.99, 1.00);
		vec3 sunCol    = vec3(1.00, 0.98, 0.92);

		vec3 env = mix(vec3(0.18, 0.24, 0.34), zenithCol, upperSky);
		env = mix(env, horizCol, clamp(horizBand * 0.72, 0.0, 1.0));
		env = mix(env, cloudCol, clamp(clouds * 0.62, 0.0, 0.75));
		env += sunCol * (sunHalo + sunCore);
		return env;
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
		// Per-fragment Air LOS clip for enemy shields (early-out before depth/hex/noise math)
		float airLosMask = 1.0;
		if (useAirLosMask > 0.5) {
			vec2 airLosUV = clamp(vWorldPos.xz * invMapSize, vec2(0.0), vec2(1.0));
			float airLos = texture2D(airLosTex, airLosUV).r;
			airLosMask = smoothstep(0.05, 0.75, airLos);
			if (airLosMask < 0.002) {
				discard;
			}
		}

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

		float chargeVis = clamp(color1.a / 0.22, 0.0, 1.20);

		// Unit-local azimuth & drifting discharge hotspots (skipped on upper dome cap where hotspots are unused)
		float localAng = atan(LDir.z, LDir.x);
		float ang01 = localAng / (2.0 * PI) + 0.5;
		float seamScale = clamp(size / 350.0, 0.32, 1.35);
		bool inGroundBand = (hasScene && signedDiff > -4.0 && signedDiff < 145.0 * seamScale);
		float hotWide = 0.0;
		float hotPeak = 0.0;
		if (inGroundBand || LDir.y < 0.65) {
			vec2 hot = EvalHotspots(localAng, tSec, seed);
			// Natural Fresnel optical thickening: sides (3:30/8:30 grazing) read busier & brighter than bottom-center (6:00)
			float sideBoost = 0.58 + 0.62 * pow(fresnel, 1.8);
			hotWide = clamp(hot.x * sideBoost, 0.0, 1.0);
			hotPeak = clamp(hot.y * sideBoost, 0.0, 1.0);
		}

		// 1. 3D Geodesic Impact Flash (strictly monotonic shrink & fade, zero temporal oscillation)
		float hitHex    = 0.0;
		float hitSheath = 0.0;
		float hitCore   = 0.0;
		float hitFill   = 0.0;
		if (hitPointCount > 0) {
			for (int i = 0; i < MAX_POINTS; ++i) {
				if (i >= hitPointCount) {
					break;
				}
				vec3 imp = vec3(hitPoints[5 * i + 0], hitPoints[5 * i + 1], hitPoints[5 * i + 2]);
				float impLen = length(imp);
				float rawAoe = max(hitPoints[5 * i + 4], 0.0);
				if (impLen > 1e-4 && rawAoe > 0.001) {
					vec3 impDir = imp / impLen;
					float angDist = acos(clamp(dot(N, impDir), -1.0, 1.0));
					float mag = max(hitPoints[5 * i + 3], 0.0);
					float aoeRad = rawAoe * max(HIT_RADIUS_MULT, 0.1);
					if (angDist < aoeRad) {
						float u = angDist / aoeRad;
						float env = clamp(1.0 - u, 0.0, 1.0);
						float env2 = env * env;
						float coreSpot = exp(-(u * u) / (2.0 * 0.28 * 0.28)) * env;
						float aNorm = clamp(rawAoe / 0.105, 0.0, 1.45);
						float strength = pow(max(aNorm, 0.0001), max(HIT_DECAY_POW, 0.25)) * clamp(mag * 0.333, 0.0, 1.35);
						hitHex    += env2 * strength;
						hitSheath += (env2 * 0.55 + coreSpot * 0.45) * strength;
						hitCore   += coreSpot * strength;
						hitFill   += (env2 * env * 0.60 + coreSpot * 0.40) * strength;
					}
				}
			}
			hitHex    = clamp(hitHex,    0.0, 1.50);
			hitSheath = clamp(hitSheath, 0.0, 1.50);
			hitCore   = clamp(hitCore,   0.0, 1.35);
			hitFill   = clamp(hitFill,   0.0, 1.20);
		}

		// 2. Surface pattern: seamless 3D hex lattice (linked shields) OR roiling 3D plasma (Funnelweb / Odin Pavise)
		bool isPlasma = (plasmaParams.x > 0.5);
		float plasmaDisrupt = plasmaParams.y;
		float popT = popParams.w;
		bool isPopping = (popT >= 0.0);
		vec3 impHitDir = normalize(popParams.xyz);
		// Tear starts on the far side (-impHitDir) and sweeps toward impHitDir so the impact side collapses LAST;
		// minVisAng skips below-ground angles so the rupture begins visibly above terrain on frame 1.
		vec3 popDir = -impHitDir;
		float minVisAng = asin(clamp(impHitDir.y, 0.0, 1.0));
		float hexLine     = 0.0;
		float hexHalo     = 0.0;
		float hexEdgeGlow = 0.0;
		float hexVert     = 0.0;
		float hexCell     = 0.0;
		float hexPattern  = 0.0;
		float cellShimmer = 0.0;
		float plasmaLine  = 0.0;
		float plasmaVeil  = 0.0;
		float plasmaStatic = 0.0;
		float hexDCell      = 10.0;
		float hexSeamDist   = 10.0;
		float hexSeamDistPx = 1000.0;

		if (isPlasma) {
			vec3 pl = RoilingPlasma(N, tSec, seed, plasmaDisrupt);
			plasmaLine   = pl.x;
			plasmaVeil   = pl.y;
			plasmaStatic = pl.z;
			hexPattern   = plasmaLine * 0.72 + plasmaVeil * 0.38;
			hexLine      = clamp(plasmaLine * 0.85, 0.0, 1.0);
			hexEdgeGlow  = clamp(plasmaVeil * 1.4, 0.0, 1.0);
			cellShimmer  = clamp(plasmaVeil * 1.5, 0.0, 1.0);
		} else {
			float nMin = max(float(HEX_N_AROUND_MIN), 6.0);
			float nMax = max(float(HEX_N_AROUND_MAX), nMin);
			float largeShieldW = smoothstep(140.0, 260.0, size);
			float hexSizeEff = mix(max(HEX_SIZE_SMALL, 0.20), max(HEX_SIZE, 0.20), largeShieldW);
			float baseNAround = max(size * 0.1088, 14.0);
			float nAround = floor(clamp(baseNAround / hexSizeEff, nMin, nMax) + 0.5);
			float jitterSpan = 8.4 / max(nAround, 8.0);
			float tearAngleHex = mix(minVisAng - 0.5 * jitterSpan - 0.03, PI + 0.5 * jitterSpan + 0.06, smoothstep(0.0, 0.94, max(popT, 0.0)));
			HexSample hexData = SphericalHex(N, nAround, tSec, seed, fresnel, isPopping, tearAngleHex, jitterSpan, popDir);
			hexLine       = hexData.line;
			hexHalo       = hexData.halo;
			hexEdgeGlow   = hexData.edgeGlow;
			hexVert       = hexData.vert;
			hexCell       = hexData.cell;
			hexDCell      = hexData.dCell;
			hexSeamDist   = hexData.seamDist;
			hexSeamDistPx = hexData.seamDistPx;
			hexPattern    = (hexLine + hexHalo * GLOW_STRENGTH) * 0.968;
			cellShimmer   = 0.5 + 0.5 * sin(hexCell * 24.0 + tSec * 0.60 + seed * 12.0);
		}

		// Directional containment-failure tear (no initial puff/flash; plasma = organic rip, hex = exact 120-deg hex edges)
		float popShellKeep = 1.0;
		vec3  popAddRgb    = vec3(0.0);
		if (isPopping) {
			if (popT > 1.0) {
				discard;
			}
			float tailFade  = 1.0 - smoothstep(0.84, 0.99, popT);
			float ripActive = smoothstep(0.0, 0.08, popT) * tailFade;
			vec3  energyHue = mix(vividTint, vec3(1.0), 0.18);

			if (isPlasma) {
				float popAng = acos(clamp(dot(N, popDir), -1.0, 1.0));
				float tearAngle = mix(minVisAng - 0.24, PI + 0.28, smoothstep(0.0, 0.94, popT));
				float ripN = snoise(N * 4.8 + vec3(0.0, popT * 1.8, 3.1)) * 0.20
				           + snoise(N * 11.5 + vec3(4.1, -popT * 3.0, 1.7)) * 0.06;
				float dTear = (popAng + ripN) - tearAngle;
				if (dTear < -0.26) {
					discard;
				}
				popShellKeep = smoothstep(-0.015, 0.045, dTear) * tailFade;
				float coreDist = dTear - 0.020;
				float lipCore  = exp(-(coreDist * coreDist) / (2.0 * 0.026 * 0.026)) * ripActive;
				float lipHalo  = exp(-abs(dTear - 0.015) / 0.11) * smoothstep(-0.09, 0.02, dTear) * ripActive;
				float wakeN    = 0.5 + 0.5 * snoise(N * 15.0 + vec3(0.0, -popT * 5.0, 2.3));
				float wake     = smoothstep(-0.24, -0.01, dTear) * (1.0 - smoothstep(-0.01, 0.04, dTear))
				               * pow(wakeN, 1.6) * ripActive;
				float lipEnergy = (lipCore * 2.4 + lipHalo * 0.85 + hexLine * lipHalo * 0.95 + wake * 0.72) * POP_SEAM_GAIN;
				popAddRgb = EnergyGlow(lipEnergy, energyHue) * (0.95 + 0.25 * lipCore);
			} else {
				bool alive = (hexDCell >= 0.0);
				float crackle = 0.82 + 0.26 * (0.5 + 0.5 * snoise(N * 24.0 + vec3(0.0, popT * 10.0, 3.7)));
				float seamCoreHex = exp(-(hexSeamDistPx * hexSeamDistPx) / (2.0 * 2.1 * 2.1)) * crackle * ripActive;
				float seamMidHex  = exp(-hexSeamDist / 0.095) * crackle * ripActive;
				float seamHaloHex = exp(-hexSeamDist / 0.24)  * ripActive;

				if (!alive) {
					if (hexSeamDist > 0.42 && hexDCell < -0.10) {
						discard;
					}
					popShellKeep = 0.0;
					float outerE = seamCoreHex * 2.3 + seamMidHex * 1.15 + seamHaloHex * 0.42;
					float trailFade = smoothstep(-0.10, 0.0, hexDCell) * ripActive;
					float trailWire = (hexLine * 0.95 + hexEdgeGlow * 0.35) * trailFade * 0.55;
					float totalOut = (outerE + trailWire) * POP_SEAM_GAIN;
					if (totalOut < 0.008) {
						discard;
					}
					popAddRgb = EnergyGlow(totalOut, energyHue) * (0.98 + 0.22 * seamCoreHex);
				} else {
					popShellKeep = tailFade;
					float edgeEnergy = seamCoreHex * 2.7 + seamMidHex * 1.25 + seamHaloHex * 0.48;
					float nearFront  = exp(-hexDCell / 0.14) * ripActive;
					float frontEdges = nearFront * (hexLine * 1.55 + hexEdgeGlow * 0.65);
					float preUnzip   = exp(-hexDCell / 0.045) * 0.32 * ripActive;
					float totalIn    = (edgeEnergy + frontEdges + preUnzip) * POP_SEAM_GAIN;
					popAddRgb = EnergyGlow(totalIn, energyHue) * (0.98 + 0.24 * seamCoreHex);
				}
			}
		}

		// 3. Pinched Hotspot-Modulated Ground Seam + 3-Scale Screen-Pixel Bloom
		float seamCore  = 0.0;
		float seamMid   = 0.0;
		float seamAura  = 0.0;
		float splitCore = 0.0;
		float splitGlow = 0.0;
		float baseGrad  = 0.0;
		float baseTight = 0.0;

		if (inGroundBand) {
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
			float auraW = mix(6.5, max(HOTSPOT_AURA_PX, 1.0), hotWide);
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

		// 4. Selective Bottom-Row Conduction (skipped outside ground contact band to avoid unused 3D snoise)
		float hexConduct = 0.0;
		if (baseGrad > 0.001 || baseTight > 0.001) {
			float climbNoise = snoise(LDir * 8.0 + vec3(0.0, -tSec * 1.05, seed * 7.3));
			float cellWave   = isPlasma
				? (0.35 + 0.55 * plasmaLine + 0.35 * climbNoise)
				: (0.42 + 0.36 * sin(hexCell * 25.1 + tSec * 2.1 + seed * 11.0) + 0.44 * climbNoise);
			float cellPath   = smoothstep(0.24, 0.90, cellWave);
			float hotDrive   = 0.06 + 1.15 * hotWide + 0.75 * hotPeak;
			hexConduct = (baseTight * (0.35 + 0.65 * cellPath) + baseGrad * cellPath * 0.95) * hotDrive;
		}

		// 5. True 3D semi-fusion against overlapping same-allyTeam shields
		// minSd > 0: exterior of union (full glass, bright rim & ground perimeter)
		// minSd < 0: buried inside a friendly shield (no glass reflection, duller internal edges)
		// minSd ~ 0: exact 3D dome-to-dome intersection curve (crisp screen-pixel plasma weld seam)
		float extMask  = 1.0;
		float joinCore = 0.0;
		float joinMid  = 0.0;
		float joinAura = 0.0;
		float joinProx = 0.0;
		if (neighborCount > 0) {
			float minSd = 1e6;
			for (int n = 0; n < MAX_NEIGHBORS; ++n) {
				if (n >= neighborCount) {
					break;
				}
				vec3 nc = vec3(neighbors[4 * n + 0], neighbors[4 * n + 1], neighbors[4 * n + 2]);
				float nr = neighbors[4 * n + 3];
				minSd = min(minSd, length(vWorldPos - nc) - nr);
			}
			float fuseBlend = clamp(size * 0.045, 5.0, 22.0);
			extMask = smoothstep(-fuseBlend, fuseBlend, minSd);

			float sdAbs = abs(minSd);
			if (sdAbs < 90.0 * seamScale && FUSE_JOIN_GAIN > 0.001) {
				float approxElmoPerPx = (2.0 * fragLinZ * viewGeom.y) / vProjY;
				float sdGrad = clamp(length(vec2(dFdx(minSd), dFdy(minSd))),
				                     approxElmoPerPx * 0.55, approxElmoPerPx * 3.5);
				float joinPx = sdAbs / max(sdGrad, 0.05);

				// Subtle living electric shimmer + micro-wobble along the 3D dome-to-dome weld seam
				float jWob = snoise(vWorldPos * 0.045 + vec3(0.0, -tSec * 0.85, 0.0)) * 0.85
				           + snoise(vWorldPos * 0.11  + vec3(tSec * 0.65, 3.1, -tSec * 0.45)) * 0.35;
				float dJoinPx = max(joinPx + jWob, 0.0);
				float jPulse  = 0.78 + 0.22 * sin(vWorldPos.y * 0.045 - tSec * 3.8 + snoise(vWorldPos * 0.025) * 4.0);

				joinCore = exp(-(dJoinPx * dJoinPx) / (2.0 * 1.15 * 1.15)) * jPulse * FUSE_JOIN_GAIN;
				joinMid  = exp(-dJoinPx / 4.6) * jPulse * FUSE_JOIN_GAIN;
				joinAura = exp(-joinPx / 12.0) * (0.55 + 0.45 * jPulse) * FUSE_JOIN_GAIN;
				joinProx = exp(-sdAbs / (26.0 * seamScale)) * jPulse * FUSE_JOIN_GAIN;
			}
		}

		float seamCoreMask = mix(FUSE_SEAM_CORE_INT, 1.0, extMask);
		float seamGlowMask = mix(FUSE_SEAM_GLOW_INT, 1.0, extMask);
		float hexFuseMask  = mix(FUSE_HEX_INT,       1.0, extMask);
		float hazeFuseMask = mix(FUSE_HAZE_INT,      1.0, extMask);

		seamCore   *= seamCoreMask;
		splitCore  *= seamCoreMask;
		seamMid    *= seamGlowMask;
		seamAura   *= seamGlowMask;
		splitGlow  *= seamGlowMask;
		hexConduct *= seamGlowMask;

		// 6. Combine into Premultiplied RGBA — Two-layer additive Fresnel rim with organic silhouette variation
		float fSafe    = max(fresnel, 0.0001);
		float rimWide  = pow(fSafe, max(RIM_WIDE_POWER, 0.1))  * RIM_WIDE_GAIN;
		float rimTight = pow(fSafe, max(RIM_TIGHT_POWER, 0.1)) * RIM_TIGHT_GAIN;
		float rimNoise     = 0.80 + 0.20 * smoothNoise1DPer(ang01 * 12.0 + tSec * 0.10, 12.0, seed * 23.1);
		float limbElev     = clamp(LDir.y, 0.0, 1.0);
		float heightWeight = mix(1.18, 0.42, smoothstep(0.06, 0.90, limbElev));
		float hotLimbTie   = 1.0 + 0.35 * hotWide * (1.0 - smoothstep(0.10, 0.65, limbElev));
		float rimTightMod  = rimTight * rimNoise * heightWeight * hotLimbTie * mix(FUSE_RIM_TIGHT_INT, 1.0, extMask);
		float rimWideMod   = rimWide  * mix(1.04, 0.84, smoothstep(0.20, 0.95, limbElev)) * mix(FUSE_RIM_WIDE_INT, 1.0, extMask);
		float fresnelSoft  = pow(fresnel, 2.5);

		vec3 rimWideCol     = mix(vividTint, vec3(0.92, 0.88, 1.00), 0.16) * 0.96;
		vec3 rimTightCol    = mix(rimWideCol, vec3(1.0), smoothstep(0.75, 0.99, fresnel) * extMask);
		vec3 HEX_LINE_COLOR = mix(vividTint, vec3(0.93, 0.94, 0.95), HEX_COLOR_WHITE_MIX);

		if (isBackPass > 0.5) {
			vec3 backN = gl_FrontFacing ? -N : N;
			float backF = clamp(1.0 - abs(dot(backN, V)), 0.0, 1.0);
			float backGain = BACK_HEX_GAIN * mix(BACK_HEX_FRES_MIN, BACK_HEX_FRES_MAX, backF) * hexFuseMask;
			vec3 backHexRgb = isPlasma
				? (mix(edgeCol, HEX_LINE_COLOR, 0.55) * (backGain * hexPattern * PLASMA_BACK_GAIN) + vec3(1.0) * (plasmaStatic * 0.19 * backF))
				: (HEX_LINE_COLOR * (backGain * hexPattern));
			float backCond = hexLine * hexConduct * 0.40;

			vec3 seamRgb = rimWideCol * (rimWideMod * 0.08) + rimTightCol * (rimTightMod * 0.06)
			             + vividTint * (seamAura * 0.72 + seamMid * 0.75 + hexEdgeGlow * hexConduct * 0.22 + splitGlow * 0.62 + joinAura * 0.26)
			             + edgeCol * (seamAura * 0.32 + seamMid * 0.60 + backCond * 0.55 + splitGlow * 0.34 + joinMid * 0.34 + hexLine * joinProx * 0.28)
			             + hotCore * (seamMid * 0.55 + backCond * 0.42 + joinMid * 0.22)
			             + vec3(1.0) * (seamCore * 0.92 + splitCore * 0.80 + joinCore * 0.38);
			seamRgb += edgeCol * (hitFill * 0.14 * HIT_CORE_GAIN + hitHex * hexLine * 0.42 * HIT_HEX_GAIN)
			         + hotCore * (hitCore * (0.22 * HIT_CORE_GAIN + 0.30 * hexLine * HIT_HEX_GAIN));
			seamRgb = seamRgb / (1.0 + 0.22 * max(seamRgb - vec3(1.15), vec3(0.0)));
			float seamA = clamp((rimWideMod * 0.06 + seamAura * 0.12 + seamMid * 0.16 + splitGlow * 0.08 + joinMid * 0.06 + hitFill * 0.08 * HIT_CORE_GAIN) * chargeVis, 0.0, 0.30) * popShellKeep * airLosMask;

			vec3 rgb = ((seamRgb + backHexRgb) * chargeVis * popShellKeep + popAddRgb * 0.88) * airLosMask;
			float a  = (useFBO > 0.5) ? seamA : max(seamA, step(0.002, max(rgb.r, max(rgb.g, rgb.b))) * 0.005);
			gl_FragColor = vec4(rgb, a);
			return;
		}

		// Front hemisphere
		float glassBase = 0.008 * hazeFuseMask;
		float cellGlint = cellShimmer * (0.003 + 0.048 * fresnelSoft + 0.045 * seamAura) * hazeFuseMask;

		float frontGain = FRONT_HEX_GAIN * mix(FRONT_HEX_FRES_MIN, FRONT_HEX_FRES_MAX, fresnel) * hexFuseMask;
		vec3 frontHexRgb = isPlasma
			? (mix(bodyCol, HEX_LINE_COLOR, 0.45) * (frontGain * hexPattern * PLASMA_FRONT_GAIN) + hotCore * (plasmaStatic * (0.22 + 0.30 * fresnel)))
			: (HEX_LINE_COLOR * (frontGain * hexPattern));

		vec3 hazeCol = mix(vividTint, vec3(0.93, 0.96, 0.95), HAZE_COLOR_WHITE_MIX);
		vec3 hazeRgb = hazeCol * ((HAZE_BASE + HAZE_FRES * fresnel) * hazeFuseMask);

		float hexEventBoost  = hexLine * (0.14 * seamAura + 0.72 * hitHex * HIT_HEX_GAIN);
		float vertEventBoost = hexVert * (0.55 * hitHex * HIT_HEX_GAIN);
		float condWire   = hexLine * hexConduct;
		float condSheath = hexEdgeGlow * hexConduct;
		float condVert   = hexVert * hexConduct;
		float joinHex    = hexLine * joinProx * 0.85;
		float joinVert   = hexVert * joinProx * 0.65;

		vec3 baseRgb = bodyCol * (glassBase + cellGlint + hitFill * 0.14 * HIT_CORE_GAIN)
		             + rimWideCol * rimWideMod
		             + rimTightCol * rimTightMod
		             + HEX_LINE_COLOR * (hexEventBoost * 0.98 + vertEventBoost * 0.45)
		             + vividTint * (seamAura * 0.95 + seamMid * 0.92 + condSheath * 0.62 + splitGlow * 0.90 + joinAura * 0.56 + hexEdgeGlow * (hitSheath * 0.30 * HIT_HEX_GAIN + joinProx * 0.35))
		             + edgeCol * (seamAura * 0.36 + seamMid * 0.72 + condWire * 0.78 + condSheath * 0.24 + splitGlow * 0.40 + joinMid * 0.64 + joinHex + hitFill * 0.16 * HIT_CORE_GAIN + hitHex * hexLine * 0.48 * HIT_HEX_GAIN)
		             + hotCore * (seamMid * 0.62 + condWire * 0.85 + condVert * 0.95 + joinMid * 0.48 + joinVert + hitCore * (0.42 * HIT_CORE_GAIN + 0.55 * hexLine * HIT_HEX_GAIN))
		             + vec3(1.0) * (seamCore * 1.18 + splitCore * 1.10 + joinCore * 0.84 + condWire * 0.45 + condVert * 0.72);
		baseRgb = baseRgb / (1.0 + 0.22 * max(baseRgb - vec3(1.18), vec3(0.0)));

		float alpha = clamp((0.008 * hazeFuseMask + rimWideMod * 0.12 + rimTightMod * 0.08 + seamAura * 0.14 + seamMid * 0.16 + splitGlow * 0.08 + condSheath * 0.08 + joinAura * 0.06 + joinMid * 0.10 + hitFill * 0.10 * HIT_CORE_GAIN) * chargeVis, 0.0, 0.84) * popShellKeep;
		vec3 rgb = (baseRgb + frontHexRgb + hazeRgb) * chargeVis * popShellKeep + popAddRgb;

		// Static procedural curved-glass sky reflection (exterior of union only; skipped on buried/lower walls)
		if (extMask > 0.002 && popShellKeep > 0.002 && (GLASS_SHEEN_GAIN > 0.001 || GLASS_SPEC_GAIN > 0.001)) {
			float botStart   = clamp(GLASS_BOT_START, 0.0, 0.82);
			float heightFade = smoothstep(botStart, min(botStart + 0.16, 1.0), clamp(LDir.y, 0.0, 1.0));
			if (heightFade > 0.002) {
				float schlick    = GLASS_FRES_F0 + (1.0 - GLASS_FRES_F0) * pow(fSafe, max(GLASS_FRES_POW, 0.1));

				// Pitch-damped reflection vector (preserves curved bubble optics without revealing camera pitch jitter)
				vec3 R    = reflect(-V, N);
				vec3 envR = normalize(mix(N, R, 0.55));
				envR      = normalize(vec3(envR.x, envR.y - 0.14, envR.z));

				vec2 sunXZ   = sunDir.xz;
				float sunXZL = length(sunXZ);
				vec2 sunH    = (sunXZL > 1e-4) ? (sunXZ / sunXZL) : vec2(0.75, 0.66);
				vec3 sunL    = normalize(vec3(sunH.x * 0.68, max(sunDir.y, 0.48), sunH.y * 0.68));

				vec3 envRaw  = StaticSkyEnv(envR, sunL);
				float envLum = dot(envRaw, vec3(0.299, 0.587, 0.114));
				vec3 tintCol = mix(vividTint, vec3(1.0), 0.78);
				vec3 envCol  = mix(envRaw, tintCol * (envLum * 1.25 + 0.08), clamp(GLASS_TINT_MIX, 0.0, 1.0));

				vec3 H = normalize(sunL + V * 0.55);
				float specLobe = pow(max(dot(N, H), 0.0001), 24.0) * 0.45 + pow(max(dot(N, H), 0.0001), 8.0) * 0.18;
				float reflW = clamp((schlick * GLASS_SHEEN_GAIN + specLobe * (0.35 + 0.65 * schlick) * GLASS_SPEC_GAIN) * chargeVis * heightFade * extMask * popShellKeep, 0.0, 0.78);

				rgb   += envCol * (reflW * (1.0 - alpha));
				alpha += reflW  * (1.0 - alpha);
			}
		}

		rgb   *= airLosMask;
		alpha *= airLosMask;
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

function ShieldSphereColorHQHexParticle:Initialize()
	local commonDefs = {
		"#version 120",
	}
	if Platform and Platform.glSupportClipSpaceControl then
		commonDefs[#commonDefs + 1] = "#define DEPTH_CLIP01 1"
	end

	local fsDefs = {
		string.format("#define MAX_POINTS %d", MAX_POINTS),
		string.format("#define MAX_NEIGHBORS %d", MAX_NEIGHBORS),
	}
	AppendCfgDefs(fsDefs, cfgState.params)

	local vsCodeEff = string.gsub(vsCode, "____VS_CODE_DEFS_____", ListToString(commonDefs))
	local fsCodeEff = string.gsub(fsCode, "____FS_CODE_DEFS_____", ListToString(commonDefs) .. ListToString(fsDefs))
	shieldShader = gl.CreateShader({
		vertex = vsCodeEff,
		fragment = fsCodeEff,
		uniformInt = {
			mapDepthTex = 0,
			modelDepthTex = 1,
			airLosTex = 2,
		},
	})

	local shLog = gl.GetShaderLog()
	if (string.len(shLog or "") > 0) then
		print(PRIO_MAJOR, "LUPS->ShieldHex: shader warnings & errors:\n" .. shLog)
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

	color1Uniform                = gl.GetUniformLocation(shieldShader, 'color1')
	shieldPosUniform             = gl.GetUniformLocation(shieldShader, 'pos')
	shieldSizeUniform            = gl.GetUniformLocation(shieldShader, 'size')
	unitIdUniform                = gl.GetUniformLocation(shieldShader, 'unitId')

	hitPointCountUniform         = gl.GetUniformLocation(shieldShader, 'hitPointCount')
	hitPointsUniform             = gl.GetUniformLocation(shieldShader, 'hitPoints')

	airLosState.invMapSizeLoc    = gl.GetUniformLocation(shieldShader, 'invMapSize')
	airLosState.maskLoc          = gl.GetUniformLocation(shieldShader, 'useAirLosMask')
	airLosState.invMapX          = 1.0 / math.max((Game and Game.mapSizeX) or 1, 1)
	airLosState.invMapZ          = 1.0 / math.max((Game and Game.mapSizeZ) or 1, 1)

	fuseState.countLoc           = gl.GetUniformLocation(shieldShader, 'neighborCount')
	fuseState.neighborsLoc       = gl.GetUniformLocation(shieldShader, 'neighbors')
	fuseState.plasmaLoc          = gl.GetUniformLocation(shieldShader, 'plasmaParams')
	fuseState.popLoc             = gl.GetUniformLocation(shieldShader, 'popParams')
	fuseState.sunDirLoc          = gl.GetUniformLocation(shieldShader, 'sunDir')
	cfgState.loc                 = gl.GetUniformLocation(shieldShader, 'uCfg')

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

function ShieldSphereColorHQHexParticle:CreateParticle()
	self.dieGameFrame = Spring.GetGameFrame() + self.life
	InitShieldColors(self)
end

-----------------------------------------------------------------------------------------------------------------
-----------------------------------------------------------------------------------------------------------------

function ShieldSphereColorHQHexParticle:Update()
end

-- used if repeatEffect=true;
function ShieldSphereColorHQHexParticle:ReInitialize()
	self.dieGameFrame = self.dieGameFrame + self.life
end

function ShieldSphereColorHQHexParticle.Create(Options)
	local newObject = MergeTable(Options, ShieldSphereColorHQHexParticle.Default)
	setmetatable(newObject, ShieldSphereColorHQHexParticle)	-- make handle lookup
	newObject:CreateParticle()
	return newObject
end

function ShieldSphereColorHQHexParticle:Destroy()
end

-----------------------------------------------------------------------------------------------------------------
-----------------------------------------------------------------------------------------------------------------

return ShieldSphereColorHQHexParticle
