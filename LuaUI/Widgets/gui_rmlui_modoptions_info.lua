--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function widget:GetInfo()
  return {
    name      = "RmlUi Custom Modoptions Info",
    desc      = "Display list of customized modoptions if available (RmlUi port of Chili Custom Modoptions Info)",
    author    = "xponen",
    date      = "15 March 2014",
    license   = "GNU GPL, v2 or later",
    layer     = 1,
    enabled   = false
  }
end
--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local options = VFS.Include("ModOptions.lua")

local displayExceptions = {
	mutespec = true,
	mutelobby = true,
	minspeed = true,
	maxspeed = true,
}

local forceHideModoptions = {
	hidemodoptionswindow = true
}

local MODEL_NAME = "zk_modoptions_info"

local rmlContext, document, dm

local model = {
	options = {},
	notes = "",
	has_notes = false,
	close_main = function()
		if document then
			document:Hide()
		end
	end,
	close_notes = function()
		if document then
			document:Hide()
		end
	end,
}

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function widget:Initialize()
	-- ZK Mission Editor mission
	if VFS.FileExists("mission.lua") then
		widgetHandler:RemoveWidget()
		return
	end

	-- Chobby campaign mission
	if Spring.GetModOptions().singleplayercampaignbattleid then
		widgetHandler:RemoveWidget()
		return
	end

	if Spring.GetGameFrame() > 1800 then
		widgetHandler:RemoveWidget() --auto-close in case user do /luaui reload
		return
	end

	local displayWindow = false
	local forceHideWindow = false

	local optionsNotes = false
	local customizedModOptions = {}
	for i = 1, #options do
		local optType = options[i].type
		if optType == 'bool' or optType == 'number' or optType == 'string' or optType == 'list' then
			local keyName = options[i].key
			local defValue = options[i].def
			local value = Spring.GetModOptions()[keyName]
			if keyName == "option_notes" then
				optionsNotes = value
			end
			if optType == 'bool' then
				defValue = (defValue and 1) or 0
				value = tonumber(value) or defValue
			elseif optType == 'number' then
				value = tonumber(value) or defValue
			elseif optType == 'string' or optType == 'list' then
				defValue = defValue or ''
				value = value or defValue
			end
			if value and value ~= defValue then
				if not displayExceptions[keyName] then
					displayWindow = true
				end
				if forceHideModoptions[keyName] then
					forceHideWindow = true
				end
				customizedModOptions[#customizedModOptions + 1] = {
					name = options[i].name,
					value = "value: " .. tostring(value),
					desc = options[i].desc or "",
				}
			end
		end
	end

	local autoHandicapValue = Spring.GetGameRulesParam("econ_mult_auto_value")
	if autoHandicapValue then
		customizedModOptions[#customizedModOptions + 1] = {
			name = "Handicap Value: " .. math.round(autoHandicapValue * 100) .. "%",
			value = "value: " .. math.round(autoHandicapValue, 3),
			desc = "The income multipler for the lower rated player.",
		}
	end

	if forceHideWindow or (not displayWindow) then
		widgetHandler:RemoveWidget()
		return
	end

	model.options = customizedModOptions
	if dm then dm:__SetDirty("options") end
	if optionsNotes then
		model.notes = optionsNotes:gsub("\\n", "\n")
		if dm then dm:__SetDirty("notes") end
		model.has_notes = true
		if dm then dm:__SetDirty("has_notes") end
	end

	if not RmlUi then
		widgetHandler:RemoveWidget(self)
		return
	end
	rmlContext = RmlUi.GetContext("shared")
	dm = rmlContext:OpenDataModel(MODEL_NAME, model)
	if not dm then
		Spring.Log(widget:GetInfo().name, LOG.ERROR, "failed to open data model")
		widgetHandler:RemoveWidget(self)
		return
	end
	document = rmlContext:LoadDocument("LuaUI/Widgets/rmlui/modoptions_info.rml", widget)
	if not document then
		Spring.Log(widget:GetInfo().name, LOG.ERROR, "failed to load document")
		widgetHandler:RemoveWidget(self)
		return
	end
	document:Show()
end

function widget:GameStart()
	if document then
		document:Close()
		document = nil
	end
	if rmlContext and dm then
		rmlContext:RemoveDataModel(MODEL_NAME)
		dm = nil
	end
	widgetHandler:RemoveWidget()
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
