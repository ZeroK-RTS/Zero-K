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
-- By default ("Map Default"), uses per-map defaults from MapSettingsOverride /
-- mapconfig/extraMapSettings.lua when present, falling back to Global Default.
-- Any user selection (Off, Global Default, or Custom slider edits) overrides
-- map defaults immediately.
--------------------------------------------------------------------------------

local widgetName = "Color Grading"
function widget:GetInfo()
	return {
		name      = widgetName,
		version   = 1.4,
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
-- Parameter Specs, Defaults & State
--------------------------------------------------------------------------------
local PRESET_OFF            = defs.PRESET_OFF
local PRESET_MAP_DEFAULT    = defs.PRESET_MAP_DEFAULT
local PRESET_GLOBAL_DEFAULT = defs.PRESET_GLOBAL_DEFAULT
local PRESET_CUSTOM         = defs.PRESET_CUSTOM
local PARAM_SPECS           = defs.PARAM_SPECS
local SPEC_BY_KEY           = defs.SPEC_BY_KEY
local GLOBAL_DEFAULT        = defs.GLOBAL_DEFAULT
local Clamp                 = defs.Clamp
local ClampAndSnap          = defs.ClampAndSnap

local EPS = 1e-4

local function CopyTable(src)
	local dst = {}
	for k, v in pairs(src) do
		dst[k] = v
	end
	return dst
end

local cfgPreset = PRESET_MAP_DEFAULT
local cfgEnabled = true
local cfg = CopyTable(GLOBAL_DEFAULT) -- active shader & slider values
local mapDefaults = nil               -- per-map defaults (nil when map defines none)
local mapDefaultSource = nil
local mapDefaultCount = 0
local applyingPreset = false
local remakingMenu = false

local initialized = false
local deferredReady = false
local vsx, vsy, vpx, vpy = 0, 0, 0, 0
local sceneTex = nil
local gradeShader = nil
local screenVAO = nil

local function GetResolvedMapValue(key)
	if mapDefaults and mapDefaults[key] ~= nil then
		return mapDefaults[key]
	end
	return GLOBAL_DEFAULT[key]
end

local GREY_PREFIX = "\255\145\145\145"
local GREY_SUFFIX = "\008"

local function FormatDisabledLabel(text)
	if not cfgEnabled then
		return GREY_PREFIX .. text .. GREY_SUFFIX
	end
	return text
end

local function FormatMapPresetLabel()
	if mapDefaultCount > 0 then
		return "Map Default"
	end
	return GREY_PREFIX .. "Map Default (Unavailable)" .. GREY_SUFFIX
end

local function SyncMenuLabels()
	local changed = false
	local presetOpt = options and options.grade_preset
	if presetOpt and presetOpt.items then
		local newMapLabel = FormatMapPresetLabel()
		for i = 1, #presetOpt.items do
			local item = presetOpt.items[i]
			if item.key == PRESET_MAP_DEFAULT then
				if item.name ~= newMapLabel then
					item.name = newMapLabel
					changed = true
				end
				break
			end
		end
	end
	if options then
		local terrainHeader = options.terrain_header
		if terrainHeader then
			local newText = FormatDisabledLabel("Terrain")
			if terrainHeader.value ~= newText or terrainHeader.name ~= newText then
				terrainHeader.value = newText
				terrainHeader.name = newText
				changed = true
			end
		end
		local modelHeader = options.model_header
		if modelHeader then
			local newText = FormatDisabledLabel("Units & Features")
			if modelHeader.value ~= newText or modelHeader.name ~= newText then
				modelHeader.value = newText
				modelHeader.name = newText
				changed = true
			end
		end
		for i = 1, #PARAM_SPECS do
			local spec = PARAM_SPECS[i]
			local opt = options[spec.optKey]
			if opt then
				local newLabel = FormatDisabledLabel(spec.label)
				if opt.name ~= newLabel then
					opt.name = newLabel
					changed = true
				end
			end
		end
	end
	return changed
end

local function RemakeMenuSafe()
	if initialized and not remakingMenu and WG and WG.RemakeEpicMenu then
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

local function ApplyValuesFromResolver(resolverFn)
	local slidersChanged = false
	for i = 1, #PARAM_SPECS do
		local spec = PARAM_SPECS[i]
		local val = resolverFn(spec.key)
		if mathAbs(cfg[spec.key] - val) > EPS then
			slidersChanged = true
		end
		cfg[spec.key] = val
		if options[spec.optKey] then
			if mathAbs((options[spec.optKey].value or 0) - val) > EPS then
				slidersChanged = true
			end
			options[spec.optKey].value = val
		end
	end
	return slidersChanged
end

local function SyncDisplayedPreset()
	if not (options and options.grade_preset) then return false end
	local displayVal = cfgPreset
	if cfgPreset == PRESET_MAP_DEFAULT and mapDefaultCount <= 0 then
		displayVal = PRESET_GLOBAL_DEFAULT
	end
	if options.grade_preset.value ~= displayVal then
		options.grade_preset.value = displayVal
		return true
	end
	return false
end

local function ApplyPreset(presetKey, allowRemake)
	if applyingPreset then return end
	applyingPreset = true

	local presetChanged = (cfgPreset ~= presetKey)
	local slidersChanged = false
	if presetKey == PRESET_OFF then
		cfgPreset = PRESET_OFF
		if options.grade_preset then
			options.grade_preset.value = PRESET_OFF
		end
		ApplyEnabledState(false)
	elseif presetKey == PRESET_MAP_DEFAULT then
		cfgPreset = PRESET_MAP_DEFAULT
		slidersChanged = ApplyValuesFromResolver(GetResolvedMapValue)
		ApplyEnabledState(true)
	elseif presetKey == PRESET_GLOBAL_DEFAULT then
		cfgPreset = PRESET_GLOBAL_DEFAULT
		slidersChanged = ApplyValuesFromResolver(function(k) return GLOBAL_DEFAULT[k] end)
		if options.grade_preset then
			options.grade_preset.value = PRESET_GLOBAL_DEFAULT
		end
		ApplyEnabledState(true)
	else
		cfgPreset = PRESET_CUSTOM
		if options.grade_preset then
			options.grade_preset.value = PRESET_CUSTOM
		end
		ApplyEnabledState(true)
	end

	local displayChanged = SyncDisplayedPreset()
	local labelsChanged = SyncMenuLabels()

	-- EpicMenu redraws radioButton menus before calling OnChange, so rebuild the
	-- submenu after updating slider values, selection, or labels so visuals snap.
	if allowRemake ~= false and (presetChanged or displayChanged or slidersChanged or labelsChanged) then
		RemakeMenuSafe()
	end

	applyingPreset = false
end

local function SetParam(key, value)
	local spec = SPEC_BY_KEY[key]
	if not spec or type(value) ~= "number" then return end
	local snapped = ClampAndSnap(value, spec)

	-- Ignore no-op OnChange calls fired by Chili Trackbar:New() during EpicMenu rebuilds.
	-- Compare against the snapped current value so non-step map floats never flip Map Default -> Custom.
	if mathAbs(snapped - ClampAndSnap(cfg[key], spec)) <= EPS then
		return
	end

	cfg[key] = snapped
	if options[spec.optKey] then
		options[spec.optKey].value = snapped
	end

	if initialized and not applyingPreset then
		local presetChanged = (cfgPreset ~= PRESET_CUSTOM)
		cfgPreset = PRESET_CUSTOM
		if not cfgEnabled then
			ApplyEnabledState(true)
		end
		if presetChanged then
			-- Persist Custom mode and all current slider values into EpicMenu's config table
			applyingPreset = true
			for i = 1, #PARAM_SPECS do
				local s = PARAM_SPECS[i]
				local o = options[s.optKey]
				if o and o.OnChange then
					o.OnChange({ value = cfg[s.key] })
				end
			end
			SyncMenuLabels()
			if options.grade_preset and options.grade_preset.OnChange then
				options.grade_preset.OnChange({ value = PRESET_CUSTOM })
			elseif options.grade_preset then
				options.grade_preset.value = PRESET_CUSTOM
			end
			applyingPreset = false
		else
			if SyncMenuLabels() then
				RemakeMenuSafe()
			end
		end
	end
end

--------------------------------------------------------------------------------
-- WG Per-Map Defaults API
--------------------------------------------------------------------------------
local function ClearMapDefaults()
	local hadDefaults = (mapDefaultCount > 0 or mapDefaults ~= nil)
	mapDefaults = nil
	mapDefaultSource = nil
	mapDefaultCount = 0
	if not hadDefaults then
		return
	end
	local slidersChanged = false
	if cfgPreset == PRESET_MAP_DEFAULT then
		slidersChanged = ApplyValuesFromResolver(GetResolvedMapValue)
	end
	local displayChanged = SyncDisplayedPreset()
	local labelsChanged = SyncMenuLabels()
	if displayChanged or slidersChanged or labelsChanged then
		RemakeMenuSafe()
	end
end

local function SetMapDefaults(params, source, activatePreview)
	if type(params) ~= "table" then
		ClearMapDefaults()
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
		ClearMapDefaults()
		return
	end
	mapDefaults = filtered
	mapDefaultSource = (type(source) == "string" and source ~= "") and source or "map config"
	mapDefaultCount = count

	if activatePreview and cfgPreset ~= PRESET_MAP_DEFAULT then
		ApplyPreset(PRESET_MAP_DEFAULT, true)
		return
	end

	local slidersChanged = false
	if cfgPreset == PRESET_MAP_DEFAULT then
		slidersChanged = ApplyValuesFromResolver(GetResolvedMapValue)
	end
	local displayChanged = SyncDisplayedPreset()
	local labelsChanged = SyncMenuLabels()
	if displayChanged or slidersChanged or labelsChanged then
		RemakeMenuSafe()
	end
end

local function HasMapDefaults()
	return mapDefaultCount > 0, mapDefaultSource, mapDefaultCount
end

local function GetMapDefaults()
	return mapDefaults and CopyTable(mapDefaults) or nil
end

local function GetActiveParams()
	return CopyTable(cfg)
end

local function GetGlobalDefaults()
	return CopyTable(GLOBAL_DEFAULT)
end

local function GetParamSpecs()
	return PARAM_SPECS
end

local colorGradingAPI = {
	SetMapDefaults    = SetMapDefaults,
	ClearMapDefaults  = ClearMapDefaults,
	HasMapDefaults    = HasMapDefaults,
	GetMapDefaults    = GetMapDefaults,
	-- Compatibility aliases
	SetMapOverride    = SetMapDefaults,
	ClearMapOverride  = ClearMapDefaults,
	HasMapOverride    = HasMapDefaults,
	GetMapOverride    = GetMapDefaults,
	GetParams         = GetActiveParams,
	GetGlobalDefaults = GetGlobalDefaults,
	GetDefaultParams  = GetGlobalDefaults,
	GetParamSpecs     = GetParamSpecs,
	GetMode           = function() return cfgPreset end,
	SetMode           = function(mode) ApplyPreset(mode, true) end,
}

--------------------------------------------------------------------------------
-- Menu Options (Settings -> Graphics -> Effects -> Color Grading)
--------------------------------------------------------------------------------
options_path = 'Settings/Graphics/Effects/Color Grading'
options_order = { 'grade_preset' }
options = {
	grade_preset = {
		name  = '',
		desc  = 'Map Default uses this map\'s color grading if provided (otherwise Global Default). Selecting Global Default, Off, or editing sliders overrides map defaults. Reset returns to Map Default.',
		type  = 'radioButton',
		value = PRESET_MAP_DEFAULT,
		noHotkey = true,
		items = {
			{ key = PRESET_OFF,            name = 'Off',                  desc = 'Disables Color Grading.' },
			{ key = PRESET_MAP_DEFAULT,    name = FormatMapPresetLabel(), desc = 'Uses this map\'s color grading defaults when available, otherwise falls back to Global Default.' },
			{ key = PRESET_GLOBAL_DEFAULT, name = 'Global Default',       desc = 'Uses Zero-K\'s global defaults, ignoring any map-specific defaults.' },
			{ key = PRESET_CUSTOM,         name = 'Custom',               desc = 'Uses your custom slider values below, overriding map and global defaults.' },
		},
		OnChange = function(self)
			ApplyPreset(self.value, true)
		end,
	},
	terrain_header = {
		name     = 'Terrain',
		value    = 'Terrain',
		type     = 'label',
		advanced = true,
		noSave   = true,
	},
	model_header = {
		name     = 'Units & Features',
		value    = 'Units & Features',
		type     = 'label',
		advanced = true,
		noSave   = true,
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
		ignoreReset = true, -- Mode radioButton handles Reset cleanly (back to Map Default)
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

	-- Sync saved mode (fall back to Map Default for unrecognized/removed values)
	local savedPreset = options.grade_preset and options.grade_preset.value
	if savedPreset == PRESET_OFF or savedPreset == PRESET_MAP_DEFAULT or savedPreset == PRESET_GLOBAL_DEFAULT or savedPreset == PRESET_CUSTOM then
		cfgPreset = savedPreset
	else
		cfgPreset = PRESET_MAP_DEFAULT
		if options.grade_preset then
			options.grade_preset.value = PRESET_MAP_DEFAULT
		end
	end

	-- Pull any per-map defaults already loaded by Sun and Atmosphere Handler
	if WG.GetMapColorGradingOverride then
		local mapConf, mapSrc = WG.GetMapColorGradingOverride()
		if type(mapConf) == "table" then
			local filtered = {}
			local count = 0
			for i = 1, #PARAM_SPECS do
				local spec = PARAM_SPECS[i]
				local v = mapConf[spec.key]
				if type(v) == "number" then
					filtered[spec.key] = Clamp(v, spec)
					count = count + 1
				end
			end
			if count > 0 then
				mapDefaults = filtered
				mapDefaultSource = (type(mapSrc) == "string" and mapSrc ~= "") and mapSrc or "map config"
				mapDefaultCount = count
			end
		end
	end

	-- Resolve active slider values cleanly per mode so one map's defaults never leak onto another
	if cfgPreset == PRESET_MAP_DEFAULT then
		ApplyValuesFromResolver(GetResolvedMapValue)
	elseif cfgPreset == PRESET_GLOBAL_DEFAULT then
		ApplyValuesFromResolver(function(k) return GLOBAL_DEFAULT[k] end)
	else
		for i = 1, #PARAM_SPECS do
			local spec = PARAM_SPECS[i]
			local opt = options[spec.optKey]
			if opt and type(opt.value) == "number" then
				cfg[spec.key] = ClampAndSnap(opt.value, spec)
			end
		end
	end

	cfgEnabled = (cfgPreset ~= PRESET_OFF)
	SyncDisplayedPreset()
	SyncMenuLabels()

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
