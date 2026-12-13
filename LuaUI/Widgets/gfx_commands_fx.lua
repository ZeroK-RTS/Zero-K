function widget:GetInfo()
   return {
      name      = "Commands FX",
      desc      = "Adds glow-pulses wherever commands are queued. Including mapmarks.",
      author    = "Floris",
      date      = "14.04.2014",
      license   = "GNU GPL, v2 or later",
      layer     = 2,
      enabled   = true,
   }
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

-- NOTE:  STILL IN DEVELOPMENT!
-- dont change without asking/permission please

VFS.Include("LuaRules/Configs/customcmds.h.lua")

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local commandHistoryCoords		= {}	-- this table is used to count cmd's with same coordinates
local commandCoordsRendered		= {}	-- this table is used to skip cmd's that have the same coordinates
local mapDrawNicknameTime		= {}	-- this table is used to filter out previous map drawing nicknames if user has drawn something new
local mapEraseNicknameTime		= {}	--
local ownPlayerID				= Spring.GetMyPlayerID()

local commandCount = 0
local commandList = {}

local spGetPlayerInfo			= Spring.GetPlayerInfo
local spTraceScreenRay			= Spring.TraceScreenRay
local spGetTeamColor			= Spring.GetTeamColor

local math_max = math.max
local os_clock = os.clock

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

options_path = 'Settings/Interface/Command Visibility'--/Formations'
options_order = { 'lblformations', 'indicate_cf_v2', 'onClick'}
options = {
	lblformations = { name = 'Formations', type = 'label'},
	indicate_cf_v2 = {
		name = "Indicate for custom formations",
		desc = "Draw the command indication for commands given with custom formations.",
		type = 'bool',
		noHotkey = true,
		value = true
	},
	onClick = {
		name = "Indicate for clicks",
		desc = "Draw the command indication for every click.",
		type = 'bool',
		noHotkey = true,
		value = false
	}
}
--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local OPTIONS = {
	showMapmarkFx 				= true,
	showMapmarkSpecNames		= true,
	showMapmarkSpecIcons		= false,	-- showMapmarkFx must be true for this to work
	nicknameOpacityMultiplier	= 6,		-- multiplier applied to the given color opacity of the type: 'map_draw'
	scaleWithCamera				= true,
	
	size 						= 28,
	opacity 					= 1,
	duration					= 0.7,		-- each type has its own duration, but this settings applies to all
	
	baseParts					= 14,		-- (note that if camera is distant the number of parts will be reduced, up to 6 as minimum)
	ringParts					= 24,		-- (note that if camera is distant the number of parts will be reduced, up to 6 as minimum)
	ringWidth					= 2,
	ringStartSize				= 4,
	ringScale					= 0.75,
	reduceOverlapEffect			= 0.08,		-- when spotters have the same coordinates: reduce the opacity: 1 is no reducing while 0 is no adding
	
	types = {
		leftclick = {
			size			= 0.58,
			duration		= 1,
			baseColor 		= {1.00 ,0.50 ,0.00 ,0.28},
			ringColor		= {1.00 ,0.50 ,0.00 ,0.12}
		},
		rightclick = {
			size			= 0.58,
			duration		= 1,
			baseColor		= {1.00 ,0.75 ,0.00 ,0.25},
			ringColor		= {1.00 ,0.75 ,0.00 ,0.11}
		},
		map_mark = {
			size			= 2,
			duration		= 4.5,
			baseColor		= {1.00 ,1.00 ,1.00 ,0.40},
			ringColor		= {1.00 ,1.00 ,1.00 ,0.75}
		},
		map_draw = {
			size			= 0.63,
			duration		= 1.4,
			baseColor		= {1.00 ,1.00 ,1.00 ,0.15},
			ringColor		= {1.00 ,1.00 ,1.00 ,0.00}
		},
		map_erase = {
			size			= 2,
			duration		= 0.7,
			baseColor		= {1.00 ,1.00 ,1.00 ,0.13},
			ringColor		= {1.00 ,1.00 ,1.00 ,0.00}
		},
		[CMD.MOVE] = {
			size			= 1,
			duration		= 1,
			baseColor		= {0.00 ,1.00 ,0.00 ,0.25},
			ringColor		= {0.00 ,1.00 ,0.00 ,0.25}
		},
		[CMD_RAW_MOVE] = {
			size			= 1,
			duration		= 1,
			baseColor		= {0.00 ,1.00 ,0.00 ,0.25},
			ringColor		= {0.00 ,1.00 ,0.00 ,0.25}
		},
		[CMD.FIGHT] = {
			size			= 1.2,
			duration		= 1,
			baseColor		= {0.20 ,0.60 ,1.00 ,0.30},
			ringColor		= {0.20 ,0.60 ,1.00 ,0.40}
		},
		[CMD.DGUN] = {
			size			= 1.4,
			duration		= 1,
			baseColor		= {1.00 ,0.00 ,0.00 ,0.30},
			ringColor		= {1.00 ,0.00 ,0.00 ,0.40}
		},
		[CMD.ATTACK] = {
			size			= 1.4,
			duration		= 1,
			baseColor		= {1.00 ,0.00 ,0.00 ,0.30},
			ringColor		= {1.00 ,0.00 ,0.00 ,0.40}
		},
		[CMD.PATROL] = {
			size			= 1.4,
			duration		= 1,
			baseColor		= {0.40 ,0.40 ,1.00 ,0.30},
			ringColor		= {0.40 ,0.40 ,1.00 ,0.40}
		},
		[CMD_JUMP] = {
			size			= 1.2,
			duration		= 1,
			baseColor		= {0.00 ,1.00 ,1.00 ,0.25},
			ringColor		= {0.00 ,1.00 ,1.00 ,0.25}
		},
		[CMD_PLACE_BEACON] = {
			size			= 1.2,
			duration		= 1,
			baseColor		= {0.10 ,0.80 ,0.80 ,0.25},
			ringColor		= {0.10 ,0.80 ,0.80 ,0.25}
		},
		[CMD_WAIT_AT_BEACON] = {
			size			= 1.2,
			duration		= 1,
			baseColor		= {0.10 ,0.10 ,0.90 ,0.25},
			ringColor		= {0.10 ,0.10 ,0.90 ,0.25}
		},
		[CMD_UNIT_SET_TARGET] = {
			size			= 1.2,
			duration		= 1,
			baseColor		= {0.80 ,0.80 ,0.10 ,0.25},
			ringColor		= {0.80 ,0.80 ,0.10 ,0.25}
		},
		[CMD_UNIT_SET_TARGET_CIRCLE] = {
			size			= 1.2,
			duration		= 1,
			baseColor		= {0.80 ,0.80 ,0.10 ,0.25},
			ringColor		= {0.80 ,0.80 ,0.10 ,0.25}
		},
	}
}

