--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function widget:GetInfo()
	return {
		name      = "RmlUi Space Waster",
		desc      = "Wastes space to make the UI look 'better'. (RmlUi port of Chili Space Waster)",
		author    = "GoogleFrog",
		date      = "19 November 2016",
		license   = "GNU GPL, v2 or later",
		layer     = 0,
		enabled   = false,
	}
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local rmlContext, document

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function widget:Shutdown()
	if document then
		document:Close()
		document = nil
	end
end

function widget:Initialize()
	if not RmlUi then
		widgetHandler:RemoveWidget(self)
		return
	end
	rmlContext = RmlUi.GetContext("shared")
	document = rmlContext:LoadDocument("LuaUI/Widgets/rmlui/space_waster.rml", widget)
	if not document then
		Spring.Log(widget:GetInfo().name, LOG.ERROR, "failed to load document")
		widgetHandler:RemoveWidget(self)
		return
	end
	document:Show()
end
