--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function widget:GetInfo()
  return {
    name      = "RmlUi Inactivity Win",
    desc      = "GUI for winning the game through opponent inactivity. (RmlUi port of Chili Inactivity Win)",
    author    = "GoogleFrog",
    date      = "1 August 2015",
    license   = "GNU GPL, v2 or later",
    layer     = 0,
    enabled   = false
  }
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local rmlContext, document, dm

local windowVisible = false
local timeSinceLastUpdate = 0

local MODEL_NAME = "zk_inactivity_win"

local model = {
	win = function()
		Spring.SendCommands("luarules inactivitywin")
	end,
}

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local function GetDesiredWindowActivation()
	local allyTeamID = Spring.GetMyAllyTeamID()
	if not allyTeamID then
		return false
	end
	local inactivityWin = Spring.GetGameRulesParam("inactivity_win")
	if inactivityWin ~= allyTeamID then
		return false
	end

	local replay = Spring.IsReplay()
	if replay then
		return false
	end
	local specating = Spring.GetSpectatingState()
	if specating then
		return false
	end

	return true
end

function widget:Update(dt)
	timeSinceLastUpdate = timeSinceLastUpdate + dt
	if timeSinceLastUpdate < 0.2 then
		return
	end
	timeSinceLastUpdate = 0

	local desiredActive = GetDesiredWindowActivation()

	if desiredActive and Spring.IsGameOver() then
		desiredActive = false
	end

	if desiredActive ~= windowVisible then
		if desiredActive then
			windowVisible = true
			if document then
				document:Show()
			end
		else
			windowVisible = false
			if document then
				document:Hide()
			end
		end
	end
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function widget:Initialize()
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
	document = rmlContext:LoadDocument("LuaUI/Widgets/rmlui/inactivity_win.rml", widget)
	if not document then
		Spring.Log(widget:GetInfo().name, LOG.ERROR, "failed to load document")
		widgetHandler:RemoveWidget(self)
		return
	end
	document:Hide()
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