--------------------------------------------------------------------------------
-- GL4 Instanced Renderer (falls back to legacy GL2 if GL4 is unavailable)
--------------------------------------------------------------------------------

local GL_TRIANGLES           = GL.TRIANGLES
local GL_SRC_ALPHA           = GL.SRC_ALPHA
local GL_ONE_MINUS_SRC_ALPHA = GL.ONE_MINUS_SRC_ALPHA

local useGL4 = false
local pulseShader = nil
local quadTemplateVBO = nil
local quadIndexVBO = nil
local pulseInstVBO = nil
local pulseVAO = nil
local pulseCapacity = 0

local PULSE_FLOATS = 16 -- posQuad(4) + baseColor(4) + ringColor(4) + radii(4)
local pulseBuf = {}

local pulseVsSrc = [[
#version 420
#extension GL_ARB_uniform_buffer_object : require
#extension GL_ARB_shading_language_420pack : require

layout (location = 0) in vec2 corner;     // -1..1 ground quad
layout (location = 1) in vec4 posQuad;    // xyz world pos, w quad half-extent
layout (location = 2) in vec4 baseColor;  // rgba center glow
layout (location = 3) in vec4 ringColor;  // rgba expanding ring
layout (location = 4) in vec4 radii;      // x: glowSize, y: ringRadius, z: ringWidthPx, w: unused

//__ENGINEUNIFORMBUFFERDEFS__

out DataVS {
	vec2 vLocalXZ;
	vec4 vBaseColor;
	vec4 vRingColor;
	vec4 vRadii;
};

void main()
{
	vec2 localXZ = corner * posQuad.w;
	vec3 worldPos = vec3(posQuad.x + localXZ.x, posQuad.y, posQuad.z + localXZ.y);
	gl_Position = cameraViewProj * vec4(worldPos, 1.0);
	vLocalXZ = localXZ;
	vBaseColor = baseColor;
	vRingColor = ringColor;
	vRadii = radii;
}
]]

