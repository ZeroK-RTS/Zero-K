--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function widget:GetInfo()
	return {
		name      = "RmlUi EPIC Menu",
		desc      = "Extremely Powerful Ingame Menu (RmlUi port of EPIC Menu; shell + option editing; keybinds/search/flags/help deferred)",
		author    = "CarRepairer",
		date      = "2009-06-02",
		license   = "GNU GPL, v2 or later",
		layer     = -100001,
		handler   = true,
		enabled   = false,
		alwaysStart = true,
	}
end

local CheckLUAFileAndBackup = VFS.Include("LuaUI/file_backups.lua", nil, VFS.GAME)

local spSendCommands            = Spring.SendCommands
local isMission = Game.modDesc:find("Mission Mutator")

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local MODEL_NAME = "zk_epicmenu"

local rmlContext, document, dm

local pathoptions = {}   -- path -> array of option tables
local model
local optionById = {}    -- _epic_id -> option table
local optionModelEntry = {} -- _epic_id -> model entry (when current path shown)
local curPath = ''
local pathTrail = {}
local epicIdCounter = 0
local sentBug = false

local settings = { config = {} }

--------------------------------------------------------------------------------
-- utilities (ported from EPIC Menu)
--------------------------------------------------------------------------------

local function CapCase(str)
	local out = string.gsub(str, '_(%a)', string.upper)
	out = string.gsub(out, '(%a)(%a+)', function(f, s)
		local noUp = {'a','an','and','as','at','but','by','for','in','if','into','it','no','not','of','on','or','the','to','with'}
		for _, v in ipairs(noUp) do
			if string.lower(f .. s) == v then
				return string.lower(f .. s)
			end
		end
		return string.upper(f) .. s
	end)
	out = string.gsub(out, '^%a', string.upper)
	out = string.gsub(out, '_',' ')
	return out
end

local function explode(div, str)
	if (div == '') then
		return false
	end
	local pos, arr = 0, {}
	for st, sp in function() return string.find(str, div, pos, true) end do
		table.insert(arr, string.sub(str, pos, st - 1))
		pos = sp + 1
	end
	table.insert(arr, string.sub(str, pos))
	return arr
end

local function BoolToInt(bool)
	if bool then
		return 1
	else
		return 0
	end
end

local function IntToBool(int)
	if int == 0 or not int then
		return false
	else
		return true
	end
end

local function Clone(value)
	if type(value) ~= 'table' then
		return value
	end
	local newVal = {}
	for i, v in pairs(value) do
		newVal[i] = Clone(v)
	end
	return newVal
end

local function GetIndex(t, v)
	for i, tv in ipairs(t) do
		if tv == v then
			return i
		end
	end
	return nil
end

--------------------------------------------------------------------------------
-- keys
--------------------------------------------------------------------------------

local function GetFullKey(path, option)
	if not option.key then
		if not sentBug then
			Spring.Echo("Error, option missing key", path, option)
			sentBug = true
		end
		return "badKey"
	end
	local fullkey = ('epic_' .. option.wname .. '_' .. option.key)
	fullkey = fullkey:gsub(' ', '_')
	return fullkey
end

local function GetActionName(path, option)
	local fullkey = GetFullKey(path, option):lower()
	return option.action or fullkey
end

--------------------------------------------------------------------------------
-- option change handling
--------------------------------------------------------------------------------

local function SyncOption(option)
	local entry = optionModelEntry[option._epic_id]
	if not (entry and dm) then
		return
	end
	local otype = option.type
	if otype == 'bool' then
		entry.checked = (option.value == true)
		entry.value_text = option.value and 'On' or 'Off'
	elseif otype == 'number' then
		entry.value_text = tostring(option.value)
	elseif otype == 'list' or otype == 'radioButton' then
		entry.value_text = tostring(option.value)
		for _, item in ipairs(option.items or {}) do
			if (type(item) == 'table' and item.key == option.value) or item == option.value then
				entry.value_text = (type(item) == 'table') and item.name or tostring(item)
				break
			end
		end
	elseif otype == 'string' then
		entry.value_text = tostring(option.value or '')
	end
	dm:__SetDirty("options")
end

