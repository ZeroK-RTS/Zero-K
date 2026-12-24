function widget:GetInfo()
	return {
		name      = "RmlUi Global Commands",
		desc      = "Holds global commands, map overlays, playerlist display and other stuff. (RmlUi port of Chili Global Commands)",
		author    = "GoogleFrog",
		date      = "16 November 2016",
		license   = "GNU GPL, v2 or later",
		layer     = -11,
		enabled   = false,
	}
end

VFS.Include("LuaRules/Configs/customcmds.h.lua")

local MODEL_NAME = "zk_global_commands"

local rmlContext, document, dm

local registry = {} -- id -> {action, command, option, onClick, name, desc}
local dynCount = 0
local teamcolorIndex = 0

local model
model = {
	bg = "rgba(255, 255, 255, 255)",
	overlay_open = false,
	overlay_img = "",
	overlay_buttons = {},
	buttons = {},
	has_teamcolor = false,
	teamcolor_img = "LuaUI/images/map/minimap_colors_simple.png",
	toggle_overlay = function()
		model.overlay_open = not model.overlay_open
		if dm then dm:__SetDirty("overlay_open") end
	end,
	press = function(ev, id)
		local entry = registry[id]
		if not entry then
			return
		end
		local _,_, meta,_ = Spring.GetModKeyState()
		if meta then
			if WG.crude then
				if entry.option then
					WG.crude.OpenPath(options_path)
				else
					WG.crude.OpenPath("Hotkeys/Commands/Targeted")
				end
				WG.crude.ShowMenu()
			end
			return
		end
		if entry.command then
			local left, right = true, false
			local alt, ctrl, _, shift = Spring.GetModKeyState()
			local index = Spring.GetCmdDescIndex(entry.command)
			Spring.SetActiveCommand(index, 1, left, right, alt, ctrl, meta, shift)
		elseif entry.action then
			Spring.SendCommands(entry.action)
		end
		if entry.onClick then
			entry.onClick()
		end
	end,
	cycle_teamcolor = function()
		if not model.has_teamcolor then
			return
		end
		teamcolorIndex = teamcolorIndex + 1
	end,
}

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
		OnChange = function()
			if WG.LocalColor and WG.LocalColor.localTeamColorToggle then
				WG.LocalColor.localTeamColorToggle()
			else
				Spring.SendCommands("luaui enablewidget Local Team Colors")
			end
		end,
	},
	showeco = {
		name = 'Toggle Economy Overlay',
		desc = 'Show metal, geo spots and energy grid',
		hotkey = {key='f4', mod=''},
		type ='button',
		action='showeco',
		noAutoControlFunc = true,
		OnChange = function()
			if (WG.ToggleShoweco) then
				WG.ToggleShoweco()
			end
		end,
	},
	hide = {
		name = 'Hide GBC',
		desc = 'Hides the Global Bar of Commands.',
		type = 'bool',
		value = false,
		hidden = true,
		noHotkey = true,
		OnChange = function (self)
			if not document then
				return
			end
			if self.value then
				document:Hide()
			else
				document:Show()
			end
		end,
	},
}

local function ResolveAction(optionKey)
	local opt = options[optionKey]
	if not opt then
		return nil
	end
	if WG.crude and WG.crude.GetActionName then
		local action = WG.crude.GetActionName(options_path, opt)
		if action then
			return action
		end
	end
	return opt.action
end

local function ButtonTooltip(entry)
	local name = entry.name or ""
	local desc = entry.desc or ""
	local hotkey = ''
	if entry.option then
		local opt = options[entry.option]
		name = opt.name or name
		desc = opt.desc or desc
		if WG.crude and WG.crude.GetActionName and WG.crude.GetHotkey then
			local action = WG.crude.GetActionName(options_path, opt)
			if action then
				hotkey = WG.crude.GetHotkey(action)
				if hotkey ~= '' then
					hotkey = ' (\255\0\255\0' .. hotkey:upper() .. '\008)'
				end
			end
		end
	end
	if desc ~= "" then
		desc = "\n\n" .. desc
	end
	return name .. hotkey .. desc
end

local function SyncButtons()
	if not dm then
		return
	end
	local t = dm:__GetTable()
	t.buttons = model.buttons
	dm:__SetDirty("buttons")
end

