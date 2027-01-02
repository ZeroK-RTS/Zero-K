--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function widget:GetInfo()
	return {
		name      = "Sun and Atmosphere Handler",
		desc      = "Overrides sun and atmosphere for maps with poor settings",
		author    = "GoogleFrog",
		date      = "June 8, 2016",
		license   = "GNU GPL, v2 or later",
		layer     = 100000000,
		enabled   = true --  loaded by default?
	}
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local sunPath          = 'Settings/Graphics/Sun, Fog & Water/Sun'
local fogPath          = 'Settings/Graphics/Sun, Fog & Water/Fog'
local waterpath        = 'Settings/Graphics/Sun, Fog & Water/Water'
local colorGradingPath = 'Settings/Graphics/Sun, Fog & Water/Color Grading'

local colorGradingDefs = VFS.Include("LuaUI/Configs/color_grading_defs.lua", nil, VFS.GAME)

local OVERRIDE_DIR    = LUAUI_DIRNAME .. 'Configs/MapSettingsOverride/'
local MAP_FILE        = (Game.mapName or "") .. ".lua"
local MAPSIDE_FILE    = "mapconfig/extraMapSettings.lua"

local OVERRIDE_FILE        = OVERRIDE_DIR .. MAP_FILE
local GAME_OVERRIDE_CONFIG = VFS.FileExists(OVERRIDE_FILE) and VFS.Include(OVERRIDE_FILE) or false
local MAPSIDE_CONFIG       = VFS.FileExists(MAPSIDE_FILE) and VFS.Include(MAPSIDE_FILE) or false
local OVERRIDE_CONFIG      = GAME_OVERRIDE_CONFIG or MAPSIDE_CONFIG

local sunSettingsList = {}
local waterSettingsList = {}
local sunSettingsGetSunMap = {}

local defaultFog = {
	["fogStart"] = 0.99,
	["fogEnd"] = 1,
}

local initialized                 = false
local sunSettingsChanged          = false
local directionSettingsChanged    = false
local fogSettingsChanged          = false
local waterSettingsChanged        = false
local colorGradingSettingsChanged = false
local activeColorGrading          = nil
local activeColorGradingSource    = nil
local colorGradingSliderValues    = {}

local mapGroundShadowDensity
local mapModelShadowDensity
local unclampedGroundShadowDensity
local unclampedModelShadowDensity

local skip = {
	["enable_fog"] = true,
	["save_map_settings"] = true,
	["load_map_settings"] = true,
	["cg_terrain_header"] = true,
	["cg_model_header"] = true,
	["clear_color_grading_override"] = true,
}

local defaultWaterFixParams = {
	["ambientFactor"] = 0.8,
	["blurExponent"]= 1.8,
	["diffuseFactor"]= 1.15,
	["fresnelMin"]= 0.07,
	["surfaceAlpha"] = 0.32,
}

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Settings Updates

local function ResetWater()
	Spring.SendCommands("water 4")
end

local sunDir = 0
local sunPitch = math.pi*0.8
local forceUpdateTable = {
	["unitAmbientColor"] = {0, 0, 0},
	["unitDiffuseColor"] = {0, 0, 0},
	["unitSpecularColor"] = {0, 0, 0},
}

local function FullSunUpdate()
	local sunData = {}
	for i = 1, #sunSettingsList do
		local name = sunSettingsList[i]
		sunData[name] = options[name].value
	end
	Spring.SetSunLighting(forceUpdateTable) -- Unit colours don't always update when only one key changes.
	Spring.SetSunLighting(sunData)
end

local function SunDirectionFunc(newDir, newPitch)
	directionSettingsChanged = true
	sunDir = newDir or sunDir
	sunPitch = newPitch or sunPitch
	
	local sunX = math.cos(sunPitch)*math.cos(sunDir)
	local sunY = math.sin(sunPitch)
	local sunZ = math.cos(sunPitch)*math.sin(sunDir)
	
	Spring.SetSunDirection(sunX, sunY, sunZ)
	FullSunUpdate()
end

local function ResetSunDirection()
	SunDirectionFunc(options.sunDir.value, options.sunPitch.value)
