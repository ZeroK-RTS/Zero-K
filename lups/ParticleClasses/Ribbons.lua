-- $Id: Ribbons.lua 3171 2008-11-06 09:06:29Z det $
-----------------------------------------------------------------------------------------------------------------
-----------------------------------------------------------------------------------------------------------------

local Ribbon = {}
Ribbon.__index = Ribbon

local RibbonShader
local widthLoc, quadsLoc, frameOffsetLoc
local oldPosUniform = {}
local lastTexture

local DLists = {}

-----------------------------------------------------------------------------------------------------------------
-----------------------------------------------------------------------------------------------------------------

function Ribbon.GetInfo()
	return {
		name      = "Ribbon",
		backup    = "", --// backup class, if this class doesn't work (old cards,ati's,etc.)
		desc      = "",

		layer     = 1, --// extreme simply z-ordering :x

		--// gfx requirement
		fbo       = false,
		shader    = true,
		rtt       = false,
		ctt       = false,
	}
end

Ribbon.Default = {
	layer = 1,

	life     = math.huge,
	unit     = nil,
	projectile=nil,
	piece    = 0,
	width    = 1,
	size     = 24, --//max 255
	color    = {0.9,0.9,1,1},
	texture  = "bitmaps/GPL/Lups/jet.bmp",
	decayRate = 0.01,

	worldspace = true,
	repeatEffect = true,
	dieGameFrame = math.huge,

	isvalid = true,
}

-----------------------------------------------------------------------------------------------------------------
-----------------------------------------------------------------------------------------------------------------

local spGetUnitDefID          = Spring.GetUnitDefID
local spGetUnitIsDead         = Spring.GetUnitIsDead
local spIsSphereInView        = Spring.IsSphereInView
local spGetUnitVelocity       = Spring.GetUnitVelocity
local spGetUnitPiecePosDir    = Spring.GetUnitPiecePosDir
local spGetProjectilePosition = Spring.GetProjectilePosition
local spGetProjectileVelocity = Spring.GetProjectileVelocity
local spGetProjectileDefID    = Spring.GetProjectileDefID
local spGetFrameTimeOffset    = Spring.GetFrameTimeOffset
local glUniform    = gl.Uniform
local glUniformInt = gl.UniformInt
local glUseShader  = gl.UseShader
local glColor      = gl.Color
local glCallList   = gl.CallList
local glTexture    = gl.Texture
local glBlending   = gl.Blending
local GL_ONE = GL.ONE
local GL_SRC_ALPHA = GL.SRC_ALPHA
local GL_ONE_MINUS_SRC_ALPHA = GL.ONE_MINUS_SRC_ALPHA

local mathMax = math.max
local mathMin = math.min

-----------------------------------------------------------------------------------------------------------------
-----------------------------------------------------------------------------------------------------------------

local batchShader, firstLoc, batchFrameOffsetLoc, vao, buffer
local capacity = 0
local ribbons, data = {}, {}
local batching = false
local legacyShaderActive = false
local drawFrameOffset = 0
local uploadedFrame, uploadedCount
local uploadedIDs = {}

local function DeleteBatch()
	if buffer then buffer:Delete() end
	if vao then vao:Delete() end
	if batchShader then gl.DeleteShader(batchShader) end
	buffer, vao, batchShader, capacity = nil, nil, nil, 0
	firstLoc, batchFrameOffsetLoc = nil, nil
	uploadedFrame, uploadedCount, batching = nil, nil, false
	for i = 1, #uploadedIDs do uploadedIDs[i] = nil end
end

