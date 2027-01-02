--------------------------------------------------------------------------------
-- Shared Color Grading Parameter Definitions & Defaults
--
-- Used by both LuaUI/Widgets/gfx_color_grading.lua (player menu & shader)
-- and LuaUI/Widgets/gfx_sun_and_atmosphere.lua (per-map defaults editor under
-- Settings/Graphics/Sun, Fog & Water/Color Grading).
--------------------------------------------------------------------------------

local mathFloor = math.floor

local PRESET_OFF            = 0
local PRESET_MAP_DEFAULT    = 1
local PRESET_GLOBAL_DEFAULT = 2
local PRESET_CUSTOM         = 3

local PARAM_SPECS = {
	-- Terrain
	{ section = "terrain", key = "terrainShadowContrast",   optKey = "terrain_shadow_contrast",   label = "Shadow Contrast",      desc = "Deepens flat ambient terrain shadows while keeping midtones controlled.",            min = 1.00,  max = 1.60, step = 0.02 },
	{ section = "terrain", key = "terrainShadowDepth",      optKey = "terrain_shadow_depth",      label = "Shadow Depth",         desc = "Extra darkening in the lifted mid-shadow band on terrain.",                         min = 0.00,  max = 1.00, step = 0.05 },
	{ section = "terrain", key = "terrainDarkFloor",        optKey = "terrain_dark_floor",        label = "Dark Floor",           desc = "Minimum fraction of original luminance retained in deep terrain shadows.",          min = 0.20,  max = 0.80, step = 0.05 },
	{ section = "terrain", key = "terrainHighlightGain",    optKey = "terrain_highlight_gain",    label = "Highlight Brightness", desc = "Controls sunlit terrain brightness.",                                               min = 0.90,  max = 1.20, step = 0.01 },
	{ section = "terrain", key = "terrainShoulderStrength", optKey = "terrain_shoulder_strength", label = "Highlight Roll-off",   desc = "Softly compresses bright terrain peaks to prevent flat clipping.",                  min = 0.00,  max = 1.00, step = 0.05 },
	{ section = "terrain", key = "terrainSplitTone",        optKey = "terrain_split_tone",        label = "Cool/Warm Split Tone", desc = "Cooler shadows and warmer sunlight on terrain to counter muddy ambient haze.",      min = 0.00,  max = 1.20, step = 0.05 },
	{ section = "terrain", key = "terrainVibrance",         optKey = "terrain_vibrance",          label = "Vibrance",             desc = "Enriches muted terrain without oversaturating bright colors.",                      min = -0.20, max = 0.36, step = 0.02 },

	-- Units & Features
	{ section = "model",   key = "modelShadowContrast",     optKey = "model_shadow_contrast",     label = "Shadow Contrast",      desc = "Deepens shadows on units and features while keeping armor readable.",               min = 1.00,  max = 1.60, step = 0.02 },
	{ section = "model",   key = "modelShadowDepth",        optKey = "model_shadow_depth",        label = "Shadow Depth",         desc = "Extra darkening in the lifted mid-shadow band on units and features.",              min = 0.00,  max = 1.00, step = 0.05 },
	{ section = "model",   key = "modelDarkFloor",          optKey = "model_dark_floor",          label = "Dark Floor",           desc = "Minimum fraction of original luminance retained on dark unit armor.",               min = 0.20,  max = 0.80, step = 0.05 },
	{ section = "model",   key = "modelHighlightGain",      optKey = "model_highlight_gain",      label = "Highlight Brightness", desc = "Controls sunlit unit armor and bright surface punch.",                              min = 0.90,  max = 1.20, step = 0.01 },
	{ section = "model",   key = "modelShoulderStrength",   optKey = "model_shoulder_strength",   label = "Highlight Roll-off",   desc = "Softly compresses bright armor peaks to prevent flat white clipping.",              min = 0.00,  max = 1.00, step = 0.05 },
	{ section = "model",   key = "modelHighlightDesat",     optKey = "model_highlight_desat",     label = "Highlight Desat",      desc = "Slightly desaturates very bright sunlit armor so curved bevels show shading.",      min = 0.00,  max = 0.40, step = 0.02 },
	{ section = "model",   key = "modelSplitTone",          optKey = "model_split_tone",          label = "Cool/Warm Split Tone", desc = "Cooler shadows and warmer sunlight on units and features.",                         min = 0.00,  max = 1.20, step = 0.05 },
	{ section = "model",   key = "modelVibrance",           optKey = "model_vibrance",            label = "Vibrance",             desc = "Enriches unit colors without oversaturating bright team colors.",                   min = -0.20, max = 0.36, step = 0.02 },
	{ section = "model",   key = "modelEmitBoost",          optKey = "model_emit_boost",          label = "Emissive Boost",       desc = "Boosts unit glowing cores, visors, and lamps.",                                     min = 0.00,  max = 0.60, step = 0.05 },
}

local SPEC_BY_KEY = {}
for i = 1, #PARAM_SPECS do
	SPEC_BY_KEY[PARAM_SPECS[i].key] = PARAM_SPECS[i]
end

-- Built-in global defaults (exact multiples of each slider's step to match Chili Trackbar snapping).
local GLOBAL_DEFAULT = {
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
}

local function Clamp(v, spec)
	if v < spec.min then return spec.min end
	if v > spec.max then return spec.max end
	return v
end

local function ClampAndSnap(v, spec)
	if spec.step and spec.step > 0 then
		v = mathFloor((v / spec.step) + 0.5) * spec.step
	end
	return Clamp(v, spec)
end

return {
	PRESET_OFF            = PRESET_OFF,
	PRESET_MAP_DEFAULT    = PRESET_MAP_DEFAULT,
	PRESET_GLOBAL_DEFAULT = PRESET_GLOBAL_DEFAULT,
	PRESET_CUSTOM         = PRESET_CUSTOM,
	PARAM_SPECS           = PARAM_SPECS,
	SPEC_BY_KEY           = SPEC_BY_KEY,
	GLOBAL_DEFAULT        = GLOBAL_DEFAULT,
	Clamp                 = Clamp,
	ClampAndSnap          = ClampAndSnap,
}
