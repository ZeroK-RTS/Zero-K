--------------------------------------------------------------------------------
-- RmlUi Cheat Sheet
--
-- RmlUi port of Chili Cheat Sheet (gui_chili_cheats.lua): cheat toggles,
-- god mode, no-cost, global LOS and a unit spawner.
--------------------------------------------------------------------------------

local MODEL_NAME = "zk_cheats"
local DOC_PATH = "LuaUI/Widgets/rmlui/cheats.rml"
local dm

local rmlContext, document

local model
model = {
	visible = false,
	cheat_checked = false,
	godmode_checked = false,
	nocost_checked = false,
	globallos_checked = false,
	allowfps_checked = false,
	count = 1,
	unit = nil,
	team = 0,
	toggle_cheat = function() widget:SetCheat(not model.cheat_checked) end,
	toggle_godmode = function() widget:SetGodmode(not model.godmode_checked) end,
	toggle_nocost = function() widget:SetNocost(not model.nocost_checked) end,
	toggle_globallos = function() widget:SetGloballos(not model.globallos_checked) end,
	toggle_allowfps = function() widget:SetAllowFps(not model.allowfps_checked) end,
}

local function SayAsHost(text)
	if Spring.GetModOptions().cheatcommandprefix then
		Spring.SendCommands(Spring.GetModOptions().cheatcommandprefix .. text)
	else
		Spring.SendCommands(text)
	end
end

local function SyncFromEngine()
	model.cheat_checked = Spring.IsCheatingEnabled() and true or false
	if dm then dm:__SetDirty("cheat_checked") end
	model.godmode_checked = Spring.IsGodModeEnabled() and true or false
	if dm then dm:__SetDirty("godmode_checked") end
end

function widget:GetInfo()
	return {
		name = "RmlUi Cheat Sheet",
		desc = "Handy hax menu (RmlUi port)",
		author = "GoogleFrog, Sprung",
		date = "2017-10-10",
		license = "GNU GPL, v2 or later",
		layer = 0,
		handler = true,
		enabled = false,
	}
end

function widget:Initialize()
	if not RmlUi then
		widgetHandler:RemoveWidget(self)
		return
	end
	rmlContext = RmlUi.GetContext("shared")
	dm = rmlContext:OpenDataModel(MODEL_NAME, model)
	if not dm then
		widgetHandler:RemoveWidget(self)
		return
	end
	document = rmlContext:LoadDocument(DOC_PATH, self)
	if not document then
		widgetHandler:RemoveWidget(self)
		return
	end
	document:Show()
	SyncFromEngine()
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

function widget:ToggleWindow()
	model.visible = not model.visible
	if dm then dm:__SetDirty("visible") end
	if document then
		if model.visible then
			document:Show()
		else
			document:Hide()
		end
	end
end

function widget:SetCheat(checked)
	model.cheat_checked = checked and true or false
	if dm then dm:__SetDirty("cheat_checked") end
	SayAsHost("cheat " .. (checked and 1 or 0))
end

function widget:SetGodmode(checked)
	model.godmode_checked = checked and true or false
	if dm then dm:__SetDirty("godmode_checked") end
	SayAsHost("godmode " .. (checked and 3 or 0))
end

function widget:SetNocost(checked)
	model.nocost_checked = checked and true or false
	if dm then dm:__SetDirty("nocost_checked") end
	SayAsHost("nocost " .. (checked and 1 or 0))
	Spring.SendCommands("luarules nocost " .. (checked and 1 or 0))
end

function widget:SetGloballos(checked)
	model.globallos_checked = checked and true or false
	if dm then dm:__SetDirty("globallos_checked") end
	SayAsHost("globallos " .. Spring.GetLocalAllyTeamID())
end

function widget:SetAllowFps(checked)
	model.allowfps_checked = checked and true or false
	if dm then dm:__SetDirty("allowfps_checked") end
	Spring.SendCommands("luarules allowfps " .. (checked and 1 or 0))
end

function widget:PickUnit(unitName)
	model.unit = unitName
	if dm then dm:__SetDirty("unit") end
end

function widget:SetCount(count)
	model.count = count
	if dm then dm:__SetDirty("count") end
end

function widget:Spawn()
	if not model.unit then
		return
	end
	Spring.SendCommands("give " .. model.count .. " " .. model.unit .. " " .. model.team)
end

function widget:AddConsoleLine(msg)
	if msg == "Cheating is enabled!" then
		model.cheat_checked = true
		if dm then dm:__SetDirty("cheat_checked") end
	elseif msg == "Cheating is disabled!" then
		model.cheat_checked = false
		if dm then dm:__SetDirty("cheat_checked") end
	elseif msg == "God-Mode is enabled!" then
		model.godmode_checked = true
		if dm then dm:__SetDirty("godmode_checked") end
	elseif msg == "God-Mode is disabled!" then
		model.godmode_checked = false
		if dm then dm:__SetDirty("godmode_checked") end
	elseif msg == "First person view enabled, select a unit and press Alt+P." then
		model.allowfps_checked = true
		if dm then dm:__SetDirty("allowfps_checked") end
	elseif msg == "First person view disabled." then
		model.allowfps_checked = false
		if dm then dm:__SetDirty("allowfps_checked") end
	elseif msg == "Everything-for-free (no resource costs for building) is enabled!" then
		model.nocost_checked = true
		if dm then dm:__SetDirty("nocost_checked") end
	elseif msg == "Everything-for-free (no resource costs for building) is disabled!" then
		model.nocost_checked = false
		if dm then dm:__SetDirty("nocost_checked") end
	end
end

function widget:CommandNotify(cmdID, cmdParams, cmdOptions)
	if cmdID ~= CMD_CHEAT_GIVE then
		return
	end
	if not model.unit then
		return true
	end
	Spring.SendCommands("give " .. model.count .. " " .. model.unit .. " " .. model.team)
	return true
end

function widget:GetConfigData()
	return {}
end

function widget:SetConfigData(data)
end
