--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function widget:GetInfo()
  return {
    name      = "RmlUi Keyboard Menu",
    desc      = "v0.035 Keyboard menu (RmlUi version of Chili Keyboard Menu).",
    author    = "CarRepairer, Sparkezel",
    date      = "2012-03-27",
    license   = "GNU GPL, v2 or later",
    layer     = 9991,
    enabled   = false,
    handler = true,
    replaces  = "Chili Keyboard Menu",
  }
end


-------------------------------------------------

local RmlWindow = VFS.Include("LuaUI/Headers/rmlui/window.lua")

------------------------------------------------

-- config
include("keysym.lua")
local _, _, overrides = include("Configs/integral_menu_config.lua", nil, VFS.RAW_FIRST)

-- "marking menu" is not the best name, but it's also used by
-- other similar widgets and also people may have already
-- overridden it locally, so don't rename it
local build_menu_use = include("Configs/marking_menu_menus.lua")

local custom_cmd_actions = include("Configs/customCmdTypes.lua")

local initialBuilder = 'armcom1'

------------------------------------------------
-- The window and its keys

local window

local MAX_PER_ROW = 7
local key_slots = {} -- one per key element; content is what it shows and does
local key_buttons = {} -- by letter

------------------------------------------------
-- keys

local keyconfig = include("Configs/marking_menu_keys.lua")
local keys = keyconfig.qwerty_d.keys


------------------------------------------------

-- globals

local curCommands = {}

local selectedUnits = {}

--radial build menu
local advance_builder = false
local builder_types = {}
local builder_types_i = {}
local builder_ids_i = {}
local curbuilder = 1
local last_build
local build_menu = nil
local menu_level = 0
local customKeyBind = false
local build_mode = false
local green = '\255\1\255\1'
local red 	= '\255\255\001\001'

local magenta_color = RmlWindow.ToColor({0.8, 0, 0, 1})
local white_color = RmlWindow.ToColor({1, 1, 1, 1})
local black_color = RmlWindow.ToColor({0, 0, 0, 1})

local tabHeight = 15
local updateCommandsSoon = false
local lastCmd

local curTab = 'none'
local keyRows = {}
local buildRows = { 'QWERTY', 'ASDFGH', 'ZXCVBN' } -- for layouts without all keys of the build menu
local unboundKeyList = {}


local selections = {
	'select_all',
	'select_half',
	'select_one',
	'select_idleb',
	'select_idleallb',
	'select_nonidle',
	'select_same',
	'select_vissame',
	'select_landw',
	'selectairw',
	'lowhealth',
	
	'uikey1',
	'uikey2',
	'uikey3',
	'uikey4',
	'uikey5',
	'uikey6',
	
}

--predeclared functions
local function UpdateButtons() end
local function UpdateBuildMenu() end
local function StoreBuilders() end
local function SetupKeybuttons() end
local function MakeBuildMenu() end

------------------------------------------------
-- options


options_path = 'Settings/HUD Panels/KB Menu'
options_order = {
	'layout',
	'sevenperrow',
	'showGlobalCommands',
	'goToCommands',
	'goToSelections',
	'opacity',
	'old_menu_at_shutdown'
}
options = {

	layout = {
		name = 'Keyboard Layout',
		type = 'radioButton',
		OnChange = function(self)
			SetupKeybuttons()
			UpdateButtons()
		end,
		value = 'qwerty',
		items={
			{key='qwerty', name='QWERTY', },
			{key='qwertz', name='QWERTZ', },
			{key='azerty', name='AZERTY', },
			{key='dvorak', name='Dvorak', },
			
		},
	},
	sevenperrow = {
		name = 'Rows of 7 keys',
		type = 'bool',
		desc = 'Each row has 7 keys instead of the 6 default.',
		OnChange = function(self)
			SetupKeybuttons()
			UpdateButtons()
		end,
		value = false,
	},
	
	showGlobalCommands = {
		name = 'Show Global Commands',
		type = 'bool',
		value = false,
		advanced = true,
	},
	goToCommands = {
		name = 'Commands...',
		type = 'button',
		OnChange = function(self)
			WG.crude.OpenPath('Hotkeys/Commands')
		end
	},
	goToSelections = {
		name = 'Selections...',
		type = 'button',
		OnChange = function(self)
			WG.crude.OpenPath('Hotkeys/Selection')
		end
	},
	opacity = {
		name = "Opacity",
		type = "number",
		value = 0.4, min = 0, max = 1, step = 0.01,
		OnChange = function(self) window:SetStyle("background", "image-color", RmlWindow.ToColor({1, 1, 1, self.value})) end,
	},
	old_menu_at_shutdown = {
		name = 'Reenable Spring Menu at Shutdown',
		desc = "Upon widget shutdown (manual or upon crash) reenable Spring's original command menu.",
		type = 'bool',
		advanced = true,
		value = true,
	},
}


