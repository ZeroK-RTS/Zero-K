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
--------------------------------------------------------------------------------

local widgetName = "Color Grading"
function widget:GetInfo()
	return {
		name      = widgetName,
		version   = 1.2,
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

local mathFloor = math.floor
local mathAbs   = math.abs

--------------------------------------------------------------------------------
-- Parameter Specs, Presets & State
--------------------------------------------------------------------------------
local PRESET_OFF      = 0
local PRESET_BALANCED = 1
local PRESET_STRONG   = 2
local PRESET_CUSTOM   = 3

local EPS = 1e-4

local PARAM_SPECS = {
	-- Terrain
	{ section = "terrain", key = "terrainShadowContrast",   optKey = "terrain_shadow_contrast",   label = "Terrain Shadow Contrast",      desc = "Deepens flat ambient terrain shadows while keeping midtones controlled.",            min = 1.00,  max = 1.60, step = 0.02 },
	{ section = "terrain", key = "terrainShadowDepth",      optKey = "terrain_shadow_depth",      label = "Terrain Shadow Depth",         desc = "Extra darkening in the lifted mid-shadow band on terrain.",                         min = 0.00,  max = 1.00, step = 0.05 },
	{ section = "terrain", key = "terrainDarkFloor",        optKey = "terrain_dark_floor",        label = "Terrain Dark Floor",           desc = "Minimum fraction of original luminance retained in deep terrain shadows.",          min = 0.20,  max = 0.80, step = 0.05 },
	{ section = "terrain", key = "terrainHighlightGain",    optKey = "terrain_highlight_gain",    label = "Terrain Highlight Brightness", desc = "Controls sunlit terrain brightness.",                                               min = 0.90,  max = 1.20, step = 0.01 },
	{ section = "terrain", key = "terrainShoulderStrength", optKey = "terrain_shoulder_strength", label = "Terrain Highlight Roll-off",   desc = "Softly compresses bright terrain peaks to prevent flat clipping.",                  min = 0.00,  max = 1.00, step = 0.05 },
	{ section = "terrain", key = "terrainSplitTone",        optKey = "terrain_split_tone",        label = "Terrain Cool/Warm Split Tone", desc = "Cooler shadows and warmer sunlight on terrain to counter muddy ambient haze.",      min = 0.00,  max = 1.20, step = 0.05 },
	{ section = "terrain", key = "terrainVibrance",         optKey = "terrain_vibrance",          label = "Terrain Vibrance",             desc = "Enriches muted terrain without oversaturating bright colors.",                      min = -0.20, max = 0.36, step = 0.02 },

	-- Units & Features
	{ section = "model",   key = "modelShadowContrast",     optKey = "model_shadow_contrast",     label = "Units Shadow Contrast",        desc = "Deepens shadows on units and features while keeping armor readable.",               min = 1.00,  max = 1.60, step = 0.02 },
	{ section = "model",   key = "modelShadowDepth",        optKey = "model_shadow_depth",        label = "Units Shadow Depth",           desc = "Extra darkening in the lifted mid-shadow band on units and features.",              min = 0.00,  max = 1.00, step = 0.05 },
	{ section = "model",   key = "modelDarkFloor",          optKey = "model_dark_floor",          label = "Units Dark Floor",             desc = "Minimum fraction of original luminance retained on dark unit armor.",               min = 0.20,  max = 0.80, step = 0.05 },
	{ section = "model",   key = "modelHighlightGain",      optKey = "model_highlight_gain",      label = "Units Highlight Brightness",   desc = "Controls sunlit unit armor and bright surface punch.",                              min = 0.90,  max = 1.20, step = 0.01 },
	{ section = "model",   key = "modelShoulderStrength",   optKey = "model_shoulder_strength",   label = "Units Highlight Roll-off",     desc = "Softly compresses bright armor peaks to prevent flat white clipping.",              min = 0.00,  max = 1.00, step = 0.05 },
	{ section = "model",   key = "modelHighlightDesat",     optKey = "model_highlight_desat",     label = "Units Highlight Desat",        desc = "Slightly desaturates very bright sunlit armor so curved bevels show shading.",      min = 0.00,  max = 0.40, step = 0.02 },
	{ section = "model",   key = "modelSplitTone",          optKey = "model_split_tone",          label = "Units Cool/Warm Split Tone",   desc = "Cooler shadows and warmer sunlight on units and features.",                         min = 0.00,  max = 1.20, step = 0.05 },
	{ section = "model",   key = "modelVibrance",           optKey = "model_vibrance",            label = "Units Vibrance",               desc = "Enriches unit colors without oversaturating bright team colors.",                   min = -0.20, max = 0.36, step = 0.02 },
	{ section = "model",   key = "modelEmitBoost",          optKey = "model_emit_boost",          label = "Units Emissive Boost",         desc = "Boosts unit glowing cores, visors, and lamps.",                                     min = 0.00,  max = 0.60, step = 0.05 },
}

local SPEC_BY_KEY = {}
for i = 1, #PARAM_SPECS do
	SPEC_BY_KEY[PARAM_SPECS[i].key] = PARAM_SPECS[i]
end

-- All preset values are exact multiples of their slider step to match Chili Trackbar snapping.
local PRESETS = {
	[PRESET_BALANCED] = { -- Balanced (Default)
		terrainShadowContrast   = 1.10,
		terrainShadowDepth      = 0.20,
		terrainDarkFloor        = 0.45,
		terrainHighlightGain    = 1.03,
		terrainShoulderStrength = 0.70,
		terrainSplitTone        = 0.50,
		terrainVibrance         = 0.12,

		modelShadowContrast     = 1.10,
		modelShadowDepth        = 0.20,
		modelDarkFloor          = 0.50,
		modelHighlightGain      = 1.04,
		modelShoulderStrength   = 0.80,
		modelHighlightDesat     = 0.20,
		modelSplitTone          = 0.50,
		modelVibrance           = 0.10,
		modelEmitBoost          = 0.25,
	},
	[PRESET_STRONG] = { -- Strong
		terrainShadowContrast   = 1.24,
		terrainShadowDepth      = 0.45,
		terrainDarkFloor        = 0.35,
		terrainHighlightGain    = 1.06,
		terrainShoulderStrength = 0.85,
		terrainSplitTone        = 0.75,
		terrainVibrance         = 0.16,

		modelShadowContrast     = 1.20,
		modelShadowDepth        = 0.35,
		modelDarkFloor          = 0.45,
		modelHighlightGain      = 1.07,
		modelShoulderStrength   = 0.90,
		modelHighlightDesat     = 0.24,
		modelSplitTone          = 0.75,
		modelVibrance           = 0.14,
		modelEmitBoost          = 0.35,
	},
}

local function CopyTable(src)
	local dst = {}
	for k, v in pairs(src) do
		dst[k] = v
	end
	return dst
end

local function ClampAndSnap(v, spec)
	if spec.step and spec.step > 0 then
		v = mathFloor((v / spec.step) + 0.5) * spec.step
	end
	if v < spec.min then return spec.min end
	if v > spec.max then return spec.max end
	return v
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
local cfg = CopyTable(PRESETS[PRESET_BALANCED])
local applyingPreset = false

local initialized = false
local deferredReady = false
local vsx, vsy, vpx, vpy = 0, 0, 0, 0
local sceneTex = nil
local gradeShader = nil
local screenVAO = nil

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

	-- EpicMenu redraws radioButton menus before calling OnChange, so rebuild the
	-- submenu after updating slider values so the trackbars visually snap to the preset.
	if initialized and slidersChanged and WG and WG.RemakeEpicMenu then
		WG.RemakeEpicMenu()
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
end

--------------------------------------------------------------------------------
-- Menu Options (Settings -> Graphics -> Effects -> Color Grading)
--------------------------------------------------------------------------------
options_path = 'Settings/Graphics/Effects/Color Grading'
options_order = { 'grade_preset' }
options = {
	grade_preset = {
		name  = 'Preset',
		desc  = 'Deepens washed-out shadows and improves contrast and color balance across terrain and units (UI is unaffected).',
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

	-- Sync state from saved options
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
	gradeShader:SetUniform("uTerrainGradeParams", cfg.terrainShadowContrast, cfg.terrainHighlightGain, cfg.terrainShadowDepth, cfg.terrainSplitTone)
	gradeShader:SetUniform("uTerrainToneParams",  cfg.terrainVibrance, cfg.terrainShoulderStrength, cfg.terrainDarkFloor, 0.0)
	gradeShader:SetUniform("uModelGradeParams",   cfg.modelShadowContrast, cfg.modelHighlightGain, cfg.modelShadowDepth, cfg.modelSplitTone)
	gradeShader:SetUniform("uModelToneParams",    cfg.modelVibrance, cfg.modelShoulderStrength, cfg.modelEmitBoost, cfg.modelHighlightDesat)
	gradeShader:SetUniform("uModelExtraParams",   cfg.modelDarkFloor, 0.0, 0.0, 0.0)

	screenVAO:DrawArrays(GL_TRIANGLES, 3)
	gradeShader:Deactivate()

	for i = 0, 3 do
		glTexture(i, false)
	end
	glBlending(true)
	glDepthTest(true)
	glDepthMask(true)
end