local pulseFsSrc = [[
#version 420
#extension GL_ARB_shading_language_420pack : require

in DataVS {
	vec2 vLocalXZ;
	vec4 vBaseColor;
	vec4 vRingColor;
	vec4 vRadii;
};

out vec4 fragColor;

void main()
{
	float dist = length(vLocalXZ);

	float glowA = 0.0;
	if (vBaseColor.a > 0.0 && vRadii.x > 0.0) {
		glowA = clamp(vBaseColor.a, 0.0, 1.0) * clamp(1.0 - dist / vRadii.x, 0.0, 1.0);
	}

	float ringA = 0.0;
	if (vRingColor.a > 0.0 && vRadii.y > 0.0) {
		float fw = max(length(vec2(dFdx(dist), dFdy(dist))), 0.001);
		float halfW = fw * (vRadii.z * 0.5);
		float ringDist = abs(dist - vRadii.y);
		float ringMask = 1.0 - smoothstep(max(halfW - fw * 0.5, 0.0), halfW + fw * 0.5, ringDist);
		ringA = clamp(vRingColor.a, 0.0, 1.0) * ringMask;
	}

	// Exact Porter-Duff "ring over glow" matching two SRC_ALPHA/ONE_MINUS_SRC_ALPHA draws
	float outA = ringA + glowA * (1.0 - ringA);
	if (outA <= 0.001) {
		discard;
	}
	vec3 outRGB = (vRingColor.rgb * ringA + vBaseColor.rgb * glowA * (1.0 - ringA)) / outA;
	fragColor = vec4(outRGB, outA);
}
]]

local function ShutdownGL4()
	if pulseVAO then pulseVAO:Delete(); pulseVAO = nil end
	if pulseInstVBO then pulseInstVBO:Delete(); pulseInstVBO = nil end
	if quadIndexVBO then quadIndexVBO:Delete(); quadIndexVBO = nil end
	if quadTemplateVBO then quadTemplateVBO:Delete(); quadTemplateVBO = nil end
	if pulseShader then pulseShader:Finalize(); pulseShader = nil end
	pulseCapacity = 0
	useGL4 = false
end

local function EnsurePulseVBO(needed)
	if needed <= pulseCapacity and pulseInstVBO and pulseVAO then
		return true
	end
	local newCap = math_max(64, pulseCapacity * 2)
	while newCap < needed do
		newCap = newCap * 2
	end
	if pulseVAO then pulseVAO:Delete(); pulseVAO = nil end
	if pulseInstVBO then pulseInstVBO:Delete(); pulseInstVBO = nil end

	pulseInstVBO = gl.GetVBO(GL.ARRAY_BUFFER, true)
	if not pulseInstVBO then
		return false
	end
	pulseInstVBO:Define(newCap, {
		{ id = 1, name = "posQuad",   size = 4 },
		{ id = 2, name = "baseColor", size = 4 },
		{ id = 3, name = "ringColor", size = 4 },
		{ id = 4, name = "radii",     size = 4 },
	})
	pulseVAO = gl.GetVAO()
	if not pulseVAO then
		return false
	end
	pulseVAO:AttachVertexBuffer(quadTemplateVBO)
	pulseVAO:AttachInstanceBuffer(pulseInstVBO)
	pulseVAO:AttachIndexBuffer(quadIndexVBO)
	pulseCapacity = newCap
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
	pulseShader = LuaShader({
		vertex = pulseVsSrc:gsub("//__ENGINEUNIFORMBUFFERDEFS__", eubDefs),
		fragment = pulseFsSrc,
	}, "CommandsFXShader GL4")

	if not pulseShader or not pulseShader:Initialize() then
		ShutdownGL4()
		return false
	end

	quadTemplateVBO = gl.GetVBO(GL.ARRAY_BUFFER, false)
	quadIndexVBO = gl.GetVBO(GL.ELEMENT_ARRAY_BUFFER, false)
	if not quadTemplateVBO or not quadIndexVBO then
		ShutdownGL4()
		return false
	end
	quadTemplateVBO:Define(4, { { id = 0, name = "corner", size = 2 } })
	quadTemplateVBO:Upload({
		-1.0, -1.0,
		-1.0,  1.0,
		 1.0,  1.0,
		 1.0, -1.0,
	})
	quadIndexVBO:Define(6)
	quadIndexVBO:Upload({ 0, 1, 2, 0, 2, 3 })

	if not EnsurePulseVBO(256) then
		ShutdownGL4()
		return false
	end

	useGL4 = true
	return true
