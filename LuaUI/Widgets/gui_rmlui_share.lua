--------------------------------------------------------------------------------
-- RmlUi Share (share/commshare panel)
--
-- RmlUi port of Chili Share (gui_chili_share.lua). Simplified: per-player
-- eco rows (metal/energy income + storage) with quick share buttons.
-- Deferred: squad management, kick/report moderation, clan merging.
--------------------------------------------------------------------------------

function widget:GetInfo()
	return {
		name      = "RmlUi Share",
		desc      = "RmlUi port of Chili Share (share panel with quick-share buttons)",
		author    = "Shaman, DeinFreund",
		date      = "2016, 2026",
		license   = "PD",
		layer     = 2000,
		enabled   = false,
	}
end

options_path = 'Settings/HUD Panels/Share Menu'
options = {
	shareAmount = {
		name = 'Amount per click',
		type = 'number',
		value = 100, min = 10, max = 1000, step = 10,
	},
}

local MODEL_NAME = "zk_rmlui_share"
local DOC_PATH = "LuaUI/Widgets/rmlui/share.rml"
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
	local mCurr, mStor = Spring.GetTeamResources(teamID or 0, "metal")
	local eCurr, eStor = Spring.GetTeamResources(teamID or 0, "energy")
	return {
		name = name,
		teamID = teamID,
		mCurr = math.floor(mCurr or 0),
		mStor = math.floor(mStor or 0),
		eCurr = math.floor(eCurr or 0),
		eStor = math.floor(eStor or 0),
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
			entry.index = #entries + 1
			entries[#entries + 1] = entry
		end
	end
	model.entries = entries
	dm:__SetDirty("entries")
end

function model.shareMetal(ev, idx)
	local entry = model.entries[idx]
	if entry and entry.teamID and Spring.ShareResources then
		Spring.ShareResources(entry.teamID, "metal", options.shareAmount.value)
	end
end

function model.shareEnergy(ev, idx)
	local entry = model.entries[idx]
	if entry and entry.teamID and Spring.ShareResources then
		Spring.ShareResources(entry.teamID, "energy", options.shareAmount.value)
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
	lastUpdate = (lastUpdate or 0) + dt
	if lastUpdate < UPDATE_PERIOD then
		return
	end
	lastUpdate = 0
	RebuildEntries()
end