end

local function GetSunDirection()
	local sx, sy, sz = gl.GetSun("pos")
	local dir = Spring.Utilities.Vector.Angle(sx, sz)
	
	-- Idk if GetSun is guranteed to return a unit
	local norm = Spring.Utilities.Vector.Dist3D(sx, sy, sz, 0, 0, 0)
	sx, sy, sz = sx/norm, sy/norm, sz/norm
	local pitch = math.asin(sy) or 1
	--Spring.Echo("SunVec", sx, sy, sz, pitch, dir)
	return pitch, dir
end

sunPitch, sunDir = GetSunDirection() -- Initialise defaults so they can be reset to.

local function UpdateSunValue(name, value)
	if name == "groundShadowDensity" then
		unclampedGroundShadowDensity = value
	elseif name == "modelShadowDensity" then
		unclampedModelShadowDensity = value
	end
	Spring.SetSunLighting({[name] = value}) -- For specularExponent, which isn't in sunSettingsList
	FullSunUpdate()
	sunSettingsChanged = true
end

local function UpdateFogValue(name, value)
	Spring.SetAtmosphere({[name] = value})
	fogSettingsChanged = true
end

local function FullWaterUpdate()
	local waterData = {}
	for i = 1, #waterSettingsList do
		local name = waterSettingsList[i]
		waterData[name] = options[name].value
	end
	Spring.SetWaterParams(waterData)
	ResetWater()
end

local function UpdateWaterValue(name, value)
	Spring.SetWaterParams({[name] = value})
	ResetWater()
	waterSettingsChanged = true
end

local function SyncColorGradingSliders(valuesTable)
	if not colorGradingDefs then
		return
	end
	local fallback = (WG.ColorGrading and WG.ColorGrading.GetDefaultParams and WG.ColorGrading.GetDefaultParams())
		or colorGradingDefs.PRESETS[colorGradingDefs.PRESET_BALANCED]
	local specs = colorGradingDefs.PARAM_SPECS
	for i = 1, #specs do
		local key = specs[i].key
		local val = (valuesTable and type(valuesTable[key]) == "number") and valuesTable[key] or fallback[key]
		if options[key] then
			options[key].value = val
		end
		colorGradingSliderValues[key] = val
	end
end

local function UpdateColorGradingValue(name, value)
	if type(value) ~= "number" then
		return
	end
	-- Ignore Chili Trackbar:New() no-op OnChange calls when opening or rebuilding the submenu.
	if colorGradingSliderValues[name] ~= nil and math.abs(value - colorGradingSliderValues[name]) <= 1e-4 then
		return
	end
	colorGradingSliderValues[name] = value
	colorGradingSettingsChanged = true
	if not activeColorGrading then
		activeColorGrading = {}
	end
	for k, v in pairs(colorGradingSliderValues) do
		if activeColorGrading[k] == nil then
			activeColorGrading[k] = v
		end
	end
	activeColorGrading[name] = value
	activeColorGradingSource = "Sun, Fog & Water"
	if WG.ColorGrading and WG.ColorGrading.SetMapOverride then
		WG.ColorGrading.SetMapOverride(activeColorGrading, activeColorGradingSource)
	end
end

local function ClearColorGradingOverride()
	colorGradingSettingsChanged = false
	activeColorGrading = nil
	activeColorGradingSource = nil
	if WG.ColorGrading and WG.ColorGrading.ClearMapOverride then
		WG.ColorGrading.ClearMapOverride()
	end
	SyncColorGradingSliders(nil)
	if WG.RemakeEpicMenu then
		WG.RemakeEpicMenu()
	end
end

local function ResolveConfiguredColorGrading()
	if GAME_OVERRIDE_CONFIG and type(GAME_OVERRIDE_CONFIG.colorGrading) == "table" then
		return GAME_OVERRIDE_CONFIG.colorGrading, "map settings override"
	end
	if MAPSIDE_CONFIG and type(MAPSIDE_CONFIG.colorGrading) == "table" then
		return MAPSIDE_CONFIG.colorGrading, "map config"
	end
	return nil, nil
