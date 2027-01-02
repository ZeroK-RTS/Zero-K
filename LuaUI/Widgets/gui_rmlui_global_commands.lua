function widget:GetInfo()
	return {
		name      = "RmlUi Global Commands",
		desc      = "Holds global commands, map overlays, playerlist display and other stuff (RmlUi version of Chili Global Commands).",
		author    = "GoogleFrog, Sparkezel",
		date      = "16 November 2016",
		license   = "GNU GPL, v2 or later",
		layer     = -11,
		enabled   = false,
		replaces  = "Chili Global Commands",
	}
end

VFS.Include("LuaRules/Configs/customcmds.h.lua")
local GlobalCommandButtons = VFS.Include("LuaUI/Headers/global_command_buttons.lua")
local RmlWindow = VFS.Include("LuaUI/Headers/rmlui/window.lua")

local BUTTON_SIZE = 25
local BUTTON_PLACE_SPACE = 27
local IMAGE_SIZE = 21

local COLOR_WIDGET, COLOR_PATH, COLOR_OPTION = "Local Team Colors", "Settings/Interface/Team Colors", "colorSetting"
local COLOR_POSITION = 3
local COLOR_ITEM_HEIGHT = 26

local window
local commandButtonOffset

local function toggleTeamColors()
	if WG.LocalColor and WG.LocalColor.localTeamColorToggle then
		WG.LocalColor.localTeamColorToggle()
	else
		Spring.SendCommands("luaui enablewidget Local Team Colors")
	end
end

local mapOverlay
local colorsOpen = false
local wasHovered = false

local buttons = {}
local strings = {
	toggle_eco_display = {"", ""},
	place_retreat_zone = {"", ""},
	place_ferry_route = {"", ""},
	viewstandard = {"", ""},
	viewheightmap = {"", ""},
	viewblockmap = {"", ""},
	viewfow = {"", ""},
	clearmapmarks = {"", ""},
	lastmsgpos = {"", ""},
}

local function GetInset()
	return (options.fancySkinning.value == "panel" and 0) or 5
end

options_path = 'Settings/HUD Panels/Global Commands'
options = {
	background_opacity = {
		type = "number",
		value = 1, min = 0, max = 1, step = 0.01,
	},
	clearmapmarks = {
		type = 'button',
		action = 'clearmapmarks',
	},
	lastmsgpos = {
		type = 'button',
		action = 'lastmsgpos',
	},
	viewstandard = {
		type = 'button',
		action = 'showstandard',
	},
	viewheightmap = {
		type = 'button',
		action = 'showelevation',
	},
	viewblockmap = {
		type = 'button',
		action = 'showpathtraversability',
	},
	viewfow = {
		type = 'button',
		action = 'togglelos',
	},
	simplifiedteamcolor = {
		name = 'Simplified Team Colors',
		desc = 'Toggles simplified team colors.',
		type = 'button',
		OnChange = toggleTeamColors,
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
	},
	fancySkinning = {
		name = 'Fancy Skinning',
		type = 'radioButton',
		value = 'panel',
		items = {
			{key = 'panel', name = 'None'},
			--{key = 'panel_0001', name = 'Flush',},
			{key = 'panel_0001_small', name = 'Flush Small',},
			{key = 'panel_1001_small', name = 'Top Left',},
		},
		OnChange = function (self)
			if not window then
				return
			end
			window:SetAttribute("background", "class", "zk-" .. self.value:gsub("_", "-"))
			-- The fancy panels keep the buttons away from their edges.
			local inset = GetInset()
			window:SetStyle("buttons", "left", inset .. "dp")
			window:SetStyle("buttons", "top", (inset - 1) .. "dp")
			window:SetStyle("buttons", "right", inset .. "dp")
			window:SetStyle("buttons", "bottom", inset .. "dp")
		end,
		hidden = true,
		ignoreReset = true,
		noHotkey = true,
	},
	hide = {
		name = 'Hide GBC',
		desc = 'Hides the Global Bar of Commands.',
		type = 'bool',
		value = false,
		hidden = true, -- hidden on purpose
		noHotkey = true,
		OnChange = function (self)
			if window then
				window:SetVisibility(not self.value)
			end
		end,
	},
}

