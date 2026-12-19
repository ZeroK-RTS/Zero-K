--------------------------------------------------------------------------------
-- Color Grading (GL4)
--
-- Lightweight single-pass tone and color grading widget running in DrawWorld()
-- right after terrain, units, and deferred lights, and BEFORE healthbars,
-- tactical overlays, bloom, CAS sharpen, and Chili UI.
--
-- Counteracts flat/washed-out map ambient lighting with an asymmetric tone
-- curve (deepens shadows while protecting bright armor and team colors), subtle
-- cool-shadow / warm-sun balance, smart vibrance, and emissive protection.
--------------------------------------------------------------------------------

local widgetName = "Color Grading"
function widget:GetInfo()
	return {
		name      = widgetName,
		version   = 1.0,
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
-- Presets & State
--------------------------------------------------------------------------------
local PRESETS = {
	[1] = { -- Subtle
		shadowContrast   = 1.20,
		highlightGain    = 1.02,
		shadowDepth      = 0.35,
		splitTone        = 0.40,
		vibrance         = 0.08,
		shoulderStrength = 0.60,
		emitBoost        = 0.15,
		highlightDesat   = 0.14,
	},
	[2] = { -- Balanced (Default)
		shadowContrast   = 1.36,
		highlightGain    = 1.04,
		shadowDepth      = 0.65,
		splitTone        = 0.65,
		vibrance         = 0.12,
		shoulderStrength = 0.80,
		emitBoost        = 0.25,
		highlightDesat   = 0.22,
	},
	[3] = { -- Rich
		shadowContrast   = 1.50,
		highlightGain    = 1.07,
		shadowDepth      = 0.90,
		splitTone        = 0.85,
		vibrance         = 0.16,
		shoulderStrength = 0.95,
		emitBoost        = 0.35,
		highlightDesat   = 0.26,
	},
}

local cfgEnabled          = true
local cfgShadowContrast   = PRESETS[2].shadowContrast
local cfgHighlightGain    = PRESETS[2].highlightGain
local cfgShadowDepth      = PRESETS[2].shadowDepth
local cfgSplitTone        = PRESETS[2].splitTone
local cfgVibrance         = PRESETS[2].vibrance
local cfgShoulderStrength = PRESETS[2].shoulderStrength
local cfgEmitBoost        = PRESETS[2].emitBoost
local cfgHighlightDesat   = PRESETS[2].highlightDesat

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

local function ApplyPreset(idx)
	local p = PRESETS[idx] or PRESETS[2]
	cfgShadowContrast   = p.shadowContrast
	cfgHighlightGain    = p.highlightGain
	cfgShadowDepth      = p.shadowDepth
	cfgSplitTone        = p.splitTone
	cfgVibrance         = p.vibrance
	cfgShoulderStrength = p.shoulderStrength
	cfgEmitBoost        = p.emitBoost
	cfgHighlightDesat   = p.highlightDesat
	if options.grade_preset    then options.grade_preset.value    = idx end
	if options.shadow_contrast then options.shadow_contrast.value = cfgShadowContrast end
	if options.highlight_gain  then options.highlight_gain.value  = cfgHighlightGain end
	if options.split_tone      then options.split_tone.value      = cfgSplitTone end
	if options.vibrance        then options.vibrance.value        = cfgVibrance end
end

--------------------------------------------------------------------------------
-- Menu Options (Settings -> Graphics -> Effects -> Color Grading)
--------------------------------------------------------------------------------
options_path = 'Settings/Graphics/Effects/Color Grading'
options_order = { 'enable_color_grading', 'grade_preset', 'shadow_contrast', 'highlight_gain', 'split_tone', 'vibrance' }
options = {
	enable_color_grading = {
		name  = 'Enable Color Grading',
		desc  = 'Deepens washed-out shadows and improves contrast and color balance across terrain and units (UI is unaffected).',
		type  = 'bool',
		value = true,
		noHotkey = true,
		OnChange = function(self)
			ApplyEnabledState(self.value)
		end,
	},
	grade_preset = {
		name  = 'Preset',
		type  = 'radioButton',
		value = 2,
		noHotkey = true,
		items = {
			{ key = 1, name = 'Subtle' },
			{ key = 2, name = 'Balanced (Default)' },
			{ key = 3, name = 'Rich' },
		},
		OnChange = function(self)
			ApplyPreset(self.value)
		end,
	},
	shadow_contrast = {
		name = 'Shadow Contrast',
		desc = 'Deepens flat ambient shadows while keeping dark units readable.',
		type = 'number',
		value = cfgShadowContrast,
		min = 1.0, max = 1.65, step = 0.02,
		noHotkey = true,
		OnChange = function(self) cfgShadowContrast = self.value end,
	},
	highlight_gain = {
		name = 'Highlight Brightness',
		desc = 'Controls sunlit armor and bright surface punch.',
		type = 'number',
		value = cfgHighlightGain,
		min = 0.90, max = 1.20, step = 0.01,
		noHotkey = true,
		OnChange = function(self) cfgHighlightGain = self.value end,
	},
	split_tone = {
		name = 'Cool Shadow / Warm Sun Balance',
		type = 'number',
		value = cfgSplitTone,
		min = 0.0, max = 1.2, step = 0.05,
		noHotkey = true,
		OnChange = function(self) cfgSplitTone = self.value end,
	},
	vibrance = {
		name = 'Vibrance',
		type = 'number',
		value = cfgVibrance,
		min = -0.2, max = 0.35, step = 0.02,
		noHotkey = true,
		OnChange = function(self) cfgVibrance = self.value end,
	},
}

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
	cfgEnabled = options.enable_color_grading.value and true or false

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
	gradeShader:SetUniform("uGradeParams", cfgShadowContrast, cfgHighlightGain, cfgShadowDepth, cfgSplitTone)
	gradeShader:SetUniform("uToneParams", cfgVibrance, cfgShoulderStrength, cfgEmitBoost, cfgHighlightDesat)

	screenVAO:DrawArrays(GL_TRIANGLES, 3)
	gradeShader:Deactivate()

	for i = 0, 3 do
		glTexture(i, false)
	end
	glBlending(true)
	glDepthTest(true)
	glDepthMask(true)
end