end

local function GetSunMapSetting(thing, colType)
	if colType == "shadowDensity" then
		if thing == "unit" then
			return gl.GetSun(colType, thing)
		end
		return gl.GetSun(colType)
	end
	if thing == "unit" then
		local r, g, b = gl.GetSun(colType, thing)
		return {r, g, b, 1}
	end
	local r, g, b = gl.GetSun(colType)
	return {r, g, b, 1}
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local function GetOptionsTable(pathMatch, filter, whitelistFilter)
	-- Filter is either a blacklist of a whitelist
	local retTable = {}
	for i = 1, #options_order do
		local name = options_order[i]
		if (not skip[name]) and ((not filter) or (whitelistFilter and filter[name]) or ((not whitelistFilter) and (not filter[name]))) then
			local option = options[name]
			if option.path == pathMatch then
				retTable[name] = option.value
			end
		end
	end
	return retTable
end

local function SaveSettings()
	local writeTable = {
		fixDefaultWater      = options.override_water_with_default.value,
		defaultSunDir        = options.override_sun_direction.value,
		skipShadowDensityFix = options.skip_override_shadow_density.value,
		sun                  = sunSettingsChanged          and GetOptionsTable(sunPath, {sunDir = true, sunPitch = true}, false),
		direction            = directionSettingsChanged    and GetOptionsTable(sunPath, {sunDir = true, sunPitch = true}, true),
		fog                  = fogSettingsChanged          and GetOptionsTable(fogPath),
		water                = waterSettingsChanged        and GetOptionsTable(waterpath),
		colorGrading         = colorGradingSettingsChanged and GetOptionsTable(colorGradingPath),
	}
	if OVERRIDE_CONFIG and OVERRIDE_CONFIG.forceIsland ~= nil then
		writeTable.forceIsland = OVERRIDE_CONFIG.forceIsland
	end
	if writeTable.water and OVERRIDE_CONFIG and OVERRIDE_CONFIG.water then
		-- Preserve map settings without a menu control, such as normalTexture.
		for name, value in pairs(OVERRIDE_CONFIG.water) do
			if writeTable.water[name] == nil then
				writeTable.water[name] = value
			end
		end
	end
	if writeTable.colorGrading and OVERRIDE_CONFIG and type(OVERRIDE_CONFIG.colorGrading) == "table" then
		for name, value in pairs(OVERRIDE_CONFIG.colorGrading) do
			if writeTable.colorGrading[name] == nil then
				writeTable.colorGrading[name] = value
			end
		end
	end
	
	WG.SaveTable(writeTable, OVERRIDE_DIR, MAP_FILE, nil, {concise = true, prefixReturn = true, endOfFile = true})
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local function ResetWaterDefault()
	if options.override_water_with_default.value then
		FullWaterUpdate()
	end
	options.override_water_with_default.value = false
end

local function ApplyDefaultWaterFix()
	options.override_water_with_default.value = true
	Spring.SetWaterParams(defaultWaterFixParams)
	ResetWater()
end

local function ToggleDefaultWater(self)
	if self.value then
		ApplyDefaultWaterFix()
	else
		FullWaterUpdate()
	end
end

local function ApplyDefaultSunDir()
	options.override_sun_direction.value = true
	SunDirectionFunc(5.5, 0.75)
end

local function ToggleDefaultSunDir(self)
	if self.value then
		ApplyDefaultSunDir()
	else
		ResetSunDirection()
	end
end

local function ApplyShadowDensityAdjustment(markChanged)
	options.skip_override_shadow_density.value = false
	local ground = options.groundShadowDensity.value or 1
	local unit = options.modelShadowDensity.value or 1
	local clampedGround = math.min(ground, 0.75)
	local clampedUnit = math.min(clampedGround, unit)
	options.groundShadowDensity.value = clampedGround
	options.modelShadowDensity.value = clampedUnit
	if clampedGround ~= ground or clampedUnit ~= unit then
		FullSunUpdate()
		if markChanged then
			sunSettingsChanged = true
		end
	end
end