------------------------------------------------
--functions


local function BuildPrev()
	local index = last_build and Spring.GetCmdDescIndex(last_build)
	if index then
		Spring.SetActiveCommand(index)
	end
end

local function ClearKeyButtons()
	for i = 1, #key_slots do
		key_slots[i].content = {}
	end
end

local function DrawKeyColors()
	for i = 1, #key_slots do
		local content = key_slots[i].content
		local color = (content.cmdID and content.cmdID == lastCmd and magenta_color) or content.color or white_color
		window:SetStyle(key_slots[i].id .. "-tint", "image-color", color)
	end
end

local function DrawKeyButtons()
	for i = 1, #key_slots do
		local id, content = key_slots[i].id, key_slots[i].content
		window:SetText(id .. "-hotkey", content.hotkey and green .. content.hotkey or '')
		window:SetText(id .. "-caption", content.caption or '')
		window:SetText(id .. "-label", content.label or '')
		window:SetStyle(id .. "-label", "font-size", (content.labelSize or 11) .. "dp")
		window:SetClass(id .. "-content", "builder", content.imageStyle == 'builder')
		window:SetClass(id .. "-content", "command", content.imageStyle == 'command')
		window:SetImage(id .. "-image", content.image or content.frame, content.image and content.frame)
		window:SetTooltip(id, content.tooltip)
	end
	DrawKeyColors()
end