local function UpdateTooltips()
	for k, button in pairs(buttons) do
		local str = strings[button.option or k]
		local hotkey = WG.crude.GetHotkey(button.action) or ''
		if hotkey ~= '' then
			hotkey = ' (\255\0\255\0' .. hotkey:upper() .. '\008)'
		end
		window:SetTooltip(button.id, str[1] .. hotkey .. "\n\n" .. str[2])
	end
end

local function languageChanged ()
	for k, str in pairs(strings) do
		str[1] = WG.Translate ("interface", k .. "_name")
		str[2] = WG.Translate ("interface", k .. "_desc")
	end

	options.background_opacity.name = WG.Translate ("interface", "opacity")

	local bulk_translate_options = {"viewstandard", "viewheightmap", "viewfow", "viewblockmap", "clearmapmarks", "lastmsgpos"}
	for i = 1, #bulk_translate_options do
		local opt = bulk_translate_options[i]
		options[opt].name = strings[opt][1]
		options[opt].desc = strings[opt][2]
	end

	window:SetTooltip("colorselector", WG.Translate("interface", "teamcolor_selector"))
	window:SetTooltip("overlayselector", WG.Translate("interface", "overlay_selector"))
	UpdateTooltips()
end

local function OpenSettings(path)
	WG.crude.OpenPath(path)
	WG.crude.ShowMenu()
end

-- Below the bar, or above it where the screen ends.
local function PlaceList(id, top, bottom, height)
	local _, screenHeight = Spring.GetViewSizes()
	if window.y + top + height > screenHeight then
		top = bottom - height
	end
	window:SetStyle(id, "top", top .. "dp")
	window:SetStyle(id, "height", height .. "dp")
end

local function SetColorsOpen(open)
	colorsOpen = open
	window:SetShown("colors", open)
	window:SetClass("colorselector", "open", open)
end

local function GetImageRml(id, file)
	local width, height = RmlWindow.FitImage(file, IMAGE_SIZE, IMAGE_SIZE)
	return ('<texture id="%s-image" src="%s" style="left: %.1fdp; top: %.1fdp; width: %.1fdp; height: %.1fdp;%s"/>'):format(
		id, file or "", (BUTTON_SIZE - width)/2, (BUTTON_SIZE - height)/2, width, height, file and "" or " display: none;")
end

local function AddButton(parentId, id, x, y, file, settingsPath, onClick)
	window:AddElement(parentId, id, "zk-button zk-button-tiny", GetImageRml(id, file))
	window:SetStyle(id, "left", x .. "dp")
	window:SetStyle(id, "top", y .. "dp")
	window:OnClick(id, function()
		if id ~= "colorselector" then
			SetColorsOpen(false)
		end
		local _,_, meta,_ = Spring.GetModKeyState()
		if meta then
			OpenSettings(settingsPath)
		else
			onClick()
		end
	end)
end

local function MakeCommandButton(parentId, id, x, y, file, params, onClick)
	local option, command = params.option, params.command
	local action = params.action or WG.crude.GetActionName(options_path, options[option])
	
	AddButton(parentId, id, x, y, file, (command and "Hotkeys/Commands/Targeted") or options_path, function()
		if command then
			local left, right = true, false
			local alt, ctrl, meta, shift = Spring.GetModKeyState()
			local index = Spring.GetCmdDescIndex(command)
			Spring.SetActiveCommand(index, 1, left, right, alt, ctrl, meta, shift)
		else
			Spring.SendCommands(action)
		end
		if onClick then
			onClick()
		end
	end)
	return {id = id, option = option, action = action}
end

