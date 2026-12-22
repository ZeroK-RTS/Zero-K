function widget:GetInfo()
	return {
		name = "Selected Units GL4 2",
		desc = "Draw selection markers under units",
		author = "Fiendicus Prime, Beherith, Floris",
		date = "2023-12-19",
		license = "GNU GPL, v2 or later",
		-- Somewhere between layer -40 and -30 GetUnitUnderCursor starts
		-- returning nil before GetUnitsInSelectionBox includes that unit.
		layer = -9, -- below outline shader and unit_healthbars 
		enabled = true,
	}
end

VFS.Include("LuaUI/Utilities/debug.lua")

local HOVER_SEL, LOCAL_SEL, OTHER_SEL = 1, 2, 3

-- Configurable Parts:
local lineWidth, drawDepthCheck, platterOpacity, outlineOpacity, selectionHeight
local compiledPlatterOpacity, compiledOutlineOpacity, compiledSelectionHeight
local shaderDirty = false
local DPatUnit

---- GL4 Backend Stuff----
-- FIXME: Make VBOs into a table?
local selectionShader, hoverSelectionVBO, localSelectionVBO, otherSelectionVBO
local luaShaderDir                                          = "LuaUI/Widgets/Include/"

-- Localize for speedups:
local spIsUnitAllied                                        = Spring.IsUnitAllied
local spGetGameFrame                                        = Spring.GetGameFrame
local spGetGameState                                        = Spring.GetGameState
local spGetSelectedUnits                                    = Spring.GetSelectedUnits
local spGetSpectatingState                                  = Spring.GetSpectatingState
local spGetUnitDefID                                        = Spring.GetUnitDefID
local spGetUnitIsDead                                       = Spring.GetUnitIsDead
local spGetUnitTeam                                         = Spring.GetUnitTeam
local spLoadCmdColorsConfig                                 = Spring.LoadCmdColorsConfig
local spValidUnitID                                         = Spring.ValidUnitID

local SafeWGCall                                            = function(fnName, param1)
	if fnName then return fnName(param1) else return nil end
end
local GetUnitUnderCursor                                    = function(onlySelectable)
	return SafeWGCall(WG.PreSelection_GetUnitUnderCursor, onlySelectable)
end
local GetUnitsInSelectionBox                                = function()
	return SafeWGCall(WG.PreSelection_GetUnitsInSelectionBox)
end
local IsSelectionBoxActive                                  = function()
	return SafeWGCall(WG.PreSelection_IsSelectionBoxActive)
end

local glStencilFunc                                         = gl.StencilFunc
local glStencilOp                                           = gl.StencilOp
local glStencilTest                                         = gl.StencilTest
local glStencilMask                                         = gl.StencilMask
local glColorMask                                           = gl.ColorMask
local glDepthTest                                           = gl.DepthTest
local glClear                                               = gl.Clear
local GL_ALWAYS                                             = GL.ALWAYS
local GL_NOTEQUAL                                           = GL.NOTEQUAL
local GL_KEEP                                               = 0x1E00 --GL.KEEP
local GL_STENCIL_BUFFER_BIT                                 = GL.STENCIL_BUFFER_BIT
local GL_REPLACE                                            = GL.REPLACE
local GL_TRIANGLES                                          = GL.TRIANGLES

local selUnits                                              = {}
local checkSelectionType = {}
local lastHoverUnitID, lastAllySelStaleCheck
local otherOpacityMult = 0.4
local oldUiHidden = Spring.IsGUIHidden()

local RemoveSelected

local function MarkShaderDirty()
	if selectionShader then
		shaderDirty = true
	end
end

local function RefreshOtherSelections()
	if otherSelectionVBO then
		for unitID, selType in pairs(selUnits) do
			if selType == OTHER_SEL then
				RemoveSelected(unitID)
			end
		end
	end
	checkSelectionType[OTHER_SEL] = true
end

