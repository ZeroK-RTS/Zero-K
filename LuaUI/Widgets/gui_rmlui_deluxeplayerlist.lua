--------------------------------------------------------------------------------
-- RmlUi Deluxe Player List
--
-- RmlUi port of Chili Deluxe Player List (gui_chili_deluxeplayerlist.lua).
-- Simplified: one row per player with team color, status, ping, cpu, income.
-- Deferred: tooltips, clan/country/rank columns, win counters, share buttons.
--------------------------------------------------------------------------------

function widget:GetInfo()
	return {
		name      = "RmlUi Deluxe Player List",
		desc      = "RmlUi port of Chili Deluxe Player List",
		author    = "CarRepairer, KingRaptor, CrazyEddie",
		date      = "2012, 2026",
		license   = "GNU GPL, v2 or later",
		layer     = 50,
		enabled   = false,
	}
end

local MODEL_NAME = "zk_deluxe_playerlist"
local DOC_PATH = "LuaUI/Widgets/rmlui/deluxeplayerlist.rml"

local UPDATE_PERIOD = 1

local rmlContext, document, dm
local lastUpdate = 0

local model = {
	entries = {},
}

local function Rgba(c)
	return string.format("rgba(%d, %d, %d, %d)",
		math.floor((c[1] or 1) * 255 + 0.5),
		math.floor((c[2] or 1) * 255 + 0.5),
		math.floor((c[3] or 1) * 255 + 0.5),
		math.floor((c[4] or 1) * 255 + 0.5))
end

local function BuildEntry(playerID)
	local name, active, spectator, teamID, allyTeamID, pingTime, cpuUsage = Spring.GetPlayerInfo(playerID, false)
	if not name then
		return nil
	end

	local teamcolor = { Spring.GetTeamColor(teamID or 0) }
	local status = ''
	if not active then
		status = '?'
	elseif spectator then
		status = 'spec'
	end

	return {
		name = name,
		status = status,
		teamcolor = Rgba(teamcolor),
		ping = math.floor((pingTime or 0) * 1000),
		cpu = math.floor((cpuUsage or 0) * 100),
	}
end

local function RebuildEntries()
	if not dm then
		return
	end
	local playerList = Spring.GetPlayerList() or {}
	local entries = {}
	for i = 1, #playerList do
		local entry = BuildEntry(playerList[i])
		if entry then
			entries[#entries + 1] = entry
		end
	end
	model.entries = entries
	dm:__SetDirty("entries")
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
	dm = rmlContext:OpenDataModel(MODEL_NAME, model)
	if not dm then
		widgetHandler:RemoveWidget(self)
		return
	end
	document = rmlContext:LoadDocument(DOC_PATH, self)
	if not document then
		rmlContext:RemoveDataModel(MODEL_NAME)
		dm = nil
		return
	end
	document:Show()
	RebuildEntries()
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

function widget:Update(dt)
	lastUpdate = lastUpdate + dt
	if lastUpdate < UPDATE_PERIOD then
		return
	end
	lastUpdate = 0
	RebuildEntries()
end