local function CreateBatch()
	if GetLupsSetting("ribbonbatch", 1) == 0 or not (Platform.glHaveGL4 and gl.GetVBO and gl.GetVAO) then
		return
	end
	batchShader = gl.CreateShader({
		vertex = [[
			#version 430 compatibility
			layout(std430, binding = 4) readonly buffer Ribbons { float data[]; };
			uniform int first;
			uniform float frameOffset;
			out vec2 uv;
			out vec4 color;

			vec3 historyPoint(int pts, int idx) {
				int p = pts + idx * 3;
				return vec3(data[p], data[p + 1], data[p + 2]);
			}

			void main() {
				int start = int(data[first + gl_InstanceID]);
				int quads = int(data[start + 4]);
				float width = data[start + 5];
				int pts = start + 6;

				// Two triangles per quad matching the display-list winding and UVs.
				const int corner[6] = int[6](0, 1, 2, 0, 2, 3);
				int c = corner[gl_VertexID % 6];
				int point = gl_VertexID / 6 + (c < 2 ? 1 : 0);
				float side = (c == 0 || c == 3) ? -1.0 : 1.0;

				// Recoil renders units interpolated between sim frame N-1 and N by frameOffset.
				// Keep interior history locked in world space while smoothly advancing the tip
				// from P[quads] (N-1) to P[quads+1] (N) and receding the tail from P[0] to P[1].
				vec3 wPos, wDir;
				float vCoord;
				if (point == 0) {
					vec3 p0 = historyPoint(pts, 0);
					vec3 p1 = historyPoint(pts, 1);
					wPos = mix(p0, p1, frameOffset);
					wDir = p1 - p0;
					vCoord = 0.0;
				} else if (point == quads + 1) {
					vec3 pa = historyPoint(pts, quads);
					vec3 pb = historyPoint(pts, quads + 1);
					wPos = mix(pa, pb, frameOffset);
					wDir = pb - pa;
					if (dot(wDir, wDir) < 1e-10) {
						wDir = pa - historyPoint(pts, quads - 1);
					}
					vCoord = 1.0;
				} else {
					vec3 pCur = historyPoint(pts, point);
					vec3 pNxt = historyPoint(pts, point + 1);
					wPos = pCur;
					wDir = pNxt - pCur;
					if (point == quads) {
						vec3 pPrevDir = pCur - historyPoint(pts, point - 1);
						wDir = mix(pPrevDir, wDir, frameOffset);
						if (dot(wDir, wDir) < 1e-10) {
							wDir = pPrevDir;
						}
					} else if (dot(wDir, wDir) < 1e-10) {
						wDir = pCur - historyPoint(pts, point - 1);
					}
					vCoord = (float(point) - frameOffset) / float(quads);
				}

				vec4 viewPos = gl_ModelViewMatrix * vec4(wPos, 1.0);
				vec3 updir = (gl_ModelViewMatrix * vec4(wDir, 0.0)).xyz;
				vec3 sideVec = cross(updir, viewPos.xyz);
				float sideLen2 = dot(sideVec, sideVec);
				vec3 right = (sideLen2 > 1e-12) ? (sideVec * inversesqrt(sideLen2)) : vec3(0.0);

				viewPos.xyz += right * side * width;
				gl_Position = gl_ProjectionMatrix * viewPos;
				uv = vec2((side + 1.0) * 0.5, vCoord);
				color = vec4(data[start], data[start + 1], data[start + 2], data[start + 3]);
			}
		]],
		fragment = [[
			#version 430 compatibility
			uniform sampler2D ribbonTex;
			in vec2 uv;
			in vec4 color;
			void main() {
				gl_FragColor = texture2D(ribbonTex, uv) * color;
			}
		]],
		uniformInt = {ribbonTex = 0},
	})
	if not batchShader then return end
	firstLoc = gl.GetUniformLocation(batchShader, "first")
	batchFrameOffsetLoc = gl.GetUniformLocation(batchShader, "frameOffset")
	vao = gl.GetVAO()
	if not vao then DeleteBatch() end
end

-- The buffer begins with one float offset per visible ribbon pointing to its
-- packed header (color, quads, width) and chronological ring history (size+1 points).
-- Histories only change on sim ticks, so intermediate draw frames just update frameOffset.
local function PackBatch()
	local count = #ribbons
	local n = count
	for i = 1, count do
		local fx = ribbons[i]
		uploadedIDs[i] = fx.id
		data[i] = n
		local color = fx.color
		local alpha = color[4] or 1
		if fx.blendfactor < 1 then
			alpha = alpha * fx.blendfactor
		end
		data[n + 1], data[n + 2], data[n + 3], data[n + 4] = color[1], color[2], color[3], alpha
		data[n + 5], data[n + 6] = fx.quads0, fx.width
		n = n + 6
		local history, ringSize, j = fx.oldPos, fx.ringSize, fx.posIdx
		for _ = 1, ringSize do
			j = (j == ringSize) and 1 or (j + 1)
			local p = history[j]
			data[n + 1], data[n + 2], data[n + 3] = p[1], p[2], p[3]
			n = n + 3
		end
	end
	return n
end

