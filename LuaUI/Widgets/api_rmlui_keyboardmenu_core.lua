--------------------------------------------------------------------------------
-- RmlUi keyboard menu - logic core
--
-- Pure logic extracted from gui_chili_keyboardmenu.lua: hotkey breakdown,
-- command categorization and key-map assignment for the on-screen keyboard
-- grid. No engine calls: hotkey lookup, command lists and key bindings are
-- injected, so this file tests standalone.
--------------------------------------------------------------------------------

local CMD_RADIALBUILDMENU = 38691
local CMD_BUILDPREV = 38692

local function CreateKeyboardMenuCore(config)
	config = config or {}
	local getHotkey = config.getHotkey or function() return '' end
	local overrides = config.overrides or {}

	-- rows of key characters, e.g. { 'QWERTY', 'ASDFGH', 'ZXCVBN' }
	local keyRows = config.keyRows or { 'QWERTY', 'ASDFGH', 'ZXCVBN' }

	local function IsValidKey(key)
		return type(key) == 'string' and #key >= 1
	end

	-- Splits a hotkey string into its trigger key and modifier label.
	local function BreakDownHotkey(hotkey)
		hotkey = hotkey or ''
		local hotkey_len = hotkey:len()
		local hotkey_key = hotkey:sub(hotkey_len, hotkey_len)
		local lower = hotkey:lower()
		local hotkey_mod =
			lower:find('ctrl') and 'ctrl'
			or lower:find('alt') and 'alt'
			or lower:find('meta') and 'meta'
			or ''
		return hotkey_key, hotkey_mod
	end

	-- Radial build menu: maps an angle in degrees to a surrounding key.
	local ANGLE_KEYS = {
		[0] = 'E', [45] = 'R', [90] = 'F', [135] = 'V',
		[180] = 'C', [225] = 'X', [270] = 'S', [315] = 'W',
	}

	local function AngleToKey(angle)
		angle = angle + 0
		if angle < 0 then
			angle = angle + 360
		end
		return ANGLE_KEYS[angle]
	end

	local function KeyToAngle(index)
		local conv = {
			E = 0, R = 45, F = 90, V = 135,
			C = 180, X = 225, S = 270, W = 315,
		}
		return conv[index]
	end

	-- Categories a raw engine command descriptor for the keyboard grid.
	-- Returns a display entry or nil for hidden/ignored commands.
	local function ProcessCommand(cmd)
		if not cmd or cmd.hidden then
			return nil
		end
		if CMD and cmd.id == CMD.PAGES then
			return nil
		end
		local hotkey = cmd.action and getHotkey(cmd.action) or ''
		local hotkey_key, hotkey_mod = BreakDownHotkey(hotkey)
		local override = cmd.id and overrides[cmd.id] or nil
		local texture = override and override.texture or cmd.texture
		local isState = cmd.type == 'iconMode' and cmd.params and #cmd.params > 1
		if isState and override then
			texture = override.texture[cmd.params[1] + 1]
		end
		return {
			id = cmd.id,
			name = cmd.name,
			tooltip = cmd.tooltip,
			action = cmd.action,
			texture = texture,
			hotkey = hotkey,
			hotkey_key = hotkey_key,
			hotkey_mod = hotkey_mod,
		}
	end

	-- Assigns commands to the keys of the given rows. Keys already carrying a
	-- command are ignored for later commands; commands that do not fit any
	-- remaining key are dropped. Returns an array of assignments.
	local function AssignCommands(commands, rows)
		rows = rows or keyRows
		local keySet = {}
		for _, row in ipairs(rows) do
			for i = 1, #row do
				keySet[row:sub(i, i)] = true
			end
		end

		local assignments = {}
		local ignore = {}
		for i = 1, #commands do
			local entry = ProcessCommand(commands[i])
			if entry then
				local key = entry.hotkey_key
				if key and key ~= '' and keySet[key] and not ignore[key] then
					assignments[#assignments + 1] = entry
					ignore[key] = true
				end
			end
		end
		return assignments
	end

	-- Unbound keys of the grid in reading order (spillover targets).
	local function GetUnboundKeys(commands, rows)
		rows = rows or keyRows
		local bound = {}
		for i = 1, #commands do
			local cmd = commands[i]
			local key = cmd.hotkey_key or BreakDownHotkey(cmd.action or '')
			if key and key ~= '' then
				bound[key] = true
			end
		end
		local unbound = {}
		for _, row in ipairs(rows) do
			for i = 1, #row do
				local key = row:sub(i, i)
				if not bound[key] then
					unbound[#unbound + 1] = key
				end
			end
		end
		return unbound
	end

	-- Keyboard grid geometry: percentage x/y/width/height per key slot.
	-- tabHeight/offset are percentages.
	local function GetLayout(rows, tabHeight, offset)
		tabHeight = tabHeight or 15
		offset = offset or 4
		local layout = {}
		local rowHeight = (100 - tabHeight) / #rows
		for r = 1, #rows do
			local row = rows[r]
			local rowLen = #row
			local keyWidth = (100 - offset * (rowLen - 1)) / rowLen
			for c = 1, rowLen do
				local key = row:sub(c, c)
				layout[#layout + 1] = {
					key = key,
					row = r,
					col = c,
					x = ((c - 1) * (keyWidth + offset)) .. '%',
					y = ((r - 1) * rowHeight) .. '%',
					width = keyWidth .. '%',
					height = rowHeight .. '%',
				}
			end
		end
		return layout
	end

	return {
		BreakDownHotkey = BreakDownHotkey,
		AngleToKey = AngleToKey,
		KeyToAngle = KeyToAngle,
		ProcessCommand = ProcessCommand,
		AssignCommands = AssignCommands,
		GetUnboundKeys = GetUnboundKeys,
		GetLayout = GetLayout,
	}
end

return CreateKeyboardMenuCore