local function ApplyOptionChange(option, newValue)
	local otype = option.type
	if otype == 'bool' then
		newValue = (newValue == true)
	end
	if option.springsetting ~= nil then
		if otype == 'bool' then
			Spring.SetConfigInt(option.springsetting, BoolToInt(newValue))
		else
			Spring.SetConfigInt(option.springsetting, newValue)
		end
	end
	if not option.noSave then
		settings.config[GetFullKey(curPath, option)] = newValue
	end
	option.value = newValue
	if option.OnChange then
		option.OnChange({value = newValue, checked = (otype == 'bool' and newValue) or nil})
	end
	SyncOption(option)
end

--------------------------------------------------------------------------------
-- registry (ported from AddOption/RemOption)
--------------------------------------------------------------------------------

local function AddOption(path, option)
	local path2 = path
	if not option then
		if not pathoptions[path] then
			pathoptions[path] = {}
		end

		local pathexploded = explode('/', path)
		local pathend = pathexploded[#pathexploded]
		pathexploded[#pathexploded] = nil
		path = table.concat(pathexploded, '/')

		option = {
			type = 'button',
			name = pathend,
			OnChange = function(self) end,
			isDirectoryButton = true,
			_epic_path = path2,
		}

		if path == '' and path2 == '' then
			return
		end
	end

	option.wname = option.wname or path
	local wname = option.wname

	if not pathoptions[path] then
		AddOption(path)
	end

	if not option.key then
		option.key = option.name
	end

	local fullkey = GetFullKey(path, option)
	fullkey = fullkey:gsub(' ', '_')
	option._epic_fullkey = fullkey
	option._epic_path = path

	epicIdCounter = epicIdCounter + 1
	option._epic_id = epicIdCounter
	optionById[epicIdCounter] = option

	local newval
	if option.springsetting ~= nil then
		newval = Spring.GetConfigInt(option.springsetting, 0)
		if option.type == 'bool' then
			newval = IntToBool(newval)
		end
	elseif not option.noSave then
		if settings.config[fullkey] ~= nil then
			newval = settings.config[fullkey]
		end
	end

	if option.type ~= 'button' and option.type ~= 'label' and option.default == nil then
		if option.value ~= nil then
			option.default = Clone(option.value)
		else
			option.default = newval
		end
	end

	if newval ~= nil and option.value ~= newval then
		option.value = newval
	end

	pathoptions[path] = pathoptions[path] or {}
	pathoptions[path][#pathoptions[path] + 1] = option

	if option.action and not option.dontRegisterAction then
		actionToOption[option.action] = option
	end

	return option
end

local function RemOption(path, option)
	local pathoptions_cur = pathoptions[path]
	if not pathoptions_cur then
		return
	end
	for i, opt in ipairs(pathoptions_cur) do
		if opt == option then
			table.remove(pathoptions_cur, i)
			break
		end
	end
end

actionToOption = {}

--------------------------------------------------------------------------------
-- menu building / navigation
--------------------------------------------------------------------------------

local function BuildMenu(path)
	local opts = pathoptions[path] or {}
	local entries = {}
	optionModelEntry = {}
	for i = 1, #opts do
		local o = opts[i]
		local otype = o.type
		local entry = {
			id = o._epic_id,
			type = otype,
			name = o.name or o.key,
			desc = o.desc or '',
			value_text = '',
			checked = (o.value == true),
			is_button = (otype == 'button'),
			is_bool = (otype == 'bool'),
			is_number = (otype == 'number'),
			is_list = (otype == 'list' or otype == 'radioButton'),
			is_string = (otype == 'string'),
			is_label = (otype == 'label'),
			is_directory = (o.isDirectoryButton == true),
		}
		if otype == 'bool' then
			entry.value_text = (o.value and 'On') or 'Off'
		elseif otype == 'number' then
			entry.value_text = tostring(o.value)
		elseif otype == 'list' or otype == 'radioButton' then
			entry.value_text = tostring(o.value)
			for _, item in ipairs(o.items or {}) do
				if (type(item) == 'table' and item.key == o.value) or item == o.value then
					entry.value_text = (type(item) == 'table') and item.name or tostring(item)
					break
				end
			end
		elseif otype == 'string' then
			entry.value_text = tostring(o.value or '')
		end
		entries[#entries + 1] = entry
		optionModelEntry[o._epic_id] = entry
	end
	if dm then
		local t = dm:__GetTable()
		t.options = entries
		dm:__SetDirty("options")
	end
end

local function OpenPath(path, noShow)
	curPath = path or ''
	model.title = CapCase(curPath ~= '' and (string.match(curPath, '[^/]+$') or curPath) or 'Main Menu')
	if dm then dm:__SetDirty("title") end
	local pathexploded = explode('/', curPath)
	model.has_back = (curPath ~= '')
	if dm then dm:__SetDirty("has_back") end
	pathTrail[#pathTrail + 1] = curPath
	BuildMenu(curPath)
	if document and not noShow then
		document:Show()
	end
end

--------------------------------------------------------------------------------
-- WG.crude service API (keybind/hotkey parts deferred)
--------------------------------------------------------------------------------

WG.crude = {}

WG.crude.SetMasterVolume = function (newVolume, viaTrackbar)
	spSendCommands{"set snd_volmaster " .. newVolume}
	if settings.config then
		settings.config["epic_Settings/Audio_Master_Volume"] = newVolume
	end
end

WG.crude.SetMusicVolume = function (newVolume, viaTrackbar)
	if Spring.Utilities and Spring.Utilities.IsNanOrInf and Spring.Utilities.IsNanOrInf(newVolume) then
		newVolume = 0
	end
	if ((WG.music_start_volume or 0) > 0) then
		Spring.SetSoundStreamVolume(newVolume / WG.music_start_volume)
	else
		Spring.SetSoundStreamVolume(newVolume)
	end
	if settings.config then
		settings.config["epic_Settings/Audio_Music_Volume"] = newVolume
	end
	WG.music_volume = newVolume
end

WG.crude.SetSkin = function() end
WG.crude.ResetSettings = function() end
WG.crude.ResetKeys = function() end
WG.crude.GetHotkey = function() return '' end
WG.crude.GetHotkeys = function() return {} end
WG.crude.GetHotkeyRaw = function() return '' end
WG.crude.SetHotkey = function() end
WG.crude.GetActionOption = function(actionName)
	return actionToOption[actionName]
end
WG.crude.GetActionName = GetActionName
WG.crude.GetOptionHotkey = function() return '' end
WG.crude.OpenPath = function(path) OpenPath(path) end
WG.crude.OpenPathToLabel = function(path) OpenPath(path) end
WG.crude.ShowMenu = function() OpenPath(curPath) end
WG.crude.KillSubWindow = function()
	if document then
		document:Hide()
	end
	curPath = ''
end
WG.crude.MakeExitConfirmWindow = function()
	Spring.Echo("<RmlUi EPIC Menu> exit confirm window deferred")
end
WG.crude.ShowWidgetList2 = function()
	Spring.Echo("<RmlUi EPIC Menu> widget list deferred")
end
WG.crude.ShowFlags = function()
	Spring.Echo("<RmlUi EPIC Menu> flags window deferred")
end

local function AllowPauseOnMenuChange(pause)
	if pause == nil then
		pause = true
	end

	if Spring.GetSpectatingState() then
		return false
	end

	if pause then
		if settings.config['epic_Settings/HUD_Panels/Pause_Screen_Menu_pauses_in_SP'] == false then
			return false
		end
	else
		if settings.config['epic_Settings/HUD_Panels/Pause_Screen_Menu_unpauses_in_SP'] == false then
			return false
		end
	end

	if not (Spring.Utilities and Spring.Utilities.Gametype and Spring.Utilities.Gametype.IsSinglePlayer and Spring.Utilities.Gametype.IsSinglePlayer()) then
		return false
	end

	return true
end
WG.crude.AllowPauseOnMenuChange = AllowPauseOnMenuChange

--------------------------------------------------------------------------------
-- widget option integration (ported from IntegrateWidget; keybind parts deferred)
--------------------------------------------------------------------------------

local function IntegrateWidget(w, addoptions)
	local options = w.options
	if type(options) ~= 'table' then
		return
	end

	local wname = w.whInfo and w.whInfo.name or 'unknown'
	local defaultpath = w.options_path or ('Settings/Misc/' .. wname)

	if w.options.order then
		w.options.order = nil
	end

	if not w.options_order then
		w.options_order = {}
		for k, v in pairs(options) do
			w.options_order[#(w.options_order) + 1] = k
		end
	end

	for i = 1, #w.options_order do
		local k = w.options_order[i]
		local option = options[k]
		if not option then
			Spring.Log(widget:GetInfo().name, LOG.ERROR, '<RmlUi EPIC Menu> order table incorrect in ' .. wname)
			return
		end

		if not option.OnChange or type(option.OnChange) ~= 'function' then
			w.options[k].OnChange = function(self) end
		end

		w.options[k].default = Clone(w.options[k].value)

		option.key = k
		option.wname = wname
		AddOption(defaultpath, option)
	end
end

--------------------------------------------------------------------------------
-- data model
--------------------------------------------------------------------------------

model = {
	title = '',
	has_back = false,
	options = {},
	click_option = function(id)
		local o = optionById[id]
		if not o then
			return
		end
		if o.isDirectoryButton then
			OpenPath(o._epic_path)
			return
		end
		if o.type == 'bool' then
			ApplyOptionChange(o, not o.value)
		elseif o.type == 'button' then
			if o.action and not o.noAutoControlFunc and not o.dontRegisterAction then
				spSendCommands{o.action}
			end
			if o.OnChange then
				o.OnChange({value = o.value})
			end
		end
	end,
	option_step = function(id, dir)
		local o = optionById[id]
		if not o then
			return
		end
		if o.type == 'number' then
			local step = o.step or 1
			local v = (o.value or 0) + step * dir
			if o.min ~= nil then
				v = math.max(o.min, v)
			end
			if o.max ~= nil then
				v = math.min(o.max, v)
			end
			ApplyOptionChange(o, v)
		elseif o.type == 'list' or o.type == 'radioButton' then
			local items = o.items or {}
			if #items == 0 then
				return
			end
			local values = {}
			for i, item in ipairs(items) do
				values[i] = (type(item) == 'table') and item.key or item
			end
			local idx = GetIndex(values, o.value) or 0
			idx = ((idx - 1 + dir) % #values) + 1
			ApplyOptionChange(o, values[idx])
		end
	end,
	back = function()
		if curPath == '' then
			return
		end
		local pathexploded = explode('/', curPath)
		pathexploded[#pathexploded] = nil
		local parent = table.concat(pathexploded, '/')
		curPath = parent
		model.title = CapCase(parent ~= '' and (string.match(parent, '[^/]+$') or parent) or 'Main Menu')
		if dm then dm:__SetDirty("title") end
		model.has_back = (parent ~= '')
		if dm then dm:__SetDirty("has_back") end
		BuildMenu(parent)
	end,
	close = function()
		if document then
			document:Hide()
		end
		curPath = ''
		if AllowPauseOnMenuChange(false) then
			spSendCommands("pause 0")
		end
	end,
}

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function widget:GetConfigData()
	return {
		config = settings.config,
	}
end

function widget:SetConfigData(data)
	if data and data.config then
		settings.config = data.config
	end
end

function widget:Initialize()
	if not RmlUi then
		widgetHandler:RemoveWidget(self)
		return
	end

	local keybind_dir = LUAUI_DIRNAME .. 'Configs/'
	local keybind_file = 'zk_keys.lua'
	if isMission then
		local confdata = VFS.Include(LUAUI_DIRNAME .. "Configs/epicmenu_conf.lua", nil, VFS.RAW_FIRST)
		keybind_file = (confdata.mission_keybinds_file and confdata.mission_keybinds_file) or keybind_file
	end
	CheckLUAFileAndBackup(keybind_dir .. keybind_file)

	for i = 1, #widgetHandler.widgets do
		IntegrateWidget(widgetHandler.widgets[i], true)
	end

	rmlContext = RmlUi.GetContext("shared")
	dm = rmlContext:OpenDataModel(MODEL_NAME, model)
	if not dm then
		Spring.Log(widget:GetInfo().name, LOG.ERROR, "failed to open data model")
		widgetHandler:RemoveWidget(self)
		return
	end
	document = rmlContext:LoadDocument("LuaUI/Widgets/rmlui/epicmenu.rml", widget)
	if not document then
		Spring.Log(widget:GetInfo().name, LOG.ERROR, "failed to load document")
		widgetHandler:RemoveWidget(self)
		return
	end
end

function widget:Shutdown()
	if document then
		document:Close()
		document = nil
	end
	if rmlContext and dm then
		rmlContext:RemoveDataModel(MODEL_NAME)
		dm = nil
	end
end
