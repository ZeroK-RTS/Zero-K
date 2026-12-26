--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function widget:GetInfo()
	return {
		name      = "RmlUi Integral Menu",
		desc      = "Integral Command Menu (RmlUi version of Chili Integral Menu)",
		author    = "GoogleFrog, Sparkezel",
		date      = "8 Novemember 2016",
		license   = "GNU GPL, v2 or later",
		layer     = math.huge-10,
		enabled   = false,
		handler   = true,
		replaces  = "Chili Integral Menu",
	}
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Spring localizations
local spEcho = Spring.Echo
local spGetActiveCommand = Spring.GetActiveCommand
local spGetCmdDescIndex = Spring.GetCmdDescIndex
local spGetFactoryCommands = Spring.GetFactoryCommands
local spGetModKeyState = Spring.GetModKeyState
local spGetMouseState = Spring.GetMouseState
local spGetRealBuildQueue = Spring.GetRealBuildQueue
local spGetSelectedUnits = Spring.GetSelectedUnits
local spGetSelectedUnitsCount = Spring.GetSelectedUnitsCount
local spGetSpectatingState = Spring.GetSpectatingState
local spGetUnitDefID = Spring.GetUnitDefID
local spGetUnitHealth = Spring.GetUnitHealth
local spGetUnitIsBuilding = Spring.GetUnitIsBuilding
local spGetUnitRepeat = Spring.Utilities.GetUnitRepeat
local spGetViewGeometry = Spring.GetViewGeometry
local spGiveOrderToUnit = Spring.GiveOrderToUnit
local spSetActiveCommand = Spring.SetActiveCommand

local GetUnitCost = Spring.Utilities.GetUnitCost

local RmlWindow = VFS.Include("LuaUI/Headers/rmlui/window.lua")

-- Configuration
include("colors.lua")
include("keysym.lua")
local specialKeyCodes = include("Configs/integral_menu_special_keys.lua")
local custom_cmd_actions = include("Configs/customCmdTypes.lua")
local cullingSettingsList, commandCulling =  include("Configs/integral_menu_culling.lua")
local transkey = include("Configs/transkey.lua")

local window

local MIN_HEIGHT = 80
local MIN_WIDTH = 200

local bigStateWidth, bigStateHeight = 4, 3
local smallStateWidth, smallStateHeight = 5, 3.4

local DRAW_NAME_COMMANDS = {
	[CMD.STOCKPILE] = true, -- draws stockpile progress (command handler sends correct string).
}

local REMOVE_TAG_FRAMES = 180 -- Game frames between reseting the tag removal table.

EPIC_NAME = "epic_chili_integral_menu_"
EPIC_NAME_UNITS = "epic_chili_integral_menu_tab_units"

local modOptions = Spring.GetModOptions()
local disabledTabs = {}

if modOptions.campaign_debug_units ~= "1" then
	if modOptions.integral_disable_economy == "1" then
		disabledTabs.economy = true
	end
	if modOptions.integral_disable_defence == "1" then
		disabledTabs.defence = true
	end
	if modOptions.integral_disable_special == "1" then
		disabledTabs.special = true
	end
	if modOptions.integral_disable_factory == "1" then
		disabledTabs.factory = true
	end
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Command Handling and lower variables

local commandPanels, commandPanelMap, commandDisplayConfig, hiddenCommands, textConfig, buttonLayoutConfig, instantCommands, cmdPosDef = include("Configs/integral_menu_config.lua")

local statePanel = {}
local tabPanel
local selectionIndex = 0
local returnToOrdersCommand = false
local simpleModeEnabled = true

local externalFunctions = {} -- Appear unused in repo but are used by missions.
local initialized = false

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Widget Options

options_path = 'Settings/HUD Panels/Command Panel'
options_order = {
	'simple_mode', 'enable_return_fire', 'enable_roam',
	'background_opacity',  'allowclickthrough', 'show_radar_icons', 'radar_icon_size', 'keyboardType2',  'selectionClosesTab', 'selectionClosesTabOnSelect', 'altInsertBehind',
	'unitsHotkeys2', 'ctrlDisableGrid', 'hide_when_spectating', 'small_icons', 'applyCustomGrid', 'label_apply',
	'label_tab', 'tab_economy', 'tab_defence', 'tab_special', 'tab_factory', 'tab_units',
	'tabFontSize', 'buttonFontScale', 'leftPadding', 'rightPadding', 'flushLeft', 'fancySkinning',
	'helpwindow', 'commands_reset_default', 'commands_enable_all', 'commands_disable_all', 'states_enable_all', 'states_disable_all',
}

local commandPanelPath = 'Hotkeys/Grid Hotkeys'
local customGridPath = 'Hotkeys/Grid Hotkeys/Custom'
local commandOptPath = 'Settings/Interface/Commands'

local missileSiloDefID = UnitDefNames.staticmissilesilo and UnitDefNames.staticmissilesilo.id

local function UpdateHolderSizes()
	if statePanel.buttons then
		if simpleModeEnabled then
			statePanel.buttons.SetDimensions(bigStateWidth, bigStateHeight, true)
		else
			statePanel.buttons.SetDimensions(smallStateWidth, smallStateHeight, true)
		end
		externalFunctions.UpdateCommands()
	end
end

local function SetSmallIcons(wantSmall)
	-- This function uses a bunch of pass by reference
	if wantSmall then
		textConfig.bottomLeft.x = "15%"
		textConfig.bottomLeft.bottom = 2
		buttonLayoutConfig.build.image = {
			x = "5%",
			y = "4%",
			right = "5%",
			bottom = 12,
			keepAspect = false,
			rectangleAspect = true,
		}
		buttonLayoutConfig.build.invisibleButton = false
		buttonLayoutConfig.buildunit.image = {
			x = "5%",
			y = "4%",
			right = "5%",
			bottom = 12,
			keepAspect = false,
			rectangleAspect = true,
		}
		buttonLayoutConfig.buildunit.invisibleButton = false
	else
		textConfig.bottomLeft.x = "10%"
		textConfig.bottomLeft.bottom = "10%"
		buttonLayoutConfig.build.image = {
			x = 0,
			y = 0,
			right = 1,
			bottom = 1,
			keepAspect = false,
		}
		buttonLayoutConfig.build.invisibleButton = true
		buttonLayoutConfig.buildunit.image = {
			x = 0,
			y = 0,
			right = 1,
			bottom = 1,
			keepAspect = false,
		}
		buttonLayoutConfig.buildunit.invisibleButton = true
	end
end

local function DeleteAllButtons()
	if statePanel.buttons then
		statePanel.buttons.DeleteButtons()
	end
	if commandPanels then
		for i = 1, #commandPanels do
			local data = commandPanels[i]
			if data.buttons then
				data.buttons.DeleteButtons()
			end
			if data.queue then
				data.queue.DeleteButtons()
			end
		end
	end
end

