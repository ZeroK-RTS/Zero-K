--------------------------------------------------------------------------------
-- RmlUi Integral Menu
--
-- Port of gui_chili_integral_menu.lua to RmlUi. The command distribution logic,
-- grid positions, queue editing and grid hotkeys are unchanged and consume the
-- tested core (api_rmlui_integral_menu_core.lua). Chili control construction is
-- replaced by data-model driven RML with CSS grid layout.
--
-- CRITICAL STEP STONE: requires separate in-game verification before enabling.
--
-- Deferred from the original: right-click queue removal (data-click cannot
-- receive the mouse button), queue drag-and-drop repositioning, custom grid
-- hotkey override editor, allowclickthrough, chili skin variants
-- (fancySkinning), radar icon overlays, epicmenu enable/disable-all buttons.
--------------------------------------------------------------------------------

function widget:GetInfo()
	return {
		name      = "RmlUi Integral Menu",
		desc      = "Integral Command Menu",
		author    = "Sparkezel",
		date      = "2026",
		license   = "GNU GPL, v2 or later",
		layer     = math.huge - 10,
		enabled   = false,
		handler   = true,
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
local spGetRealBuildQueue = Spring.GetRealBuildQueue
local spGetSelectedUnits = Spring.GetSelectedUnits
local spGetSpectatingState = Spring.GetSpectatingState
local spGetUnitDefID = Spring.GetUnitDefID
local spGetUnitHealth = Spring.GetUnitHealth
local spGetUnitIsBuilding = Spring.GetUnitIsBuilding
local spGetUnitRepeat = Spring.Utilities.GetUnitRepeat
local spGiveOrderToUnit = Spring.GiveOrderToUnit
local spSetActiveCommand = Spring.SetActiveCommand

-- Configuration
VFS.Include("colors.lua")
VFS.Include("keysym.lua")
local specialKeyCodes = VFS.Include("Configs/integral_menu_special_keys.lua")
local custom_cmd_actions = VFS.Include("Configs/customCmdTypes.lua")
local cullingSettingsList, commandCulling = VFS.Include("Configs/integral_menu_culling.lua")
local transkey = VFS.Include("Configs/transkey.lua")
local keyboardLayouts = VFS.Include("Configs/keyboard_layout.lua")
local commandPanels, commandPanelMap, commandDisplayConfig, hiddenCommands, instantCommands, cmdPosDef = VFS.Include("Configs/integral_menu_config.lua")
local CreateIntegralMenuCore = VFS.Include("LuaUI/Widgets/api_rmlui_integral_menu_core.lua")

-- customcmds.h.lua populates the environment with CMD_* constants and the
-- config file relies on them. Set the one the core needs explicitly instead
-- of relying on load order.
CMD_MISC_BUILD = Spring.Utilities.CMD.MISC_BUILD

local REMOVE_TAG_FRAMES = 180 -- Game frames between reseting the tag removal table.

local NO_TEXT = ""

EPIC_NAME = "epic_rmlui_integral_menu_"

local modOptions = Spring.GetModOptions()
local disabledTabs = {}

local tech_k_enabled = modOptions.techk == "1"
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

local stateCommands = {}
local stateCommandCount = 0
local panelCounts = {}
local panelEntries = {}
local isStructureCache = {}

local selectionIndex = 0
local returnToOrdersCommand = false
local simpleModeEnabled = true
local gridKeysEnabled = true

local document
local dm
local rmlContext

local MODEL_NAME = "zk_integral_menu"
local DOC_PATH = "LuaUI/Widgets/rmlui/integral_menu.rml"

local page = "orders"
local lastTabSelected = "orders"
local lastCmdID

local gridKeyMap, gridMap, gridCustomOverrides

local currentFactoryUnitID, currentFakeFactory

local queueDefIDCounts

local function GetGreenStr(str)
	return str
end

-- Forward declarations (assigned below, referenced by options and model).
local SetIntegralVisibility
local model_set_page, model_click_button, model_click_state, model_click_queue_button, model_key_press
local CheckTabHotkeyAllowed

--------------------------------------------------------------------------------
-- Hotkey helpers (ported verbatim)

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

local function GenerateGridKeyMap(layoutName)
	if layoutName == "custom" then
		return {}, {}
	end

	local layout = (layoutName and keyboardLayouts[layoutName]) or {}
	local ret = {}
	for i = 1, #layout do
		for j = 1, #layout[i] do
			local key = KEYSYMS[layout[i][j]]
			if key then
				ret[key] = {i, j}
			else
				spEcho("LUA_ERRRUN", "Integral menu missing key for", i, j, layoutName)
			end
		end
	end
	return ret, layout
end

local function RemoveAction(cmd, types)
	return widgetHandler.actionHandler:RemoveAction(widget, cmd, types)
end

local function GetHotkeyText(actionName)
	local hotkey = WG.crude and WG.crude.GetHotkey(actionName)
	if hotkey ~= '' then
		return GetGreenStr(hotkey)
	end
	return nil
end

local function GetHotkeysForStatesText(action_name)
	local action = custom_cmd_actions[action_name]
	if not action then return nil end
	local states = action.states
	if not states then return nil end
	local hotkeys = {}
	local n = 0
	for state_idx = 1, #states do
		local hotkey = WG.crude and WG.crude.GetHotkey(action_name .. " " .. (state_idx - 1))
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
	return WG.crude and WG.crude.GetHotkey(actionName)
end

-- Combines the information about the command, its state and hotkeys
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

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Command Queue Editing Implementation (ported verbatim)

local alreadyRemovedTag = {}
local lastRemovedTagResetFrame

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
		WG.noises.PlayResponse(factoryUnitID, cmdID)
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
		QueueClickFunc(mouse, right, alt, ctrl, meta, shift, cmdID, factoryUnitID, queueBlock)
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
			returnToOrdersCommand = cmdID
		end
	end
	return true
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Core consumption

local integralCore
local GetDisplayConfig, GetCmdPosParameters

local function UpdateCore()
	integralCore = CreateIntegralMenuCore({
		cmdPosDef = cmdPosDef,
		commandDisplayConfig = commandDisplayConfig,
		simpleModeEnabled = simpleModeEnabled,
	})
	GetDisplayConfig = integralCore.GetDisplayConfig
	GetCmdPosParameters = integralCore.GetCmdPosParameters
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Command processing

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

-- Sequential grid position: 6 columns, optionally skipping the reserved row.
local function CommandToPosition(count, notBuildRow)
	local row = math.ceil(count / 6)
	if notBuildRow and row >= notBuildRow then
		row = row + 1
	end
	local col = count - (math.ceil(count / 6) - 1) * 6
	return col, row
end

local function BuildButtonEntry(command, displayConfig, x, y, data)
	return {
		cmd_id = command.id,
		x = x,
		y = y,
		icon = (displayConfig and displayConfig.texture) or command.texture,
		tooltip = GetButtonTooltip(displayConfig, command),
		hotkey = data.optionName and GetActionHotkey(EPIC_NAME .. data.optionName) or nil,
		selected = (command.id == lastCmdID),
	}
end

-- Position pass: state commands and non-build panel slots.
local function ProcessCommandPosition(command, unitMobilePanelSize)
	if HiddenCommand(command) then
		return
	end

	local isStateCommand = (command.type == CMDTYPE.ICON_MODE and #command.params > 1)
	if isStateCommand then
		stateCommandCount = stateCommandCount + 1
		stateCommands[stateCommandCount] = command
		return
	end

	for i = 1, #commandPanels do
		local data = commandPanels[i]
		if not data.isBuild then
			local found = data.inclusionFunction(command.id, factoryUnitDefID, false, unitMobilePanelSize)
			if found then
				panelCounts[i] = panelCounts[i] + 1
			end
		end
	end
end

-- Display pass: build button entries for every panel.
local function ProcessCommand(command, factoryUnitID, factoryUnitDefID, fakeFactory, forceOrdersCommand, unitMobilePanelSize)
	if HiddenCommand(command) then
		return
	end

	local isStateCommand = (command.type == CMDTYPE.ICON_MODE and #command.params > 1)
	if isStateCommand then
		return
	end

	for i = 1, #commandPanels do
		local data = commandPanels[i]
		local found, position = data.inclusionFunction(command.id, factoryUnitDefID, forceOrdersCommand, unitMobilePanelSize)
		if found then
			panelCounts[i] = panelCounts[i] + 1
			local x, y
			if position then
				x, y = position.col, position.row
			else
				x, y = CommandToPosition(panelCounts[i], data.notBuildRow)
			end
			if data.isBuild then
				isStructureCache[command.id] = data.isStructure
			end
			panelEntries[i][#panelEntries[i] + 1] = BuildButtonEntry(command, GetDisplayConfig(command.id, command), x, y, data)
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

local function RebuildQueueButtons(factoryUnitID)
	local queueButtons = {}
	queueDefIDCounts = nil
	local buildDefIDCounts = {}
	if factoryUnitID then
		local buildQueue = spGetRealBuildQueue(factoryUnitID)
		if buildQueue then
			for i = 1, #buildQueue do
				for udid, count in pairs(buildQueue[i]) do
					if buildDefIDCounts[udid] == nil then
						local ud = UnitDefs[udid]
						queueButtons[#queueButtons + 1] = {
							cmd_id = -udid,
							queue_block = #queueButtons + 1,
							icon = 'unitpics/' .. (ud.name or '') .. '.png',
							count = count,
							progress = 0,
							selected = false,
						}
					end
					buildDefIDCounts[udid] = (buildDefIDCounts[udid] or 0) + count
				end
			end
		end
		local unitBuildID = spGetUnitIsBuilding(factoryUnitID)
		local progress = unitBuildID and select(5, spGetUnitHealth(unitBuildID))
		if progress and queueButtons[1] then
			queueButtons[1].progress = progress
		end
	end
	queueDefIDCounts = buildDefIDCounts
	return queueButtons
end

local function BuildTabs(tabsToShow, tabToSelect)
	local tabs = {}
	for i = 1, #tabsToShow do
		local data = tabsToShow[i]
		tabs[#tabs + 1] = {
			name = data.name,
			humanName = data.humanName,
			selected = (data.name == tabToSelect),
		}
	end
	return tabs
end

local function RebuildModel(commands, customCommands)
	local factoryUnitID, factoryUnitDefID, fakeFactory, selectedUnitCount = GetSelectionValues()
	local unitMobilePanelSize = GetUnitMobilePanelSize(commands, factoryUnitDefID)
	currentFactoryUnitID = factoryUnitID
	currentFakeFactory = fakeFactory

	selectionIndex = selectionIndex + 1
	stateCommandCount = 0
	stateCommands = {}
	panelCounts = {}
	panelEntries = {}
	for i = 1, #commandPanels do
		panelCounts[i] = 0
		panelEntries[i] = {}
	end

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

	local queueButtons = RebuildQueueButtons(factoryUnitID)

	-- Determine which tabs to display and which to select
	local tabsToShow = {}
	lastTabSelected = page
	local tabToSelect

	-- Switch to factory tab is a factory is newly selected.
	if factoryUnitDefID then
		if page ~= "units_factory" then
			tabToSelect = "units_factory"
		end
	end

	for i = 1, #commandPanels do
		if panelCounts[i] ~= 0 then
			tabsToShow[#tabsToShow + 1] = commandPanels[i]
			if (not tabToSelect) and commandPanels[i].name == lastTabSelected then
				tabToSelect = lastTabSelected
			end
		end
	end

	if not tabToSelect then
		tabToSelect = "orders"
	end

	local stateButtons = {}
	for i = 1, #stateCommands do
		local command = stateCommands[i]
		local displayConfig = GetDisplayConfig(command.id, command)
		local state = command.params and command.params[1] and (command.params[1] + 1) or 1
		local stateTooltip = displayConfig and displayConfig.stateTooltip and displayConfig.stateTooltip[state]
		local stateNameOverride = displayConfig and displayConfig.stateNameOverride
		if stateNameOverride then
			stateTooltip = stateNameOverride[state]
		end
		stateButtons[#stateButtons + 1] = {
			cmd_id = command.id,
			icon = displayConfig and type(displayConfig.texture) == 'table' and displayConfig.texture[state],
			tooltip = stateTooltip,
			selected = (command.id == lastCmdID),
		}
	end

	local buttons = {}
	local pageName = commandPanelMap[tabToSelect] and commandPanelMap[tabToSelect].name or "orders"
	for i = 1, #commandPanels do
		if commandPanels[i].name == pageName then
			local entries = panelEntries[i]
			for j = 1, #entries do
				buttons[#buttons + 1] = entries[j]
			end
		end
	end

	dm.tabs = BuildTabs(tabsToShow, tabToSelect)
	page = tabToSelect
	dm.buttons = buttons
	dm.state_buttons = stateButtons
	dm.queue_buttons = queueButtons
	dm.grid_visible = (#buttons > 0)
	dm.state_visible = (#stateButtons > 0)
	dm.queue_visible = (#queueButtons > 0)
	SetIntegralVisibility(not (#tabsToShow == 0 and selectedUnitCount == 0))
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Model functions (data-click handlers)

model_set_page = function(name)
	if not document then
		return false
	end
	local tabsToShow = {}
	for i = 1, #commandPanels do
		if panelCounts[i] ~= 0 then
			tabsToShow[#tabsToShow + 1] = commandPanels[i]
		end
	end
	if #tabsToShow == 0 then
		tabsToShow[1] = commandPanelMap.orders
	end
	page = name
	lastTabSelected = name
	dm.tabs = BuildTabs(tabsToShow, name)
	local buttons = {}
	for i = 1, #commandPanels do
		if commandPanels[i].name == name then
			local entries = panelEntries[i]
			for j = 1, #entries do
				buttons[#buttons + 1] = entries[j]
			end
		end
	end
	dm.buttons = buttons
	dm.grid_visible = (#buttons > 0)
	return true
end

model_click_state = function(cmdID)
	if not document then
		return false
	end
	local index = spGetCmdDescIndex(cmdID)
	if index then
		spSetActiveCommand(index, 1)
	end
	return true
end

model_click_button = function(cmdID, mouse)
	if not document then
		return false
	end
	return ClickFunc(mouse or 1, cmdID, isStructureCache[cmdID], currentFactoryUnitID, currentFakeFactory, false, 0)
end

model_click_queue_button = function(cmdID, queueBlock)
	if not document then
		return false
	end
	return QueueClickFunc(1, false, false, false, false, false, cmdID, currentFactoryUnitID, queueBlock or 0)
end

model_key_press = function(key, modifier, isRepeat)
	if isRepeat then
		return false
	end

	if returnToOrdersCommand or (modifier.ctrl and options.ctrlDisableGrid.value) then
		return false
	end

	local commandPanel = commandPanelMap[page]
	if (not commandPanel) or (not (commandPanel.gridHotkeys and ((not commandPanel.disableableKeys) or options.unitsHotkeys2.value))) then
		return false
	end

	local currentKeyMap = gridKeyMap
	if gridCustomOverrides and gridCustomOverrides[page] then
		currentKeyMap = gridCustomOverrides[page].keyMap
	end

	local pos = currentKeyMap[key]
	if pos then
		local x, y = pos[2], pos[1]
		local buttons = dm.buttons
		for i = 1, #buttons do
			local b = buttons[i]
			if b.x == x and b.y == y then
				return model_click_button(b.cmd_id)
			end
		end
	end

	if (key == KEYSYMS.ESCAPE or currentKeyMap[key]) and commandPanel.onClick then
		model_set_page("orders")
		return true
	end
	return false
end

CheckTabHotkeyAllowed = function()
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

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Data model

local model = {
	visible = false,
	page = "orders",
	tabs = {},
	buttons = {},
	state_buttons = {},
	queue_buttons = {},
	grid_visible = false,
	state_visible = false,
	queue_visible = false,

	set_page = function(name) return model_set_page(name) end,
	click_button = function(cmdID, mouse) return model_click_button(cmdID, mouse) end,
	click_state = function(cmdID) return model_click_state(cmdID) end,
	click_queue_button = function(cmdID, queueBlock) return model_click_queue_button(cmdID, queueBlock) end,
	key_press = function(key, modifier, isRepeat) return model_key_press(key, modifier, isRepeat) end,
}

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Widget Options

options_path = 'Settings/HUD Panels/Command Panel'
options_order = {
	'simple_mode', 'enable_return_fire', 'enable_roam',
	'background_opacity', 'keyboardType2',
	'selectionClosesTab', 'selectionClosesTabOnSelect', 'altInsertBehind',
	'unitsHotkeys2', 'ctrlDisableGrid', 'hide_when_spectating', 'small_icons',
	'label_tab', 'tab_economy', 'tab_defence', 'tab_special', 'tab_factory', 'tab_units',
	'tabFontSize', 'leftPadding', 'rightPadding',
}

local commandPanelPath = 'Hotkeys/Grid Hotkeys'
local commandOptPath = 'Settings/Interface/Commands'

options = {
	simple_mode = {
		name = "Large State Icons",
		desc = "Large state icons are arranged in four rows and display their hotkey (if the hotkey is short). When disabled, the icons are arranged in five rows and do not display hotkeys.",
		type = 'bool',
		value = true,
		OnChange = function(self)
			simpleModeEnabled = self.value
			UpdateCore()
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
			if document then
				document:SetProperty("opacity", self.value)
			end
		end,
	},
	keyboardType2 = {
		type = 'radioButton',
		name = 'Grid Keyboard Layout',
		items = {
			{name = 'QWERTY (standard)', key = 'qwerty', hotkey = nil},
			{name = 'QWERTZ (central Europe)', key = 'qwertz', hotkey = nil},
			{name = 'AZERTY (France)', key = 'azerty', hotkey = nil},
			{name = 'Colemak (standard)', key = 'colemak', hotkey = nil},
			{name = 'Dvorak (standard)', key = 'dvorak', hotkey = nil},
			{name = 'Workman (standard)', key = 'workman', hotkey = nil},
			{name = 'Disable Grid Keys', key = 'none', hotkey = nil},
		},
		value = 'qwerty',  --default at start of widget
		noHotkey = true,
		path = commandPanelPath,
		OnChange = function(self)
			gridCustomOverrides = nil
			gridKeyMap = GenerateGridKeyMap(self.value)
		end,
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
	},
	label_tab = {
		type = 'label',
		name = 'Tab Hotkeys',
		path = commandPanelPath,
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
	tabFontSize = {
		name = 'Tab Font Size',
		type = 'number',
		value = 14,
		advanced = true,
		min = 8, max = 30, step = 1,
	},
	leftPadding = {
		name = 'Left Padding',
		type = 'number',
		value = 0,
		advanced = true,
		min = 0, max = 500, step = 1,
	},
	rightPadding = {
		name = 'Right Padding',
		type = 'number',
		value = 0,
		advanced = true,
		min = 0, max = 500, step = 1,
	},
}

options.tab_economy.OnChange = function()
	if CheckTabHotkeyAllowed() then
		model_set_page("economy")
	end
end
options.tab_defence.OnChange = function()
	if CheckTabHotkeyAllowed() then
		model_set_page("defence")
	end
end
options.tab_special.OnChange = function()
	if CheckTabHotkeyAllowed() then
		model_set_page("special")
	end
end
options.tab_factory.OnChange = function()
	if CheckTabHotkeyAllowed() then
		model_set_page("factory")
	end
end
options.tab_units.OnChange = function()
	if not CheckTabHotkeyAllowed() then
		return
	end
	if page ~= "units_factory" then
		model_set_page("units_factory")
	else
		model_set_page("orders")
	end
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Grid keymap initialization

local function UpdateGridKeyMap(layoutName)
	gridCustomOverrides = nil
	gridKeyMap = GenerateGridKeyMap(layoutName)
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Call-ins

SetIntegralVisibility = function(visible)
	if not dm then
		return
	end
	dm.visible = visible
	WG.IntegralVisible = visible
	if WG.CoreSelector then
		WG.CoreSelector.SetSpecSpaceVisible(visible)
	end
end

local function UpdateButtonSelection(cmdID)
	if cmdID == lastCmdID then
		return
	end
	lastCmdID = cmdID
	local buttons = dm.buttons
	for i = 1, #buttons do
		buttons[i].selected = (buttons[i].cmd_id == cmdID)
	end
	dm:__SetDirty("buttons")
end

function widget:Update()
	local _, cmdID = spGetActiveCommand()
	UpdateButtonSelection(cmdID)

	if returnToOrdersCommand and returnToOrdersCommand ~= cmdID then
		returnToOrdersCommand = false
		model_set_page("orders")
	end
end

function widget:KeyPress(key, modifier, isRepeat)
	if not dm then
		return false
	end
	return model_key_press(key, modifier or {}, isRepeat)
end

function widget:PlayerChanged(playerID)
	if not dm then
		return
	end
	if options.hide_when_spectating.value then
		local isSpec = spGetSpectatingState()
		SetIntegralVisibility(not isSpec)
	end
end

function widget:CommandsChanged()
	if not document then
		return
	end
	RebuildModel(widgetHandler.commands, widgetHandler.customCommands)
end

function widget:GameFrame(n)
	if n % 6 ~= 0 or not currentFactoryUnitID then
		return
	end
	local unitBuildID = spGetUnitIsBuilding(currentFactoryUnitID)
	local progress = unitBuildID and select(5, spGetUnitHealth(unitBuildID))
	local queue = dm and dm:__GetTable("queue_buttons")
	if queue and queue[1] then
		queue[1].progress = progress or 0
		dm:__SetDirty("queue_buttons")
	end
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Initialize/Shutdown

function widget:Initialize()
	RemoveAction("nextmenu")
	RemoveAction("prevmenu")

	UpdateCore()
	UpdateGridKeyMap(options.keyboardType2.value)

	rmlContext = RmlUi.GetContext("shared")
	dm = rmlContext:OpenDataModel(MODEL_NAME, model)
	if not dm then
		Spring.Log(widget:GetInfo().name, LOG.ERROR, "failed to open data model")
		widgetHandler:RemoveWidget(self)
		return
	end

	document = rmlContext:LoadDocument(DOC_PATH, widget)
	if not document then
		Spring.Log(widget:GetInfo().name, LOG.ERROR, "failed to load document")
		widgetHandler:RemoveWidget(self)
		return
	end
	document:Show()

	local viewX, viewY = Spring.GetViewGeometry()
	local width = math.max(350, math.min(450, viewX * viewY * 0.0004))
	local height = math.min(viewY / 4.5, 200 * width / 450) + 8
	document:SetProperty("width", width .. "dp")
	document:SetProperty("height", height .. "dp")
	document:SetProperty("bottom", "0dp")
	document:SetProperty("left", "0dp")

	WG.RmlUiDocking.Register("integralwindow", {
		GetPosition = function()
			if not document then
				return 0, 0, width, height, true
			end
			return document:GetProperty("left"), document:GetProperty("bottom"), width, height, true
		end,
		SetPosition = function(x, y)
			if document then
				document:SetProperty("left", x .. "dp")
				document:SetProperty("bottom", y .. "dp")
			end
		end,
		GetSize = function()
			return width, height, true
		end,
		snap = true,
		persist = true,
	})

	WG.IntegralMenu = {
		GetCommandButtonPosition = function(cmdID)
			local buttons = dm.buttons
			for i = 1, #buttons do
				if buttons[i].cmd_id == cmdID then
					return buttons[i].x, buttons[i].y, 1, 1
				end
			end
			return false
		end,
		GetTabPosition = function(tabName)
			local tabs = dm.tabs
			for i = 1, #tabs do
				if tabs[i].name == tabName then
					return i, 1, 1, 1
				end
			end
			return false
		end,
	}

	SetIntegralVisibility(false)
end

function widget:Shutdown()
	WG.IntegralVisible = nil
	WG.IntegralMenu = nil
	if WG.RmlUiDocking then
		WG.RmlUiDocking.Unregister("integralwindow")
	end
	if document then
		document:Close()
		document = nil
	end
	if rmlContext and dm then
		rmlContext:RemoveDataModel(MODEL_NAME)
		dm = nil
	end
end