options_path = 'Settings/Interface/Selection/Default Selections'
options_order = {
	'linewidth', 'platteropacity', 'outlineopacity', 
	'selectionColor', 'ally_strength', 'spec_strength',
	'selectionheight', 'drawdepthcheck',
}
options = {
	linewidth = {
		name = 'Outline Width',
		desc = '',
		type = 'number',
		min = 0.1,
		max = 4,
		step = 0.1,
		value = 1.8,
		OnChange = function(self)
			lineWidth = self.value
		end,
	},
	platteropacity = {
		name = 'Fill Opacity',
		desc = 'Opacity of the selection fill - 0 is invisble',
		type = 'number',
		min = 0.0,
		max = 1,
		step = 0.05,
		value = 0.15,
		OnChange = function(self)
			platterOpacity = self.value
			MarkShaderDirty()
		end,
	},
	outlineopacity = {
		name = 'Outline Opacity',
		desc = 'Opacity of the selection outline - 1 is solid',
		type = 'number',
		min = 0.0,
		max = 1.0,
		step = 0.05,
		value = 0.75,
		OnChange = function(self)
			outlineOpacity = self.value
			MarkShaderDirty()
		end,
	},
	selectionColor = {
		name = 'Other Selections (allies and spectating)',
		type = 'radioButton',
		items = {
			{name = 'Shown with team colour', key='teamcolor', desc="Show selected ally units with their team colour."},
			{name = 'Shown as yellow', key='yellow', desc="Show selected ally units."},
		},
		value = 'teamcolor',
		OnChange = RefreshOtherSelections,
	},
	ally_strength = {
		name = 'Ally Selection Strength',
		desc = 'Opacity multiplier for ally selections when playing',
		type = 'number',
		min = 0.0,
		max = 1,
		step = 0.05,
		value = 0.4,
		OnChange = RefreshOtherSelections,
	},
	spec_strength = {
		name = 'Player Selection Strength (as spectator)',
		desc = 'Opacity multiplier for player selections while spectating',
		type = 'number',
		min = 0.0,
		max = 1,
		step = 0.05,
		value = 0.75,
		OnChange = RefreshOtherSelections,
	},
	selectionheight = {
		name = 'Selection Height',
		desc = 'How much to float the selection above the unit baseline - a value of 0 is more likely to be clipped by units',
		type = 'number',
		min = 0.0,
		max = 8.0,
		step = 1.0,
		value = 2,
		OnChange = function(self)
			selectionHeight = self.value
			MarkShaderDirty()
		end,
		advanced = true,
	},
	drawdepthcheck = {
		name = 'Draw Selections in Unit Plane',
		desc = 'If disabled, selections are only drawn below units and never above - even for planes. This can cause the selection to be invisible. On the other hand, disabling this can increase performance.',
		type = 'bool',
		value = true,
		OnChange = function(self)
			drawDepthCheck = self.value
		end,
		advanced = true,
	}
}

-- { vertices, width, length }
local unitDefToSel = {}
for unitDefID = 1, #UnitDefs do
	local unitDef = UnitDefs[unitDefID]
	local scaleFactor = 8.0
	local xsize, zsize = unitDef.xsize, unitDef.zsize
	local scale = (scaleFactor * (xsize ^ 2 + zsize ^ 2) ^ 0.5)
	if unitDef.customParams and unitDef.customParams.selection_scale then
		local factor = (tonumber(unitDef.customParams.selection_scale) or 1)
		scale = scale * factor
		xsize = xsize * factor
		zsize = zsize * factor
	end
	if unitDef.isImmobile then
		local platterOverlap = 1.0 -- To make sure there aren't rendering gaps between adjacent buildings.
		unitDefToSel[unitDefID] = {
			4,
			xsize * scaleFactor + platterOverlap,
			zsize * scaleFactor + platterOverlap
		}
	elseif unitDef.canFly then
		if unitDef.customParams.select_no_rotate or unitDef.customParams.selection_velocity_heading then
			-- We can at least make an equilateral triangle for the no-longer supported selection_velocity_heading
			unitDefToSel[unitDefID] = {
				3,
				scale * 0.65,
				scale * 0.66
			}
		else
			unitDefToSel[unitDefID] = {
				3,
				scale * 0.6,
				scale * 0.7
			}
		end
	else
		unitDefToSel[unitDefID] = {
			64,
			scale,
			scale
		}
	end
