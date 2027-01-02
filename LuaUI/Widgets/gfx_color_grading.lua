--------------------------------------------------------------------------------
-- Color Grading (GL4)
--
-- Lightweight single-pass tone and color grading widget running in DrawWorld()
-- right after terrain, units, and deferred lights, and BEFORE healthbars,
-- tactical overlays, bloom, CAS sharpen, and Chili UI.
--
-- Supports separate tuning for Terrain and Units & Features via the deferred
-- map/model depth buffers, with an asymmetric tone curve, cool-shadow /
-- warm-sun balance, smart vibrance, and emissive protection.
--
-- Standalone settings under Settings/Graphics/Effects/Color Grading act as the
-- default for maps without color grading settings. Maps or the Sun and
-- Atmosphere Handler can override parameters via WG.ColorGrading.
--------------------------------------------------------------------------------

local widgetName = "Color Grading"
function widget:GetInfo()
	return {
		name      = widgetName,
		version   = 1.3,
		desc      = "Improves shadow depth, highlight rolloff, and color balance for the 3D world without affecting UI.",
		author    = "Zero-K",
		date      = "2026",
		license   = "GNU GPL, v2 or later",
		layer     = -99999985, -- After deferred lights (-99999990), before healthbars (-11), LUPS (10), bloom (99999), and UI
		enabled   = true,
	}
end

if not gl.CreateShader or not gl.GetVAO then
	Spring.Echo(widgetName .. ": GL4 shaders not supported, disabling.")
	return
end

local LuaShader = VFS.Include("LuaUI/Widgets/Include/LuaShader.lua", nil, VFS.GAME)
if not LuaShader then
	Spring.Echo(widgetName .. ": LuaShader library missing, disabling.")
	return
end

local defs = VFS.Include("LuaUI/Configs/color_grading_defs.lua", nil, VFS.GAME)
if not defs then
	Spring.Echo(widgetName .. ": color_grading_defs.lua missing, disabling.")
	return
end

local spGetViewGeometry = (Spring.Orig or {}).GetViewGeometry or Spring.GetViewGeometry
local spGetConfigInt    = Spring.GetConfigInt
local spEcho            = Spring.Echo

local glCreateTexture = gl.CreateTexture
local glDeleteTexture = gl.DeleteTexture
local glCopyToTexture = gl.CopyToTexture
local glTexture       = gl.Texture
local glBlending      = gl.Blending
local glDepthTest     = gl.DepthTest
local glDepthMask     = gl.DepthMask
local glCulling       = gl.Culling
local glGetVAO        = gl.GetVAO

local GL_TRIANGLES     = GL.TRIANGLES
local GL_LINEAR        = GL.LINEAR
local GL_CLAMP_TO_EDGE = GL.CLAMP_TO_EDGE or 0x812F
local GL_RGBA8         = 0x8058

local mathAbs = math.abs

--------------------------------------------------------------------------------
-- Parameter Specs, Presets & State
--------------------------------------------------------------------------------
local PRESET_OFF      = defs.PRESET_OFF
local PRESET_BALANCED = defs.PRESET_BALANCED
local PRESET_STRONG   = defs.PRESET_STRONG
local PRESET_CUSTOM   = defs.PRESET_CUSTOM
local PARAM_SPECS     = defs.PARAM_SPECS
local SPEC_BY_KEY     = defs.SPEC_BY_KEY
local PRESETS         = defs.PRESETS
local Clamp           = defs.Clamp
local ClampAndSnap    = defs.ClampAndSnap

local EPS = 1e-4

local function CopyTable(src)
	local dst = {}
	for k, v in pairs(src) do
		dst[k] = v
	end
	return dst
end

local function MatchesPreset(values, preset)
	for i = 1, #PARAM_SPECS do
		local key = PARAM_SPECS[i].key
		if mathAbs((values[key] or 0) - preset[key]) > EPS then
			return false
		end
	end
	return true
end

local function FindMatchingPreset(values)
	if MatchesPreset(values, PRESETS[PRESET_BALANCED]) then
		return PRESET_BALANCED
	elseif MatchesPreset(values, PRESETS[PRESET_STRONG]) then
		return PRESET_STRONG
	end
	return PRESET_CUSTOM