options = {
	simple_mode = {
		name = "Large State Icons",
		desc = "Large state icons are arranged in four rows and display their hotkey (if the hotkey is short). When disabled, the icons are arranged in five rows and do not display hotkeys. Individual states can be added or removed under Settings -> Interface -> Commands.",
		type = 'bool',
		value = true,
		OnChange = function(self)
			simpleModeEnabled = self.value
			UpdateHolderSizes()
		end,
	},
	enable_return_fire = {
		name = "Enable return fire state",
		desc = "When enabled, the Hold Fire state is extended to a three-option toggle with Return Fire as an additional option.",
		type = 'bool',
		value = false,
		OnChange = function(self)
			WG.RemoveReturnFireState = not self.value
			if commandDisplayConfig then
				commandDisplayConfig[CMD.FIRE_STATE].useAltConfig = self.value
			end
			externalFunctions.UpdateCommands()
		end,
		path = commandOptPath,
		simpleMode = true,
		everyMode = true,
	},
	enable_roam = {
		name = "Enable roam move state",
		desc = "When enabled, the Hold Position state is extended to a three-option toggle with Roam as an additional option.",
		type = 'bool',
		value = false,
		OnChange = function(self)
			WG.RemoveRoamState = not self.value
			if commandDisplayConfig then
				commandDisplayConfig[CMD.MOVE_STATE].useAltConfig = self.value
			end
			externalFunctions.UpdateCommands()
		end,
		path = commandOptPath,
		simpleMode = true,
		everyMode = true,
	},
	background_opacity = {
		name = "Opacity",
		type = "number",
		value = 0.8, min = 0, max = 1, step = 0.01,
		OnChange = function(self)
			window:SetStyle("background", "image-color", RmlWindow.ToColor({1, 1, 1, self.value}))
		end,
	},
	allowclickthrough = {
		name = 'Allow clicking through',
		type='bool',
		value=false,
		desc = 'Mouse clicks through empty parts of the panel act on whatever is underneath.',
		OnChange = function(self)
			window:SetStyle("background", "pointer-events", self.value and "none" or "auto")
		end,
	},
	show_radar_icons = {
		name = 'Show Radar Icons',
		type='bool',
		value=false,
		update_on_the_fly=true,
		desc = 'Displays the unit radar icons in the top-right corner of their build button in the command panel.',
		OnChange = function(self)
			-- An icon that is added to a button already shown would not appear.
			DeleteAllButtons()
			externalFunctions.UpdateCommands()
		end,
	},
	radar_icon_size = {
		name = "Radar Icon Size",
		type = "number",
		value = 50, min = 1, max = 100, step = 1,
		update_on_the_fly=true,
		desc = 'Determines the size of the unit radar icons in the command panel.',
		OnChange = function(self)
			externalFunctions.UpdateCommands()
		end,
	},
	keyboardType2 = {
		type='radioButton',
		name='Grid Keyboard Layout',
		items = {
			{name = 'QWERTY (standard)',key = 'qwerty', hotkey = nil},
			{name = 'QWERTZ (central Europe)', key = 'qwertz', hotkey = nil},
			{name = 'AZERTY (France)', key = 'azerty', hotkey = nil},
			{name = 'Colemak (standard)', key = 'colemak', hotkey = nil},
			{name = 'Dvorak (standard)', key = 'dvorak', hotkey = nil},
			{name = 'Workman (standard)', key = 'workman', hotkey = nil},
			{name = 'Configure in "Custom" (below)', key = 'custom', hotkey = nil},
			{name = 'Disable Grid Keys', key = 'none', hotkey = nil},
		},
		value = 'qwerty',  --default at start of widget
		noHotkey = true,
		path = commandPanelPath,
	},
	selectionClosesTab = {
		name = 'Construction Closes Tab',
		desc = "When enabled, issuing or cancelling a construction command will switch back to the Orders tab (except for build options in the factory queue tab).",
		type = 'bool',
		value = true,
		noHotkey = true,
	},
	selectionClosesTabOnSelect = {
		name = 'Selection Closes Tab',
		desc = "When enabled, selecting a construction command will switch back to the Orders tab (except for build options in the factory queue tab).",
		type = 'bool',
		value = false,
		noHotkey = true,
	},
	altInsertBehind = {
		name = 'Alt Inserts Behind',
		desc = "When enabled, the Alt modifier will insert construction behind the current item in the queue. When disabled, and if the factory is not set to repeat, Alt will insert the command in front of the current construction (destroying its progress).",
		type = 'bool',
		value = true,
		noHotkey = true,
	},
	unitsHotkeys2 = {
		name = 'Factories use grid',
		desc = "When enabled, factory unit production uses grid hotkeys.",
		type = 'bool',
		value = true,
		noHotkey = true,
		path = commandPanelPath,
	},
	ctrlDisableGrid = {
		name = 'Ctrl Disables Hotkeys',
		desc = "When enabled, grid and tab hotkeys will deactivate while Ctrl is held. This allows for Ctrl+key hotkeys to be used while a construtor or factory is selected.",
		type = 'bool',
		value = true,
		noHotkey = true,
	},
	hide_when_spectating = {
		name = 'Hide when Spectating',
		type = 'bool',
		value = false,
		noHotkey = true,
	},
	small_icons = {
		name = 'Small construction icons',
		type = 'bool',
		value = false,
		OnChange = function(self)
			SetSmallIcons(self.value)
			DeleteAllButtons()
			externalFunctions.UpdateCommands()
		end
	},
	applyCustomGrid = {
		name = "Apply Changes",
		type = 'button',
		path = customGridPath,
	},
	label_apply = {
		type = 'text',
		name = 'Note: Click above to refresh',
		value = 'Update modified custom grid hotkeys by clicking the button above. Reselecting any selected units may also be required. Note that "Apply Changes" can be bound to a key for convenience.',
		path = customGridPath
	},
	label_tab = {
		type = 'label',
		name = 'Tab Hotkeys',
		path = commandPanelPath
	},
	tab_economy = {
		name = "Economy Tab",
		desc = "Switches to economy tab.",
		type = 'button',
		path = commandPanelPath,
	},
	tab_defence = {
		name = "Defence Tab",
		desc = "Switches to defence tab.",
		type = 'button',
		path = commandPanelPath,
	},
	tab_special = {
		name = "Special Tab",
		desc = "Switches to special tab.",
		type = 'button',
		path = commandPanelPath,
	},
	tab_factory = {
		name = "Factory Tab",
		desc = "Switches to factory tab.",
		type = 'button',
		path = commandPanelPath,
	},
	tab_units = {
		name = "Units Tab",
		desc = "Switches to units tab.",
		type = 'button',
		path = commandPanelPath,
	},
	leftPadding = {
		name = 'Left Padding',
		type = 'number',
		value = 0,
		advanced = true,
		min = 0, max = 500, step=1,
	},
	tabFontSize = {
		name = "Tab Font Size",
		type = "number",
		value = 14, min = 8, max = 30, step = 1,
	},
	buttonFontScale = {
		name = "Button Font Scale",
		type = "number",
		value = 1, min = 1, max = 3, step = 0.01,
		OnChange = function()
			DeleteAllButtons()
			externalFunctions.UpdateCommands()
		end,
	},
	rightPadding = {
		name = 'Right Padding',
		type = 'number',
		value = 0,
		advanced = true,
		min = 0, max = 500, step=1,
	},
	flushLeft = {
		name = 'Flush Left',
		type = 'bool',
		value = false,
		hidden = true,
		ignoreReset = true,
		noHotkey = true,
	},
	fancySkinning = {
		name = 'Fancy Skinning',
		type = 'bool',
		value = false,
		hidden = true,
		ignoreReset = true,
		noHotkey = true,
	},
	label_super_grid_config = {
		type = 'label',
		name = 'Tab specific overrides',
		path = customGridPath
	},
	
	helpwindow = {
		name = 'Command Visibility',
		type = 'text',
		value = "Each command can be hidden from the command panel, with some advanced ones hidden by default. Hotkeys can be used to issue commands or toggle states even when hidden.",
		path = commandOptPath,
		simpleMode = true,
		everyMode = true,
	},
	commands_reset_default = {
		type = 'button',
		name = "Reset to default",
		desc = "Show the basic commands and hide the advanced ones",
		OnChange = function ()
			for i = 1, #cullingSettingsList do
				local data = cullingSettingsList[i]
				if data.cmdID then
					local name = "cmd_" .. data.cmdID
					options[name].value = data.default
					commandCulling[data.cmdID] = not data.default
				end
			end
		end,
		path = commandOptPath .. '/Presets',
		simpleMode = true,
		everyMode = true,
	},
	commands_enable_all = {
		type = 'button',
		name = "Show all commands",
		OnChange = function ()
			for i = 1, #cullingSettingsList do
				local data = cullingSettingsList[i]
				if data.cmdID and not data.state then
					local name = "cmd_" .. data.cmdID
					options[name].value = true
					commandCulling[data.cmdID] = false
				end
			end
		end,
		path = commandOptPath .. '/Presets',
		simpleMode = true,
		everyMode = true,
	},
	commands_disable_all = {
		type = 'button',
		name = "Hide all commands",
		OnChange = function ()
			for i = 1, #cullingSettingsList do
				local data = cullingSettingsList[i]
				if data.cmdID and not data.state then
					local name = "cmd_" .. data.cmdID
					options[name].value = false
					commandCulling[data.cmdID] = true
				end
			end
		end,
		path = commandOptPath .. '/Presets',
		simpleMode = true,
		everyMode = true,
	},
	states_enable_all = {
		type = 'button',
		name = "Show all states",
		OnChange = function ()
			for i = 1, #cullingSettingsList do
				local data = cullingSettingsList[i]
				if data.cmdID and data.state then
					local name = "cmd_" .. data.cmdID
					options[name].value = true
					commandCulling[data.cmdID] = false
				end
			end
		end,
		path = commandOptPath .. '/Presets',
		simpleMode = true,
		everyMode = true,
	},
	states_disable_all = {
		type = 'button',
		name = "Hide all states",
		OnChange = function ()
			for i = 1, #cullingSettingsList do
				local data = cullingSettingsList[i]
				if data.cmdID and data.state then
					local name = "cmd_" .. data.cmdID
					options[name].value = false
					commandCulling[data.cmdID] = true
				end
			end
		end,
		path = commandOptPath .. '/Presets',
		simpleMode = true,
		everyMode = true,
	},
}