end

local function AddSelected(unitID, unitTeam, vbo, animate)
	-- Clean up current selections
	if hoverSelectionVBO.instanceIDtoIndex[unitID] then
		popElementInstance(hoverSelectionVBO, unitID)
	end
	if localSelectionVBO.instanceIDtoIndex[unitID] then
		popElementInstance(localSelectionVBO, unitID)
	end
	if otherSelectionVBO.instanceIDtoIndex[unitID] then
		popElementInstance(otherSelectionVBO, unitID)
	end
	
	if spValidUnitID(unitID) ~= true or spGetUnitIsDead(unitID) == true then
		return
	end

	local unitDefID = spGetUnitDefID(unitID)
	if unitDefID == nil then
		return
	end

	local numVertices, width, length = unpack(unitDefToSel[unitDefID])

	-- When paused we don't want to animate from initial size because that may look misaligned / bad
	local _, _, paused = spGetGameState()
	local gf = paused and -30 or spGetGameFrame()
	animate = animate and 1 or 0

	-- Add the new selection
	pushElementInstance(
		vbo, -- push into this Instance VBO Table
		{
			length, width, 0, 0,                      -- lengthwidthcornerheight
			unitTeam,                                 -- teamID
			numVertices,                              -- how many trianges should we make
			gf, animate, 0, 0,                        -- the gameFrame (for animations), whether to animate (for preselection) and unused parameters
			0, 1, 0, 1,                               -- These are our default UV atlas tranformations
			0, 0, 0, 0                                -- these are just padding zeros, that will get filled in
		},
		unitID,                                       -- this is the key inside the VBO TAble,
		true,                                         -- update existing element
		nil,                                          -- noupload, dont use unless you
		unitID                                        -- last one should be UNITID?
	)
end

function RemoveSelected(unitID)
	selUnits[unitID] = nil
	if hoverSelectionVBO and hoverSelectionVBO.instanceIDtoIndex[unitID] then
		popElementInstance(hoverSelectionVBO, unitID)
	end
	if localSelectionVBO and localSelectionVBO.instanceIDtoIndex[unitID] then
		popElementInstance(localSelectionVBO, unitID)
	end
	if otherSelectionVBO and otherSelectionVBO.instanceIDtoIndex[unitID] then
		popElementInstance(otherSelectionVBO, unitID)
	end
end

local function FindPreselUnits()
	local preselection = {}
	if lastHoverUnitID then
		preselection[lastHoverUnitID] = true
	end
	for _, unitID in pairs(GetUnitsInSelectionBox() or {}) do
		preselection[unitID] = true
	end
	return preselection
end

-- Hide/show the default Spring selection boxes
local function UpdateCmdColorsConfig(isOn)
	WG.widgets_handling_selection = WG.widgets_handling_selection or 0
	WG.widgets_handling_selection = WG.widgets_handling_selection + (isOn and 1 or -1)
	if not isOn and WG.widgets_handling_selection > 0 then
		return
	end
	spLoadCmdColorsConfig('unitBox  0 1 0 ' .. (isOn and 0 or 1))
end

local function FreeSelectionVBO(vbo)
	if not vbo then
		return
	end
	if vbo.vertexVBO then
		vbo.vertexVBO:Delete()
		vbo.vertexVBO = nil
	end
	if vbo.indexVBO then
		vbo.indexVBO:Delete()
		vbo.indexVBO = nil
	end
	vbo:Delete()
end

local function ResetSelections()
	checkSelectionType[HOVER_SEL] = true
	checkSelectionType[LOCAL_SEL] = true
	checkSelectionType[OTHER_SEL] = true

	for unitID, _ in pairs(selUnits) do
		RemoveSelected(unitID)
	end
end

