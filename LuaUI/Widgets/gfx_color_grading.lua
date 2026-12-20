--------------------------------------------------------------------------------
-- Color Grading (GL4)
--
-- Lightweight single-pass tone and color grading widget running in DrawWorld()
-- right after terrain, units, and deferred lights, and BEFORE healthbars,
-- tactical overlays, bloom, CAS sharpen, and Chili UI.
--
-- Counteracts flat/washed-out map ambient lighting with an asymmetric tone
-- curve (deepens shadows while protecting bright armor and dark units), subtle
-- cool-shadow / warm-sun balance, smart vibrance, and emissive protection.
--------------------------------------------------------------------------------

local widgetName = "Color Grading"
function widget:GetInfo()
	return {
		name      = widgetName,
		version   = 1.1,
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

--------------------------------------------------------------------------------
-- Parameter Specs, Presets & State
--------------------------------------------------------------------------------
local PRESET_OFF      = 0
local PRESET_BALANCED = 1
local PRESET_STRONG   = 2
local PRESET_CUSTOM   = 3

local PARAM_SPECS = {
	{ key = "shadowContrast",     optKey = "shadow_contrast",      label = "Shadow Contrast",      desc = "Deepens flat ambient shadows while keeping midtones controlled.",                     min = 1.00,  max = 1.65, step = 0.02 },
	{ key = "shadowDepth",        optKey = "shadow_depth",         label = "Shadow Depth",         desc = "Extra darkening in the lifted mid-shadow band (0.03..0.22 linear).",                  min = 0.00,  max = 1.00, step = 0.05 },
	{ key = "unitDarkProtection", optKey = "unit_dark_protection", label = "Unit Dark Protection", desc = "Softens shadow darkening specifically on unit models so dark armor stays readable.",  min = 0.00,  max = 1.00, step = 0.05 },
	{ key = "darkFloor",          optKey = "dark_floor",           label = "Dark Floor",           desc = "Minimum fraction of original luminance retained in deep shadows.",                    min = 0.20,  max = 0.80, step = 0.02 },
	{ key = "highlightGain",      optKey = "highlight_gain",       label = "Highlight Brightness", desc = "Controls sunlit armor and bright surface punch.",                                     min = 0.90,  max = 1.20, step = 0.01 },
	{ key = "shoulderStrength",   optKey = "shoulder_strength",    label = "Highlight Roll-off",   desc = "Softly compresses bright peaks to prevent flat white clipping.",                      min = 0.00,  max = 1.00, step = 0.05 },
	{ key = "highlightDesat",     optKey = "highlight_desat",      label = "Highlight Desat",      desc = "Slightly desaturates very bright sunlit armor so curved bevels show shading.",        min = 0.00,  max = 0.40, step = 0.02 },
	{ key = "splitTone",          optKey = "split_tone",           label = "Cool/Warm Split Tone", desc = "Cooler shadows and warmer sunlight to counter muddy ambient haze.",                   min = 0.00,  max = 1.20, step = 0.05 },
	{ key = "vibrance",           optKey = "vibrance",             label = "Vibrance",             desc = "Enriches muted terrain without oversaturating bright team colors.",                   min = -0.20, max = 0.35, step = 0.02 },
	{ key = "emitBoost",          optKey = "emit_boost",           label = "Emissive Boost",       desc = "Boosts unit glowing cores, visors, and lamps.",                                       min = 0.00,  max = 0.60, step = 0.05 },
}

local SPEC_BY_KEY = {}
for i = 1, #PARAM_SPECS do
	SPEC_BY_KEY[PARAM_SPECS[i].key] = PARAM_SPECS[i]
end

local PRESETS = {
	[PRESET_BALANCED] = { -- Balanced (Default)
		shadowContrast     = 1.30,
		shadowDepth        = 0.55,
		unitDarkProtection = 0.35,
		darkFloor          = 0.38,
		highlightGain      = 1.04,
		shoulderStrength   = 0.80,
		highlightDesat     = 0.22,
		splitTone          = 0.60,
		vibrance           = 0.12,
		emitBoost          = 0.25,
	},
	[PRESET_STRONG] = { -- Strong
		shadowContrast     = 1.48,
		shadowDepth        = 0.85,
		unitDarkProtection = 0.20,
		darkFloor          = 0.32,
		highlightGain      = 1.07,
		shoulderStrength   = 0.95,
		highlightDesat     = 0.26,
		splitTone          = 0.85,
		vibrance           = 0.16,
		emitBoost          = 0.35,
	},
}

local function CopyTable(src)
	local dst = {}
	for k, v in pairs(src) do
		dst[k] = v
	end
	return dst
end

local function Clamp(v, lo, hi)
	if v < lo then return lo end
	if v > hi then return hi end
	return v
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
			cfg[spec.key] = p[spec.key]
			if options[spec.optKey] then
				options[spec.optKey].value = p[spec.key]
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

	applyingPreset = false
end

local function SetParam(key, value)
	local spec = SPEC_BY_KEY[key]
	if not spec or type(value) ~= "number" then return end
	local clamped = Clamp(value, spec.min, spec.max)
	cfg[key] = clamped
	if options[spec.optKey] then
		options[spec.optKey].value = clamped
	end
	if not applyingPreset then
		cfgPreset = PRESET_CUSTOM
		if options.grade_preset then
			options.grade_preset.value = PRESET_CUSTOM
		end
		if not cfgEnabled then
			ApplyEnabledState(true)
		end
	end
end

local function FormatLuaSnippet()
	local lines = { "{" }
	for i = 1, #PARAM_SPECS do
		local spec = PARAM_SPECS[i]
		lines[#lines + 1] = string.format("\t%-18s = %.2f,", spec.key, cfg[spec.key] or 0)
	end
	lines[#lines + 1] = "}"
	return table.concat(lines, "\n")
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
}

for i = 1, #PARAM_SPECS do
	local spec = PARAM_SPECS[i]
	options_order[#options_order + 1] = spec.optKey
	options[spec.optKey] = {
		name  = spec.label,
		desc  = spec.desc,
		type  = 'number',
		value = cfg[spec.key],
		min   = spec.min,
		max   = spec.max,
		step  = spec.step,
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
			cfg[spec.key] = Clamp(opt.value, spec.min, spec.max)
		end
	end

	cfgEnabled = (cfgPreset ~= PRESET_OFF)

	-- Shared API for LuaUI/Widgets/dbg_color_grading_tuner.lua
	WG.ColorGrading = {
		PARAM_SPECS     = PARAM_SPECS,
		PRESET_OFF      = PRESET_OFF,
		PRESET_BALANCED = PRESET_BALANCED,
		PRESET_STRONG   = PRESET_STRONG,
		PRESET_CUSTOM   = PRESET_CUSTOM,
		GetState = function()
			return {
				enabled = cfgEnabled,
				preset  = cfgPreset,
				params  = CopyTable(cfg),
			}
		end,
		ApplyPreset      = ApplyPreset,
		SetParam         = SetParam,
		FormatLuaSnippet = FormatLuaSnippet,
	}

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
	WG.ColorGrading = nil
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
	gradeShader:SetUniform("uGradeParams", cfg.shadowContrast, cfg.highlightGain, cfg.shadowDepth, cfg.splitTone)
	gradeShader:SetUniform("uToneParams", cfg.vibrance, cfg.shoulderStrength, cfg.emitBoost, cfg.highlightDesat)
	gradeShader:SetUniform("uUnitParams", cfg.darkFloor, cfg.unitDarkProtection, 0.0, 0.0)

	screenVAO:DrawArrays(GL_TRIANGLES, 3)
	gradeShader:Deactivate()

	for i = 0, 3 do
		glTexture(i, false)
	end
	glBlending(true)
	glDepthTest(true)
	glDepthMask(true)
end
