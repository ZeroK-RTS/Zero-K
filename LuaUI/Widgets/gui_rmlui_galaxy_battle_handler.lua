--------------------------------------------------------------------------------
-- RmlUi Galaxy Battle Handler
--
-- RmlUi port of mission_galaxy_battle_handler.lua (campaign-only).
-- Simplified: outcome detection + victory/defeat window. Deferred: bonus
-- objective toggles, briefing window, GL objective markers.
--------------------------------------------------------------------------------

function widget:GetInfo()
	return {
		name      = "RmlUi Galaxy Battle Handler",
		desc      = "RmlUi port of mission_galaxy_battle_handler",
		author    = "GoogleFrog",
		date      = "2016, 2026",
		license   = "GNU GPL, v2 or later",
		layer     = 1500,
		enabled   = false,
	}
end

local MODEL_NAME = "zk_galaxy_battle"
local DOC_PATH = "LuaUI/Widgets/rmlui/galaxy_battle.rml"

local campaignBattleID = Spring.GetModOptions().singleplayercampaignbattleid

local missionWon = nil
local missionEndFrame = nil
local missionResultSent = false

local rmlContext, document, dm

local model = {
	visible = false,
	won = false,
}

local function SendMissionResult(shutdown)
	if missionResultSent or not campaignBattleID then
		return
	end
	missionResultSent = true
	if missionWon then
		Spring.SendLuaMenuMsg("Campaign_PlanetBattleWon " .. campaignBattleID)
	else
		Spring.SendLuaMenuMsg("Campaign_PlanetBattleLost " .. campaignBattleID)
	end
end

function widget:GameFrame(frame)
	if missionEndFrame and not missionResultSent and frame >= missionEndFrame then
		SendMissionResult()
	end
end

function widget:MissionGameOver(won)
	if missionEndFrame and (won == missionWon) then
		return
	end
	missionWon = won
	missionEndFrame = Spring.GetGameFrame() + VICTORY_SUSTAIN_FRAMES
	model.won = won
	model.visible = true
	if dm then
		dm:__SetDirty("won")
		dm:__SetDirty("visible")
	end
end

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
	dm = rmlContext:OpenDataModel("zk_galaxy_battle", model)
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