local function OpenColors()
	local option = WG.GetWidgetOption(COLOR_WIDGET, COLOR_PATH, COLOR_OPTION)
	if not (option and option.items) then
		toggleTeamColors()
		return
	end
	local rml = {}
	for i = 1, #option.items do
		local item = option.items[i]
		rml[i] = ('<div id="colors-%d" class="color%s" style="top: %ddp;">%s</div>'):format(
			i, (item.key == option.value and " zk-selected") or "", 3 + (i - 1)*COLOR_ITEM_HEIGHT, RmlWindow.Escape(item.name))
	end
	window:SetRml("colors", table.concat(rml))
	for i = 1, #option.items do
		window:OnClick("colors-" .. i, function()
			SetColorsOpen(false)
			WG.SetWidgetOption(COLOR_WIDGET, COLOR_PATH, COLOR_OPTION, option.items[i].key)
		end)
	end
	
	local inset = GetInset()
	local buttonTop = inset - 1
	window:SetStyle("colors", "left", (inset + (COLOR_POSITION - 1)*BUTTON_PLACE_SPACE - 40) .. "dp")
	PlaceList("colors", buttonTop + BUTTON_SIZE + 7, buttonTop + 7, #option.items*COLOR_ITEM_HEIGHT + 10)
	SetColorsOpen(true)
end

-- RmlUi keeps clicks on its windows from the engine's mouse state, but they take the focus.
local function UpdateColors()
	if not colorsOpen or WG.RmlUiHover == window then
		return
	end
	local _, _, left, middle, right = Spring.GetMouseState()
	local focus = window.context.focus_element
	if left or middle or right or (focus and focus.owner_document) then
		SetColorsOpen(false)
	end
end

local function MakeDropdownButtons(x, overlays)
	local listOpen = false
	local function SetListOpen(open)
		listOpen = open
		if open then
			PlaceList("overlays", window.height, 0, #overlays*BUTTON_PLACE_SPACE + 8)
		end
		window:SetShown("overlays", open)
	end
	local function HideSelector()
		SetListOpen(false)
	end
	
	local overlayImageMap = {}
	for i = 1, #overlays do
		local image, option, drawMode = overlays[i][1], overlays[i][2], overlays[i][3]
		buttons["overlay_" .. option] = MakeCommandButton("overlays", option, 6, 4 + (i - 1)*BUTTON_PLACE_SPACE, image, {option = option}, HideSelector)
		overlayImageMap[drawMode] = image
	end
	
	AddButton("buttons", "overlayselector", x, 0, nil, options_path, function()
		SetListOpen(not listOpen)
	end)
	
	local externalFunctions = {}
	
	local oldDrawMode
	function externalFunctions.UpdateOverlayImage()
		local newDrawMode = Spring.GetMapDrawMode()
		if newDrawMode == oldDrawMode then
			return
		end
		oldDrawMode = newDrawMode
		window:SetImage("overlayselector-image", overlayImageMap[newDrawMode])
	end
	
	return externalFunctions
end

local addedCount = 0
local addedButtons = {}
local function RemoveAddedButton(index)
	local button = table.remove(addedButtons, index)
	window:RemoveElement(button.id)
	for i = index, #addedButtons do
		button = addedButtons[i]
		button.x = button.x - BUTTON_PLACE_SPACE
		window:SetStyle(button.id, "left", button.x .. "dp")
	end
	commandButtonOffset = commandButtonOffset - BUTTON_PLACE_SPACE
end

local function UpdateAddedButtons()
	local commands = GlobalCommandButtons.GetButtons()
	for i = #addedButtons, 1, -1 do
		if addedButtons[i].command.removed then
			RemoveAddedButton(i)
		end
	end
	for i, command in ipairs(commands) do
		local button = addedButtons[i]
		if not button then
			addedCount = addedCount + 1
			button = {id = "added" .. addedCount, x = commandButtonOffset, command = command}
			addedButtons[i] = button
			AddButton("buttons", button.id, button.x, 0, command.image, options_path, function() command:Click() end)
			commandButtonOffset = commandButtonOffset + BUTTON_PLACE_SPACE
		end
		if button.tooltip ~= command.tooltip then
			button.tooltip = command.tooltip
			window:SetTooltip(button.id, command.tooltip)
		end
		if button.visible ~= command.visible then
			button.visible = command.visible
			window:SetShown(button.id, command.visible)
		end
	end
end

local function InitializeControls()
	local overlayConfig = {
		{nil, 'viewstandard', "normal"},
		{'LuaUI/images/map/fow.png', 'viewfow', "los"},
		{'LuaUI/images/map/heightmap.png', 'viewheightmap', "height"},
		{'LuaUI/images/map/blockmap.png', 'viewblockmap', "pathTraversability"},
	}
	
	-- Overlay related buttons
	local offset = 0
	
	mapOverlay = MakeDropdownButtons(offset, overlayConfig)
	mapOverlay.UpdateOverlayImage()
	offset = offset + BUTTON_PLACE_SPACE
	
	-- handled differently because command is registered in another widget
	buttons.toggle_eco_display = MakeCommandButton("buttons", "eco", offset, 0,
		'LuaUI/images/map/metalmap.png',
		{action = 'showeco'}
	)
	offset = offset + BUTTON_PLACE_SPACE
	
	AddButton("buttons", "colorselector", offset, 0, 'LuaUI/images/map/minimap_colors_simple.png', options_path, function()
		if colorsOpen then
			SetColorsOpen(false)
		else
			OpenColors()
		end
	end)
	offset = offset + BUTTON_PLACE_SPACE
	
	buttons.clearmapmarks = MakeCommandButton("buttons", "clearmapmarks", offset, 0,
		'LuaUI/images/drawingcursors/eraser.png',
		{option = 'clearmapmarks'}
	)
	offset = offset + BUTTON_PLACE_SPACE
	
	buttons.lastmsgpos = MakeCommandButton("buttons", "lastmsgpos", offset, 0,
		'LuaUI/images/Crystal_Clear_action_flag.png',
		{option = 'lastmsgpos'}
	)
	offset = offset + BUTTON_PLACE_SPACE
	
	-- Global commands
	offset = offset + 0.5*BUTTON_PLACE_SPACE
	
	buttons.place_retreat_zone = MakeCommandButton("buttons", "retreat", offset, 0,
		'LuaUI/images/commands/Bold/retreat.png',
		{action = 'sethaven', command = CMD_RETREAT_ZONE}
	)
	offset = offset + BUTTON_PLACE_SPACE
	
	buttons.place_ferry_route = MakeCommandButton("buttons", "ferry", offset, 0,
		'LuaUI/images/commands/Bold/ferry.png',
		{action = 'setferry', command = CMD_SET_FERRY}
	)
	offset = offset + BUTTON_PLACE_SPACE
	
	commandButtonOffset = offset + 0.5*BUTTON_PLACE_SPACE
	UpdateAddedButtons()
end

function options.background_opacity.OnChange(self)
	if window then
		window:SetStyle("background", "image-color", RmlWindow.ToColor({1, 1, 1, self.value}))
	end
end

function widget:Update()
	mapOverlay.UpdateOverlayImage()
	UpdateColors()
	UpdateAddedButtons()
	local hovered = (WG.RmlUiHover == window)
	if hovered and not wasHovered then
		UpdateTooltips() -- hotkeys may have changed
	end
	wasHovered = hovered
end

local GlobalCommandBar = {}

function GlobalCommandBar.AddCommand(imageFile, tooltip, onClick)
	return GlobalCommandButtons.AddButton(imageFile, tooltip, onClick)
end

function GlobalCommandBar.RemoveCommand(button)
	GlobalCommandButtons.RemoveButton(button)
end

function widget:Initialize()
	window = RmlWindow.New(widget, {
		name = "globalCommandsWindow",
		document = "LuaUI/Widgets/rmlui/global_commands.rml",
		x = 0,
		y = 0,
		width = 370,
		height = 50,
		minWidth = 200,
		minHeight = 32,
		dockable = true,
		tweakDraggable = true,
		tweakResizable = true,
	})
	if not window then
		widgetHandler:RemoveWidget()
		return
	end
	
	InitializeControls()
	options.fancySkinning:OnChange()
	options.background_opacity:OnChange()
	options.hide:OnChange()
	
	WG.InitializeTranslation (languageChanged, GetInfo().name)
	WG.GlobalCommandBar = GlobalCommandBar
end

function widget:Shutdown()
	if window then
		WG.ShutdownTranslation(GetInfo().name)
	end
end