local function UploadBatch()
	local count = #ribbons
	local refresh = (not buffer) or (uploadedFrame ~= thisGameFrame) or (uploadedCount ~= count)
	if not refresh then
		for i = 1, count do
			if uploadedIDs[i] ~= ribbons[i].id then
				refresh = true
				break
			end
		end
	end
	if not refresh then
		buffer:BindBufferRange(4)
		return true
	end

	local n = PackBatch()
	-- Recoil allocates SSBOs in vec4s. Pad only the end of the whole pass.
	while n % 4 ~= 0 do
		n = n + 1
		data[n] = 0
	end
	-- Offsets in the buffer must be exact single-precision integers.
	if n > 16777216 then return false end
	if n > capacity then
		if buffer then buffer:Delete() end
		buffer = gl.GetVBO(GL.SHADER_STORAGE_BUFFER, true)
		if not buffer then return false end
		capacity = mathMax(n, capacity * 2)
		buffer:Define(capacity / 4, 1)
	end
	if buffer:Upload(data, nil, 0, 1, n) ~= n * 4 then return false end
	uploadedFrame, uploadedCount = thisGameFrame, count
	buffer:BindBufferRange(4)
	return true
end

local function CreateDList(quads0)
	for i = 0, quads0 do
		gl.TexCoord(-1, 0, 0, i + 1)
		gl.Vertex(0, 0, 0)
		gl.TexCoord(1, 0, 1, i + 1)
		gl.Vertex(0, 0, 0)
		gl.TexCoord(1, 0, 1, i)
		gl.Vertex(0, 0, 0)
		gl.TexCoord(-1, 0, 0, i)
		gl.Vertex(0, 0, 0)
	end
end

local function DrawBatch()
	local ok, uploaded = pcall(UploadBatch)
	if not ok or not uploaded then
		DeleteBatch()
		for i = 1, #ribbons do
			Ribbon.Draw(ribbons[i])
		end
		return
	end

	glUseShader(batchShader)
	glUniform(batchFrameOffsetLoc, drawFrameOffset)
	-- Only combine adjacent ribbons so texture and blend order stay unchanged.
	local first = 1
	local count = #ribbons
	while first <= count do
		local fx = ribbons[first]
		local last = first
		while last < count and ribbons[last + 1].texture == fx.texture and ribbons[last + 1].size == fx.size do
			last = last + 1
		end
		glTexture(0, ":c:" .. fx.texture)
		glUniformInt(firstLoc, first - 1)
		vao:DrawArrays(GL.TRIANGLES, 6 * (fx.quads0 + 1), 0, last - first + 1)
		first = last + 1
	end
	buffer:UnbindBufferRange(4)
end

-----------------------------------------------------------------------------------------------------------------
-----------------------------------------------------------------------------------------------------------------

function Ribbon:BeginDraw()
	drawFrameOffset = mathMin(mathMax(spGetFrameTimeOffset(), 0), 1)
	batching = (batchShader ~= nil)
	legacyShaderActive = false
	glBlending(GL_SRC_ALPHA, GL_ONE)
end


function Ribbon:EndDraw()
	if #ribbons > 0 then
		DrawBatch()
		for i = 1, #ribbons do ribbons[i] = nil end
	end
	legacyShaderActive = false
	glUseShader(0)
	glBlending(GL_SRC_ALPHA, GL_ONE_MINUS_SRC_ALPHA)
	glTexture(0, false)
	lastTexture = nil
	glColor(1, 1, 1, 1)
end


