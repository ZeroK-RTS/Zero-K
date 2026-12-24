--------------------------------------------------------------------------------
-- RmlUi Keyboard Menu
--
-- RmlUi port of Chili Keyboard Menu (gui_chili_keyboardmenu.lua). Shows an
-- on-screen keyboard grid whose keys carry the commands hotkeyed for the
-- current modifier tab (none/ctrl/alt/meta).
--------------------------------------------------------------------------------

local MODEL_NAME = "zk_keyboard_menu"
local DOC_PATH = "LuaUI/Widgets/rmlui/keyboardmenu.rml"

local VFSInclude = VFS.Include
local CreateKeyboardMenuCore = VFSInclude("LuaUI/Headers/rmlui/keyboardmenu_core.lua")
local core = CreateKeyboardMenuCore({})

function widget:GetInfo()
	return {
		name      = "RmlUi Keyboard Menu",
		desc      = "RmlUi port of Chili Keyboard Menu",
		author    = "CarRepairer, GoogleFrog",
		date      = "2012, 2026",
		license   = "GNU GPL, v2 or later",
		layer     = 9991,
		enabled   = false,
	}
end

--------------------------------------------------------------------------------
-- State
--------------------------------------------------------------------------------

local rmlContext, document, dm
local curTab = 'none'

local model = {
	tabs = {
		{ id = 'none',    name = 'Commands' },
		{ id = 'ctrl',    name = 'Ctrl' },
		{ id = 'alt',     name = 'Alt' },
		{ id = 'meta',    name = 'Meta' },
		{ id = 'unbound', name = 'Other' },
	},
	keys = {},
	curTab = curTab,
}

--------------------------------------------------------------------------------
-- Helpers
--------------------------------------------------------------------------------

local function FindSlot(key)
	for i = 1, #model.keys do
		if model.keys[i].key == key then
			return i, model.keys[i]
		end
	end
	return nil
end

--------------------------------------------------------------------------------
-- Command assignment
--------------------------------------------------------------------------------

local assigned = {}

SetupCommands = function()
	assigned = {}
	local commands = widgetHandler:GetCommands() or {}

	for i = 1, #model.keys do
		model.keys[i].label = ''
		model.keys[i].assigned = false
	end

	for i = 1, #commands do
		local cmd = commands[i]
		if cmd.action and not cmd.hidden and cmd.id and cmd.id >= 0 then
			local hotkey_key, hotkey_mod = core.BreakDownHotkey(cmd.action)
			if hotkey_mod == curTab then
				local idx, slot = FindSlot(hotkey_key)
				if idx and not assigned[idx] then
					assigned[idx] = true
					slot.label = cmd.name or ''
					slot.tooltip = cmd.tooltip or ''
					slot.cmdid = cmd.id
				end
			end
		end
	end

	dm:__SetDirty("keys")
end

--------------------------------------------------------------------------------
-- Model handlers (called from RML)
--------------------------------------------------------------------------------

function model.setTab(ev, tab)
	if curTab == tab then
		return
	end
	curTab = tab
	dm.curTab = tab
	SetupCommands()
	dm:__SetDirty("keys")
end

function model.keyClick(ev, idx)
	local slot = model.keys[idx]
	if slot and slot.cmdid and Spring.SetActiveCommand then
		Spring.SetActiveCommand(slot.cmdid, 1)
	end
end

--------------------------------------------------------------------------------
-- Callins
--------------------------------------------------------------------------------

function widget:Initialize()
	if not RmlUi then
		widgetHandler:RemoveWidget(self)
		return
	end
	rmlContext = RmlUi.GetContext("shared")
	if not rmlContext then
		widgetHandler:RemoveWidget(self)
		return
	end
	dm = rmlContext:OpenDataModel(MODEL_NAME, model)
	if not dm then
		widgetHandler:RemoveWidget(self)
		return
	end
	document = rmlContext:LoadDocument(DOC_PATH, self)
	if not document then
		rmlContext:RemoveDataModel(MODEL_NAME)
		dm = nil
		widgetHandler:RemoveWidget(self)
		return
	end
	document:Show()
	SetupCommands()
end

function widget:Shutdown()
	if rmlContext and dm then
		rmlContext:RemoveDataModel(MODEL_NAME)
		dm = nil
	end
	if document then
		document:Close()
		document = nil
	end
end