end

local cfgPreset = PRESET_BALANCED
local cfgEnabled = true
local cfg = CopyTable(PRESETS[PRESET_BALANCED])       -- standalone user defaults
local activeCfg = CopyTable(PRESETS[PRESET_BALANCED]) -- effective params (cfg + mapOverrides)
local mapOverrides = nil
local mapOverrideSource = nil
local mapOverrideCount = 0
local applyingPreset = false
local remakingMenu = false

local initialized = false
local deferredReady = false
local vsx, vsy, vpx, vpy = 0, 0, 0, 0
local sceneTex = nil
local gradeShader = nil
local screenVAO = nil

local function RebuildActiveCfg()
	for i = 1, #PARAM_SPECS do
		local key = PARAM_SPECS[i].key
		if mapOverrides and mapOverrides[key] ~= nil then
			activeCfg[key] = mapOverrides[key]
		else
			activeCfg[key] = cfg[key]
		end
	end
end

local function FormatOverrideStatus()
	if mapOverrideCount <= 0 then
		return "Map Override: None (using settings below)"
	end
	local src = mapOverrideSource or "map"
	if not cfgEnabled then
		return string.format("Map Override: Present (%s) - disabled while Preset is Off", src)
	end
	if mapOverrideCount >= #PARAM_SPECS then
		return string.format("Map Override: Active (%s) - settings below are defaults for other maps", src)
	end
	return string.format("Map Override: Partial (%d/%d params from %s)", mapOverrideCount, #PARAM_SPECS, src)
end

local function UpdateOverrideStatusLabel(allowRemake)
	local opt = options and options.map_override_status
	if not opt then return end
	local text = FormatOverrideStatus()
	if opt.value == text and opt.name == text then
		return
	end
	opt.value = text
	opt.name = text
	if allowRemake and initialized and not remakingMenu and WG and WG.RemakeEpicMenu then
		remakingMenu = true
		WG.RemakeEpicMenu()
		remakingMenu = false
	end
end

--------------------------------------------------------------------------------
-- GPU Resource Lifecycle
--------------------------------------------------------------------------------
local function DeleteTextures()
	if sceneTex then
		glDeleteTexture(sceneTex)
		sceneTex = nil
	end
end

local function CreateTextures()
	DeleteTextures()
	if vsx <= 0 or vsy <= 0 then return false end
	sceneTex = glCreateTexture(vsx, vsy, {
		format = GL_RGBA8,
		border = false,
		min_filter = GL_LINEAR,
		mag_filter = GL_LINEAR,
		wrap_s = GL_CLAMP_TO_EDGE,
		wrap_t = GL_CLAMP_TO_EDGE,
	})
	return sceneTex ~= nil
end

local function InitShader()
	if gradeShader then return true end
	local vertSrc = VFS.LoadFile("LuaUI/Widgets/Shaders/color_grading.vert.glsl")
	local fragSrc = VFS.LoadFile("LuaUI/Widgets/Shaders/color_grading.frag.glsl")
	if not vertSrc or not fragSrc then
		spEcho(widgetName .. ": Failed to load shader source files.")
		return false
	end

	gradeShader = LuaShader({
		vertex   = vertSrc,
		fragment = fragSrc,
		uniformInt = {
			sceneTex      = 0,
			modelEmitTex  = 1,
			modelDepthTex = 2,
			mapDepthTex   = 3,
		},
	}, widgetName)

	if not gradeShader then
		return false
	end

	if not gradeShader:Initialize() then
		spEcho(widgetName .. ": Shader compilation failed.")
		gradeShader:Finalize()
		gradeShader = nil
		return false
	end
	return true
end

local function DisableRendering()
	DeleteTextures()
	widgetHandler:RemoveCallIn("DrawWorld")
	widgetHandler:RemoveCallIn("ViewResize")
end

local function EnableRendering()
	if not deferredReady then return false end
	vsx, vsy, vpx, vpy = spGetViewGeometry()
	if not InitShader() or not CreateTextures() then
		DisableRendering()
		return false
	end
	if not screenVAO then
		screenVAO = glGetVAO()
	end
	if not screenVAO then
		DisableRendering()
		return false
	end
	widgetHandler:UpdateCallIn("DrawWorld")
	widgetHandler:UpdateCallIn("ViewResize")
	return true
end

local function ApplyEnabledState(state)
	cfgEnabled = state and true or false
	if not initialized then return end
	if cfgEnabled then
		EnableRendering()
	else
		DisableRendering()
	end
end

local function ApplyPreset(presetKey)
	if applyingPreset then return end
	applyingPreset = true

	local slidersChanged = false
	if presetKey == PRESET_OFF then
		cfgPreset = PRESET_OFF
		if options.grade_preset then
			options.grade_preset.value = PRESET_OFF
		end
		ApplyEnabledState(false)
	elseif PRESETS[presetKey] then
		cfgPreset = presetKey
		local p = PRESETS[presetKey]
		for i = 1, #PARAM_SPECS do
			local spec = PARAM_SPECS[i]
			local val = ClampAndSnap(p[spec.key], spec)
			if mathAbs(cfg[spec.key] - val) > EPS then
				slidersChanged = true
			end
			cfg[spec.key] = val
			if options[spec.optKey] then
				options[spec.optKey].value = val
			end
		end
		if options.grade_preset then
			options.grade_preset.value = presetKey
		end
		ApplyEnabledState(true)
	else
		cfgPreset = PRESET_CUSTOM
		if options.grade_preset then
			options.grade_preset.value = PRESET_CUSTOM
		end
		ApplyEnabledState(true)
	end

	RebuildActiveCfg()
	local statusOpt = options and options.map_override_status
	local newStatus = FormatOverrideStatus()
	local statusChanged = statusOpt and (statusOpt.value ~= newStatus)
	if statusOpt then
		statusOpt.value = newStatus
		statusOpt.name = newStatus
	end

	-- EpicMenu redraws radioButton menus before calling OnChange, so rebuild the
	-- submenu after updating slider values so the trackbars visually snap to the preset.
	if initialized and (slidersChanged or statusChanged) and not remakingMenu and WG and WG.RemakeEpicMenu then
		remakingMenu = true
		WG.RemakeEpicMenu()
		remakingMenu = false
	end

	applyingPreset = false
end

local function SetParam(key, value)
	local spec = SPEC_BY_KEY[key]
	if not spec or type(value) ~= "number" then return end
	local snapped = ClampAndSnap(value, spec)

	-- Ignore no-op OnChange calls fired by Chili Trackbar:New() during EpicMenu rebuilds
	-- or by EpicMenu Reset after ApplyPreset already restored defaults.
	if mathAbs(snapped - cfg[key]) <= EPS then
		return
	end

	cfg[key] = snapped
	if options[spec.optKey] then
		options[spec.optKey].value = snapped
	end

	if initialized and not applyingPreset then
		local matched = FindMatchingPreset(cfg)
		cfgPreset = matched
		if options.grade_preset then
			options.grade_preset.value = matched
		end
		if not cfgEnabled then
			ApplyEnabledState(true)
		end
	end

	RebuildActiveCfg()
	UpdateOverrideStatusLabel(true)
end

--------------------------------------------------------------------------------
-- WG Per-Map Override API
--------------------------------------------------------------------------------
local function ClearMapOverride()
	if mapOverrideCount == 0 and not mapOverrides then
		return
	end
	mapOverrides = nil
	mapOverrideSource = nil
	mapOverrideCount = 0
	RebuildActiveCfg()
	UpdateOverrideStatusLabel(true)
end

local function SetMapOverride(params, source)
	if type(params) ~= "table" then
		ClearMapOverride()
		return
	end
	local filtered = {}
	local count = 0
	for i = 1, #PARAM_SPECS do
		local spec = PARAM_SPECS[i]
		local v = params[spec.key]
		if type(v) == "number" then
			filtered[spec.key] = Clamp(v, spec)
			count = count + 1
		end
	end
	if count == 0 then
		ClearMapOverride()
		return
	end
	mapOverrides = filtered
	mapOverrideSource = (type(source) == "string" and source ~= "") and source or "map"
	mapOverrideCount = count
	RebuildActiveCfg()
	UpdateOverrideStatusLabel(true)
end

local function SetMapParam(key, value, source)
	local spec = SPEC_BY_KEY[key]
	if not spec or type(value) ~= "number" then
		return
	end
	if not mapOverrides then
		mapOverrides = {}
	end
	if mapOverrides[key] == nil then
		mapOverrideCount = mapOverrideCount + 1
	end
	mapOverrides[key] = Clamp(value, spec)
	if type(source) == "string" and source ~= "" then
		mapOverrideSource = source
	elseif not mapOverrideSource then
		mapOverrideSource = "map"
	end
	RebuildActiveCfg()
	UpdateOverrideStatusLabel(true)
end

local function HasMapOverride()
	return mapOverrideCount > 0, mapOverrideSource, mapOverrideCount
end

local function GetMapOverride()
	return mapOverrides and CopyTable(mapOverrides) or nil
end

local function GetEffectiveParams()
	return CopyTable(activeCfg)
end

local function GetDefaultParams()
	return CopyTable(cfg)
end

local function GetParamSpecs()
	return PARAM_SPECS
end

local colorGradingAPI = {
	SetMapOverride   = SetMapOverride,
	SetMapParam      = SetMapParam,
	ClearMapOverride = ClearMapOverride,
	HasMapOverride   = HasMapOverride,
	GetMapOverride   = GetMapOverride,
	GetParams        = GetEffectiveParams,
	GetDefaultParams = GetDefaultParams,
	GetParamSpecs    = GetParamSpecs,
}

--------------------------------------------------------------------------------
-- Menu Options (Settings -> Graphics -> Effects -> Color Grading)
--------------------------------------------------------------------------------
options_path = 'Settings/Graphics/Effects/Color Grading'
options_order = { 'grade_preset', 'map_override_status' }
options = {
	grade_preset = {
		name  = 'Preset',
		desc  = 'Deepens washed-out shadows and improves contrast and color balance across terrain and units (UI is unaffected). Acts as the default on maps without per-map color grading.',
		type  = 'radioButton',
		value = PRESET_BALANCED,
		noHotkey = true,
		items = {
			{ key = PRESET_OFF,      name = 'Off' },
			{ key = PRESET_BALANCED, name = 'Balanced (Default)' },
			{ key = PRESET_STRONG,   name = 'Strong' },
			{ key = PRESET_CUSTOM,   name = 'Custom' },
		},
		OnChange = function(self)
			ApplyPreset(self.value)
		end,
	},
	map_override_status = {
		name   = FormatOverrideStatus(),
		value  = FormatOverrideStatus(),
		type   = 'label',
		noSave = true,
	},
	terrain_header = {
		name     = 'Terrain',
		value    = 'Terrain',
		type     = 'label',
		advanced = true,
	},
	model_header = {
		name     = 'Units & Features',
		value    = 'Units & Features',
		type     = 'label',
		advanced = true,
	},
}

local addedSection = {}
for i = 1, #PARAM_SPECS do
	local spec = PARAM_SPECS[i]
	if not addedSection[spec.section] then
		addedSection[spec.section] = true
		options_order[#options_order + 1] = (spec.section == "terrain") and "terrain_header" or "model_header"
	end
	options_order[#options_order + 1] = spec.optKey
	options[spec.optKey] = {
		name  = spec.label,
		desc  = spec.desc,
		type  = 'number',
		value = cfg[spec.key],
		min   = spec.min,
		max   = spec.max,
		step  = spec.step,
		advanced = true,
		noHotkey = true,
		update_on_the_fly = true,
		tooltipFunction = function(self)
			return string.format("Current: %.2f\n%s", self.value, spec.desc)
		end,
		OnChange = function(self)
			SetParam(spec.key, self.value)
		end,
	}
end

--------------------------------------------------------------------------------
-- Callins
--------------------------------------------------------------------------------
function widget:Initialize()
	local allowMap   = (spGetConfigInt("AllowDeferredMapRendering", 0) or 0) ~= 0
	local allowModel = (spGetConfigInt("AllowDeferredModelRendering", 0) or 0) ~= 0
	if not (allowMap and allowModel) then
		spEcho(widgetName .. ": Deferred map/model rendering is disabled; disabling widget.")
		widgetHandler:RemoveWidget()
		return
	end

	deferredReady = true
	initialized = true
	WG.ColorGrading = colorGradingAPI

	-- Sync standalone user defaults from saved options
	local savedPreset = options.grade_preset and options.grade_preset.value
	if savedPreset == PRESET_OFF or savedPreset == PRESET_BALANCED or savedPreset == PRESET_STRONG or savedPreset == PRESET_CUSTOM then
		cfgPreset = savedPreset
	else
		cfgPreset = PRESET_BALANCED
	end

	for i = 1, #PARAM_SPECS do
		local spec = PARAM_SPECS[i]
		local opt = options[spec.optKey]
		if opt and type(opt.value) == "number" then
			cfg[spec.key] = ClampAndSnap(opt.value, spec)
		end
	end

	cfgEnabled = (cfgPreset ~= PRESET_OFF)

	-- Pull any per-map override already loaded by Sun and Atmosphere Handler
	if WG.GetMapColorGradingOverride then
		local mapConf, mapSrc = WG.GetMapColorGradingOverride()
		if type(mapConf) == "table" then
			SetMapOverride(mapConf, mapSrc)
		end
	end

	RebuildActiveCfg()
	UpdateOverrideStatusLabel(false)

	if cfgEnabled then
		if not EnableRendering() then
			widget:Shutdown()
			widgetHandler:RemoveWidget()
			return
		end
	else
		DisableRendering()
	end
end

function widget:ViewResize()
	vsx, vsy, vpx, vpy = spGetViewGeometry()
	if cfgEnabled then
		CreateTextures()
	end
end

function widget:Shutdown()
	initialized = false
	if WG and WG.ColorGrading == colorGradingAPI then
		WG.ColorGrading = nil
	end
	DeleteTextures()
	if gradeShader then
		gradeShader:Finalize()
		gradeShader = nil
	end
	if screenVAO then
		screenVAO:Delete()
		screenVAO = nil
	end
end

function widget:DrawWorld()
	if not cfgEnabled or not gradeShader or not sceneTex or not screenVAO then return end
	if vsx <= 0 or vsy <= 0 then return end

	glCopyToTexture(sceneTex, 0, 0, vpx, vpy, vsx, vsy)

	glDepthTest(false)
	glDepthMask(false)
	glCulling(false)
	glBlending(false)

	glTexture(0, sceneTex)
	glTexture(1, "$model_gbuffer_emittex")
	glTexture(2, "$model_gbuffer_zvaltex")
	glTexture(3, "$map_gbuffer_zvaltex")

	gradeShader:Activate()
	gradeShader:SetUniform("uTerrainGradeParams", activeCfg.terrainShadowContrast, activeCfg.terrainHighlightGain, activeCfg.terrainShadowDepth, activeCfg.terrainSplitTone)
	gradeShader:SetUniform("uTerrainToneParams",  activeCfg.terrainVibrance, activeCfg.terrainShoulderStrength, activeCfg.terrainDarkFloor, 0.0)
	gradeShader:SetUniform("uModelGradeParams",   activeCfg.modelShadowContrast, activeCfg.modelHighlightGain, activeCfg.modelShadowDepth, activeCfg.modelSplitTone)
	gradeShader:SetUniform("uModelToneParams",    activeCfg.modelVibrance, activeCfg.modelShoulderStrength, activeCfg.modelEmitBoost, activeCfg.modelHighlightDesat)
	gradeShader:SetUniform("uModelExtraParams",   activeCfg.modelDarkFloor, 0.0, 0.0, 0.0)

	screenVAO:DrawArrays(GL_TRIANGLES, 3)
	gradeShader:Deactivate()

	for i = 0, 3 do
		glTexture(i, false)
	end
	glBlending(true)
	glDepthTest(true)
	glDepthMask(true)
end
