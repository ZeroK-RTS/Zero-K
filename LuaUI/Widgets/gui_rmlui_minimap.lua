function widget:GetInfo()
  return {
    name      = "RmlUi Minimap",
    desc      = "The minimap and its buttons (RmlUi version of Chili Minimap).",
    author    = "Licho, CarRepairer, Sparkezel",
    date      = "@2010",
    license   = "GNU GPL, v2 or later",
    layer     = -100000,
    enabled   = false,
    replaces  = "Chili Minimap",
  }
end

VFS.Include("LuaRules/Configs/customcmds.h.lua")
VFS.Include("LuaRules/Configs/constants.lua")
include("Widgets/COFCTools/ExportUtilities.lua")

local RmlWindow = VFS.Include("LuaUI/Headers/rmlui/window.lua")

--// gl vars

local GL_COLOR_ATTACHMENT0_EXT = 0x8CE0

local fbo
local offscreentex

local fadeShader
local alphaLoc
local boundsLoc
local screenLoc

--//

-- RmlUi is always drawn above everything a widget draws, so the document only has the
-- buttons. The map, its frame and what other widgets draw on them stay below it.
local SKIN_DIR = "LuaUI/Widgets/chili/Skins/Evolved/"
local PANEL_SKINS = { -- tiles and padding: left, top, right, bottom
	panel            = {file = ":c:" .. SKIN_DIR .. "tech_overlaywindow.png", tiles = {2, 2, 2, 2},       padding = {8, 8, 8, 8}},
	panel_1100_large = {file = ":cl:" .. SKIN_DIR .. "panel_1100_large.png",   tiles = {1, 36, 156, 1},    padding = {0, 7, 11, 0}},
	panel_2100       = {file = ":cl:" .. SKIN_DIR .. "panel_2100.png",         tiles = {212, 36, 212, 1},  padding = {0, 16, 6, 0}},
	panel_0110_large = {file = ":cl:" .. SKIN_DIR .. "panel_0110_large.png",   tiles = {156, 36, 1, 1},    padding = {11, 7, 0, 0}},
	panel_0120       = {file = ":cl:" .. SKIN_DIR .. "panel_0120.png",         tiles = {212, 36, 212, 1},  padding = {6, 16, 0, 0}},
}

local BUTTON_SIZE = 20

local window
local frameList
local glDrawMiniMap = gl.DrawMiniMap

local iconsize = BUTTON_SIZE
local last_alpha = 1 --Last set alpha value for the actual clickable minimap image
local default_fog_brightness = 0.5

local widgetsWantVisibleMinimap = true
local inOverview = false
local leftClickDraggingCamera = false
local updateRunOnceRan = false