end

--------------------------------------------------------------------------------
-- Legacy GL2 Helpers
--------------------------------------------------------------------------------

local function DrawBaseGlow(parts, size, r,g,b,a)
	gl.Color(r,g,b,a)
	gl.Vertex(0, 0, 0)
	gl.Color(r,g,b,0)
	local radstep = (2.0 * math.pi) / parts
	for i = 0, parts do
		local a1 = (i * radstep)
		gl.Vertex(math.sin(a1)*size, 0, math.cos(a1)*size)
	end
end

local function CircleVerticies(circleDivs)
	for i = 1, circleDivs do
		local theta = 2 * math.pi * i / circleDivs
		gl.Vertex(math.cos(theta), 0, math.sin(theta))
	end
end

local function DrawGroundquad(wx,gy,wz,size)
	gl.TexCoord(0,0)
	gl.Vertex(wx-size,gy+size,wz-size)
	gl.TexCoord(0,1)
	gl.Vertex(wx-size,gy+size,wz+size)
	gl.TexCoord(1,1)
	gl.Vertex(wx+size,gy+size,wz+size)
	gl.TexCoord(1,0)
	gl.Vertex(wx+size,gy+size,wz-size)
end

local function AddCommandSpotter(cmdType, x, y, z, osClock, unitID, playerID)
	if not playerID then
		playerID = false
	end
	local coordKey = cmdType .. "_" .. x .. "_" .. y .. "_" .. z

	commandCount = commandCount + 1
	commandList[commandCount] = {
		cmdType		= cmdType,
		x			= x,
		y			= y,
		z			= z,
		osClock		= osClock,
		playerID	= playerID,
		coordKey	= coordKey,
	}

	if commandHistoryCoords[coordKey] then
		commandHistoryCoords[coordKey] = commandHistoryCoords[coordKey] + 1
	else
		commandHistoryCoords[coordKey] = 1
	end
end

------------------------------------------------------------------------------------
--	Engine Triggers
------------------------------------------------------------------------------------

local circleDrawList

function widget:Initialize()
	if not InitGL4() then
		circleDrawList = gl.CreateList(gl.BeginEnd, GL.LINE_LOOP, CircleVerticies, 18)
	end
end

function widget:Shutdown()
	ShutdownGL4()
	if circleDrawList then
		gl.DeleteList(circleDrawList)
		circleDrawList = nil
	end
end

function widget:MapDrawCmd(playerID, cmdType, x, y, z, a, b, c)
	local osClock = os_clock()
	if OPTIONS.showMapmarkFx then
		if cmdType == 'point' then
			AddCommandSpotter('map_mark', x, y, z, osClock, false, playerID)
		elseif cmdType == 'line' then
			mapDrawNicknameTime[playerID] = osClock
			AddCommandSpotter('map_draw', x, y, z, osClock, false, playerID)
		elseif cmdType == 'erase' then
			mapEraseNicknameTime[playerID] = osClock
			AddCommandSpotter('map_erase', x, y, z, osClock, false, playerID)
		end
	end
end

function widget:MousePress(x, y, button)
	if options.onClick.value then
		local traceType, tracedScreenRay = spTraceScreenRay(x, y, true)
		if button == 1 and tracedScreenRay  and tracedScreenRay[3] then
			AddCommandSpotter('leftclick', tracedScreenRay[1], tracedScreenRay[2], tracedScreenRay[3], os_clock())
		end
		if button == 3 and tracedScreenRay  and tracedScreenRay[3] then
			AddCommandSpotter('rightclick', tracedScreenRay[1], tracedScreenRay[2], tracedScreenRay[3], os_clock())
		end
	end
end

function widget:CommandNotify(cmdID, cmdParams, options)
	if type(cmdParams) == 'table' and #cmdParams >= 3 and OPTIONS.types[cmdID] then
		AddCommandSpotter(cmdID, cmdParams[1], cmdParams[2], cmdParams[3], os_clock())
	end
end

function widget:UnitCommandNotify(unitID, cmdID, cmdParams, cmdOptions)
	if options.indicate_cf_v2.value then
		if type(cmdParams) == 'table' and #cmdParams >= 3 and OPTIONS.types[cmdID] then
			AddCommandSpotter(cmdID, cmdParams[1], cmdParams[2], cmdParams[3], os_clock(), unitID)
		end
	end
end

