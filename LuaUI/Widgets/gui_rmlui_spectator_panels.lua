--------------------------------------------------------------------------------
-- RmlUi Spectator Panels
--
-- RmlUi port of Chili Spectator Panels (gui_chili_spectator_panels.lua).
-- Shows, while spectating: game time, both team names, and per-allyteam
-- metal/energy income summaries.
--------------------------------------------------------------------------------

local MODEL_NAME = "zk_spec_panels"
local DOC_PATH = "LuaUI/Widgets/rmlui/spectator_panels.rml"

local GetLeftRightAllyTeamIDs = VFS.Include("LuaUI/Headers/allyteam_selection_utilities.lua")
local spGetTeamResources = Spring.GetTeamResources
local rmlContext, document, dm

local model = {
	visible = false,
	time_text = "00:00",
	left_name = "",
	right_name = "",
	left_income = "0",
	right_income = "0",
	left_bar = "0%",
	right_bar = "0%",
}

local SIDES = {"left", "right"}

local function Format(input, override)
	local leadingString = ""
	if input < 0 then
		leadingString = "-"
	end
	input = math.abs(input)

	if input < 0.05 then
		return (override or leadingString) .. "0"
	elseif input < 10 - 0.05 then
		return (override or leadingString) .. ("%.1f"):format(input)
	elseif input < 10^3 - 0.5 then
		return (override or leadingString) .. ("%.0f"):format(input)
	else
		return (override or leadingString) .. ("%.0f"):format(input / 1000) .. "k"
	end
end

local function GetTimeString()
	local secs = math.floor(Spring.GetGameSeconds())
	local h = math.floor(secs / 3600)
	local m = math.floor((secs % 3600) / 60)
	local s = math.floor(secs % 60)
	if h > 0 then
		return string.format('%02d:%02d:%02d', h, m, s)
	end
	return string.format('%02d:%02d', m, s)
end

local function GetOpposingAllyTeams()
	local gaiaAllyTeamID = select(6, Spring.GetTeamInfo(Spring.GetGaiaTeamID(), false))
	local allyTeamList = GetLeftRightAllyTeamIDs()
	if not allyTeamList or #allyTeamList ~= 2 then
		return false
	end

	local returnData = {}
	for i = 1, #allyTeamList do
		local allyTeamID = allyTeamList[i]
		local teamList = Spring.GetTeamList(allyTeamID)
		if teamList and #teamList > 0 and allyTeamID ~= gaiaAllyTeamID then
			returnData[#returnData + 1] = {
				allyTeamID = allyTeamID,
				name = Spring.GetGameRulesParam("allyteam_long_name_" .. allyTeamID) or "Unknown",
			}
		end
	end

	if #returnData ~= 2 then
		return false
	end
	return returnData
end

local allyTeamData = nil

function widget:GetInfo()
	return {
		name = "RmlUi Spectator Panels",
		desc = "RmlUi port of Chili Spectator Panels",
		author = "GoogleFrog",
		date = "5 August 2015",
		license = "GNU GPL, v2 or later",
		layer = 0,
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
	if document then
		document:Show()
	end
end

function widget:GameFrame(n)
	if not allyTeamData then
		allyTeamData = GetOpposingAllyTeams()
	end
	if not allyTeamData then
		return
	end

	model.visible = true
	if dm then dm:__SetDirty("visible") end
	model.time_text = GetTimeString()
	if dm then dm:__SetDirty("time_text") end
	model.left_name = allyTeamData[1].name
	if dm then dm:__SetDirty("left_name") end
	model.right_name = allyTeamData[2].name
	if dm then dm:__SetDirty("right_name") end

	for sideID = 1, 2 do
		local side = SIDES[sideID]
		local teams = Spring.GetTeamList(allyTeamData[sideID].allyTeamID)
		if teams and teams[1] then
			local mCurr, mStor, _, mInco = spGetTeamResources(teams[1], "metal")
			local fill = mCurr and mStor and mStor > 0 and math.min(100, 100 * mCurr / mStor) or 0
			dm[side .. "_income"] = Format(mInco or 0)
			dm[side .. "_bar"] = math.floor(fill) .. "%"
		end
	end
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