local function RegisterOverlayButtons()
	local overlayConfig = {
		{nil, 'viewstandard', "normal"},
		{'LuaUI/images/map/fow.png', 'viewfow', "los"},
		{'LuaUI/images/map/heightmap.png', 'viewheightmap', "height"},
		{'LuaUI/images/map/blockmap.png', 'viewblockmap', "pathTraversability"},
	}
	local overlayImageMap = {}
	for i = 1, #overlayConfig do
		local img, optionKey, drawMode = overlayConfig[i][1], overlayConfig[i][2], overlayConfig[i][3]
		overlayImageMap[drawMode] = img
		local id = 'overlay_' .. optionKey
		local entry = {
			option = optionKey,
			action = ResolveAction(optionKey),
			onClick = function()
				model.overlay_open = false
				if dm then dm:__SetDirty("overlay_open") end
			end,
		}
		registry[id] = entry
		model.overlay_buttons[i] = {id = id, img = img or "", tooltip = ButtonTooltip(entry)}
	end
	return overlayImageMap
end

local function RegisterFixedButtons()
	local fixed = {
		{img = 'LuaUI/images/map/metalmap.png', action = 'showeco'},
		{img = 'LuaUI/images/drawingcursors/eraser.png', option = 'clearmapmarks'},
		{img = 'LuaUI/images/Crystal_Clear_action_flag.png', option = 'lastmsgpos'},
		{img = 'LuaUI/images/commands/Bold/retreat.png', action = 'sethaven', command = CMD_RETREAT_ZONE},
		{img = 'LuaUI/images/commands/Bold/ferry.png', action = 'setferry', command = CMD_SET_FERRY},
	}
	for i = 1, #fixed do
		local f = fixed[i]
		local id = 'fixed_' .. i
		local entry = {
			action = f.action or (f.option and ResolveAction(f.option)) or nil,
			command = f.command,
			option = f.option,
		}
		registry[id] = entry
		model.buttons[i] = {id = id, img = f.img, tooltip = ButtonTooltip(entry)}
	end
end

local overlayImageMap = {}

function options.background_opacity.OnChange(self)
	model.bg = string.format("rgba(255, 255, 255, %i)", math.floor(self.value * 255))
	if dm then dm:__SetDirty("bg") end
end

function widget:Update()
	local newDrawMode = Spring.GetMapDrawMode()
	if dm and newDrawMode ~= widget._lastDrawMode then
		widget._lastDrawMode = newDrawMode
		dm.overlay_img = overlayImageMap[newDrawMode] or ""
	end
end

local GlobalCommandBar = {}

function GlobalCommandBar.AddCommand(imageFile, tooltip, onClick)
	dynCount = dynCount + 1
	local id = 'dyn_' .. dynCount
	registry[id] = {onClick = onClick}
	model.buttons[#model.buttons + 1] = {id = id, img = imageFile or "", tooltip = tooltip or ""}
	SyncButtons()
	return model.buttons[#model.buttons]
end

function widget:Initialize()
	if not RmlUi then
		widgetHandler:RemoveWidget(self)
		return
	end
	WG.GlobalCommandBar = GlobalCommandBar
	rmlContext = RmlUi.GetContext("shared")

	overlayImageMap = RegisterOverlayButtons()
	RegisterFixedButtons()

	model.bg = string.format("rgba(255, 255, 255, %i)", math.floor(options.background_opacity.value * 255))
	if dm then dm:__SetDirty("bg") end

	local teamcolorOption = WG.GetWidgetOption("Local Team Colors", "Settings/Interface/Team Colors", "colorSetting")
	if teamcolorOption and teamcolorOption.items then
		model.has_teamcolor = true
		if dm then dm:__SetDirty("has_teamcolor") end
		model.teamcolor_items = teamcolorOption.items
		if dm then dm:__SetDirty("teamcolor_items") end
	end

	dm = rmlContext:OpenDataModel(MODEL_NAME, model)
	if not dm then
		Spring.Log(widget:GetInfo().name, LOG.ERROR, "failed to open data model")
		widgetHandler:RemoveWidget(self)
		return
	end
	document = rmlContext:LoadDocument("LuaUI/Widgets/rmlui/global_commands.rml", widget)
	if not document then
		Spring.Log(widget:GetInfo().name, LOG.ERROR, "failed to load document")
		widgetHandler:RemoveWidget(self)
		return
	end
	if options.hide.value then
		document:Hide()
	else
		document:Show()
	end
	widget._lastDrawMode = Spring.GetMapDrawMode()
	dm.overlay_img = overlayImageMap[widget._lastDrawMode] or ""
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