local usingNewEngine = (#{Spring.GetLosViewColors()} == 5) -- newer engine has radar2

local vsx, vsy = gl.GetViewSizes() -- in pixels

local fogBrightnessMin = 0
local fogBrightnessMax = 1
local function SetLosFogBrightnessMinimum(newMin)
	if (not newMin) or (type(newMin) ~= "number") or (newMin < 0) or (newMin > 1) then
		return
	end
	fogBrightnessMin = newMin
	fogBrightnessMax = 1
end

local function SetLosFogBrightnessMaximum(newMax)
	if (not newMax) or (type(newMax) ~= "number") or (newMax < 0) or (newMax > 1) then
		return
	end
	fogBrightnessMin = 0
	fogBrightnessMax = newMax
end

local function toggleTeamColors()
	if WG.LocalColor and WG.LocalColor.localTeamColorToggle then
		WG.LocalColor.localTeamColorToggle()
	else
		Spring.SendCommands("luaui enablewidget Local Team Colors")
	end
end

local mapRatio = Game.mapX/Game.mapY
local mapIsWider = mapRatio > 1
local function AdjustToMapAspectRatio(w, h, buttonRight)
	local wPad = 16
	local hPad = 16
	if buttonRight then
		wPad = wPad + iconsize*1.3
	else
		hPad = hPad + iconsize*1.3
	end
	w = w - wPad
	h = h - hPad
	if w/h < mapRatio then
		return w + wPad, w/mapRatio + hPad
	end
	return math.ceil(h*mapRatio + wPad), math.ceil(h + hPad)
end

local function AdjustMapAspectRatioToWindow(x,y,w,h)
	local newW, newH = w,h
	local newX, newY = x,y
	if w/h > mapRatio then
		newW = mapRatio*h
		newX = x + (w-newW)/2
	else
		newH = w/mapRatio
		newY = y + (h-newH)/2
	end
	return newX, newY, newW, newH
end

local UpdateWindow, updateRadarColors

local function UpdateVisibility()
	-- Chili Docking sets window.hidden when the window is minimized
	window:SetVisibility(widgetsWantVisibleMinimap and not (options.disableMinimap.value or inOverview or window.hidden))
end

local function SetMinimapVisibility(newVisible)
	widgetsWantVisibleMinimap = newVisible
	UpdateWindow()
end

-- The frame is drawn again with the current options.
local function ResetFrame()
	if frameList then
		gl.DeleteList(frameList)
		frameList = nil
	end
end

options_path = 'Settings/Interface/Map'
local minimap_path = 'Settings/HUD Panels/Minimap'
local hotkeysPath = 'Hotkeys/Misc'
--local radar_path = 'Settings/Interface/Map/Radar View Colors'
local radar_path = 'Settings/Interface/Map/Radar Color'
local radar_path_edit = 'Settings/Interface/Map/Radar Color'
options_order = {
	'label_drawing',
	'drawinmap',
	'clearmapmarks',
	'lastmsgpos',
	
	'lblViews',
	'viewstandard',
	'viewheightmap',
	'viewblockmap',
	'viewfow',
	'showeco',
	
	'lable_initialView',
	'initialSensorState',
	
	-- Radar view configuration
	'radar_view_colors_label1',
	'radar_fog_brightness1',
	'radar_los_mix',
	'fog_stripe_strength',
	'fog_stripe_speed',
	
	-- Radar view editing
	'radar_view_colors_label2',
	'radar_radar_color',
	'radar_radar2_color',
	'radar_jammer_color',
	
	-- Debug
	'echoLos',
	
	-- Radar view presets
	'radar_view_presets_label1',
	'radar_preset_only_los',
	'radar_preset_double_outline',
	'radar_preset_outline_stripe',
	'radar_preset_two_tone',
	'radar_preset_blue_line',
	'radar_preset_green',
	'radar_preset_green_in_blue',
	
	-- Minimap options
	'disableMinimap',
	'hideOnOverview',
	'use_map_ratio',
	'opacity',
	'alwaysResizable',
	'buttonsOnRight',
	'hidebuttons',
	'minimizable',
	'lblblank1',

	'leftClickOnMinimap',
	'fadeMinimapOnZoomOut',
	
	'fancySkinning',
}
options = {
	label_drawing = { type = 'label', name = 'Map Drawing and Messaging', path = hotkeysPath},
	
	drawinmap = {
		name = 'Map Drawing Hotkey',
		desc = 'Hold this hotkey to draw on the map and write messages. Left click to draw, right click to erase, middle click to place a marker. Double left click to type a marker message.',
		type = 'button',
		action = 'drawinmap',
		path = hotkeysPath,
	},
	clearmapmarks = {
		name = 'Erase Map Drawing',
		desc = 'Erases all map drawing and markers (for you, not for others on your team).',
		type = 'button',
		action = 'clearmapmarks',
		path = hotkeysPath,
	},
	lastmsgpos = {
		name = 'Zoom To Last Message',
		desc = 'Moves the camera to the most recently placed map marker or message.',
		type = 'button',
		action = 'lastmsgpos',
		path = hotkeysPath,
	},
	
	lblViews = { type = 'label', name = 'Map Overlays', path = hotkeysPath},

	viewstandard = {
		name = 'Clear Overlays',
		desc = 'Disables Heightmap, Pathing and Line of Sight overlays.',
		type = 'button',
		action = 'showstandard',
		path = hotkeysPath,
	},
	viewheightmap = {
		name = 'Toggle Height Map',
		desc = 'Shows contours of terrain elevation.',
		type = 'button',
		action = 'showelevation',
		path = hotkeysPath,
	},
	viewblockmap = {
		name = 'Toggle Pathing Map',
		desc = 'Select a unit to see where it can go. Select a building blueprint to see where it can be placed.',
		type = 'button',
		action = 'showpathtraversability',
		path = hotkeysPath,
	},
	
	viewfow = {
		name = 'Toggle Line of Sight',
		desc = 'Shows sight distance and radar coverage.',
		type = 'button',
		action = 'togglelos',
		path = hotkeysPath,
	},
	
	showeco = {
		name = 'Toggle Economy Overlay',
		desc = 'Show metal, geo spots and energy grid',
		hotkey = {key='f4', mod=''},
		type ='button',
		action='showeco',
		noAutoControlFunc = true,
		OnChange = function(self)
			if (WG.ToggleShoweco) then
				WG.ToggleShoweco()
			end
		end,
		path = hotkeysPath,
	},
	
	lable_initialView = { type = 'label', name = 'Initial Map Overlay', },
	
	initialSensorState = {
		name = "Start with LOS enabled",
		desc = "Game starts with Line of Sight Overlay enabled",
		type = 'bool',
		value = true,
		noHotkey = true,
	},
	
--------------------------------------------------------------------------
-- Configure Radar and Line of Sight 'Settings/Interface/Map/Radar'
--------------------------------------------------------------------------
	
	radar_view_colors_label1 = {
		type = 'label', name = 'Other Options',
	},
	
	radar_fog_brightness1 = {
		name = "Fog Brightness",
		desc = "Brightness of the fog of war.",
		type = "number",
		value = default_fog_brightness, min = 0, max = 1, step = 0.01,
		OnChange =  function() updateRadarColors() end,
		path = radar_path,
	},
	radar_los_mix = {
		name = "Mix Radar and LOS",
		desc = "Strength of radar interior color inside LOS. Requires non-default settings so that there is any interior color to draw.",
		type = "number",
		value = 0, min = 0, max = 2, step = 0.01,
		OnChange =  function() updateRadarColors() end,
		path = radar_path,
	},
	fog_stripe_strength = {
		name = "Unknown Region Stripe Strength",
		desc = "Strength stripe effect that is drawn in areas outside radar and LOS.",
		type = "number",
		value = 0, min = 0, max = 2, step = 0.01,
		OnChange =  function() updateRadarColors() end,
		path = radar_path,
	},
	fog_stripe_speed = {
		name = "Unknown Region Stripe Speed",
		desc = "Drift speed of unknown region stripe effect.",
		type = "number",
		value = 0, min = 0, max = 4, step = 0.01,
		OnChange =  function() updateRadarColors() end,
		path = radar_path,
	},
	
--------------------------------------------------------------------------
-- Radar view color editing 'Settings/Interface/Map/Radar'
--------------------------------------------------------------------------
	
	radar_view_colors_label2 = {
		type = 'label', name = '* Note: These colors are additive.', path = radar_path_edit,
	},

	radar_radar_color = {
		name = "Radar Edge Color",
		type = "colors",
		value = { 0, 0, 1, 0},
		OnChange =  function() updateRadarColors() end,
		path = radar_path_edit,
	},
	radar_radar2_color = {
		name = "Radar Interior Color",
		type = "colors",
		value = { 0, 1, 0, 0},
		OnChange =  function() updateRadarColors() end,
		path = radar_path_edit,
	},
	radar_jammer_color = {
		name = "Jammer Color",
		type = "colors",
		value = { 0.1, 0, 0, 0},
		OnChange = function() updateRadarColors() end,
		path = radar_path_edit,
	},
	
	echoLos = {
		name = 'Print LOS config to console',
		type = 'button',
		OnChange = function()
			local always, los, radar, jam, inRadar = Spring.GetLosViewColors()
			Spring.Echo("always", always[1], always[2], always[3])
			Spring.Echo("los", los[1], los[2], los[3])
			Spring.Echo("radar", radar[1], radar[2], radar[3])
			Spring.Echo("jam", jam[1], jam[2], jam[3])
			Spring.Echo("inRadar", inRadar[1], inRadar[2], inRadar[3])
		end,
		advanced = true,
		path = radar_path,
	},
	
--------------------------------------------------------------------------
-- Radar view presets 'Settings/Interface/Map/Radar'
--------------------------------------------------------------------------
	
	radar_view_presets_label1 = {
		type = 'label', name = 'Radar Presets', path = radar_path,
	},
	
	radar_preset_only_los = {
		name = 'Only LOS',
		type = 'button',
		OnChange = function()
			-- options.radar_fog_color.value = { 0.25, 0.25, 0.25, 1}
			-- options.radar_los_color.value = { 0.25, 0.25, 0.25, 1}
			options.radar_fog_brightness1.value = default_fog_brightness
			options.radar_radar_color.value = { 0, 0, 0, 0}
			options.radar_radar2_color.value = { 0, 0, 0, 0}
			options.radar_jammer_color.value = { 0, 0, 0, 0}
			options.radar_los_mix.value = 0
			options.fog_stripe_strength.value = 0
			options.fog_stripe_speed.value = 0
			updateRadarColors()
			WG.crude.OpenPath(radar_path, false)
		end,
		path = radar_path,
	},
	
	radar_preset_double_outline = {
		name = 'Double Outline (default)',
		type = 'button',
		OnChange = function()
			options.radar_fog_brightness1.value = default_fog_brightness
			options.radar_jammer_color.value = { 0.1, 0, 0, 0}
			options.radar_radar_color.value = { 0, 0, 1, 0}
			options.radar_radar2_color.value = { 0, 1, 0, 0}
			options.radar_los_mix.value = 0
			options.fog_stripe_strength.value = 0
			options.fog_stripe_speed.value = 0
			updateRadarColors()
			WG.crude.OpenPath(radar_path, false)
		end,
		path = radar_path,
	},
	radar_preset_outline_stripe = {
		name = 'Outline With Stripe',
		type = 'button',
		OnChange = function()
			options.radar_fog_brightness1.value = default_fog_brightness
			options.radar_jammer_color.value = { 0.1, 0, 0, 0}
			options.radar_radar_color.value = { 0, 0, 1, 0}
			options.radar_radar2_color.value = { 0, 0.08, 0, 0}
			options.radar_los_mix.value = 0
			options.fog_stripe_strength.value = 0.7
			options.fog_stripe_speed.value = 0.35
			updateRadarColors()
			WG.crude.OpenPath(radar_path, false)
		end,
		path = radar_path,
	},
	radar_preset_two_tone = {
		name = 'LOS Brighter',
		type = 'button',
		OnChange = function()
			options.radar_fog_brightness1.value = 0.2
			options.radar_jammer_color.value = { 0.1, 0, 0, 0}
			options.radar_radar_color.value = { 0, 0.5, 0, 0}
			options.radar_radar2_color.value = { 0.2, 0.2, 0.2, 0}
			options.radar_los_mix.value = 0
			options.fog_stripe_strength.value = 0
			options.fog_stripe_speed.value = 0
			updateRadarColors()
			WG.crude.OpenPath(radar_path, false)
		end,
		path = radar_path,
	},

	radar_preset_blue_line = {
		name = 'Blue Outline',
		type = 'button',
		OnChange = function()
			options.radar_fog_brightness1.value = default_fog_brightness
			options.radar_jammer_color.value = { 0.1, 0, 0, 0}
			options.radar_radar_color.value = { 0, 0, 1, 0}
			options.radar_radar2_color.value = { 0, 0, 1, 0}
			options.radar_los_mix.value = 0
			options.fog_stripe_strength.value = 0
			options.fog_stripe_speed.value = 0
			updateRadarColors()
			WG.crude.OpenPath(radar_path, false)
		end,
		path = radar_path,
	},
	
	radar_preset_green = {
		name = 'Green Area Fill',
		type = 'button',
		OnChange = function()
			options.radar_fog_brightness1.value = default_fog_brightness
			options.radar_radar_color.value = { 0, 0.17, 0, 0}
			options.radar_radar2_color.value = { 0, 0.17, 0, 0}
			options.radar_jammer_color.value = { 0.18, 0, 0, 0}
			options.radar_los_mix.value = 0
			options.fog_stripe_strength.value = 0
			options.fog_stripe_speed.value = 0
			updateRadarColors()
			WG.crude.OpenPath(radar_path, false)
		end,
		path = radar_path,
	},
	
	radar_preset_green_in_blue = {
		name = 'Green in Blue Outline',
		type = 'button',
		OnChange = function()
			options.radar_fog_brightness1.value = default_fog_brightness
			options.radar_radar_color.value = { 0, 0, 0.4, 0}
			options.radar_radar2_color.value = { 0, 0.04, 1, 0}
			options.radar_jammer_color.value = { 0.18, 0, 0, 0}
			options.radar_los_mix.value = 0
			options.fog_stripe_strength.value = 0
			options.fog_stripe_speed.value = 0
			updateRadarColors()
			WG.crude.OpenPath(radar_path, false)
		end,
		path = radar_path,
	},
	
--------------------------------------------------------------------------
-- Minimap path area 'Settings/HUD Panels/Minimap'
--------------------------------------------------------------------------
	disableMinimap = {
		name = 'Disable Minimap',
		type = 'bool',
		value = false,
		OnChange = function(self) UpdateWindow() end,
		path = minimap_path,
	},
	hideOnOverview = {
		name = 'Hide on Overview',
		type = 'bool',
		value = false,
		OnChange = function(self) UpdateWindow() end,
		path = minimap_path,
		noHotkey = true,
	},
	use_map_ratio = {
		name = 'Keep Aspect Ratio',
		type = 'radioButton',
		value = 'arwindow',
		items = {
			{key = 'arwindow',  name = 'Aspect Ratio Window'},
			{key = 'armap',     name = 'Aspect Ratio Map'},
			{key = 'arnone',    name = 'Map Fills Window'},
		},
		OnChange = function(self)
			-- Before the first update the options are not loaded, and the wrong size would be saved.
			if not (window and updateRunOnceRan) then return end
			local arwindow = self.value == 'arwindow'
			window.fixedRatio = arwindow
			if arwindow then
				local maxSize = math.max(window.width, window.height)
				local w,h = AdjustToMapAspectRatio(maxSize, maxSize, options.buttonsOnRight.value)
				window:Resize(w,h,false,false)
			end
		end,
		path = minimap_path,
		noHotkey = true,
	},
	opacity = {
		name = "Opacity",
		type = "number",
		value = 0, min = 0, max = 1, step = 0.01,
		OnChange = function(self)
			ResetFrame()
		end,
		path = minimap_path,
	},
	alwaysResizable = {
		name = 'Resizable',
		type = 'bool',
		value = false,
		OnChange= function(self) UpdateWindow() end,
		path = minimap_path,
		noHotkey = true,
	},
	buttonsOnRight = {
		name = 'Map buttons on the right',
		type = 'bool',
		value = false,
		OnChange = function(self) UpdateWindow() end,
		path = minimap_path,
		noHotkey = true,
	},
	hidebuttons = {
		name = 'Hide Minimap Buttons',
		type = 'bool',
		advanced = true,
		OnChange= function(self)
			iconsize = self.value and 0 or BUTTON_SIZE
			UpdateWindow()
		end,
		value = false,
		path = minimap_path,
		noHotkey = true,
	},
	minimizable = {
		name = 'Minimizable',
		type = 'bool',
		value = false,
		OnChange= function(self) UpdateWindow() end,
		path = minimap_path,
		noHotkey = true,
	},
	lblblank1 = {name=' ', type='label'},
	leftClickOnMinimap = {
		name = 'Left Click Behaviour',
		type = 'radioButton',
		value = 'camera',
		items={
			{key='unitselection', name='Unit Selection'},
			{key='situational', name='Context Dependant'},
			{key='camera', name='Camera Movement'},
		},
		path = minimap_path,
		noHotkey = true,
	},
	fadeMinimapOnZoomOut = {
		name = "Minimap fading when zoomed out",
		type = 'radioButton',
		value = 'none',
		items={
			{key='full', name='Full'},
			{key='partial', name='Semi-transparent'},
			{key='none', name='None'},
		},
		OnChange = function(self) ResetFrame() end,
		path = minimap_path,
		noHotkey = true,
	},
	fancySkinning = {
		name = 'Fancy Skinning',
		type = 'radioButton',
		value = 'panel',
		path = minimap_path,
		items = {
			{key = 'panel', name = 'None'},
			{key = 'panel_1100_large', name = 'Bottom Left',},
			{key = 'panel_2100', name = 'Bottom Left Flush',},
			{key = 'panel_0110_large', name = 'Bottom Right'},
			{key = 'panel_0120', name = 'Bottom Right Flush'},
			{key = 'panel_1001', name = 'Top Left',},
		},
		OnChange = function(self) ResetFrame() end,
		hidden = true,
		ignoreReset = true,
		noHotkey = true,
	},
	--[[
	simpleMinimapColors = {
		name = 'Simplified Minimap Colors',
		type = 'bool',
		desc = 'Show minimap blips as green for you, teal for allies and red for enemies (only minimap will use this simple color scheme).',
		springsetting = 'SimpleMiniMapColors',
		OnChange = function(self) Spring.SendCommands{"minimap simplecolors " .. (self.value and 1 or 0) } end,
		path = minimap_path,
	},
	--]]
}

local function SetOptions(aspect, opacity, resizable, buttonRight, minimizable)
	if aspect == 'arwindow' or aspect == 'armap' or aspect == 'arnone' then
		options.use_map_ratio.value = aspect
	end
	options.opacity.value = opacity
	options.alwaysResizable.value = resizable
	options.buttonsOnRight.value = buttonRight
	options.minimizable.value = minimizable
	
	options.opacity.OnChange(options.opacity)
	options.use_map_ratio.OnChange(options.use_map_ratio)
	options.alwaysResizable.OnChange(options.alwaysResizable)
end

updateRadarColors = function()
	local losViewOffBrightness = 0.5

	-- local fog = options.radar_fog_color.value
	-- local los = options.radar_los_color.value
	local fogBrightness = (fogBrightnessMax - fogBrightnessMin) * options.radar_fog_brightness1.value + fogBrightnessMin
	local fog_value = fogBrightness * losViewOffBrightness
	local los_value = (losViewOffBrightness - fog_value)
	local fog = {fog_value, fog_value, fog_value, 1}
	local los = {los_value, los_value, los_value, 1}
	local radar = options.radar_radar_color.value
	local jam = options.radar_jammer_color.value
	local radar2 = options.radar_radar2_color.value
	Spring.SetConfigFloat("LOS_radarLosMix", options.radar_los_mix.value)
	Spring.SetConfigFloat("LOS_fogStripeStrength", options.fog_stripe_strength.value)
	Spring.SetConfigFloat("LOS_fogStripeSpeed", options.fog_stripe_speed.value)
	if usingNewEngine then
		Spring.SetLosViewColors(fog, los, radar, jam, radar2)
	else
		Spring.SetLosViewColors(
			{ fog[1], los[1], radar[1], jam[1]},
			{ fog[2], los[2], radar[2], jam[2]},
			{ fog[3], los[3], radar[3], jam[3]}
		)
	end
end

local function setSensorState(newState)
	local losEnabled = Spring.GetMapDrawMode() == "los"
	if losEnabled ~= newState then
		Spring.SendCommands('togglelos')
	end
end

local firstUpdate = true

function widget:Update()
	if firstUpdate then
		firstUpdate = false
		return
	end
	if not updateRunOnceRan then
		local frame = Spring.GetGameFrame()
		if frame > 0 then
			setSensorState(options.initialSensorState.value)
			updateRadarColors()
		end
		updateRunOnceRan = true
		options.use_map_ratio.OnChange(options.use_map_ratio) -- Wait for docking to provide saved window size
	end
	if not window then
		return
	end
	-- The option works the other way round, and off is what players know.
	local overview = (not options.hideOnOverview.value) and (Spring.GetCameraState(false) == "ov") -- false just returns camera name.
	if overview ~= inOverview then
		inOverview = overview
		UpdateVisibility()
	end
	WG.MinimapDraggingCamera = options.leftClickOnMinimap.value == 'camera' or leftClickDraggingCamera
end

function widget:GameStart()
	setSensorState(options.initialSensorState.value)
	updateRadarColors()
end

local function SetupButton(id, params)
	local option = params.option
	local name, desc, action, hotkey, command
	if option then
		name = options[option].name
		desc = options[option].desc and (' (' .. options[option].desc .. ')') or ''
		action = WG.crude.GetActionName(options_path, options[option])
	end
	name = name or params.name or ""
	desc = desc or params.desc or ""
	action = action or params.action
	hotkey = WG.crude.GetHotkey(action)
	command = params.command
	
	if hotkey ~= '' then
		hotkey = ' (\255\0\255\0' .. hotkey:upper() .. '\008)'
	end
	
	window:SetTooltip(id, name .. desc .. hotkey)
	window:OnClick(id, function()
		if command then
			local left, right = true, false
			local alt, ctrl, meta, shift = Spring.GetModKeyState()
			local index = Spring.GetCmdDescIndex(command)
			Spring.SetActiveCommand(index, 1, left, right, alt, ctrl, meta, shift)
		else
			Spring.SendCommands(action)
		end
	end)
end

local function SetupButtons()
	window:SetTooltip("teamcolors", "Toggle simplified teamcolours")
	window:OnClick("teamcolors", toggleTeamColors)
	SetupButton("fow", {option = 'viewfow'})
	
	SetupButton("standard", {option = 'viewstandard'})
	SetupButton("heightmap", {option = 'viewheightmap'})
	SetupButton("blockmap", {option = 'viewblockmap'})
	SetupButton("metalmap", {name = "Toggle Eco Display", action = 'showeco', desc = " (show metal, geo spots and pylon fields)"}) -- handled differently because command is registered in another widget
	
	SetupButton("retreat", {name = "Place Retreat Zone", action = 'sethaven', command = CMD_RETREAT_ZONE, desc = " (Shift to place multiple zones, overlap to remove)"})
	SetupButton("ferry", {name = "Place Ferry Route", action = 'setferry', command = CMD_SET_FERRY, desc = " (Shift to queue and edit waypoints, overlap the start to remove)"})
	
	SetupButton("eraser", {option = 'clearmapmarks'})
	SetupButton("lastmsg", {option = 'lastmsgpos'})
end

-- Applies the options.
UpdateWindow = function()
	if not window then
		return
	end
	window:SetResizable(options.alwaysResizable.value)
	window.minimizable = options.minimizable.value
	if not window.minimizable then
		window.hidden = false
	end
	window:SetClass("buttons", "column", options.buttonsOnRight.value)
	SetupButtons()
	options.use_map_ratio.OnChange(options.use_map_ratio)
	ResetFrame()
	UpdateVisibility()
end

local adjustingRatio = false

local function InitializeWindow()
	-- Set the size for the default settings.
	local screenWidth = Spring.GetViewGeometry()
	local width, height = screenWidth/6, screenWidth/6
	if options.buttonsOnRight.value then
		width = width + iconsize
	else
		height = height + iconsize
	end
	
	window = RmlWindow.New(widget, {
		name = "Minimap Window", -- NB: this exact string is expected by other code
		document = "LuaUI/Widgets/rmlui/minimap.rml",
		x = 0,
		y = 0,
		width = width,
		height = height,
		minWidth = 100,
		minHeight = 100,
		tweakDraggable = true,
		tweakResizable = true,
		optionsPath = options_path,
		OnResize = function(newWidth, newHeight)
			if window.fixedRatio and not adjustingRatio then
				adjustingRatio = true
				window:Resize(AdjustToMapAspectRatio(newWidth, newHeight, options.buttonsOnRight.value))
				adjustingRatio = false
			end
		end,
	})
	if not window then
		return false
	end
	window.parentWidgetName = widget:GetInfo().name
	window.selfImplementedMinimizable = UpdateVisibility
	UpdateWindow()
	return true
end

function widget:MousePress(x, y, button)
	if not window or last_alpha < 0.01 then
		return false
	end
	if not Spring.IsAboveMiniMap(x, y) then
		return false
	end
	if Spring.GetActiveCommand() == 0 then
		if (options.leftClickOnMinimap.value ~= 'unitselection' and button == 1) or button == 2 then
			local traceType,traceValue = Spring.TraceScreenRay(x,y,false,true)
			local coord
			if traceType == "ground" then
				coord = traceValue
			end
			if (options.leftClickOnMinimap.value == 'camera' and button == 1) or button == 2 then
				if traceType == "unit" then
					local x,y,z = Spring.GetUnitPosition(traceValue)
					if x and y and z then
						coord = {x,y,z}
					end
				elseif traceType == "feature" then
					local x,y,z = Spring.GetFeaturePosition(traceValue)
					if x and y and z then
						coord = {x,y,z}
					end
				end
			end
			if coord then
				SetCameraTarget(coord[1],coord[2],coord[3],0,true)
				leftClickDraggingCamera = true
				return true
			end
		end
	end
end

function widget:MouseMove(x, y, dx, dy, button)
	if leftClickDraggingCamera and Spring.IsAboveMiniMap(x, y) then
		local traceType,traceValue = Spring.TraceScreenRay(x,y,true,true)
		local coord
		if traceType == "ground" then
			coord = traceValue
		end
		if coord then
			SetCameraTarget(coord[1],coord[2],coord[3],0,true)
			leftClickDraggingCamera = true
			return true
		end
	end
end

function widget:MouseRelease(x, y, button)
	leftClickDraggingCamera = false
end

local function MakeOffscreenTexture()
	if not fbo then
		return
	end
	gl.DeleteTextureFBO(offscreentex or 0)
	offscreentex = (vsx > 0 and vsy > 0) and gl.CreateTexture(vsx, vsy, {
		border = false,
		min_filter = GL.LINEAR,
		mag_filter = GL.LINEAR,
		wrap_s = GL.CLAMP,
		wrap_t = GL.CLAMP,
		fbo = true,
	}) or nil
	fbo.color0 = offscreentex
	fbo.drawbuffers = GL_COLOR_ATTACHMENT0_EXT
end

local function CleanUpFBO()
	if (gl.DeleteFBO) and fbo ~= nil then
		gl.DeleteFBO(fbo or 0)
		fbo = nil
	end
end

function widget:Initialize()
	WG.MinimapDraggingCamera = false --Boolean, false if selection through minimap is possible
	WG.game_SetLosFogBrightnessMinimum = SetLosFogBrightnessMinimum
	WG.game_SetLosFogBrightnessMaximum = SetLosFogBrightnessMaximum
	WG.SetMinimapVisibility = SetMinimapVisibility
	WG.Minimap_SetOptions = SetOptions
	
	if (Spring.GetMiniMapDualScreen()) then
		Spring.Echo("ChiliMinimap: auto disabled (DualScreen is enabled).")
		-- we still depend on the minimap widget to provide fog of war / radar and config, so we can't outright disable it.
		return
	end

	if not InitializeWindow() then
		widgetHandler:RemoveWidget()
		return
	end

	if (gl.CreateFBO) then
		fbo = gl.CreateFBO()

		MakeOffscreenTexture()

		if (gl.CreateShader) then
			fadeShader = gl.CreateShader({
				vertex = [[
					varying vec2 texCoord;

					void main() {
						texCoord = gl_Vertex.xy * 0.5 + 0.5;
						gl_Position = vec4(gl_Vertex.xyz, 1.0);
					}
				]],
				fragment = [[
					uniform sampler2D tex0;
					uniform float alpha;
					uniform vec4 bounds;
					uniform vec2 screen;

					varying vec2 texCoord;

					const float edgeFadePixels = 16.0;

					void main(void) {
						vec4 color = texture2D(tex0, texCoord.st);
						//float width = bounds.z;
						//float height = bounds.w;
						float edgeFadeScaledPixels = edgeFadePixels/1080.0 * screen.y;
						vec2 edgeFadeBase = vec2(edgeFadeScaledPixels / screen.x, edgeFadeScaledPixels / screen.y);
						vec2 edgeFade = vec2((2.0 * bounds.z) / edgeFadeBase.x, (2.0 * bounds.w) / edgeFadeBase.y);
						vec2 edgeAlpha = vec2(clamp(1.0 - abs((texCoord.x - bounds.x)/bounds.z - 0.5) * 2.0, 0.0, 1.0/edgeFade.x) * edgeFade.x,
							clamp(1.0 - abs((texCoord.y - bounds.y)/bounds.w - 0.5) * 2.0, 0.0, 1.0/edgeFade.y) * edgeFade.y);
						float final_alpha = edgeAlpha.x * edgeAlpha.y * alpha;
						gl_FragColor = vec4(color.rgb, final_alpha);
					}
				]],
				uniformInt = {
					tex0 = 0,
				},
				uniform = {
					alpha = 0,
					bounds = {0,0,0,0},
					screen = {0,0},
				},
			})

			if (fadeShader == nil) then
				Spring.Log(widget:GetInfo().name, LOG.ERROR, "Minimap widget: fade shader error: "..gl.GetShaderLog())
				CleanUpFBO()
			else
				alphaLoc = gl.GetUniformLocation(fadeShader, 'alpha')
				boundsLoc = gl.GetUniformLocation(fadeShader, 'bounds')
				screenLoc = gl.GetUniformLocation(fadeShader, 'screen')
		  end
		else --Shader Generation impossible, clean up FBO
			CleanUpFBO()
		end
	end

	gl.SlaveMiniMap(true)
end

--// the map's rectangle in pixels, from the bottom left
local mapX, mapY, mapWidth, mapHeight

function widget:ViewResize()
	vsx, vsy = gl.GetViewSizes()
	MakeOffscreenTexture()
	mapX = nil -- sends the rectangle again
end

function widget:Shutdown()
	if window then
		--// reset engine default minimap rendering
		gl.SlaveMiniMap(false)
		Spring.SendCommands("minimap geo " .. Spring.GetConfigString("MiniMapGeometry"))
	end

	if (gl.DeleteTextureFBO) then
		gl.DeleteTextureFBO(offscreentex or 0)
	end

	CleanUpFBO()
	ResetFrame()

	WG.MinimapDraggingCamera = nil
	WG.MinimapPosition = nil
	WG.MinimapPositionSpringSpace = nil
	window = nil -- other widgets may still call the functions in WG
end

local function SetMapRectangle(x, y, width, height)
	if x == mapX and y == mapY and width == mapWidth and height == mapHeight then
		return
	end
	mapX, mapY, mapWidth, mapHeight = x, y, width, height
	gl.ConfigMiniMap(x, y, width, height)
	ResetFrame()
end

local function DrawMiniMap()
	gl.Clear(GL.COLOR_BUFFER_BIT,0,0,0,0)
	glDrawMiniMap()
end

-- Like a Chili panel: corners and edges of the image keep their size.
local function DrawFrameTiles(skin, texInfo, x, top, width, height)
	local scale = WG.uiScale or 1
	local left, up, right, down = unpack(skin.tiles)
	local tileScale = math.min(scale, width/(left + right), height/(up + down))
	local xs = {x, x + left*tileScale, x + width - right*tileScale, x + width}
	local ys = {top, top - up*tileScale, top - height + down*tileScale, top - height}
	local ss = {0, left/texInfo.xsize, 1 - right/texInfo.xsize, 1}
	local ts = {0, up/texInfo.ysize, 1 - down/texInfo.ysize, 1}
	for i = 1, 3 do
		for j = 1, 3 do
			gl.TexRect(xs[i], ys[j], xs[i + 1], ys[j + 1], ss[i], ts[j], ss[i + 1], ts[j + 1])
		end
	end
end

local function DrawFrame(skin, panelWidth, panelHeight, alpha)
	local opacity = options.opacity.value
	gl.Color(1, 1, 1, (opacity > 0 and opacity or 1)*alpha)
	gl.Texture(0, skin.file)
	if not frameList then
		local scale = WG.uiScale or 1
		-- An opaque background only lies behind the map, one with an opacity also behind the buttons.
		if opacity > 0 then
			panelWidth, panelHeight = window.width, window.height
		end
		frameList = gl.CreateList(DrawFrameTiles, skin, gl.TextureInfo(skin.file),
			window.x*scale, vsy - window.y*scale, panelWidth*scale, panelHeight*scale)
	end
	gl.CallList(frameList)
	gl.Texture(0, false)
	gl.Color(1, 1, 1, 1)
end

local function GetMapAlpha()
	local fade = options.fadeMinimapOnZoomOut.value
	if fade == 'none' then
		return 1
	end
	local alpha
	if WG.COFC_SkyBufferProportion ~= nil then --if nil, COFC is not enabled
		alpha = 1 - (WG.COFC_SkyBufferProportion)
	else
		local cs = Spring.GetCameraState()
		--NB: Value based on engine 98.0.1-403 source for OverheadController's maxHeight member variable calculation.
		local maxHeight = 9.5 * math.max(Game.mapSizeX, Game.mapSizeZ)/Game.squareSize
		alpha = 1 - (((cs.height or cs.py) - (maxHeight * 0.7)) / (maxHeight * 0.3))
	end
	--Guarantees a buffer of 0 alpha near full zoom-out, to help account for the camera following the map's elevation
	return math.min(math.max((alpha - 0.2) / 0.8, fade == 'full' and 0 or 0.3), 1)
end

function widget:DrawScreen()
	if not window then
		return
	end
	
	local alpha = window.visible and GetMapAlpha() or 0
	last_alpha = alpha
	window:SetStyle("buttons", "display", (options.hidebuttons.value or alpha < 0.1) and "none" or "flex")
	
	if alpha < 0.01 then
		SetMapRectangle(0, 0, 0, 0) --// a phantom map still clickable if this is not present.
		WG.MinimapPosition = nil
		WG.MinimapPositionSpringSpace = nil
		return
	end

	local skin = PANEL_SKINS[options.fancySkinning.value] or PANEL_SKINS.panel
	local padding = skin.padding
	local panelWidth, panelHeight = window.width, window.height
	if options.buttonsOnRight.value then
		panelWidth = panelWidth - iconsize*1.3
	else
		panelHeight = panelHeight - iconsize*1.3
	end
	
	local cx, cy = window.x + padding[1], window.y + padding[2]
	local cw, ch = panelWidth - padding[1] - padding[3], panelHeight - padding[2] - padding[4]
	if (options.use_map_ratio.value == 'armap') then
		cx,cy,cw,ch = AdjustMapAspectRatioToWindow(cx,cy,cw,ch)
	end
	
	local scale = WG.uiScale or 1
	SetMapRectangle(cx*scale, vsy - (cy + ch)*scale, cw*scale, ch*scale)
	if not WG.MinimapPosition then
		WG.MinimapPosition = {}
		WG.MinimapPositionSpringSpace = {}
	end
	local position, springPosition = WG.MinimapPosition, WG.MinimapPositionSpringSpace
	position[1], position[2], position[3], position[4] = cx, cy, cw, ch
	springPosition[1], springPosition[2], springPosition[3], springPosition[4] = cx, vsy/scale - cy - ch, cw, ch

	gl.PushAttrib(GL.ALL_ATTRIB_BITS)
	gl.MatrixMode(GL.PROJECTION)
	gl.PushMatrix()
	gl.MatrixMode(GL.MODELVIEW)
	gl.PushMatrix()

	gl.Blending(true)
	DrawFrame(skin, panelWidth, panelHeight, (options.fadeMinimapOnZoomOut.value == 'full' and alpha) or 1)

	if fbo ~= nil and fadeShader ~= nil then
		gl.ActiveFBO(fbo, DrawMiniMap)
		gl.Blending(true)

		gl.Texture(0, offscreentex)
		gl.UseShader(fadeShader)
		gl.Uniform(alphaLoc, alpha)
		gl.Uniform(boundsLoc, mapX/vsx, mapY/vsy, mapWidth/vsx, mapHeight/vsy)
		gl.Uniform(screenLoc, vsx, vsy)
		gl.TexRect(-1-0.25/vsx,1+0.25/vsy,1+0.25/vsx,-1-0.25/vsy)

		gl.Texture(0, false)
		gl.Blending(false)
		gl.UseShader(0)
	else
		glDrawMiniMap()
	end

	gl.MatrixMode(GL.PROJECTION)
	gl.PopMatrix()
	gl.MatrixMode(GL.MODELVIEW)
	gl.PopMatrix()
	gl.PopAttrib()
end