local function InitShader()
	platterOpacity = options.platteropacity.value
	outlineOpacity = options.outlineopacity.value
	selectionHeight = options.selectionheight.value

	if selectionShader
		and compiledPlatterOpacity == platterOpacity
		and compiledOutlineOpacity == outlineOpacity
		and compiledSelectionHeight == selectionHeight
	then
		shaderDirty = false
		return true
	end

	if selectionShader then
		selectionShader:Finalize()
		selectionShader = nil
	end

	DPatUnit = DPatUnit or VFS.Include(luaShaderDir .. "DrawPrimitiveAtUnit.lua")
	if not DPatUnit then
		return false
	end

	local shaderConfig = DPatUnit.shaderConfig
	shaderConfig.BILLBOARD = 0
	shaderConfig.ANIMATION = 1
	shaderConfig.CLIPTOLERANCE = 2
	shaderConfig.INITIALSIZE = 0.85
	shaderConfig.GROWTHRATE = 18.0
	shaderConfig.HEIGHTOFFSET = selectionHeight .. ' - min(0.0, max(-lengthwidthcornerheight.x / 4.0, v_centerpos.y))' -- When under water raise the selection height by up to 1/4 the unit height. This helps avoid ground clipping issues.
	shaderConfig.USETEXTURE = 0
	shaderConfig.POST_GEOMETRY = "gl_Position.z = (gl_Position.z) - 16.0 / gl_Position.w;" -- Pull forward a little to reduce ground clipping. This only affects the drawWorld pass.
	shaderConfig.POST_SHADING = "fragColor.rgba = vec4(g_color.rgb, opacity * (texcolor.a * " .. platterOpacity .. " + texcolor.a * sign(addRadius) * " .. (outlineOpacity - platterOpacity) .. "));"
	shaderConfig.USEQUATERNIONS = Engine.FeatureSupport.transformsInGL4 and "1" or "0"
	selectionShader = DPatUnit.InitDrawPrimitiveAtUnitShader(shaderConfig, "selectedUnits")
	if not selectionShader then
		return false
	end

	compiledPlatterOpacity = platterOpacity
	compiledOutlineOpacity = outlineOpacity
	compiledSelectionHeight = selectionHeight
	shaderDirty = false
	return true
end

local function InitVBOs()
	FreeSelectionVBO(hoverSelectionVBO)
	FreeSelectionVBO(localSelectionVBO)
	FreeSelectionVBO(otherSelectionVBO)
	hoverSelectionVBO, localSelectionVBO, otherSelectionVBO = nil, nil, nil

	DPatUnit = DPatUnit or VFS.Include(luaShaderDir .. "DrawPrimitiveAtUnit.lua")
	if not DPatUnit then
		return false
	end

	local InitDrawPrimitiveAtUnitVBO = DPatUnit.InitDrawPrimitiveAtUnitVBO
	hoverSelectionVBO = InitDrawPrimitiveAtUnitVBO("selectedUnits_hover")
	localSelectionVBO = InitDrawPrimitiveAtUnitVBO("selectedUnits_local")
	otherSelectionVBO = InitDrawPrimitiveAtUnitVBO("selectedUnits_other")
	return hoverSelectionVBO ~= nil and localSelectionVBO ~= nil and otherSelectionVBO ~= nil
end

local function Init()
	lineWidth = options.linewidth.value
	drawDepthCheck = options.drawdepthcheck.value
	ResetSelections()
	return InitShader() and InitVBOs()
end

local function DrawSelectionType(vbo, preUnit, allySel)
	if vbo.usedElements == 0 then
		return
	end
	selectionShader:SetUniform("addRadius", 0)
	selectionShader:SetUniform("opacity", allySel and otherOpacityMult or 1)

	-- Draw platter
	glDepthTest(false)
	glColorMask(preUnit) -- Only color in preUnit, stencil later
	vbo.VAO:DrawElements(GL_TRIANGLES, vbo.indexCount, 0, vbo.usedElements)

	-- Draw outlines
	-- Draw the below ground half of the outline in the preUnit pass, and the above ground half in the postUnit pass.
	-- This allows us to cheat the depth check for the below ground pass. 
	if not drawDepthCheck then
		glDepthTest(false)
	elseif preUnit then
		glDepthTest(GL.GREATER)
	else
		glDepthTest(GL.LEQUAL)
	end
	glColorMask(true)
	selectionShader:SetUniform("addRadius", lineWidth)
	vbo.VAO:DrawElements(GL_TRIANGLES, vbo.indexCount, 0, vbo.usedElements)