local function ToggleShadowDensityAdjustment(self)
	if self.value then
		if unclampedGroundShadowDensity then
			options.groundShadowDensity.value = unclampedGroundShadowDensity
		end
		if unclampedModelShadowDensity then
			options.modelShadowDensity.value = unclampedModelShadowDensity
		end
		FullSunUpdate()
	else
		ApplyShadowDensityAdjustment(true)
	end
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local function ReadSunFromMap(sunConf, dirConf)
	for i = 1, #sunSettingsList do
		local name = sunSettingsList[i]
		if not sunConf[name] then
			options[name].value = GetSunMapSetting(sunSettingsGetSunMap[name][1], sunSettingsGetSunMap[name][2])
		end
	end
	
	local pitch, dir = GetSunDirection()
	if not dirConf["sunPitch"] then
		options["sunPitch"].value = pitch
	end
	if not dirConf["sunDir"] then
		options["sunDir"].value = dir
	end
end

local function LoadSunAndFogSettings()
	local override = OVERRIDE_CONFIG or {}
	local sun = override.sun
	if sun then
		Spring.SetSunLighting(sun)
		sunSettingsChanged = true
		
		for name, value in pairs(sun) do
			if options[name] then
				options[name].value = value
			end
		end
	end
	
	local direction = override.direction
	if direction then
		SunDirectionFunc(direction.sunDir, direction.sunPitch)
		
		options["sunDir"].value = direction.sunDir
		options["sunPitch"].value = direction.sunPitch
	end
	ReadSunFromMap(sun or {}, direction or {})
	
	local fog = override.fog or defaultFog
	if fog then
		Spring.SetAtmosphere(fog)
		if override.fog then
			fogSettingsChanged = true
		end
		
		for name, value in pairs(fog) do
			if options[name] then
				options[name].value = value
			end
		end
	end

	local water = override.water
	if water then
		Spring.SetWaterParams(water)
		for name, value in pairs(water) do
			if options[name] and options[name].path == waterpath then
				options[name].value = value
			end
		end
		waterSettingsChanged = true
		ResetWater()
	end
	
	if override.fixDefaultWater then
		ApplyDefaultWaterFix()
	end
	if override.defaultSunDir then
		ApplyDefaultSunDir()
	end
	unclampedGroundShadowDensity = (sun and sun.groundShadowDensity) or mapGroundShadowDensity
	unclampedModelShadowDensity  = (sun and sun.modelShadowDensity)  or mapModelShadowDensity
	if override.skipShadowDensityFix then
		options.skip_override_shadow_density.value = true
	else
		ApplyShadowDensityAdjustment(false)
	end

	local cgConf, cgSource = ResolveConfiguredColorGrading()
	if cgConf then
		activeColorGrading = {}
		for k, v in pairs(cgConf) do
			if type(v) == "number" then
				activeColorGrading[k] = v
			end
		end
		activeColorGradingSource = cgSource
		colorGradingSettingsChanged = true
		SyncColorGradingSliders(activeColorGrading)
		if WG.ColorGrading and WG.ColorGrading.SetMapOverride then
			WG.ColorGrading.SetMapOverride(activeColorGrading, activeColorGradingSource)
		end
	else
		activeColorGrading = nil
		activeColorGradingSource = nil
		colorGradingSettingsChanged = false
		SyncColorGradingSliders(nil)
		if WG.ColorGrading and WG.ColorGrading.ClearMapOverride then
			WG.ColorGrading.ClearMapOverride()
		end
	end
end