local function DrawSpecLabel(x, y, z, cmdType, r, g, b, a, nickname)
	gl.PushMatrix()
	gl.Translate(x, y, z)
	gl.Color(r, g, b, a * OPTIONS.nicknameOpacityMultiplier)
	if OPTIONS.showMapmarkSpecIcons then
		if cmdType == 'map_draw' then
			gl.Texture('LuaUI/Images/commandsfx/pencil.png')
		else
			gl.Texture('LuaUI/Images/commandsfx/eraser.png')
		end
		local iconSize = 11
		gl.BeginEnd(GL.QUADS, DrawGroundquad, iconSize, -iconSize, -iconSize, iconSize)
		gl.Texture(false)
	end
	gl.Billboard()
	gl.Text(nickname, 0, -28, 20, "cn")
	gl.PopMatrix()
end

function widget:DrawWorldPreUnit()
	if commandCount == 0 or Spring.IsGUIHidden() then
		return
	end

	local osClock = os_clock()
	for k in pairs(commandCoordsRendered) do
		commandCoordsRendered[k] = nil
	end

	local pulseCount = 0
	local specLabels = nil
	local ringWidth = OPTIONS.ringWidth
	local ringStartSize = OPTIONS.ringStartSize
	local ringScale = OPTIONS.ringScale
	local baseSizeOpt = OPTIONS.size
	local opacityOpt = OPTIONS.opacity
	local durationOpt = OPTIONS.duration
	local reduceOverlap = OPTIONS.reduceOverlapEffect
	local showSpecNames = OPTIONS.showMapmarkSpecNames
	local useGL4Pass = useGL4

	if not useGL4Pass then
		gl.Blending(GL_SRC_ALPHA, GL_ONE_MINUS_SRC_ALPHA)
		gl.DepthTest(false)
	end

	local index = 1
	while index <= commandCount do
		local cmdValue = commandList[index]
		local clickOsClock = cmdValue.osClock
		local cmdType      = cmdValue.cmdType
		local playerID     = cmdValue.playerID
		local coordKey     = cmdValue.coordKey
		local typeCfg      = OPTIONS.types[cmdType]
		local duration     = typeCfg.duration * durationOpt
		local age          = osClock - clickOsClock

		-- remove when duration has passed
		if age > duration then
			local prevCnt = commandHistoryCoords[coordKey]
			if not prevCnt or prevCnt <= 1 then
				commandHistoryCoords[coordKey] = nil
			else
				commandHistoryCoords[coordKey] = prevCnt - 1
			end
			commandList[index] = commandList[commandCount]
			commandList[commandCount] = nil
			commandCount = commandCount - 1

		-- remove nicknames when user has drawn something new
		elseif showSpecNames and cmdType == 'map_draw' and mapDrawNicknameTime[playerID] ~= nil and clickOsClock < mapDrawNicknameTime[playerID] then
			local prevCnt = commandHistoryCoords[coordKey]
			if not prevCnt or prevCnt <= 1 then
				commandHistoryCoords[coordKey] = nil
			else
				commandHistoryCoords[coordKey] = prevCnt - 1
			end
			commandList[index] = commandList[commandCount]
			commandList[commandCount] = nil
			commandCount = commandCount - 1

		elseif typeCfg.baseColor[4] > 0 or typeCfg.ringColor[4] > 0 then
			index = index + 1

			if commandCoordsRendered[coordKey] == nil then
				commandCoordsRendered[coordKey] = true
				local coordCnt = commandHistoryCoords[coordKey] or 1
				local alphaMultiplier = 1 + (reduceOverlap * (coordCnt - 1))

				local progress = age / duration
				local size = baseSizeOpt * typeCfg.size
				local a = (1 - progress) * opacityOpt * alphaMultiplier

				local baseColor = typeCfg.baseColor
				local ringColor = typeCfg.ringColor
				local rBase, gBase, bBase = baseColor[1], baseColor[2], baseColor[3]
				local rRing, gRing, bRing = ringColor[1], ringColor[2], ringColor[3]

				-- use player colors
				if cmdType == 'map_mark' or cmdType == 'map_draw' or cmdType == 'map_erase' then
					local _, _, spec, teamID = spGetPlayerInfo(playerID, false)
					local pr, pg, pb = 1, 1, 1
					if not spec and teamID then
						pr, pg, pb = spGetTeamColor(teamID)
					end
					rBase, gBase, bBase = 1, 1, 1
					rRing, gRing, bRing = pr, pg, pb
				end

				local aRing = a * ringColor[4]
				local aBase = a * baseColor[4]
				local ringSize = ringStartSize + (size * ringScale) * progress

				if useGL4Pass then
					local base = pulseCount * PULSE_FLOATS
					local quadRadius = math_max(size, ringSize) * 1.15 + 12.0
					pulseBuf[base + 1]  = cmdValue.x
					pulseBuf[base + 2]  = cmdValue.y
					pulseBuf[base + 3]  = cmdValue.z
					pulseBuf[base + 4]  = quadRadius
					pulseBuf[base + 5]  = rBase
					pulseBuf[base + 6]  = gBase
					pulseBuf[base + 7]  = bBase
					pulseBuf[base + 8]  = aBase
					pulseBuf[base + 9]  = rRing
					pulseBuf[base + 10] = gRing
					pulseBuf[base + 11] = bRing
					pulseBuf[base + 12] = aRing
					pulseBuf[base + 13] = size
					pulseBuf[base + 14] = ringSize
					pulseBuf[base + 15] = ringWidth
					pulseBuf[base + 16] = 0.0
					pulseCount = pulseCount + 1

					if playerID and playerID ~= ownPlayerID and showSpecNames and (cmdType == 'map_draw' or (cmdType == 'map_erase' and clickOsClock >= (mapEraseNicknameTime[playerID] or 0))) then
						local nickname, _, spec = spGetPlayerInfo(playerID, false)
						if spec and nickname then
							if not specLabels then specLabels = {} end
							specLabels[#specLabels + 1] = { cmdValue.x, cmdValue.y, cmdValue.z, cmdType, rBase, gBase, bBase, aBase, nickname }
						end
					end
				else
					gl.PushMatrix()
					gl.Translate(cmdValue.x, cmdValue.y, cmdValue.z)
					if baseColor[4] > 0 then
						gl.BeginEnd(GL.TRIANGLE_FAN, DrawBaseGlow, 8, size, rBase, gBase, bBase, aBase)
					end
					if aRing > 0 and circleDrawList then
						gl.Color(rRing, gRing, bRing, aRing)
						gl.Scale(ringSize, ringSize, ringSize)
						gl.LineWidth(ringWidth)
						gl.CallList(circleDrawList)
					end
					if playerID and playerID ~= ownPlayerID and showSpecNames and (cmdType == 'map_draw' or (cmdType == 'map_erase' and clickOsClock >= (mapEraseNicknameTime[playerID] or 0))) then
						local nickname, _, spec = spGetPlayerInfo(playerID, false)
						if spec and nickname then
							gl.Color(rBase, gBase, bBase, aBase * OPTIONS.nicknameOpacityMultiplier)
							if OPTIONS.showMapmarkSpecIcons then
								if cmdType == 'map_draw' then
									gl.Texture('LuaUI/Images/commandsfx/pencil.png')
								else
									gl.Texture('LuaUI/Images/commandsfx/eraser.png')
								end
								local iconSize = 11
								gl.BeginEnd(GL.QUADS, DrawGroundquad, iconSize, -iconSize, -iconSize, iconSize)
								gl.Texture(false)
							end
							gl.Billboard()
							gl.Text(nickname, 0, -28, 20, "cn")
						end
					end
					gl.PopMatrix()
				end
			end
		else
			index = index + 1
		end
	end

	if useGL4Pass then
		if pulseCount > 0 and EnsurePulseVBO(pulseCount) then
			pulseInstVBO:Upload(pulseBuf, nil, 0, 1, pulseCount * PULSE_FLOATS)
			gl.Blending(GL_SRC_ALPHA, GL_ONE_MINUS_SRC_ALPHA)
			gl.DepthTest(false)
			gl.Culling(false)
			pulseShader:Activate()
			pulseVAO:DrawElements(GL_TRIANGLES, 6, 0, pulseCount)
			pulseShader:Deactivate()
		end
		if specLabels then
			gl.Blending(GL_SRC_ALPHA, GL_ONE_MINUS_SRC_ALPHA)
			gl.DepthTest(false)
			for i = 1, #specLabels do
				local l = specLabels[i]
				DrawSpecLabel(l[1], l[2], l[3], l[4], l[5], l[6], l[7], l[8], l[9])
			end
			gl.Color(1, 1, 1, 1)
		end
	else
		gl.LineWidth(1)
		gl.Scale(1, 1, 1)
		gl.Color(1, 1, 1, 1)
	end
end
