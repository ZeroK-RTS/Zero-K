function widget:GetInfo()
	return {
		name    = "RmlUi Loading failure pop-up",
		desc    = "Lets the game fail gracefully instead of crashing (RmlUi port of Loading failure pop-up)",
		author  = "Sprung, Histidine",
		date    = "2023-08-10",
		license = "GNU GPL, v2 or later",
		layer   = math.huge, -- over any other elements
		enabled = false
	}
end

local rmlContext, document, dm

local MODEL_NAME = "zk_load_errors"

local model = {
	exit = function()
		if Spring.GetMenuName and Spring.GetMenuName() ~= "" then
			Spring.Reload("")
		else
			Spring.SendCommands("quitforce")
		end
	end,
}

function widget:Initialize()
	if not UnitDefNames.unitdefs_failed_to_load then
		widgetHandler:RemoveWidget()
		return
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
	document = rmlContext:LoadDocument("LuaUI/Widgets/rmlui/load_errors.rml", widget)
	if not document then
		Spring.Log(widget:GetInfo().name, LOG.ERROR, "failed to load document")
		widgetHandler:RemoveWidget(self)
		return
	end
	document:Show()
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
