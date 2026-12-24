function widget:GetInfo() return {
	name      = "RmlUi RoI Tracker",
	desc      = "Shows ally RoI (RmlUi port of RoI Tracker)",
	author    = "Anarchid",
	date      = "Dec 2012",
	license   = "GPL",
	layer     = -10,
	enabled   = false,
} end

local spectating = Spring.GetSpectatingState()
local allied_teams

local is_RoI = (Spring.GetModOptions().overdrivesharingscheme ~= "0")

local MODEL_NAME = "zk_roi_tracker"

local rmlContext, document, dm

local model = {
	rows = {},
}

function widget:Initialize()
	if not is_RoI then
		Spring.Echo ("RoI Counter: No need to track capital under Communism, comrade!")
		widgetHandler:RemoveWidget()
		return
	end

	if spectating then
		allied_teams = Spring.GetTeamList()
		allied_teams[#allied_teams] = nil -- Gaia
		local allyTeamIDs = {}
		for i = 1, #allied_teams do
			allyTeamIDs[allied_teams[i]] = select(6, Spring.GetTeamInfo(allied_teams[i]))
		end
		local function SortFunc(a, b)
			return allyTeamIDs[a] < allyTeamIDs[b]
		end
		table.sort(allied_teams, SortFunc)
	else
		allied_teams = Spring.GetTeamList (Spring.GetMyAllyTeamID())
		for i = 1, #allied_teams do -- put self first on the list
			if (allied_teams[i] == Spring.GetMyTeamID()) then
				allied_teams[i] = allied_teams[1]
				allied_teams[1] = Spring.GetMyTeamID()
				break
			end
		end
	end

	if ((#allied_teams < 2) or ((#allied_teams == 2) and spectating)) then
		Spring.Echo ('RoI Counter: Silly duelizt, RoI is for team games!')
		widgetHandler:RemoveWidget()
		return
	end

	for i = 1, #allied_teams do
		local tID = allied_teams[i]
		local r, g, b = Spring.GetTeamColor(tID)
		local name = Spring.GetPlayerInfo (select (2, Spring.GetTeamInfo(tID, false)), false) or "Unknown"
		model.rows[i] = {
			name = name,
			color = string.format("rgba(%i, %i, %i, 255)", math.floor(r*255), math.floor(g*255), math.floor(b*255)),
			roi = "0 m",
			base = "0 m",
			base_income = "+0.0 m",
			od_income = "+0.0 m",
		}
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
	document = rmlContext:LoadDocument("LuaUI/Widgets/rmlui/roi_tracker.rml", widget)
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

local timer = 0
function widget:Update(s)
	timer = timer + s
	if timer > 0.5 then
		timer = 0
		if not dm then
			return
		end
		local rows = dm:__GetTable().rows
		for i = 1, #allied_teams do
			rows[i].roi = string.format("%d m", Spring.GetTeamRulesParam(allied_teams[i], "OD_RoI_metalDue") or 0)
			rows[i].base = string.format("%d m", Spring.GetTeamRulesParam(allied_teams[i], "OD_base_metalDue") or 0)
			rows[i].base_income = string.format("+%.1f m", Spring.GetTeamRulesParam(allied_teams[i], "OD_metalBase") or 0)
			rows[i].od_income = string.format("+%.1f m", Spring.GetTeamRulesParam(allied_teams[i], "OD_metalOverdrive") or 0)
		end
		dm:__SetDirty("rows")
	end
end