-- Lays the letters over the keys.
local function MapKeys(rows)
	key_buttons = {}
	unboundKeyList = {}
	for i = 1, #rows do
		for j = 1, rows[i]:len() do
			local key = rows[i]:sub(j, j)
			key_buttons[key] = key_slots[(i - 1)*MAX_PER_ROW + j]
			unboundKeyList[#unboundKeyList + 1] = key
		end
	end
end

------------------------------------------------
--build menu functions

local function AngleToKey(angle)
	angle=angle+0
	if angle < 0 then
		angle = angle + 360
	end
	local conv = {
		[0] 	= 'E',
		[45] 	= 'R',
		[90] 	= 'F',
		[135] 	= 'V',
		[180] 	= 'C',
		[225] 	= 'X',
		[270] 	= 'S',
		[315] 	= 'W',
	}
	return conv[angle]
end

local function CanInitialQueue()
	return WG.InitialQueue~=nil and not (Spring.GetGameFrame() > 0)
end

local function AddBuildButton(color)
	key_buttons['D'].content = {
		image = builder_ids_i[curbuilder] and "#".. builder_ids_i[curbuilder],
		frame = 'LuaUI/Images/nested_buildmenu/frame_Fac.png',
		imageStyle = 'builder',
		label = 'BUIL'.. green ..'D',
		labelSize = 14,
		color = color,
		OnClick = MakeBuildMenu,
	}
end


local function SetCurTab(tab)
	if curTab == tab then
		return
	end
	window:SetStyle("tab-" .. curTab .. "-tint", "image-color", white_color)
	curTab = tab
	window:SetStyle("tab-" .. curTab .. "-tint", "image-color", magenta_color)
	
	StoreBuilders(selectedUnits)
	UpdateButtons()
end

local function NextBuilder()
	if advance_builder then
		curbuilder = curbuilder % #builder_types_i + 1
	end
end


local function BuildMode(enable)
	build_mode = enable
end


local function CommandFunction(cmdid, left,right)
	--local _,_,left,_,right = Spring.GetMouseState()
	local alt,ctrl,meta,shift = Spring.GetModKeyState()
	local index = Spring.GetCmdDescIndex(cmdid)
	if (left) then
		Spring.SetActiveCommand(index,1,left,right,alt,ctrl,meta,shift)
	end
	if (right) then
		Spring.SetActiveCommand(index,3,left,right,alt,ctrl,meta,shift)
	end
end


local function AddBuildStructureButtonBasic(unitName, hotkey_key, hotkey)
	local ud = UnitDefNames[unitName]
	key_buttons[hotkey_key].content = {
		cmdID = -ud.id,
		hotkey = hotkey,
		tooltip = 'Build: ' ..ud.humanName .. ' - ' .. ud.tooltip,
		image = "#"..ud.id,
		frame = WG.GetBuildIconFrame(ud),
		label = ud.metalCost .. ' m',
		OnClick = function(mouse)
			CommandFunction(-ud.id, mouse == 1, mouse == 3)
		end,
	}
end

local function AddBuildStructureButton(item, index)
	if not item then
		return
	end
	
	local ud = UnitDefNames[item.unit]
	local content = {
		hotkey = index,
		image = "#"..ud.id,
		frame = WG.GetBuildIconFrame(ud),
	}
	if menu_level == 0 then
		content.tooltip = 'Category: ' .. item.label
		content.label = item.label
	else
		content.tooltip = 'Build: ' ..ud.humanName .. ' - ' .. ud.tooltip
		content.label = ud.metalCost .. ' m'
	end
	
	function content.OnClick(mouse)
		if menu_level ~= 0 or not item.items then  --account for first level items without subitems
			local cmdid = Spring.GetCmdDescIndex(-ud.id)
			if cmdid then
				local alt, ctrl, meta, shift = Spring.GetModKeyState()
				Spring.SetActiveCommand(cmdid, 1, mouse == 1, mouse == 3, alt, ctrl, meta, shift)
				last_build = -ud.id
			end
		end
		if item.items then -- item has subitems
			menu_level = menu_level + 1
			build_menu = item
			UpdateBuildMenu()
		end
		advance_builder = false
	end
	
	key_buttons[index].content = content
end


UpdateBuildMenu = function()

	ClearKeyButtons()
	
	if build_menu and build_menu.items then
		MapKeys(options.layout.value == 'dvorak' and buildRows or keyRows)
		
		local temptree = {}
		if build_menu.angle then
			temptree[AngleToKey(build_menu.angle)] = build_menu
		end
		for _,i in ipairs(build_menu.items) do
			temptree[AngleToKey(i.angle)] = i
		end
		
		local buildKeys = 'WERSDFXCV'
		for i=1,buildKeys:len() do
			local key = buildKeys:sub(i,i)
			if key == 'D' then
				AddBuildButton(magenta_color)
			else
				AddBuildStructureButton(temptree[key], key)
			end
		end
	end
	
	DrawKeyButtons()
end

-- setup menu depending on selected unit(s)
local function SetupBuilderMenuData()
	build_menu = nil
	
	local buildername = builder_types_i[curbuilder]
	
	if CanInitialQueue() then
		buildername = initialBuilder
	end
	
	if buildername then
		menu_level = 0
		build_menu = build_menu_use[buildername]
	end
	
	UpdateBuildMenu()
end

MakeBuildMenu = function()
	NextBuilder()
	advance_builder = true
	SetupBuilderMenuData()
	if build_menu then
		BuildMode(true)
	else
		UpdateButtons()
	end
end

StoreBuilders = function(units)
	builder_types = {}
	builder_types_i = {}
	builder_ids_i = {}
	curbuilder = 1
	for _, unitID in ipairs(units) do
		local ud = UnitDefs[Spring.GetUnitDefID(unitID)]
		if ud and ud.isBuilder and build_menu_use[ud.name] then
			if not builder_types[ud.name] then
				builder_types[ud.name] = true
				builder_types_i[#builder_types_i + 1] = ud.name
				builder_ids_i[#builder_ids_i + 1] = ud.id
			end
		end
	end
end



---------


local function AddCustomCommands(selectedUnits)
	if CanInitialQueue() then
		selectedUnits = {'a'}
	end
	for _, unitID in ipairs(selectedUnits) do
		local ud
		if CanInitialQueue() then
			ud = UnitDefNames[initialBuilder]
		else
			ud = UnitDefs[Spring.GetUnitDefID(unitID)]
		end
		if ud and ud.isBuilder and build_menu_use[ud.name] then
			table.insert(widgetHandler.customCommands, {
				id      = CMD_RADIALBUILDMENU,
				name	= 'Build',
				type    = CMDTYPE.ICON,
				tooltip = 'Build a structure.',
				cursor  = 'Repair',
				action  = 'radialbuildmenu',
				params  = { },
				texture = 'LuaUI/Images/commands/Bold/build.png',
				pos = {CMD.MOVE_STATE,CMD.FIRE_STATE, },
			})
			table.insert(widgetHandler.customCommands, {
				id      = CMD_BUILDPREV,
				name	= 'Build Previous',
				type    = CMDTYPE.ICON,
				tooltip = 'Build the previous structure.',
				cursor  = 'Repair',
				action  = 'buildprev',
				params  = { },
				pos = {CMD.MOVE_STATE,CMD.FIRE_STATE, },
			})
			return
		end
	end
end



local function SetupTabs()
	local tabs = {
		none = 'Commands',
		ctrl = 'Selection '..green..'(Ctrl)',
		alt = 'States ' ..green..'(Alt)',
		meta = green..'(Spacebar)',
		unbound = 'Other',
	}
	local tabs_i = { 'none', 'ctrl', 'alt', 'meta', 'unbound' }
	
	for _, tab in ipairs(tabs_i) do
		local id = "tab-" .. tab
		window:SetText(id .. "-caption", tabs[tab])
		window:OnClick(id, function()
			if tab ~= curTab then
				SetCurTab(tab)
			elseif build_mode then
				UpdateButtons()
			end
		end)
	end
	window:SetStyle("tab-" .. curTab .. "-tint", "image-color", magenta_color)
end

local KEY_RML = [[
<div class="zk-tint-bk" id="ID-tint"></div>
<div class="caption"><div class="lines" id="ID-caption"></div></div>
<div class="content" id="ID-content">
	<texture class="image" id="ID-image"/>
	<div class="label" id="ID-label"></div>
	<div class="hotkey" id="ID-hotkey"></div>
</div>
]]

local function MakeKeySlots()
	for i = 3*MAX_PER_ROW, 1, -1 do -- the first key is on top, as in Chili
		local slot = {id = "key" .. i, content = {}}
		key_slots[i] = slot
		window:AddElement("board", slot.id, "zk-button zk-tint", (KEY_RML:gsub("ID", slot.id)))
		window:OnClick(slot.id, function(button)
			if slot.content.OnClick then
				slot.content.OnClick(button)
			end
		end)
	end
end

local function GetRatio()
	return (keyRows[1]:len() + 0.8) / (3 + 0.5)
end

local function KeepRatio(width)
	window:Resize(width, width / GetRatio())
end

SetupKeybuttons = function()

	if options.layout.value == 'qwertz' then
		keyRows = options.sevenperrow.value
			and	{ 'QWERTZU', 'ASDFGHJ', 'YXCVBNM' }
			or 	{ 'QWERTZ', 'ASDFGH', 'YXCVBN' }
	elseif options.layout.value == 'azerty' then
		keyRows = options.sevenperrow.value
			and	{ 'AZERTYU', 'QSDFGHJ', 'WXCVBN,' }
			or 	{ 'AZERTY', 'QSDFGH', 'WXCVBN' }
	elseif options.layout.value == 'dvorak' then
		keyRows = options.sevenperrow.value
			and	{ '\',.PYFG', 'AOEUIDH', ';QJKXBM' }
			or 	{ '\',.PYF', 'AOEUID', ';QJKXB' }
	else
		keyRows = options.sevenperrow.value
			and	{ 'QWERTYU', 'ASDFGHJ', 'ZXCVBNM' }
			or 	{ 'QWERTY', 'ASDFGH', 'ZXCVBN' }
	end
	
	window:Resize(window.height * GetRatio(), window.height)
	
	local offset_perc = 4
	local button_height_perc = (100 - tabHeight) / #keyRows
	for i, row in ipairs(keyRows) do
		local button_width_perc = (100 - offset_perc * (#keyRows-1) ) / row:len()
		for j = 1, MAX_PER_ROW do
			local id = key_slots[(i - 1)*MAX_PER_ROW + j].id
			window:SetStyle(id, "left", ((j-1) * button_width_perc + offset_perc * (i-1)) .. '%')
			window:SetStyle(id, "top", (i-1) * button_height_perc .. '%')
			window:SetStyle(id, "width", button_width_perc .. '%')
			window:SetStyle(id, "height", button_height_perc .. '%')
			window:SetStyle(id, "display", j <= row:len() and "block" or "none")
		end
	end
end


local function ProcessCommand(cmd)
	if not cmd.hidden and cmd.id ~= CMD.PAGES then
		curCommands[#curCommands+1] = cmd
	end
end

local function UpdateButton( hotkey_key, hotkey, name, fcn, tooltip, texture, color, cmdID )
	if type(texture) == 'table' then
		texture = texture[1]
	end
	key_buttons[hotkey_key].content = {
		cmdID = cmdID,
		hotkey = hotkey,
		caption = name and name:gsub(' ', '\n') or '',
		image = texture ~= "" and texture or nil,
		imageStyle = 'command',
		tooltip = tooltip,
		color = color,
		OnClick = fcn,
	}
end

local function BreakDownHotkey(hotkey)
	local hotkey_len = hotkey:len()
	local hotkey_key = hotkey:sub(hotkey_len, hotkey_len)
	local hotkey_mod =
		hotkey:lower():find('ctrl') and 'ctrl'
		or hotkey:lower():find('alt') and 'alt'
		or hotkey:lower():find('meta') and 'meta'
		or ''
	
	return hotkey_key, hotkey_mod
end

-- D runs the first command that is bound to it and available, which can be a weapon.
local function OpensBuildMenuOnD()
	local bindings = Spring.GetKeyBindings('d') or {}
	for i = 1, #bindings do
		for j = 1, #curCommands do
			local cmd = curCommands[j]
			if cmd.action == bindings[i].command and not cmd.disabled then
				return cmd.id == CMD_RADIALBUILDMENU
			end
		end
	end
	return false
end

local function SetupCommands( modifier )

	--AddCustomCommands(Spring.GetSelectedUnits())
	BuildMode(false)
	
    local commands = widgetHandler.commands
    local customCommands = widgetHandler.customCommands
	
	curCommands = {}
	-- [=[
	for i = 1, #commands do ProcessCommand(commands[i]) end
	for i = 1, #customCommands do ProcessCommand(customCommands[i]) end
	--]=]
	
	
	ClearKeyButtons()
	MapKeys(keyRows)
	_, lastCmd = Spring.GetActiveCommand()
	
	if modifier == 'none' then
		modifier = '';
	end
	
	local unboundKeyIndex = 1
	
	local ignore = {}
	
	local buildMenuOnD = OpensBuildMenuOnD()
	if buildMenuOnD and modifier == '' then
		AddBuildButton()
		ignore['D'] = true
	end
	
	-- [=[
	if options.showGlobalCommands.value then
		for letterInd=1,26 do
			local letters = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ'
			local letter = letters:sub(letterInd, letterInd)
			local hotkey_key = letter
			local actions
			local modifiers = {'', 'ctrl', 'alt', 'meta'}
			for j=1,#modifiers do
				local modifier2 = modifiers[j]
				local modifierKb = (modifier2 ~= '') and (modifier2 .. '+') or ''
				actions = Spring.GetKeyBindings(modifierKb .. hotkey_key)
				
				--if not ignore[hotkey_key] and actions and #actions > 0 then
				if actions and #actions > 0 then
						
					for i=1,#actions do
						local actionData = actions[i]
						local actionCmd,actionExtra = actionData.command, actionData.extra
						if not(actionCmd) then actionCmd,actionExtra = next(actionData) end
						assert(actionCmd)
						
						local buildCommand = actionCmd:find('buildunit_')
						
						if not custom_cmd_actions[ actionCmd ] and actionCmd ~= 'radialbuildmenu' and not buildCommand then
						
							local actionOption = WG.crude.GetActionOption(actionCmd)
							local actionName = actionOption and actionOption.name
							local actionDesc = actionOption and actionOption.desc
							
							local label = actionName or actionCmd
							local tooltip = actionDesc or (label  .. ' ' .. actionExtra)
							local action = actionExtra and actionExtra ~= '' and actionCmd .. ' ' .. actionExtra or actionCmd
							
							if label == 'luaui' then
								label = actionExtra
							end
							
							--create fake command and add it to list
							curCommands[#curCommands+1] = {
								type = '',
								id = 99999,
								name = label,
								tooltip = tooltip,
								action = action,
							}
						end
							
							
					end
				end
				
			end
			
		end --for letterInd=1,26
	end --if options.showGlobalCommands.value
	--]=]
	
	-- [=[
	--for i, cmd in ipairs( curCommands ) do
	for i = 1, #curCommands do
		local cmd = curCommands[i]
		local hotkey = cmd.action and WG.crude.GetHotkey(cmd.action) or ''
		if buildMenuOnD and hotkey == 'D' and cmd.id ~= CMD_RADIALBUILDMENU then
			hotkey = '' -- the key does not run it, so it belongs to the other commands
		end
		
		local hotkey_key, hotkey_mod = BreakDownHotkey(hotkey)
		--echo(CMD[cmd.id], cmd.name, hotkey_key, hotkey_mod)
		
		if not ignore[hotkey_key] then
			if ( (modifier == 'unbound' and hotkey_key == '') or not key_buttons[hotkey_key] )
				and cmd.type ~= CMDTYPE.NEXT and cmd.type ~= CMDTYPE.PREV
				and cmd.id >= 0
				and not (cmd.id == CMD_RADIALBUILDMENU and buildMenuOnD)
				then
				if unboundKeyList[unboundKeyIndex] then
					hotkey_key = unboundKeyList[unboundKeyIndex]
					hotkey_mod = 'unbound'
					unboundKeyIndex = unboundKeyIndex + 1
				end
			end
			
			if hotkey_mod == modifier and key_buttons[hotkey_key] then
				local override = overrides[cmd.id]  -- command overrides
				local texture = override and override.texture or cmd.texture
				local isState = (cmd.type == CMDTYPE.ICON_MODE and #cmd.params > 1)	--is command a state toggle command?
				if isState and override and override.texture then
					texture = override.texture[cmd.params[1]+1]
				end
				
				local color = cmd.disabled and black_color
				
				local label = cmd.name
				if texture and texture ~= '' then
					label = ''
				end
				
				if cmd.name == 'Morph' or cmd.name == red  .. 'Stop' then
					hotkey = cmd.name
				end
				
				if cmd.id < 0 then
					AddBuildStructureButtonBasic( cmd.name, hotkey_key, hotkey )
				else
					if cmd.id == 99999 then
						UpdateButton( hotkey_key, hotkey, label, function() Spring.SendCommands( cmd.action ); end, cmd.tooltip, texture, color )
					else
						UpdateButton( hotkey_key, hotkey, label, function (mouse)
							CommandFunction( cmd.id, mouse == 1, mouse == 3 );
						end, cmd.tooltip, texture, color, cmd.id )
					end
				end
				
				
				ignore[hotkey_key] = true
			end
			
		end --if not ignore[hotkey_key] then
	end --for i = 1, #curCommands do
	--]=]
	
	-- [=[
	--for i, selection in ipairs(selections) do
	for i = 1, #selections do
		local selection = selections[i]
		--local option = options[selection]
		local option = WG.GetWidgetOption( 'Select Keys','Hotkeys/Selection', selection ) --returns empty table if problem
		if option.action then
			local hotkey = WG.crude.GetHotkey(option.action) or ''
			local hotkey_key, hotkey_mod = BreakDownHotkey(hotkey)
			--echo(option.action, hotkey_key, hotkey_mod)
			if hotkey_mod == modifier and key_buttons[hotkey_key] then
				local override = overrides[selection]  -- command overrides
				local texture = override and override.texture
				UpdateButton( hotkey_key, hotkey, option.name, function() Spring.SendCommands(option.action) end, option.tooltip, texture )
				ignore[hotkey_key] = true
			end
		end
	end
	--]=]
	
	DrawKeyButtons()
end --SetupCommands


UpdateButtons = function()
	SetupCommands( curTab )
end



------------------------------------------------
--callins

function widget:Initialize()
	widget:SelectionChanged(Spring.GetSelectedUnits())

	window = RmlWindow.New(widget, {
		name = "keyboardmenu",
		document = "LuaUI/Widgets/rmlui/keyboardmenu.rml",
		x = 200,
		y = 300,
		width = 400,
		height = 220,
		minWidth = 50,
		minHeight = 50,
		dockable = true,
		tweakDraggable = true,
		tweakResizable = true,
		fixedRatio = true,
		OnResize = KeepRatio,
	})
	if not window then
		widgetHandler:RemoveWidget(widget)
		return
	end
	window:SetStyle("background", "image-color", RmlWindow.ToColor({1, 1, 1, options.opacity.value}))
	window:OnClick("config", function()
		WG.crude.OpenPath('Settings/HUD Panels/KB Menu')
		WG.crude.ShowMenu() --make epic Chili menu appear.
	end)
	
	MakeKeySlots()
	SetupKeybuttons()
	SetupTabs()
	window:Show()
	updateCommandsSoon = true
	
	widgetHandler.actionHandler:AddAction(widget, "radialbuildmenu", MakeBuildMenu, nil, "t")
	if not customKeyBind then
		Spring.SendCommands("bind d radialbuildmenu")
	end
	
	widgetHandler.actionHandler:AddAction(widget, "buildprev", BuildPrev, nil, "t")
	--if not customKeyBind then
		--Spring.SendCommands("bind d buildprev")
	--end
end

function widget:Shutdown()
	if not customKeyBind then
		Spring.SendCommands("unbind d radialbuildmenu")
	end
	widgetHandler.actionHandler:RemoveAction(widget, "radialbuildmenu")
	
	--if not customKeyBind then
		--Spring.SendCommands("unbind d buildprev")
	--end
	widgetHandler.actionHandler:RemoveAction(widget, "buildprev")
	
end

function widget:KeyPress(key, modifier)
	if build_mode then
		if not build_menu or key == KEYSYMS.ESCAPE then  -- cancel menu
			UpdateButtons()
			return true
		end
		
		if modifier.shift then
			return false
		end
		
		local angle = keys[key]
		if angle == nil then return end
		--local index = AngleToIndex(angle)
		local index = AngleToKey(angle)
		--local pressbutton = grid_menu:GetChildByName(index+0)
		
		local pressbutton = key_buttons[index]
		if pressbutton then
			if pressbutton.content.OnClick then
				pressbutton.content.OnClick()
			end
			return true
		end
	end
	
	if key == KEYSYMS.LCTRL or key == KEYSYMS.RCTRL  then
		SetCurTab('ctrl')
	elseif key == KEYSYMS.LALT or key == KEYSYMS.RALT then
		SetCurTab('alt')
	elseif key == KEYSYMS.LMETA or key == KEYSYMS.RMETA or key == KEYSYMS.SPACE then
		SetCurTab('meta')
	end
end

function widget:KeyRelease(key)
	if build_mode then
		return
	end
	
	if
		key == KEYSYMS.LCTRL or key == KEYSYMS.RCTRL
		or key == KEYSYMS.LALT or key == KEYSYMS.RALT
		or key == KEYSYMS.LMETA or key == KEYSYMS.RMETA or key == KEYSYMS.SPACE
		then
		local alt, ctrl, meta, shift = Spring.GetModKeyState()
		SetCurTab( ctrl and 'ctrl'
			or alt and 'alt'
			or meta and 'meta'
			or 'none'
			)
	end
end

function widget:MousePress(x,y,button)
	if build_mode and button == 3 then
		UpdateButtons()
		Spring.SetActiveCommand(nil)
		return true
	end
end

--local selectionHasChanged
function widget:SelectionChanged(sel)
	--echo('selchanged')
	selectedUnits = sel
	advance_builder = false
	--selectionHasChanged = true
	-- updating here causes error because commandchanged needs to find whether unit is builder or not
end

function widget:CommandsChanged()
	--echo ('commands changed')
	-- updating here causes async error when clearing hotkey labels, two commandschanged occur at once
	AddCustomCommands(selectedUnits)
	updateCommandsSoon = true
end

-- this is needed to highlight active command
function widget:DrawScreen()
	local _,cmdid = Spring.GetActiveCommand()
	if cmdid ~= lastCmd then
		lastCmd = cmdid
		DrawKeyColors()
	end
end

local timer = 0

function widget:Update(dt)
	timer = timer + dt
	if timer > 0.5 then
		timer = 0
		
		--updating here seems to solve the issue if the widget layer is sufficiently large
		if updateCommandsSoon then
			updateCommandsSoon = false
			StoreBuilders(selectedUnits)
			if not( build_mode and #builder_ids_i > 0 ) then
				UpdateButtons()
			end
			--selectionHasChanged = false
		end
	end
end

function widget:CommandNotify(cmdID, cmdParams, cmdOptions)
	if cmdID == CMD_RADIALBUILDMENU then
		MakeBuildMenu()
		return true
	elseif cmdID == CMD_BUILDPREV then
		BuildPrev()
		return true
	elseif cmdID < 0 then
		UpdateButtons()
	end
end