local function LoadMinimapSettings()
	if (not OVERRIDE_CONFIG) or (not OVERRIDE_CONFIG.minimap) then
		return
	end
	local minimap = OVERRIDE_CONFIG.minimap
	Spring.Echo("Setting minimap brightness")
	Spring.SetSunLighting(minimap)
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local waterColorDefaults = {
	{name = "absorb",        val = {0, 0, 0, 1}},
	{name = "baseColor",     val = {0, 0, 0, 1}},
	{name = "minColor",      val = {0, 0, 0, 1}},
	{name = "planeColor",    val = {0, 0.4, 0, 1}},
	{name = "surfaceColor",  val = {0.75, 0.8, 0.85, 1}},
	{name = "diffuseColor",  val = {1, 1, 1, 1}},
	{name = "specularColor", val = { 0.8, 0.8, 0.8, 1}},
}
local waterNumberDefaults = {
	{name = "ambientFactor", val = 1.0, minVal = 0, maxVal = 3},
	{name = "diffuseFactor", val = 1.0, minVal = 0, maxVal = 3},
	{name = "specularFactor", val = 1.0, minVal = 0, maxVal = 3},
	{name = "specularPower", val = 20.0, minVal = 0, maxVal = 50},

	{name = "surfaceAlpha", val = 0.5, minVal = 0, maxVal = 1},

	{name = "fresnelMin", val = 0.2, minVal = 0, maxVal = 3},
	{name = "fresnelMax", val = 0.8, minVal = 0, maxVal = 3},
	{name = "fresnelPower", val = 4.0, minVal = 0, maxVal = 10},

	{name = "reflectionDistortion", val = 1.0, minVal = 0, maxVal = 3},

	{name = "blurBase", val = 2.0, minVal = 0, maxVal = 10},
	{name = "blurExponent", val = 1.5, minVal = 0, maxVal = 10},

	{name = "perlinStartFreq", val = 8.0, minVal = 0, maxVal = 50},
	{name = "perlinLacunarity", val = 3.0, minVal = 0, maxVal = 10},
	{name = "perlinAmplitude", val = 0.9, minVal = 0, maxVal = 10},

	{name = "repeatX", val = 0.0, minVal = 0, maxVal = 50},
	{name = "repeatY", val = 0.0, minVal = 0, maxVal = 50},
}

local function GetAtmosphereMapSetting(name, defaultVal)
	-- Read the map once, before overrides or defaultFog are applied.
	if gl.GetAtmosphere then
		local ok, r, g, b = pcall(gl.GetAtmosphere, name)
		if ok and type(r) == "number" and g and b then
			return {r, g, b, 1}
		end
	end
	return defaultVal
end

local function GetWaterMapSetting(data)
	-- Read the map once, before overrides or the default water fix are applied.
	-- Engines without a particular key may raise an error instead of returning nil.
	if gl.GetWaterRendering then
		local ok, value, g, b = pcall(gl.GetWaterRendering, data.name)
		if ok and type(value) == "number" then
			if type(data.val) == "number" then
				return value
			elseif g and b then
				return {value, g, b, 1}
			end
		end
	end
	return data.val
end