local function AddCustomGridOptions()
	for i = 1, 3 do
		for j = 1, 6 do
			local optName = "customgrid" .. i .. j
			options[optName] = {
				name = "Column " .. j .. ", row " .. i,
				type = 'button',
				path = customGridPath,
				dontRegisterAction = true,
				bindWithoutMod = true,
			}
			options_order[#options_order + 1] = optName
		end
	end

	options_order[#options_order + 1] = "label_super_grid_config"

	-- Needed now for epicmenu loading
	local hotkeyTabNames = {
		{"economy", "Economy"},
		{"defence", "Defence"},
		{"special", "Special"},
		{"factory", "Factory"},
		{"units_factory", "Units"},
	}

	for name = 1, #hotkeyTabNames do
		local optPrefix = "customgrid_override_" .. hotkeyTabNames[name][1]
		local pathName = customGridPath .. "/" .. hotkeyTabNames[name][2]
		for i = 1, 3 do
			for j = 1, 6 do
				local optName = optPrefix .. i .. j
				options[optName] = {
					name = "Column " .. j .. ", row " .. i,
					type = 'button',
					path = pathName,
					dontRegisterAction = true,
					bindWithoutMod = true,
				}
				options_order[#options_order + 1] = optName
			end
		end
	end
end
AddCustomGridOptions()

local function TabClickFunction(mouse)
	if not mouse then
		return false
	end
	local _,_, meta,_ = spGetModKeyState()
	if not meta then
		return false
	end
	WG.crude.OpenPath(options_path) --// click+ space on integral-menu tab will open a integral options.
	WG.crude.ShowMenu() --make epic Chili menu appear.
	return true
end

local function AddCommandCullOptions()
	for i = 1, #cullingSettingsList do
		local data = cullingSettingsList[i]
		if data.label then
			local name = "integralCommands" .. data.label
			options[name] = {
				type = 'label',
				name = data.label,
				path = commandOptPath,
				simpleMode = true,
				everyMode = true,
			}
			options_order[#options_order + 1] = name
		else
			local name = "cmd_" .. data.cmdID
			options[name] = {
				name = data.name,
				desc = "Show the " .. data.name .. (data.state and " state" or " command") ..  " on the command panel.",
				type = 'bool',
				value = not commandCulling[data.cmdID],
				noHotkey = true,
				OnChange = function(self)
					commandCulling[data.cmdID] = not self.value
					externalFunctions.UpdateCommands()
				end,
				path = commandOptPath,
				simpleMode = true,
				everyMode = true,
			}
			options_order[#options_order + 1] = name
		end
	end
end

AddCommandCullOptions()

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Very Global Globals

local buttonsByCommand = {}
local alreadyRemovedTag = {}
local lastRemovedTagResetFrame = false

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Utility

local lastCmdID
local function UpdateButtonSelection(cmdID)
	if cmdID ~= lastCmdID then
		if lastCmdID and buttonsByCommand[lastCmdID] then
			buttonsByCommand[lastCmdID].SetSelection(false)
		end
		if buttonsByCommand[cmdID] then
			buttonsByCommand[cmdID].SetSelection(true)
		end
		lastCmdID = cmdID
	end
end

local gridKeysEnabled = true
local function SetGridHotkeysEnabled(newEnabled)
	if newEnabled == gridKeysEnabled then
		return
	end
	gridKeysEnabled = newEnabled
	
	if gridKeysEnabled then
		for i = 1, #commandPanels do
			local data = commandPanels[i]
			if data.gridHotkeys and ((not data.disableableKeys) or options.unitsHotkeys2.value) then
				data.buttons.ApplyGridHotkeys()
			end
		end
	else
		for i = 1, #commandPanels do
			local data = commandPanels[i]
			if data.gridHotkeys and ((not data.disableableKeys) or options.unitsHotkeys2.value) then
				data.buttons.RemoveGridHotkeys()
			end
		end
	end
end

local function UpdateReturnToOrders(cmdID)
	if returnToOrdersCommand and returnToOrdersCommand ~= cmdID then
		commandPanelMap.orders.tabButton.DoClick()
		returnToOrdersCommand = false
	end
	
	if (not returnToOrdersCommand) and options.ctrlDisableGrid.value then
		local alt, ctrl, meta, shift = spGetModKeyState()
		SetGridHotkeysEnabled(not ctrl)
	else
		SetGridHotkeysEnabled(not returnToOrdersCommand)
	end
end

local function ToKeysyms(key)
	if not key then
		return
	end
	if tonumber(key) then
		return KEYSYMS["N_" .. key], key
	end
	local keyCode = KEYSYMS[string.upper(key)]
	if keyCode == nil then
		keyCode = specialKeyCodes[key]
	end
	key = string.upper(key) or key
	key = string.gsub(key, "NUMPAD", "NP") or key
	key = string.gsub(key, "KP", "NP") or key
	return keyCode, key
end

local function GenerateCustomKeyMap()
	local ret = {}
	local gridMap = {}
	local keyAlreadyUsed = {}
	for i = 1, 3 do
		gridMap[i] = {}
		for j = 1, 6 do
			local key = WG.crude.GetHotkeyRaw("epic_chili_integral_menu_customgrid" .. i .. j)
			local code, humanName = ToKeysyms(key and key[1])
			if code and not keyAlreadyUsed[code] then
				gridMap[i][j] = humanName
				ret[code] = {i, j}
				keyAlreadyUsed[code] = true
			end
		end
	end
	
	local overrides = {}
	if commandPanels then
		for panel = 1, #commandPanels do
			local name = commandPanels[panel].name
			if options["customgrid_override_" .. name .. "11"] then
				local actionName = "epic_chili_integral_menu_customgrid_override_" .. name
				keyAlreadyUsed = {}
				for i = 1, 3 do
					for j = 1, 6 do
						local key = WG.crude.GetHotkeyRaw(actionName .. i .. j)
						local code, humanName = ToKeysyms(key and key[1])
						if code and not keyAlreadyUsed[code] then
							overrides[name] = overrides[name] or {keyMap = {}, gridMap = {}}
							overrides[name].gridMap[i] = overrides[name].gridMap[i] or {}
							overrides[name].gridMap[i][j] = humanName
							overrides[name].keyMap[code] = {i, j}
							keyAlreadyUsed[code] = true
						end
					end
				end
			end
		end
	end
	
	return ret, gridMap, overrides
end

local function GenerateGridKeyMap(name)
	if name == "custom" then
		local ret, gridMap, overrides = GenerateCustomKeyMap()
		return ret, gridMap, overrides
	end
	
	local keyboardLayouts = include("Configs/keyboard_layout.lua")
	local gridMap = (name and keyboardLayouts[name]) or {}
	local ret = {}
	for i = 1, #gridMap do
		for j = 1, #gridMap[i] do
			local key = KEYSYMS[gridMap[i][j]]
			if key then
				ret[key] = {i, j}
			else
				spEcho("LUA_ERRRUN", "Integral menu missing key for", i, j, name)
			end
		end
	end
	return ret, gridMap
end

local function RemoveAction(cmd, types)
	return widgetHandler.actionHandler:RemoveAction(widget, cmd, types)
end

--- Returns:
--- - hotkey: string - nil if hotkey is not set
local function GetHotkeyText(actionName)
	local hotkey = WG.crude.GetHotkey(actionName)
	if hotkey ~= '' then
		return GetGreenStr(hotkey)
	end
	return nil
end

local function GetStateHotkey(action, action_name, state_idx)
	local state_action = (action.actionOverride and action.actionOverride[state_idx]) or (action_name .. " " .. (state_idx - 1))
	local state_data = custom_cmd_actions[state_action]
	if state_data and state_data.cmdID then
		-- These are bound to an option of cmd_layout_handler.lua instead of to the action.
		local hotkey = WG.crude.GetOptionHotkey(nil, {wname = "Layout Handler", key = state_data.name})
		if hotkey and hotkey ~= '' then
			return hotkey
		end
	end
	return WG.crude.GetHotkey(state_action)
end

--- Returns:
--- - states: Table - See customCmdTypes.lua
--- - hotkeys: Table[state_idx, value_text], nil if action cannot be found or action has no states; value_text is
---   "(none)" if a hotkey is not set
--- - n: Integer - number of hotkeys that are set, nil under same conditions as for hotkeys
local function GetHotkeysForStatesText(action_name)
	local action = custom_cmd_actions[action_name]
	if not action then return nil end
	local states = action.states
	if not states then return nil end
	local hotkeys = {}
	local n = 0
	for state_idx = 1, #states do
		local hotkey = GetStateHotkey(action, action_name, state_idx)
		if not hotkey or hotkey == '' then
			hotkey = "(none)"
		else
			n = n + 1
		end
		hotkeys[state_idx] = hotkey
	end
	return action.states, hotkeys, n
end

local function GetActionHotkey(actionName)
	return WG.crude.GetHotkey(actionName)
end

--- Combines the information about the command, its state and hotkeys
local function GetButtonTooltip(displayConfig, command, state)
	local PARAGRAPH = "\n  "

	local tooltip = state and displayConfig and displayConfig.stateTooltip and displayConfig.stateTooltip[state]
	if not tooltip then
		tooltip = (displayConfig and displayConfig.tooltip) or (command and command.tooltip)
	end
	if not tooltip then
		return nil
	end

	local action_name = command.action
	if not action_name then
		return nil
	end

	-- Append Toggle hotkey
	local hotkey_for_toggle = GetHotkeyText(action_name)
	if hotkey_for_toggle then
		tooltip = tooltip .. " (" .. GetGreenStr(hotkey_for_toggle) .. ")"
	end

	-- Append State hotkeys if any are set
	local states, hotkeys_for_states, number_of_set_hotkeys = GetHotkeysForStatesText(action_name)
	if displayConfig and displayConfig.stateNameOverride then
		states = displayConfig.stateNameOverride
	end
	
	if hotkeys_for_states and number_of_set_hotkeys > 0 then
		tooltip = tooltip .. PARAGRAPH .. "State Hotkeys:"
		for i = 1, #states do
			local state_name = states[i]
			local hotkey = hotkeys_for_states[i]
			tooltip = tooltip .. PARAGRAPH .. GetGreenStr(state_name .. ": " .. hotkey)
		end
	end

	return tooltip
end

local function TabListsAreIdentical(newTabList, tabList)
	if (not tabList) or (not newTabList) then
		return false
	end
	if #newTabList ~= #tabList then
		return false
	end
	for i = 1, #newTabList do
		if newTabList[i].name ~= tabList[i].name then
			return false
		end
	end
	return true
end

local function UpdateBackgroundSkin()
	local class = "zk-panel"
	if options.fancySkinning.value then
		local selectedCount = spGetSelectedUnitsCount()
		if selectedCount and selectedCount > 0 then
			class = options.flushLeft.value and "zk-panel-0120-small" or "zk-panel-2100-small"
		else
			class = options.flushLeft.value and "zk-panel-0110" or "zk-panel-1100"
		end
	end
	window:SetAttribute("background", "class", class)
	-- These skins have a border at the top.
	window:SetStyle("panels", "top", options.fancySkinning.value and "10dp" or "0")
end

local function GetCmdPosParameters(cmdID)
	local def = cmdPosDef[cmdID]
	if (not def) then
		if cmdID >= CMD_MORPH and cmdID < CMD_MORPH + 2000 then -- Includes CMD_MORPH and CMD_MORPH_STOP
			def = cmdPosDef[CMD_MORPH]
		end
		if cmdID < 0 then
			def = cmdPosDef[CMD_MISC_BUILD]
		end
	end
	
	if def then
		if simpleModeEnabled and def.posSimple then
			return def.posSimple, def.priority
		end
		return def.pos, def.priority
	end
	return 1, 100
end

local function GetDisplayConfig(cmdID, command)
	local displayConfig = commandDisplayConfig[cmdID]
	if cmdID >= CMD_MORPH_STOP and cmdID < CMD_MORPH_STOP + 1000 then
		displayConfig = commandDisplayConfig[CMD_MORPH_STOP]
	end
	if not displayConfig then
		return
	end
	if displayConfig.DynamicDisplayFunc then
		displayConfig = displayConfig.DynamicDisplayFunc(cmdID, command)
	end
	if displayConfig.useAltConfig then
		return displayConfig.altConfig
	end
	return displayConfig
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Command Queue Editing Implementation

local function MoveOrRemoveCommands(cmdID, factoryUnitID, commands, queuePosition, inputMult, reinsertPosition)
	if not commands then
		return
	end
	
	if (not lastRemovedTagResetFrame) or lastRemovedTagResetFrame + REMOVE_TAG_FRAMES < Spring.GetGameFrame() then
		alreadyRemovedTag = {}
		lastRemovedTagResetFrame = Spring.GetGameFrame()
	end
	
	-- delete from back so that the order is not canceled while under construction
	local i = queuePosition
	local j = 0
	while commands[i] and ((not inputMult) or j < inputMult) do
		local thisCmd = commands[i]
		local thisCmdID = thisCmd.id
		local cmdTag = thisCmd.tag
		if thisCmdID < 0 and not alreadyRemovedTag[cmdTag] then
			if thisCmdID ~= cmdID then
				break
			end
	
			alreadyRemovedTag[cmdTag] = true
			spGiveOrderToUnit(factoryUnitID, CMD.REMOVE, {cmdTag}, CMD.OPT_CTRL)
			if reinsertPosition then
				-- Copying Shift and Ctrl effectively multiplies the number of commands issued,
				-- because each of the five shift commands is an individual command.
				local opts = thisCmd.options
				local coded = opts.coded
				coded = Spring.Utilities.FilterOutBit(coded, CMD.OPT_SHIFT)
				coded = Spring.Utilities.FilterOutBit(coded, CMD.OPT_CTRL)
				spGiveOrderToUnit(factoryUnitID, CMD.INSERT, {reinsertPosition, cmdID, coded}, CMD.OPT_CTRL + CMD.OPT_ALT)
			end
			j = j + 1
		end
		i = i - 1
	end
end

local function MoveCommandBlock(factoryUnitID, queueCmdID, moveBlock, insertBlock)
	local commands = spGetFactoryCommands(factoryUnitID, -1)
	if not commands then
		return
	end
	
	-- Insert at the end of blocks which are after the move block
	if insertBlock > moveBlock then
		insertBlock = insertBlock + 1
	end
	
	-- Delete moved commands from the end of the block so look for the start of the next block.
	moveBlock = moveBlock + 1
	
	local movePos, insertPos
	local lastBlockCmdID
	local blockCount = 0
	local lastPosition = 0
	local i = 1
	local iterationEnd = #commands + 1
	while i <= iterationEnd and ((not movePos) or (not insertPos)) do
		local command = commands[i]
		local cmdID = command and command.id
		if (not cmdID) or cmdID < 0 then
			if cmdID ~= lastBlockCmdID then
				blockCount = blockCount + 1
				if blockCount == moveBlock then
					movePos = lastPosition
				elseif blockCount == insertBlock then
					insertPos = lastPosition
					-- Prevent canceling construction of identical units
					if cmdID == queueCmdID then
						insertPos = insertPos + 1
					elseif insertBlock > moveBlock then
						insertPos = insertPos - 1
					end
				end
				lastBlockCmdID = cmdID
			end
			lastPosition = i
		end
		i = i + 1
	end
	
	if not insertPos then
		insertPos = #commands
	end
	
	if not (movePos and insertPos) then
		return
	end
	
	MoveOrRemoveCommands(queueCmdID, factoryUnitID, commands, movePos, nil, insertPos)
end

local function QueueClickFunc(mouse, right, alt, ctrl, meta, shift, queueCmdID, factoryUnitID, queueBlock)
	local commands = spGetFactoryCommands(factoryUnitID, -1)
	if not commands then
		return true
	end
	
	-- Find the end of the block
	queueBlock = queueBlock + 1
	
	local queuePosition
	local lastBlockCmdID
	local blockCount = 0
	local lastPosition = 0
	local i = 1
	local iterationEnd = #commands + 1
	for i = 1, iterationEnd  do
		local command = commands[i]
		local cmdID = command and command.id
		if (not cmdID) or cmdID < 0 then
			if cmdID ~= lastBlockCmdID then
				blockCount = blockCount + 1
				if blockCount == queueBlock then
					queuePosition = lastPosition
					break
				end
				lastBlockCmdID = cmdID
			end
			lastPosition = i
		end
	end
	
	if not queuePosition then
		return true
	end
	
	if WG.noises then
		WG.noises.PlayResponse(factoryUnitID, queueCmdID)
	end
	
	if alt then
		MoveOrRemoveCommands(queueCmdID, factoryUnitID, commands, queuePosition, false, 0)
		return true
	end

	local inputMult = 1*(shift and 5 or 1)*(ctrl and 20 or 1)
	if right then
		MoveOrRemoveCommands(queueCmdID, factoryUnitID, commands, queuePosition, inputMult)
		return true
	end
	
	for i = 1, inputMult do
		spGiveOrderToUnit(factoryUnitID, CMD.INSERT, {queuePosition, queueCmdID, 0 }, CMD.OPT_ALT + CMD.OPT_CTRL)
	end
	return true
end

local function ClickFunc(mouse, cmdID, isStructure, factoryUnitID, fakeFactory, isQueueButton, queueBlock)
	local left, right = mouse == 1, mouse == 3
	local alt, ctrl, meta, shift = spGetModKeyState()
	
	-- RMB beats Alt since Alt is opposed to the concept of removing orders.
	if right then
		alt = false
	end
	
	if factoryUnitID and isQueueButton then
		if meta and cmdID then
			local bq = Spring.GetUnitCmdDescs(factoryUnitID)
			local bqidx = Spring.FindUnitCmdDesc(factoryUnitID, cmdID)
			if bqidx then
				local cmddsc = bq[bqidx]
				if cmddsc then
					local udid = UnitDefNames[cmddsc.name]
					if udid and WG.MakeStatsWindow then
						local x, y = spGetMouseState()
						WG.MakeStatsWindow(udid, x, y, factoryUnitID)
					end
				end
			end
		else
			QueueClickFunc(mouse, right, alt, ctrl, meta, shift, cmdID, factoryUnitID, queueBlock)
		end
		return true
	end

	if alt and factoryUnitID and options.altInsertBehind.value and (not fakeFactory) then
		-- Repeat alt has to be handled by engine so that the command is removed after completion.
		if not spGetUnitRepeat(factoryUnitID) then
			local inputMult = 1*(shift and 5 or 1)*(ctrl and 20 or 1)
			for i = 1, inputMult do
				spGiveOrderToUnit(factoryUnitID, CMD.INSERT, {1, cmdID, 0 }, CMD.OPT_ALT + CMD.OPT_CTRL)
			end
			if WG.noises then
				WG.noises.PlayResponse(factoryUnitID, cmdID)
			end
			return true
		end
	end
	
	local index = spGetCmdDescIndex(cmdID)
	if index then
		spSetActiveCommand(index, mouse or 1, left, right, alt, ctrl, meta, shift)
		if not instantCommands[cmdID] then
			UpdateButtonSelection(cmdID)
		end
		if alt and isStructure and WG.Terraform_SetPlacingRectangleCheck and WG.Terraform_SetPlacingRectangleCheck() then
			WG.Terraform_SetPlacingRectangle(-cmdID)
		end
	end
	return true
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Elements

local BOUNDS = {x = "left", y = "top", right = "right", bottom = "bottom", height = "height", align = "text-align"}

-- From the positions in the config, which are in Chili's form.
local function GetBoundsStyle(config)
	local style = ""
	for key, property in pairs(BOUNDS) do
		local value = config[key]
		if value then
			style = style .. property .. ": " .. value .. (type(value) == "number" and "dp; " or "; ")
		end
	end
	return style
end

local function GetHolder(parent, id, class)
	window:AddElement(parent, id, class)
	local holder = {
		id = id,
		visible = false,
	}
	function holder:SetVisibility(visible)
		self.visible = visible
		window:SetShown(id, visible)
	end
	return holder
end

-- Center and size in Chili's coordinates.
local function GetElementScreenPosition(id)
	local element = window:GetElement(id)
	local scale = WG.uiScale or 1
	local width, height = element.offset_width/scale, element.offset_height/scale
	return element.absolute_left/scale + width/2, element.absolute_top/scale + height/2, width, height
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Dragging in the queue

local queueButtons = {}
local draggedButton

local function OnDragStart(_, event)
	draggedButton = queueButtons[event.target_element.id]
	if draggedButton then
		draggedButton.StartDrag()
	end
end

local function OnDrag(_, event)
	if not draggedButton then
		return
	end
	local mx, my = event.parameters.mouse_x, event.parameters.mouse_y
	local button = event.target_element
	local x, y = mx - button.absolute_left, my - button.absolute_top
	local size = button.offset_width
	window:SetShown("drag-icon", not (x > 0 and x < size and y > 0 and y < button.offset_height))
	window:SetStyle("drag-icon", "left", (mx - size/2 - window.document.absolute_left) .. "px")
	window:SetStyle("drag-icon", "top", (my - size/2 - window.document.absolute_top) .. "px")
	window:SetStyle("drag-icon", "width", size .. "px")
	window:SetStyle("drag-icon", "height", size .. "px")
end

local function OnDragEnd(_, event)
	if not draggedButton then
		return
	end
	window:SetShown("drag-icon", false)
	local button = event.target_element
	local y = event.parameters.mouse_y - button.absolute_top
	if y >= 0 and y <= button.offset_height and button.offset_width > 0 then
		draggedButton.Drop(math.floor((event.parameters.mouse_x - button.absolute_left)/button.offset_width))
	end
	draggedButton = nil
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Button Panel

local BUTTON_RML = [[
<div class="back"></div>
<div class="glow"></div>
CAPTION
<div class="picture" id="ID-picture" style="BOUNDS">
	<texture class="IMAGE_CLASS" width="1000" height="1000" id="ID-image"/>
</div>
]]

local function GetButton(parent, name, selectionIndex, x, y, xStr, yStr, width, height, buttonLayout, isStructure, onClick)
	local cmdID
	local isStateCommand
	local usingGrid
	local factoryUnitID
	local fakeFactory
	local queueCount
	local isDisabled = false
	local isQueueButton = buttonLayout.queueButton
	local hotkeyText
	local keyToShowWhenVisible
	local overflowTooltip
	local isShown = true
	local hasRadarIcon, hasProgressBar
	local texts = {}
	
	local function DoClick(mouse)
		if buttonLayout.ClickFunction and buttonLayout.ClickFunction(cmdID and instantCommands[cmdID], isStateCommand) then
			return false
		end
		if isDisabled then
			return false
		end
		local success = ClickFunc(mouse, cmdID, isStructure, factoryUnitID, fakeFactory, isQueueButton, x)
		if success and onClick then
			-- Don't do the onClick if the command was not eaten by the menu.
			onClick(cmdID)
		end
		return success
	end
	
	local element = window:AddElement(parent.id, name, "zk-button", (BUTTON_RML:gsub("%u[%u_]+", {
		ID = name,
		CAPTION = buttonLayout.caption and ('<div class="caption">' .. buttonLayout.caption .. '</div>') or "",
		BOUNDS = GetBoundsStyle(buttonLayout.image),
		IMAGE_CLASS = buttonLayout.image.keepAspect and "fit" or "fill",
	})))
	element.style.left = xStr
	element.style.top = yStr
	element.style.width = width
	element.style.height = height
	window:SetClass(name, "invisible", buttonLayout.invisibleButton)
	window:SetClass(name, "queue-button", buttonLayout.dragAndDrop)
	window:OnClick(name, DoClick)
	
	local function SetImageTexture(texture1, texture2)
		window:SetImage(name .. "-image", texture1, texture2 or nil)
	end
	
	local function SetRadarIcon(texture)
		local id = name .. "-icon"
		if texture and not hasRadarIcon then
			hasRadarIcon = true
			window:AddElement(name .. "-picture", id, "radar-icon", '<texture class="fit" width="1000" height="1000" id="' .. id .. '-image"/>')
		end
		if hasRadarIcon then
			window:SetImage(id .. "-image", texture)
			window:SetStyle(id, "width", options.radar_icon_size.value .. "%")
			window:SetStyle(id, "height", options.radar_icon_size.value .. "%")
		end
	end
	
	local function SetImageFromConfig(displayConfig, command, state)
		if state and displayConfig then
			SetImageTexture(displayConfig.texture[state])
		elseif displayConfig then
			SetImageTexture(displayConfig.texture or (command and command.texture), displayConfig.tex2)
		elseif command then
			SetImageTexture(command.texture)
		else
			spEcho("Error, missing command displayConfig and command")
		end
	end
	
	local function SetText(textPosition, text)
		if isDisabled and textPosition ~= textConfig.bottomLeft.name then
			-- Only the cost stays.
			text = false
		end
		local id = name .. "-" .. textPosition
		if not texts[textPosition] then
			if not text then
				return
			end
			texts[textPosition] = true
			local config = textConfig[textPosition]
			local fontSize = math.floor(config.fontsize*options.buttonFontScale.value + 0.5)
			local textElement = window:AddElement(name, id, "text text-" .. textPosition)
			textElement:SetAttribute("style", GetBoundsStyle(config) .. "height: auto; font-size: " .. fontSize .. "dp;")
		end
		window:SetShown(id, text)
		if text then
			window:SetText(id, text)
		end
	end
	
	local externalFunctionsAndData = {
		DoClick = DoClick,
		selectionIndex = selectionIndex,
	}
	
	local function SetDisabled(newDisabled)
		if newDisabled == isDisabled then
			return
		end
		isDisabled = newDisabled
		window:SetClass(name, "disabled", isDisabled)
		SetText(textConfig.topLeft.name, hotkeyText)
	end
	
	function externalFunctionsAndData.SetProgressBar(proportion)
		local id = name .. "-progress"
		if not hasProgressBar then
			hasProgressBar = true
			window:AddElement(name .. "-picture", id, "progress", '<div id="' .. id .. '-done"></div>')
		end
		proportion = proportion or 0
		window:SetProgress(id .. "-done", proportion)
	end
	
	local function IsVisible()
		return isShown and parent.visible
	end
	
	function externalFunctionsAndData.IsShown()
		return isShown
	end
	
	function externalFunctionsAndData.SetShown(newShown)
		isShown = newShown
		window:SetShown(name, isShown)
	end
	
	function externalFunctionsAndData.RemoveGridHotkey(onlyWhenVisible)
		if onlyWhenVisible and not IsVisible() then
			keyToShowWhenVisible = -1
			return
		end
		if not usingGrid then
			return
		end
		usingGrid = false
		hotkeyText = nil
		SetText(textConfig.topLeft.name, nil)
	end
	
	local function SetGridKey(key)
		usingGrid = true
		hotkeyText = GetGreenStr(transkey[string.lower(key)] or key)
		SetText(textConfig.topLeft.name, hotkeyText)
	end
	
	function externalFunctionsAndData.UpdateGridHotkey(myGridMap, myOverride, onlyWhenVisible)
		local key
		if myOverride then
			key = myOverride[y] and myOverride[y][x]
		else
			key = myGridMap[y] and myGridMap[y][x]
		end

		if onlyWhenVisible and not IsVisible() then
			keyToShowWhenVisible = key or -1
			return
		end

		if not key then
			externalFunctionsAndData.RemoveGridHotkey()
			return
		end
		SetGridKey(key)
	end
	
	function externalFunctionsAndData.OnVisibleGridKeyUpdate()
		if not keyToShowWhenVisible then
			return
		end
		if keyToShowWhenVisible == -1 then
			externalFunctionsAndData.RemoveGridHotkey()
			keyToShowWhenVisible = false
			return
		end
		SetGridKey(keyToShowWhenVisible)
		keyToShowWhenVisible = false
	end
	
	function externalFunctionsAndData.SetQueueCommandParameter(newFactoryUnitID, newOverflowTooltip, newFakeFactory)
		factoryUnitID = newFactoryUnitID
		fakeFactory = newFakeFactory
		overflowTooltip = buttonLayout.dotDotOnOverflow and newOverflowTooltip
	end
	
	function externalFunctionsAndData.SetSelection(newIsSelected)
		window:SetClass(name, "selected", newIsSelected)
	end
	
	function externalFunctionsAndData.GetCommandID()
		return cmdID
	end
	
	function externalFunctionsAndData.IsDisabled()
		return isDisabled
	end
	
	function externalFunctionsAndData.SetBuildQueueCount(count)
		queueCount = count
		SetText(textConfig.queue.name, (not overflowTooltip) and count)
	end
	
	function externalFunctionsAndData.SetCommand(command, overrideCmdID, notGlobal)
		-- If overrideCmdID is negative then command can be nil.
		cmdID = overrideCmdID or command.id
		if not notGlobal then
			buttonsByCommand[cmdID] = externalFunctionsAndData
		end
		externalFunctionsAndData.SetSelection((not notGlobal) and cmdID == lastCmdID)
		
		isStateCommand = command and (command.type == CMDTYPE.ICON_MODE and #command.params > 1)
		local state = isStateCommand and (((WG.GetOverriddenState and WG.GetOverriddenState(cmdID)) or command.params[1]) + 1)
		local isBuild = (cmdID < 0)
		local displayConfig = GetDisplayConfig(cmdID, command)
		
		if command then
			SetDisabled(command.disabled)
			-- Update stockpile progress
			SetText(textConfig.bottomRightLarge.name, DRAW_NAME_COMMANDS[cmdID] and command.name)
		end
		
		local ud = isBuild and UnitDefs[-cmdID]
		local tooltip
		if overflowTooltip then
			tooltip = overflowTooltip
			SetImageTexture()
		elseif isBuild then
			tooltip = buttonLayout.tooltipOverride or ((buttonLayout.tooltipPrefix or "") .. ud.name)
			local texture = ((not buttonLayout.image.rectangleAspect) and WG.GetSquareBuildTexture(ud)) or WG.GetRectangleBuildTexture(ud)
			SetImageTexture(texture, (not buttonLayout.noUnitOutline) and WG.GetBuildIconFrame(ud))
		else
			tooltip = GetButtonTooltip(displayConfig, command, state)
			if isStateCommand and not displayConfig then
				spEcho("Error, missing command config", cmdID)
			else
				SetImageFromConfig(displayConfig, command, state)
			end
		end
		
		window:SetTooltip(name, tooltip)
		
		if buttonLayout.showCost and isBuild then
			local cost = GetUnitCost(false, -cmdID)
			if cost >= 100000000 then
				cost = string.format("%.0fM", cost/1000000)
			elseif cost >= 100000 then
				cost = string.format("%.0fk", cost/1000)
			end
			SetText(textConfig.bottomLeft.name, cost)
		end
		if not isQueueButton then
			SetRadarIcon(isBuild and options.show_radar_icons.value and Spring.Utilities.GetUnitIcon(-cmdID))
		end
		
		if command and not usingGrid then
			local hotkey = command.action and GetHotkeyText(command.action)
			if isStateCommand then
				-- Only show short hotkeys.
				hotkey = simpleModeEnabled and hotkey and not string.find(hotkey, "+") and hotkey
			end
			hotkeyText = hotkey
			SetText(textConfig.topLeft.name, hotkey)
		end
	end
	
	function externalFunctionsAndData.StartDrag()
		window:SetImage("drag-icon-frame", WG.GetBuildIconFrame(UnitDefs[-cmdID]))
		window:SetImage("drag-icon-image", WG.GetSquareBuildTexture(UnitDefs[-cmdID]))
		window:SetText("drag-icon-count", (queueCount and queueCount > 1 and queueCount) or "")
	end
	
	function externalFunctionsAndData.Drop(columnsMoved)
		local position = x + columnsMoved
		if factoryUnitID and position >= 1 and position ~= x then
			MoveCommandBlock(factoryUnitID, cmdID, x, position)
		end
	end
	
	function externalFunctionsAndData.GetScreenPosition()
		if not IsVisible() then
			return false
		end
		return GetElementScreenPosition(name)
	end
	
	function externalFunctionsAndData.Delete()
		queueButtons[name] = nil
		if draggedButton == externalFunctionsAndData then
			-- RmlUi sends no dragend for a removed element.
			draggedButton = nil
			window:SetShown("drag-icon", false)
		end
		window:RemoveElement(name)
	end
	
	if buttonLayout.dragAndDrop then
		queueButtons[name] = externalFunctionsAndData
	end
	return externalFunctionsAndData
end

local function GetButtonPanel(parent, name, rows, columns, vertical, generalButtonLayout, generalIsStructure, onClick, buttonLayoutOverride)
	local buttons = {}
	local buttonList = {}
	
	local cmdPosition = {}
	local positionCmd = {}
	
	local width = tostring(100/columns) .. "%"
	local height = tostring(100/rows) .. "%"
	local buttonSpace = math.floor(rows)*math.floor(columns)
	
	local gridMap, override
	local gridEnabled = true
	local gridUpdatedSinceVisible = false
	
	local externalFunctions = {}
	
	function externalFunctions.ClearOldButtons(selectionIndex)
		for i = 1, #buttonList do
			local button = buttonList[i]
			if button.selectionIndex ~= selectionIndex then
				button.SetShown(false)
			end
		end
	end
	
	function externalFunctions.DeleteButtons()
		for i = 1, #buttonList do
			buttonList[i].Delete()
		end
		buttons = {}
		buttonList = {}
	end
	
	function externalFunctions.GetButton(x, y, selectionIndex)
		if buttons[x] and buttons[x][y] then
			if not buttons[x][y].IsShown() then
				if not selectionIndex then
					return false
				end
				buttons[x][y].OnVisibleGridKeyUpdate()
				buttons[x][y].SetShown(true)
			end
			if selectionIndex then
				buttons[x][y].selectionIndex = selectionIndex
			end
			return buttons[x][y]
		end
		
		if not selectionIndex then
			return false
		end
		
		buttons[x] = buttons[x] or {}
		
		local xStr = tostring((x - 1)*100/columns) .. "%"
		local yStr = tostring((y - 1)*100/rows) .. "%"
		
		local buttonLayout, isStructure = generalButtonLayout, generalIsStructure
		if buttonLayoutOverride and buttonLayoutOverride[x] and buttonLayoutOverride[x][y] then
			buttonLayout = buttonLayoutOverride[x][y].buttonLayoutConfig
			isStructure = buttonLayoutOverride[x][y].isStructure
		end
		
		local newButton = GetButton(parent, name .. "_".. x .. "_" .. y, selectionIndex, x, y, xStr, yStr, width, height, buttonLayout, isStructure, onClick)
		
		buttonList[#buttonList + 1] = newButton
		if gridMap and gridEnabled then
			newButton.UpdateGridHotkey(gridMap, override and override.gridMap)
		end
		
		buttons[x][y] = newButton
		
		return newButton
	end
	
	function externalFunctions.IndexToPosition(index)
		if vertical then
			local y = (index - 1)%rows + 1
			local x = columns - (index - y)/rows
			return x, y
		else
			local x = (index - 1)%columns + 1
			local y = (index - x)/columns + 1
			return x, y
		end
	end
	
	function externalFunctions.CommandToPosition(cmdID, count)
		local index = cmdPosition[cmdID] or count or 1
		local x, y = externalFunctions.IndexToPosition(index)
		return x, y, index <= buttonSpace
	end
	
	function externalFunctions.ResetCommandPositions()
		cmdPosition = {}
		positionCmd = {}
	end
	
	function externalFunctions.AddCommandPosition(cmdID)
		local pos, priority = GetCmdPosParameters(cmdID)
		while positionCmd[pos] do
			local otherCmdID = positionCmd[pos]
			local _, otherPriority = GetCmdPosParameters(otherCmdID)
			if (priority < otherPriority) then
				-- Displace old command. Priority 1 displaces priority 2.
				cmdPosition[cmdID] = pos
				positionCmd[pos] = cmdID
				cmdID = otherCmdID
				priority = otherPriority
			end
			pos = pos + 1
		end
		cmdPosition[cmdID] = pos
		positionCmd[pos] = cmdID
		return
	end
	
	function externalFunctions.ApplyGridHotkeys(newGridMap, newOverride, updateNonVisible)
		gridMap = newGridMap or gridMap
		override = newOverride or override
		gridEnabled = true
		for i = 1, #buttonList do
			buttonList[i].UpdateGridHotkey(gridMap, override and override.gridMap, not updateNonVisible)
		end
		if (not parent.visible) and (not updateNonVisible) then
			gridUpdatedSinceVisible = true
		end
	end
	
	function externalFunctions.RemoveGridHotkeys()
		gridEnabled = false
		for i = 1, #buttonList do
			buttonList[i].RemoveGridHotkey(true)
		end
		if not parent.visible then
			gridUpdatedSinceVisible = true
		end
	end
	
	function externalFunctions.OnSelect()
		if not gridUpdatedSinceVisible then
			return
		end
		for i = 1, #buttonList do
			buttonList[i].OnVisibleGridKeyUpdate()
		end
		gridUpdatedSinceVisible = false
	end
	
	function externalFunctions.SetDimensions(newRows, newColumns, newVertical)
		rows, columns, vertical = newRows, newColumns, newVertical
		width = tostring(100/columns) .. "%"
		height = tostring(100/rows) .. "%"
		buttonSpace = math.floor(rows)*math.floor(columns)
		externalFunctions.DeleteButtons()
	end
	
	return externalFunctions
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Queue Panel

local function GetQueuePanel(parent, columns)
	local externalFunctions = {}
	
	local factoryUnitID
	
	local buttonLayoutOverride = {
		[columns] = {
			[1] = {
				buttonLayoutConfig = buttonLayoutConfig.queueWithDots,
				isStructure = false,
			}
		}
	}
	
	local buttons = GetButtonPanel(parent, "queuePanel", 1, columns, false, buttonLayoutConfig.queue, false, nil, buttonLayoutOverride)

	function externalFunctions.ClearOldButtons(selectionIndex)
		buttons.ClearOldButtons(selectionIndex)
	end
	
	function externalFunctions.DeleteButtons()
		buttons.DeleteButtons()
	end
	
	-- On the buttons that add units, not on those of the queue.
	local function SetTotalCounts(buildDefIDCounts)
		for cmdID, button in pairs(buttonsByCommand) do
			button.SetBuildQueueCount(buildDefIDCounts[-cmdID])
		end
	end
	
	local function GetOverflowTooltip(buildQueue)
		local overflow = {}
		for i = columns, #buildQueue do
			for udid, count in pairs(buildQueue[i]) do
				overflow[#overflow + 1] = UnitDefs[udid].humanName .. " x" .. count
			end
		end
		return table.concat(overflow, "\n")
	end
	
	function externalFunctions.UpdateBuildProgress()
		if not factoryUnitID then
			return
		end
		local button = buttons.GetButton(1, 1)
		if not button then
			return
		end
		local unitBuildID = spGetUnitIsBuilding(factoryUnitID)
		if not unitBuildID then
			button.SetProgressBar(0)
			return
		end
		local progress = select(5, spGetUnitHealth(unitBuildID))
		button.SetProgressBar(progress)
	end
	
	function externalFunctions.ClearFactory()
		factoryUnitID = false
		SetTotalCounts({})
	end
	
	function externalFunctions.UpdateFactory(newFactoryUnitID, selectionIndex)
		local buttonCount = 0
		factoryUnitID = newFactoryUnitID
	
		local buildQueue = spGetRealBuildQueue(factoryUnitID)
	
		local buildDefIDCounts = {}
		if buildQueue then
			local overflowTooltip = #buildQueue > columns and GetOverflowTooltip(buildQueue)
			for i = 1, #buildQueue do
				for udid, count in pairs(buildQueue[i]) do
					if buttonCount < columns then
						buttonCount = buttonCount + 1
						local x, y = buttons.IndexToPosition(buttonCount)
						local button = buttons.GetButton(x, y, selectionIndex)
						button.SetQueueCommandParameter(newFactoryUnitID, overflowTooltip)
						button.SetCommand(nil, -udid, true)
						button.SetBuildQueueCount(count)
					end
					buildDefIDCounts[udid] = (buildDefIDCounts[udid] or 0) + count
				end
			end
		end
		
		externalFunctions.UpdateBuildProgress()
		
		SetTotalCounts(buildDefIDCounts)
	end
	
	return externalFunctions
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Tab Panel

local TAB_RML = [[
<div class="tab-caption" id="ID-caption"></div>
]]

local function GetTabButton(panel, contentControl, name, humanName, hotkeyAction, loiterable, OnSelect)
	local disabled = disabledTabs[name]
	local id = "tab-" .. name
	local isPresent = false
	local hotkeyActive = true
	local hideHotkey = loiterable
	
	local function DoClick(mouse)
		if disabled or TabClickFunction(mouse) then
			return
		end
		panel.SwitchToTab(name)
		panel.SetHotkeysActive(loiterable)
		if OnSelect then
			OnSelect()
		end
	end
	
	window:AddElement("tabs", id, disabled and "tab disabled" or "tab", (TAB_RML:gsub("ID", id)))
	window:SetTooltip(id, "NONE")
	window:OnClick(id, function()
		DoClick(true)
	end)
	
	local function UpdateCaption()
		local hotkey = (not hideHotkey) and (not disabled) and GetActionHotkey(hotkeyAction)
		if hotkey and hotkey ~= '' then
			-- The key of a tab where units can be left selected goes to the other such tab.
			local isActive = hotkeyActive and not (loiterable and contentControl.visible)
			window:SetText(id .. "-caption", humanName .. " (" .. (isActive and GetGreenStr(hotkey) or hotkey) .. ")")
		else
			window:SetText(id .. "-caption", humanName)
		end
	end
	
	local externalFunctionsAndData = {
		name = name,
		DoClick = DoClick,
	}
		
	function externalFunctionsAndData.IsTabSelected()
		return contentControl.visible
	end
	
	function externalFunctionsAndData.IsTabPresent()
		return isPresent
	end
	
	function externalFunctionsAndData.SetTabPresent(newPresent)
		isPresent = newPresent
		window:SetShown(id, isPresent, "flex")
	end
	
	function externalFunctionsAndData.SetHotkeyActive(newActive)
		hotkeyActive = newActive
		UpdateCaption()
	end
	
	function externalFunctionsAndData.SetHideHotkey(newHidden)
		hideHotkey = loiterable and newHidden
	end
	
	function externalFunctionsAndData.SetSelected(isSelected)
		contentControl:SetVisibility(isSelected)
		window:SetClass(id, "selected", isSelected)
		UpdateCaption()
	end
	
	function externalFunctionsAndData.GetScreenPosition()
		if not isPresent then
			return false
		end
		return GetElementScreenPosition(id)
	end
	
	return externalFunctionsAndData
end

local function GetTabPanel()
	local currentSelectedIndex
	local hotkeysActive = true
	local currentTab
	local tabList = false
	
	local externalFunctions = {}
	
	local function RemoveTabs()
		if tabList then
			for i = 1, #tabList do
				tabList[i].SetTabPresent(false)
			end
		end
	end
	
	function externalFunctions.SwitchToTab(name)
		if not tabList then
			return
		end
		currentTab = name
		for i = 1, #tabList do
			local data = tabList[i]
			data.SetSelected(data.name == name)
			if data.name == name then
				currentSelectedIndex = i
			end
		end
	end
		
	function externalFunctions.SetTabs(newTabList, showTabs, variableHide, tabToSelect)
		if TabListsAreIdentical(newTabList, tabList) then
			return
		end
		if currentSelectedIndex and tabList[currentSelectedIndex] then
			tabList[currentSelectedIndex].SetSelected(false)
		end
		RemoveTabs()
		tabList = newTabList
		for i = 1, #tabList do
			if showTabs then
				tabList[i].SetTabPresent(true)
				tabList[i].SetHideHotkey(variableHide)
				tabList[i].SetHotkeyActive(hotkeysActive)
			end
			if tabList[i].name == tabToSelect then
				tabList[i].DoClick()
			end
		end
	end
	
	function externalFunctions.ClearTabs()
		if tabList then
			externalFunctions.SwitchToTab()
			RemoveTabs()
			tabList = false
			currentSelectedIndex = false
		end
	end
	
	function externalFunctions.SetHotkeysActive(newActive)
		hotkeysActive = newActive
		if not tabList then
			return
		end
		for i = 1, #tabList do
			local data = tabList[i]
			data.SetHotkeyActive(hotkeysActive)
		end
	end
	
	function externalFunctions.GetCurrentTab()
		return currentTab
	end
	
	return externalFunctions
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Command Handling

local function GetSelectionValues()
	local selection = spGetSelectedUnits()
	for i = 1, #selection do
		local unitID = selection[i]
		local defID = spGetUnitDefID(unitID)
		if defID and (UnitDefs[defID].isFactory or UnitDefs[defID].customParams.isfakefactory) and (not UnitDefs[defID].customParams.notreallyafactory) then
			return unitID, defID, UnitDefs[defID].customParams.isfakefactory, #selection
		end
	end
	return false, nil, nil, #selection
end

local function HiddenCommand(command)
	return hiddenCommands[command.id] or command.hidden or (commandCulling and commandCulling[command.id])
end

local function ProcessCommandPosition(command, unitMobilePanelSize)
	if HiddenCommand(command) then
		return
	end

	local isStateCommand = (command.type == CMDTYPE.ICON_MODE and #command.params > 1)
	if isStateCommand then
		statePanel.buttons.AddCommandPosition(command.id)
		return
	end
	
	for i = 1, #commandPanels do
		local data = commandPanels[i]
		if not data.isBuild then
			local found = data.inclusionFunction(command.id, factoryUnitDefID, false, unitMobilePanelSize)
			if found then
				data.buttons.AddCommandPosition(command.id)
			end
		end
	end
end

local function ProcessCommand(command, factoryUnitID, factoryUnitDefID, fakeFactory, selectionIndex, forceOrdersCommand, unitMobilePanelSize)
	if HiddenCommand(command) then
		return
	end

	local isStateCommand = (command.type == CMDTYPE.ICON_MODE and #command.params > 1)
	if isStateCommand then
		statePanel.commandCount = statePanel.commandCount + 1
		
		local x, y, spaceAvailible = statePanel.buttons.CommandToPosition(command.id, statePanel.commandCount)
		if not spaceAvailible then
			statePanel.commandCount = statePanel.commandCount - 1
			return
		end
		local button = statePanel.buttons.GetButton(x, y, selectionIndex)
		button.SetCommand(command)
		return
	end
	
	for i = 1, #commandPanels do
		local data = commandPanels[i]
		local found, position = data.inclusionFunction(command.id, factoryUnitDefID, forceOrdersCommand, unitMobilePanelSize)
		if found then
			data.commandCount = data.commandCount + 1
			
			local x, y
			if position then
				x, y = position.col, position.row
			else
				x, y = data.buttons.CommandToPosition(command.id, data.commandCount)
			end
			
			local button = data.buttons.GetButton(x, y, selectionIndex)
			
			button.SetCommand(command)
			if data.factoryQueue then
				button.SetQueueCommandParameter(factoryUnitID, nil, fakeFactory)
			end
			return
		end
	end
end

local function GetUnitMobilePanelSize(commands, factoryUnitDefID)
	local unitsPanelSize = 0
	local inclusionFunc = commandPanelMap["units_mobile"].inclusionFunction
	for i = 1, #commands do
		local command = commands[i]
		if inclusionFunc(command.id, factoryUnitDefID) then
			unitsPanelSize = unitsPanelSize + 1
		end
	end
	return unitsPanelSize
end

local function UpdateContentVisibility()
	local hidden = options.hide_when_spectating.value and spGetSpectatingState()
	window:SetShown("content", WG.IntegralVisible and not hidden)
end

local function SetIntegralVisibility(visible)
	WG.IntegralVisible = visible
	UpdateContentVisibility()
	UpdateBackgroundSkin()
	
	if WG.CoreSelector then
		WG.CoreSelector.SetSpecSpaceVisible(visible)
	end
end

local function ProcessAllCommands(commands, customCommands)
	local factoryUnitID, factoryUnitDefID, fakeFactory, selectedUnitCount = GetSelectionValues()
	local unitMobilePanelSize = GetUnitMobilePanelSize(commands, factoryUnitDefID)

	selectionIndex = selectionIndex + 1
	buttonsByCommand = {}
	
	for i = 1, #commandPanels do
		local data = commandPanels[i]
		data.commandCount = 0
		if not data.isBuild then
			data.buttons.ResetCommandPositions()
		end
	end
	
	statePanel.commandCount = 0
	statePanel.buttons.ResetCommandPositions()
	
	for i = 1, #commands do
		ProcessCommandPosition(commands[i], unitMobilePanelSize)
	end
	
	for i = 1, #customCommands do
		ProcessCommandPosition(customCommands[i], unitMobilePanelSize)
	end
	
	for i = 1, #commands do
		ProcessCommand(commands[i], factoryUnitID, factoryUnitDefID, fakeFactory, selectionIndex, false, unitMobilePanelSize)
	end
	
	for i = 1, #customCommands do
		ProcessCommand(customCommands[i], factoryUnitID, factoryUnitDefID, fakeFactory, selectionIndex, false, unitMobilePanelSize)
	end
	
	-- Call factory queue update here because the update will globally
	-- set queue count for the top two rows of the factory tab. Therefore
	-- the factory tab must have updated its commands.
	if factoryUnitDefID then
		for i = 1, #commandPanels do
			local data = commandPanels[i]
			if data.queue then
				if fakeFactory then
					data.queue.ClearFactory()
				else
					data.queue.UpdateFactory(factoryUnitID, selectionIndex)
					if WG.CoreSelector then
						WG.CoreSelector.ForceUpdate()
					end
				end
			end
		end
	end
	
	local tabsToShow = {}
	local lastTabSelected = tabPanel.GetCurrentTab()
	local tabToSelect
	
	-- Switch to factory tab is a factory is newly selected.
	if factoryUnitDefID then
		local unitsFactoryTab = commandPanelMap.units_factory.tabButton
		if not unitsFactoryTab.IsTabPresent() then
			tabToSelect = "units_factory"
		end
	end
	
	-- Determine which tabs to display and which to select
	for i = 1, #commandPanels do
		local data = commandPanels[i]
		if data.commandCount ~= 0 then
			tabsToShow[#tabsToShow + 1] = data.tabButton
			data.buttons.ClearOldButtons(selectionIndex)
			if data.queue then
				data.queue.ClearOldButtons(selectionIndex)
			end
			if (not tabToSelect) and data.tabButton.name == lastTabSelected then
				tabToSelect = lastTabSelected
			end
		end
	end
	
	statePanel.holder:SetVisibility(statePanel.commandCount ~= 0)
	if statePanel.commandCount ~= 0 then
		statePanel.buttons.ClearOldButtons(selectionIndex)
	end
	
	if not tabToSelect then
		tabToSelect = "orders"
	end
	
	if #tabsToShow == 0 then
		tabPanel.ClearTabs()
		lastTabSelected = false
	else
		tabPanel.SetTabs(tabsToShow, #tabsToShow > 1, not factoryUnitDefID, tabToSelect)
		lastTabSelected = tabToSelect
	end
	
	-- Keeps main window for tweak mode.SetIntegralVisibility(visible)
	SetIntegralVisibility(not (#tabsToShow == 0 and selectedUnitCount == 0))
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Initialization

local gridKeyMap, gridMap, gridCustomOverrides -- Configuration requires this

local function PaddingUpdate()
	for _, area in ipairs({"tab-area", "button-area"}) do
		window:SetStyle(area, "left", options.leftPadding.value .. "dp")
		window:SetStyle(area, "right", options.rightPadding.value .. "dp")
	end
end

local function InitializeControls()
	-- Set the size for the default settings.
	local screenWidth, screenHeight = spGetViewGeometry()
	local width = math.max(350, math.min(450, screenWidth*screenHeight*0.0004))
	local height = math.min(screenHeight/4.5, 200*width/450)  + 8
	
	gridKeyMap, gridMap, gridCustomOverrides = GenerateGridKeyMap(options.keyboardType2.value)
	
	window = RmlWindow.New(widget, {
		name = "integralwindow",
		document = "LuaUI/Widgets/rmlui/integral_menu.rml",
		x = 0,
		bottom = 0,
		width = width,
		height = height,
		minWidth = MIN_WIDTH,
		minHeight = MIN_HEIGHT,
		dockable = true,
		tweakDraggable = true,
		tweakResizable = true,
	})
	if not window then
		return false
	end
	window:Listen("dragstart", OnDragStart)
	window:Listen("drag", OnDrag)
	window:Listen("dragend", OnDragEnd)
	
	PaddingUpdate()
	options.background_opacity:OnChange()
	options.allowclickthrough:OnChange()
	options.tabFontSize:OnChange()
	
	tabPanel = GetTabPanel()
	
	local function ReturnToOrders(cmdID)
		if options.selectionClosesTabOnSelect.value then
			if commandPanelMap.orders then
				commandPanelMap.orders.tabButton.DoClick()
			end
		elseif options.selectionClosesTab.value and cmdID then
			returnToOrdersCommand = cmdID
		end
	end
	
	for i = 1, #commandPanels do
		local data = commandPanels[i]
		local commandHolder = GetHolder("command-area", data.name, "panel")
		local hotkeyAction = data.optionName and (EPIC_NAME .. data.optionName) or EPIC_NAME_UNITS
		
		if data.returnOnClick then
			data.onClick = ReturnToOrders
		end
		
		data.holder = commandHolder
		data.buttons = GetButtonPanel(commandHolder, data.name, 3, 6,  false, data.buttonLayoutConfig, data.isStructure, data.onClick, data.buttonLayoutOverride)
		local OnTabSelect = data.buttons.OnSelect
		
		if data.factoryQueue then
			local queueHolder = GetHolder(commandHolder.id, "queue", "queue")
			queueHolder:SetVisibility(true)
			data.queue = GetQueuePanel(queueHolder, 6)
			
			-- If many things need doing they must be put in a function
			-- but this works for now.
			OnTabSelect = function ()
				data.queue.UpdateBuildProgress()
				data.buttons.OnSelect()
			end
		end
		
		data.tabButton = GetTabButton(tabPanel, commandHolder, data.name, data.humanName, hotkeyAction, data.loiterable, OnTabSelect)
	
		if data.gridHotkeys and ((not data.disableableKeys) or options.unitsHotkeys2.value) then
			data.buttons.ApplyGridHotkeys(gridMap, (gridCustomOverrides and gridCustomOverrides[data.name]) or {})
		end
	end
	
	statePanel.holder = GetHolder("state-area", "states", "panel")
	
	statePanel.buttons = GetButtonPanel(statePanel.holder, "statePanel",
		simpleModeEnabled and bigStateWidth or smallStateWidth,
		simpleModeEnabled and bigStateHeight or smallStateHeight,
		true,
		buttonLayoutConfig.command
	)
	
	window:Show()
	return true
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Epic Menu Configuration and Hotkey Functions

local function UpdateGrid(name)
	gridKeyMap, gridMap, gridCustomOverrides = GenerateGridKeyMap(name)
	for i = 1, #commandPanels do
		local data = commandPanels[i]
		if data.gridHotkeys and ((not data.disableableKeys) or options.unitsHotkeys2.value) then
			data.buttons.ApplyGridHotkeys(gridMap, (gridCustomOverrides and gridCustomOverrides[data.name]) or {}, true)
		end
	end
end

function options.keyboardType2.OnChange(self)
	UpdateGrid(self.value)
end

function options.applyCustomGrid.OnChange()
	UpdateGrid(options.keyboardType2.value)
end

options.hide_when_spectating.OnChange = UpdateContentVisibility

function options.unitsHotkeys2.OnChange(self)
	for i = 1, #commandPanels do
		local data = commandPanels[i]
		if data.disableableKeys then
			if not options.unitsHotkeys2.value then
				data.buttons.RemoveGridHotkeys()
			else
				data.buttons.ApplyGridHotkeys(gridMap, (gridCustomOverrides and gridCustomOverrides[data.name]) or {}, true)
			end
		end
	end
end

local function CheckTabHotkeyAllowed()
	local alt, ctrl = spGetModKeyState()
	if alt then
		return false
	end
	if options.ctrlDisableGrid.value then
		if ctrl then
			return false
		end
	end
	return true
end

function options.tab_economy.OnChange()
	local tab = commandPanelMap.economy.tabButton
	if tab.IsTabPresent() and CheckTabHotkeyAllowed() then
		tab.DoClick()
	end
end

local function HotkeyTabDefence()
	local tab = commandPanelMap.defence.tabButton
	if tab.IsTabPresent() and CheckTabHotkeyAllowed() then
		tab.DoClick()
	end
end

local function HotkeyTabSpecial()
	local tab = commandPanelMap.special.tabButton
	if tab.IsTabPresent() and CheckTabHotkeyAllowed() then
		tab.DoClick()
	end
end

local function HotkeyTabFactory()
	local tab = commandPanelMap.factory.tabButton
	if tab.IsTabPresent() and CheckTabHotkeyAllowed() then
		tab.DoClick()
	end
end

local function HotkeyTabUnits()
	local tab = commandPanelMap.units_mobile.tabButton
	if not CheckTabHotkeyAllowed() then
		return
	end
	if tab.IsTabPresent() then
		tab.DoClick()
		return
	end
	local unitsFactoryTab = commandPanelMap.units_factory.tabButton
	if not unitsFactoryTab.IsTabPresent() then
		return
	end
	if unitsFactoryTab.IsTabSelected() then
		commandPanelMap.orders.tabButton.DoClick()
	else
		unitsFactoryTab.DoClick()
	end
end

options.tab_defence.OnChange = HotkeyTabDefence
options.tab_special.OnChange = HotkeyTabSpecial
options.tab_factory.OnChange = HotkeyTabFactory
options.tab_units.OnChange   = HotkeyTabUnits

function options.tabFontSize.OnChange(self)
	window:SetStyle("tabs", "font-size", self.value .. "dp")
end

options.leftPadding.OnChange  = PaddingUpdate
options.rightPadding.OnChange = PaddingUpdate
options.flushLeft.OnChange = UpdateBackgroundSkin
options.fancySkinning.OnChange = UpdateBackgroundSkin

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- External functions

function externalFunctions.GetCommandButtonPosition(cmdID)
	if not buttonsByCommand[cmdID] then
		return
	end
	local button = buttonsByCommand[cmdID]
	if button and button.GetCommandID() == cmdID then
		local x, y, w, h = button.GetScreenPosition()
		return x, y, w, h
	end
end

function externalFunctions.GetTabPosition(tabName)
	for i = 1, #commandPanels do
		local data = commandPanels[i]
		if data.name == tabName then
			local tab = data.tabButton
			local x, y, w, h = tab.GetScreenPosition()
			return x, y, w, h
		end
	end
	return false
end

function externalFunctions.UpdateCommands()
	if not initialized then
		return
	end

	local commands = widgetHandler.commands
	local customCommands = widgetHandler.customCommands
	ProcessAllCommands(commands, customCommands)
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Widget Interface

function widget:Update()
	local _,cmdID = spGetActiveCommand()
	UpdateButtonSelection(cmdID)
	UpdateReturnToOrders(cmdID)
end

function widget:KeyPress(key, modifier, isRepeat)
	if isRepeat then
		return false
	end
	
	if returnToOrdersCommand or (modifier.ctrl and options.ctrlDisableGrid.value) then
		return false
	end
	
	local currentTab = tabPanel.GetCurrentTab()
	local commandPanel = currentTab and commandPanelMap[currentTab]
	if (not commandPanel) or (not (commandPanel.gridHotkeys and ((not commandPanel.disableableKeys) or options.unitsHotkeys2.value))) then
		return false
	end
	
	local currentKeyMap = gridKeyMap
	if gridCustomOverrides and gridCustomOverrides[currentTab] then
		currentKeyMap = gridCustomOverrides[currentTab].keyMap
	end
	
	local pos = currentKeyMap[key]
	if pos then
		local x, y = pos[2], pos[1]
		local button = commandPanel.buttons.GetButton(x, y)
		if button and not button.IsDisabled() then
			return button.DoClick()
		end
		-- The first slot of the second row is left empty to allow Attack orders via hotkey.
		if commandPanel.factoryQueue and x <= 6 and y <= 2 and not (x == 1 and y == 2) then
			local _, factoryUnitDefID = GetSelectionValues()
			if factoryUnitDefID ~= missileSiloDefID then -- needs its order hotkeys
				return true
			end
		end
	end

	if (key == KEYSYMS.ESCAPE or currentKeyMap[key]) and commandPanel.onClick then
		if commandPanelMap.orders then
			commandPanelMap.orders.tabButton.DoClick()
		end
		return true
	end
	return false
end

function widget:PlayerChanged(playerID)
	UpdateContentVisibility()
end

function widget:CommandsChanged()
	externalFunctions.UpdateCommands()
end

function widget:GameFrame(n)
	if n%6 == 0 then
		local unitsFactoryPanel = commandPanelMap.units_factory
		if unitsFactoryPanel and unitsFactoryPanel.tabButton.IsTabSelected() then
			unitsFactoryPanel.queue.UpdateBuildProgress()
			if WG.CoreSelector then
				WG.CoreSelector.ForceUpdate()
			end
		end
	end
end

function widget:Initialize()
	RemoveAction("nextmenu")
	RemoveAction("prevmenu")
	
	WG.RemoveReturnFireState = not options.enable_return_fire.value
	WG.RemoveRoamState = not options.enable_roam.value
	
	if not InitializeControls() then
		widgetHandler:RemoveWidget(widget)
		return
	end
	
	initialized = true
	externalFunctions.UpdateCommands()
	
	WG.IntegralMenu = externalFunctions
end

function widget:Shutdown()
	if WG.IntegralMenu == externalFunctions then
		WG.IntegralMenu = nil
	end
end