function Ribbon:Draw()
	if batching and self.worldspace then
		ribbons[#ribbons + 1] = self
		return
	end

	if not legacyShaderActive then
		glUseShader(RibbonShader)
		glUniform(frameOffsetLoc, drawFrameOffset)
		legacyShaderActive = true
	end

	local quads0 = self.quads0
	if self.texture ~= lastTexture then
		glTexture(0, ":c:" .. self.texture)
		lastTexture = self.texture
	end
	glUniform(widthLoc, self.width)
	glUniformInt(quadsLoc, quads0)

	local history, ringSize, j = self.oldPos, self.ringSize, self.posIdx
	for i = 1, ringSize do
		j = (j == ringSize) and 1 or (j + 1)
		local p = history[j]
		glUniform(oldPosUniform[i], p[1], p[2], p[3])
	end

	--// define color and add speed blending (don't show ribbon for slow/landing units!)
	if (self.blendfactor < 1) then
		local clr = self.color
		glColor(clr[1], clr[2], clr[3], clr[4] * self.blendfactor)
	else
		glColor(self.color)
	end

	if not DLists[quads0] then
		DLists[quads0] = gl.CreateList(gl.BeginEnd, GL.QUADS, CreateDList, quads0)
	end
	glCallList(DLists[quads0])
end

-----------------------------------------------------------------------------------------------------------------
-----------------------------------------------------------------------------------------------------------------

function Ribbon.Initialize()
	RibbonShader = gl.CreateShader({
		vertex = [[
			uniform float width;
			uniform int   quads;
			uniform float frameOffset;
			uniform vec3  oldPos[256];

			varying vec2 texCoord;

			void main()
			{
				int point = int(gl_MultiTexCoord0.w);
				vec3 wPos, wDir;
				float vCoord;
				if (point == 0) {
					vec3 p0 = oldPos[0];
					vec3 p1 = oldPos[1];
					wPos = mix(p0, p1, frameOffset);
					wDir = p1 - p0;
					vCoord = 0.0;
				} else if (point == quads + 1) {
					vec3 pa = oldPos[quads];
					vec3 pb = oldPos[quads + 1];
					wPos = mix(pa, pb, frameOffset);
					wDir = pb - pa;
					if (dot(wDir, wDir) < 1e-10) {
						wDir = pa - oldPos[quads - 1];
					}
					vCoord = 1.0;
				} else {
					vec3 pCur = oldPos[point];
					vec3 pNxt = oldPos[point + 1];
					wPos = pCur;
					wDir = pNxt - pCur;
					if (point == quads) {
						vec3 pPrevDir = pCur - oldPos[point - 1];
						wDir = mix(pPrevDir, wDir, frameOffset);
						if (dot(wDir, wDir) < 1e-10) {
							wDir = pPrevDir;
						}
					} else if (dot(wDir, wDir) < 1e-10) {
						wDir = pCur - oldPos[point - 1];
					}
					vCoord = (float(point) - frameOffset) / float(quads);
				}

				vec4 viewPos = gl_ModelViewMatrix * vec4(wPos, 1.0);
				vec3 updir = (gl_ModelViewMatrix * vec4(wDir, 0.0)).xyz;
				vec3 sideVec = cross(updir, viewPos.xyz);
				float sideLen2 = dot(sideVec, sideVec);
				vec3 right = (sideLen2 > 1e-12) ? (sideVec * inversesqrt(sideLen2)) : vec3(0.0);

				viewPos.xyz += right * gl_MultiTexCoord0.x * width;
				gl_Position = gl_ProjectionMatrix * viewPos;

				texCoord      = vec2(gl_MultiTexCoord0.p, vCoord);
				gl_FrontColor = gl_Color;
			}
		]],
		fragment = [[
			uniform sampler2D ribbonTex;

			varying vec2 texCoord;

			void main()
			{
				gl_FragColor = texture2D(ribbonTex, texCoord) * gl_Color;
			}
		]],
		uniformInt = {
			ribbonTex = 0,
		},
	})

	if (RibbonShader == nil) then
		print(PRIO_MAJOR, "LUPS->Ribbon: critical shader error: " .. gl.GetShaderLog())
		return false
	end

	if not pcall(CreateBatch) then DeleteBatch() end

	widthLoc       = gl.GetUniformLocation(RibbonShader, "width")
	quadsLoc       = gl.GetUniformLocation(RibbonShader, "quads")
	frameOffsetLoc = gl.GetUniformLocation(RibbonShader, "frameOffset")

	for i = 1, 256 do
		oldPosUniform[i] = gl.GetUniformLocation(RibbonShader, "oldPos[" .. (i - 1) .. "]")
	end
end


function Ribbon.Finalize()
	DeleteBatch()
	if (gl.DeleteShader) then
		gl.DeleteShader(RibbonShader)
	end

	while (next(DLists)) do
		local i, v = next(DLists)
		DLists[i] = nil
		gl.DeleteList(v)
	end
end

-----------------------------------------------------------------------------------------------------------------
-----------------------------------------------------------------------------------------------------------------

function Ribbon:Update(n)
	self.isvalid = (self.unit and spGetUnitIsDead(self.unit) == false) or (self.projectile and spGetProjectileDefID(self.projectile))
	local ringSize = self.ringSize
	if (self.isvalid) then
		local x, y, z
		if self.unit then
			x, y, z = spGetUnitPiecePosDir(self.unit, self.piecenum)
		elseif self.projectile then
			x, y, z = spGetProjectilePosition(self.projectile)
		end
		if x and y and z then
			local steps = (n and n > 1) and n or 1
			if steps >= ringSize then
				-- Large jump (e.g. replay /skip): reset ring to avoid a map-spanning streak or detached tail.
				for i = 1, ringSize do
					local slot = self.oldPos[i]
					slot[1], slot[2], slot[3] = x, y, z
				end
				self.posIdx = 1
			elseif steps > 1 then
				-- Missed sim frames (low FPS / hitch): subdivide evenly so oldPos[posIdx-1] stays
				-- ~1 sim frame behind N and trail length remains consistent in game time.
				local prev = self.oldPos[self.posIdx]
				local px, py, pz = prev[1], prev[2], prev[3]
				local dx, dy, dz = (x - px) / steps, (y - py) / steps, (z - pz) / steps
				for s = 1, steps - 1 do
					self.posIdx = (self.posIdx % ringSize) + 1
					local slot = self.oldPos[self.posIdx]
					slot[1], slot[2], slot[3] = px + dx * s, py + dy * s, pz + dz * s
				end
				self.posIdx = (self.posIdx % ringSize) + 1
				local slot = self.oldPos[self.posIdx]
				slot[1], slot[2], slot[3] = x, y, z
			else
				self.posIdx = (self.posIdx % ringSize) + 1
				local slot = self.oldPos[self.posIdx]
				slot[1], slot[2], slot[3] = x, y, z
			end

			local vx, vy, vz
			if self.unit then
				vx, vy, vz = spGetUnitVelocity(self.unit)
			elseif self.projectile then
				vx, vy, vz = spGetProjectileVelocity(self.projectile)
			end
			if vx and vy and vz then
				self.blendfactor = (vx*vx + vy*vy + vz*vz) / 30
			end
		end
	else
		local steps = (n and n > 1) and mathMin(n, ringSize) or 1
		local last = self.oldPos[self.posIdx]
		local lx, ly, lz = last[1], last[2], last[3]
		for _ = 1, steps do
			self.posIdx = (self.posIdx % ringSize) + 1
			local slot = self.oldPos[self.posIdx]
			slot[1], slot[2], slot[3] = lx, ly, lz
		end

		self.blendfactor = self.blendfactor - (n or 1) * self.decayRate
	end
end


function Ribbon:Visible()
	self.isvalid = (self.unit and spGetUnitIsDead(self.unit) == false) or (self.projectile and spGetProjectileDefID(self.projectile))

	if self.noIconDraw then
		if not Spring.IsUnitVisible(self.unit, radius, self.noIconDraw) then
			return false
		end
	end
	local pos = self.oldPos[self.posIdx]
	return (self.blendfactor > 0) and (spIsSphereInView(pos[1], pos[2], pos[3], self.radius))
end


function Ribbon:Valid()
	return self.isvalid or (self.blendfactor > 0)
end

-----------------------------------------------------------------------------------------------------------------
-----------------------------------------------------------------------------------------------------------------

-- used if repeatEffect=true;
function Ribbon:ReInitialize()
	self.dieGameFrame = self.dieGameFrame + self.life
end


function Ribbon:CreateParticle()
	if (self.size > 255) then self.size = 255
	elseif (self.size < 2) then self.size = 2 end

	self.posIdx = 1
	self.quads0 = self.size - 1
	self.ringSize = self.size + 1
	self.blendfactor = 1

	local x, y, z
	if self.unit then
		x, y, z = spGetUnitPiecePosDir(self.unit, self.piecenum)
	elseif self.projectile then
		x, y, z = spGetProjectilePosition(self.projectile)
	end
	x, y, z = x or 0, y or 0, z or 0

	self.oldPos = {}
	for i = 1, self.ringSize do
		self.oldPos[i] = {x, y, z}
	end

	local udid = self.unit and spGetUnitDefID(self.unit)
	local weapon = self.weapon
	local speed = self.speed or (UnitDefs[udid] and UnitDefs[udid].speed) or (weapon and WeaponDefs[weapon] and WeaponDefs[weapon].projectilespeed*30) or 100
	self.radius = (speed / 30.0) * self.size

	self.startGameFrame = thisGameFrame
	self.dieGameFrame   = self.startGameFrame + self.life
end

-----------------------------------------------------------------------------------------------------------------
-----------------------------------------------------------------------------------------------------------------

local MergeTable   = MergeTable
local setmetatable = setmetatable

function Ribbon.Create(Options)
	local newObject = MergeTable(Options, Ribbon.Default)
	setmetatable(newObject, Ribbon) -- make handle lookup
	newObject:CreateParticle()
	return newObject
end

function Ribbon:Destroy()
end

-----------------------------------------------------------------------------------------------------------------
-----------------------------------------------------------------------------------------------------------------

return Ribbon