local function GetOptions()
	local options = {}
	local options_order = {}
	
	local function AddOption(name, option)
		options[name] = option
		options_order[#options_order + 1] = name
	end
	
	local function AddColorOption(name, humanName, path, ApplyFunc, defaultVal, extraFunc)
		options[name] = {
			name = humanName,
			type = 'colors',
			value = defaultVal or {0.8, 0.8, 0.8, 1},
			OnChange = function (self)
				if initialized then
					Spring.Utilities.TableEcho(self.value, name)
					ApplyFunc(name, self.value)
					if extraFunc then
						extraFunc()
					end
				end
			end,
			developmentOnly = true,
			noSave = true,
			path = path
		}
		options_order[#options_order + 1] = name
	end
	
	local function AddNumberOption(name, humanName, path, ApplyFunc, defaultVal, minVal, maxVal, extraFunc, stepVal, descVal, updateOnTheFly)
		options[name] = {
			name = humanName,
			desc = descVal,
			type = 'number',
			value = defaultVal or 0,
			min = minVal or -5, max = maxVal or 5, step = stepVal or 0.01,
			update_on_the_fly = updateOnTheFly,
			OnChange = function (self)
				if initialized then
					ApplyFunc(name, self.value)
					if extraFunc then
						extraFunc()
					end
				end
			end,
			developmentOnly = true,
			noSave = true,
			path = path
		}
		options_order[#options_order + 1] = name
	end
	
	local function AddSunNumberOption(name, humanName, readFromMap, minVal, maxVal)
		local currentSetting = GetSunMapSetting(readFromMap[1], readFromMap[2])
		sunSettingsList[#sunSettingsList + 1] = name
		sunSettingsGetSunMap[name] = readFromMap
		AddNumberOption(name, humanName, sunPath, UpdateSunValue, currentSetting, minVal, maxVal)
	end

---------------------------------------
-- Sun
---------------------------------------
	local sunThings = {"ground", "unit"}
	local sunColors = {"Ambient", "Diffuse", "Specular"}
	local sunColorsLower = {"ambient", "diffuse", "specular"}
	for _, thing in ipairs(sunThings) do
		for i, color in ipairs(sunColors) do
			local name = thing .. color .. "Color"
			local currentColor = GetSunMapSetting(thing, sunColorsLower[i])
			sunSettingsList[#sunSettingsList + 1] = name
			sunSettingsGetSunMap[name] = {thing, sunColorsLower[i]}
			AddColorOption(name, thing .. " " .. color .. " Color", sunPath, UpdateSunValue, currentColor)
		end
	end
	
	AddSunNumberOption("groundShadowDensity", "Shadow Density when cast on ground", {"ground", "shadowDensity"}, 0, 1)
	AddSunNumberOption("modelShadowDensity", "Shadow Density when cast on units", {"unit", "shadowDensity"}, 0, 1)
	mapGroundShadowDensity = options.groundShadowDensity.value
	mapModelShadowDensity  = options.modelShadowDensity.value

	options["sunDir"] = {
		name = "Sun Direction",
		type = 'number',
		value = sunDir,
		min = 0, max = 2*math.pi, step = 0.01,
		OnChange = function (self)
			if initialized then
				SunDirectionFunc(self.value, false)
				FullSunUpdate()
			end
		end,
		developmentOnly = true,
		noSave = true,
		path = sunPath
	}
	options_order[#options_order + 1] = "sunDir"
	
	options["sunPitch"] = {
		name = "Sun Pitch",
		type = 'number',
		value = sunPitch,
		min = 0.05*math.pi, max = 0.5*math.pi, step = 0.01,
		OnChange = function (self)
			if initialized then
				SunDirectionFunc(false, self.value)
				FullSunUpdate()
			end
		end,
		developmentOnly = true,
		noSave = true,
		path = sunPath
	}
	options_order[#options_order + 1] = "sunPitch"

	-- I don't know how to read this from maps so it isn't in sunSettingsList.
	AddNumberOption("specularExponent", "Specular Exponent", sunPath, UpdateSunValue, 30, 0, 50)
	
---------------------------------------
-- Fog
---------------------------------------
	local fogThings = {"sun", "sky", "cloud", "fog"}
	for _, thing in ipairs(fogThings) do
		local name = thing .. "Color"
		AddColorOption(name, thing .. " Color", fogPath, UpdateFogValue, GetAtmosphereMapSetting(name, {0.8, 0.8, 0.8, 1}))
	end
	AddNumberOption("fogStart", "Fog Start", fogPath, UpdateFogValue, 0.99, -1, 0.99)
	AddNumberOption("fogEnd", "Fog End", fogPath, UpdateFogValue, 1, -1, 1)

---------------------------------------
-- Water
---------------------------------------
	for i = 1, #waterNumberDefaults do
		local data = waterNumberDefaults[i]
		waterSettingsList[#waterSettingsList + 1] = data.name
		local value = GetWaterMapSetting(data)
		-- Maps can exceed the usual slider range (e.g. specularPower).
		AddNumberOption(data.name, data.name, waterpath, UpdateWaterValue, value,
			math.min(data.minVal, value), math.max(data.maxVal, value), ResetWaterDefault)
	end
	for i = 1, #waterColorDefaults do
		local data = waterColorDefaults[i]
		waterSettingsList[#waterSettingsList + 1] = data.name
		AddColorOption(data.name, data.name, waterpath, UpdateWaterValue, GetWaterMapSetting(data), ResetWaterDefault)
	end

---------------------------------------
-- Color Grading
---------------------------------------
	if colorGradingDefs then
		local cgDefaults = colorGradingDefs.PRESETS[colorGradingDefs.PRESET_BALANCED]
		local cgSpecs = colorGradingDefs.PARAM_SPECS
		local addedSection = {}
		for i = 1, #cgSpecs do
			local spec = cgSpecs[i]
			if not addedSection[spec.section] then
				addedSection[spec.section] = true
				local headerKey = (spec.section == "terrain") and "cg_terrain_header" or "cg_model_header"
				local headerTitle = (spec.section == "terrain") and "Terrain" or "Units & Features"
				AddOption(headerKey, {
					name = headerTitle,
					value = headerTitle,
					type = 'label',
					developmentOnly = true,
					noSave = true,
					path = colorGradingPath,
				})
			end
			local defVal = cgDefaults[spec.key]
			colorGradingSliderValues[spec.key] = defVal
			AddNumberOption(spec.key, spec.label, colorGradingPath, UpdateColorGradingValue, defVal, spec.min, spec.max, nil, spec.step, spec.desc, true)
		end
		AddOption("clear_color_grading_override", {
			name = 'Clear Map Color Grading Override',
			desc = 'Clears the per-map color grading override and reverts to the Color Grading widget defaults.',
			type = 'button',
			developmentOnly = true,
			noSave = true,
			path = colorGradingPath,
			OnChange = ClearColorGradingOverride,
		})
	end

---------------------------------------
-- Save/Load
---------------------------------------
	AddOption("override_water_with_default", {
		name = 'Default Water Fix',
		type = 'bool',
		desc = "Overrides all the water settings with a decent default.",
		developmentOnly = true,
		value = false,
		noSave = true,
		OnChange = ToggleDefaultWater,
	})
	AddOption("override_sun_direction", {
		name = 'Default Sun Direction',
		type = 'bool',
		desc = "Puts the sun over your left shoulder.",
		developmentOnly = true,
		value = false,
		noSave = true,
		OnChange = ToggleDefaultSunDir,
	})
	AddOption("skip_override_shadow_density", {
		name = 'Unbounded Shadow Density',
		type = 'bool',
		desc = "Enable to set high shadow densities, and to set unit shadow density > map shadow density.",
		developmentOnly = true,
		value = false,
		noSave = true,
		OnChange = ToggleShadowDensityAdjustment,
	})
	AddOption("save_map_settings", {
		name = 'Save Settings',
		type = 'button',
		desc = "Save settings to infolog.",
		developmentOnly = true,
		OnChange = SaveSettings,
	})
	AddOption("load_map_settings", {
		name = 'Load Settings',
		type = 'button',
		desc = "Load the settings, if the map has a config.",
		developmentOnly = true,
		OnChange = LoadSunAndFogSettings,
	})
	return options, options_order
end

options_path = 'Settings/Graphics/Sun, Fog & Water'
options, options_order = GetOptions()

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function WG.GetIslandOverride()
	if OVERRIDE_CONFIG and OVERRIDE_CONFIG.forceIsland ~= nil then
		return true, OVERRIDE_CONFIG.forceIsland
	end
	return false
end

function WG.GetMapColorGradingOverride()
	if activeColorGrading then
		return activeColorGrading, activeColorGradingSource
	end
	return ResolveConfiguredColorGrading()
end

function widget:Shutdown()
	WG.GetMapColorGradingOverride = nil
	if WG.ColorGrading and WG.ColorGrading.ClearMapOverride then
		WG.ColorGrading.ClearMapOverride()
	end
end

function widget:Initialize()
	-- See Mantis https://springrts.com/mantis/view.php?id=5280
	Spring.Echo("SetSunLighting")
	Spring.SetSunLighting({groundSpecularColor = {0, 0, 0, 0}})

	if Spring.GetGameFrame() < 1 then
		LoadMinimapSettings()
	end
end

local updates = 0
function widget:Update()
	initialized = true
	updates = updates + 1
	if updates == 4 or updates == 28 then
		LoadSunAndFogSettings()
		if updates == 28 then
			widgetHandler:RemoveCallIn("Update")
		end
	end
end