end

-- Callins

local function DrawSelections(preUnit)
	if shaderDirty then
		if not InitShader() then
			widgetHandler:RemoveWidget()
			return
		end
	end
	if not selectionShader then
		return
	end

	selectionShader:Activate()

	selectionShader:SetUniform("iconDistance", 99999) -- pass
	glStencilTest(true)                            --https://learnopengl.com/Advanced-OpenGL/Stencil-testing
	glStencilOp(GL_KEEP, GL_KEEP, GL_REPLACE)      -- Set The Stencil Buffer To 1 Where Draw Any Polygon		this to the shader
	glClear(GL_STENCIL_BUFFER_BIT)                 -- set stencil buffer to 0
	glStencilFunc(GL_NOTEQUAL, 1, 1)               -- use NOTEQUAL instead of ALWAYS to ensure that overlapping transparent fragments dont get written multiple times
	glStencilMask(1)

	-- Each selection priority is drawn in sequence.
	DrawSelectionType(hoverSelectionVBO, preUnit)
	DrawSelectionType(localSelectionVBO, preUnit)
	DrawSelectionType(otherSelectionVBO, preUnit, true)

	selectionShader:Deactivate()

	-- This is the correct way to exit out of the stencil mode, to not break drawing of area commands:
	glStencilFunc(GL_ALWAYS, 1, 1)
	glStencilTest(false)
	glStencilMask(255)
	glStencilOp(GL_KEEP, GL_KEEP, GL_KEEP)
	glClear(GL_STENCIL_BUFFER_BIT)
	-- All the above are needed :(
end

function widget:DrawWorldPreUnit()
	DrawSelections(true)
end

function widget:DrawWorld()
	if drawDepthCheck then
		DrawSelections(false)
	end
end

function widget:SelectionChanged()
	checkSelectionType[LOCAL_SEL] = true
end

local function CleanSelections(typeToClear, newSelUnits)
	local changed = false
	for unitID, selType in pairs(selUnits) do
		if selType == typeToClear and newSelUnits[unitID] ~= selType then
			changed = true
			RemoveSelected(unitID)
		end
	end
	return changed
end

function widget:Update(dt)
	local uiHidden = Spring.IsGUIHidden()
	if oldUiHidden and uiHidden then
		return
	end
	if oldUiHidden ~= uiHidden then
		checkSelectionType[HOVER_SEL] = true
		checkSelectionType[LOCAL_SEL] = true
		checkSelectionType[OTHER_SEL] = true
		oldUiHidden = uiHidden
		if uiHidden then
			local newSelUnits = {}
			CleanSelections(HOVER_SEL, newSelUnits)
			CleanSelections(LOCAL_SEL, newSelUnits)
			CleanSelections(OTHER_SEL, newSelUnits)
			return
		end
	end

	local hoverUnitID = GetUnitUnderCursor(false)
	local isSelectionBoxActive = IsSelectionBoxActive()
	local spectating, fullSelect = spGetSpectatingState()
	otherOpacityMult = (spectating and options.spec_strength.value) or options.ally_strength.value
	
	checkSelectionType[HOVER_SEL] = checkSelectionType[HOVER_SEL] or hoverUnitID ~= lastHoverUnitID or isSelectionBoxActive
	checkSelectionType[OTHER_SEL] = otherOpacityMult > 0 and (checkSelectionType[OTHER_SEL] or WG.allySelStaleCheck ~= lastAllySelStaleCheck)

	if not checkSelectionType[HOVER_SEL] and not checkSelectionType[LOCAL_SEL] and not checkSelectionType[OTHER_SEL] then
		return
	end

	lastHoverUnitID = hoverUnitID
	lastAllySelStaleCheck = WG.allySelStaleCheck

	local useTeamcolor = (options.selectionColor.value == 'teamcolor')

	local newSelUnits = {}
	-- Hover selections
	if checkSelectionType[HOVER_SEL] then
		for unitID, _ in pairs(FindPreselUnits()) do
			if selUnits[unitID] ~= HOVER_SEL then
				local alreadySelected = selUnits[unitID]
				local hoverColorID = ((fullSelect or spIsUnitAllied(unitID)) and 254) or 253
				AddSelected(unitID, hoverColorID, hoverSelectionVBO, not alreadySelected)
				selUnits[unitID] = HOVER_SEL
				checkSelectionType[LOCAL_SEL], checkSelectionType[OTHER_SEL] = true, true
			end
			newSelUnits[unitID] = HOVER_SEL
		end
		if CleanSelections(HOVER_SEL, newSelUnits) then
			checkSelectionType[LOCAL_SEL], checkSelectionType[OTHER_SEL] = true, true
		end
	end

	-- Local selections
	if checkSelectionType[LOCAL_SEL] then
		for _, unitID in pairs(spGetSelectedUnits()) do
			if not newSelUnits[unitID] then
				if selUnits[unitID] ~= LOCAL_SEL then
					AddSelected(unitID, 255, localSelectionVBO, false)
					selUnits[unitID] = LOCAL_SEL
					checkSelectionType[OTHER_SEL] = true
				end
				newSelUnits[unitID] = LOCAL_SEL
			end
		end
		if CleanSelections(LOCAL_SEL, newSelUnits) then
			checkSelectionType[OTHER_SEL] = true
		end
	end

	-- Ally/other selections
	if checkSelectionType[OTHER_SEL] then
		local addUnits = {}
		for unitID, _ in pairs(WG.allySelUnits or {}) do
			if Spring.ValidUnitID(unitID) and not newSelUnits[unitID] and (selUnits[unitID] or OTHER_SEL) == OTHER_SEL then
				if not selUnits[unitID] then
					addUnits[#addUnits + 1] = unitID
				end
				newSelUnits[unitID] = OTHER_SEL
			end
		end
		-- Remove before adding, so that the table never grows while it still holds a dead unit.
		CleanSelections(OTHER_SEL, newSelUnits)
		for i = 1, #addUnits do
			local unitID = addUnits[i]
			AddSelected(unitID, useTeamcolor and spGetUnitTeam(unitID) or 252, otherSelectionVBO, false)
			selUnits[unitID] = OTHER_SEL
		end
	end

    -- Prime hover to check again next time around, as we may have stopped selecting without making a selection
	checkSelectionType[HOVER_SEL] = isSelectionBoxActive
	checkSelectionType[LOCAL_SEL] = false
	checkSelectionType[OTHER_SEL] = false
end

function widget:UnitDestroyed()
	checkSelectionType[LOCAL_SEL] = true
end

function widget:UnitGiven()
	checkSelectionType[LOCAL_SEL] = true
end

function widget:UnitTaken()
	checkSelectionType[LOCAL_SEL] = true
end

function widget:VisibleUnitsChanged()
	-- Only called on start/stop of api_unit_tracker
	ResetSelections()
end

function widget:Initialize()
	if not gl.CreateShader or not Init() then
		widgetHandler:RemoveWidget()
		return
	end
	UpdateCmdColorsConfig(true)
end

function widget:Shutdown()
	FreeSelectionVBO(hoverSelectionVBO)
	FreeSelectionVBO(localSelectionVBO)
	FreeSelectionVBO(otherSelectionVBO)
	hoverSelectionVBO, localSelectionVBO, otherSelectionVBO = nil, nil, nil
	if selectionShader then
		selectionShader:Finalize()
		selectionShader = nil
	end
	compiledPlatterOpacity, compiledOutlineOpacity, compiledSelectionHeight = nil, nil, nil
	shaderDirty = false
	UpdateCmdColorsConfig(false)
end
