--------------------------------------------------------------------------------
-- RmlUi Crude Player List
--
-- RmlUi port of Chili Crude Player List (gui_chili_crudeplayerlist.lua).
-- One row per team: ally-team number, name with status prefix, ping and CPU
-- indicator colors. Entries rebuild once per second from Spring state.
--------------------------------------------------------------------------------

local MODEL_NAME = "zk_crude_playerlist"
local DOC_PATH = "LuaUI/Widgets/rmlui/crudeplayerlist.rml"

local PING_TIMEOUT = 2 -- seconds
local UPDATE_PERIOD = 1

local PING_COLORS = {
	"rgb(0, 255, 0)",
	"rgb(180, 255, 0)",
	"rgb(255, 255, 0)",
	"rgb(255, 120, 0)",
	"rgb(255, 0, 0)",
}

local ALLY_COLOR = "rgb(0, 255, 255)"
local ENEMY_COLOR = "rgb(255, 0, 0)"

local function PingBucket(pingTime)
	if pingTime <= 0.2 then return 1 end
	if pingTime <= 0.4 then return 2 end
	if pingTime <= 0.8 then return 3 end
	if pingTime <= 1.5 then return 4 end
	return 5
end

local function CpuBucket(cpuUsage)
	return math.max(1, math.min(5, math.ceil(cpuUsage * 5)))
end

local function StatusPrefix(isDead, active, pingTime, isAfk)
	if isDead then
		return "<Dead> "
	elseif not active then
		return "<Waiting> "
	elseif pingTime and pingTime > PING_TIMEOUT then
		return "<Lagging> "
	elseif isAfk then
		return "<AFK> "
	end
	return ""
end

local function BuildEntry(teamID)
	local _, leaderID, isDead, isAiTeam, _, allyTeamID = Spring.GetTeamInfo(teamID, false)
	local name, active, spectator, _, _, pingTime, cpuUsage = Spring.GetPlayerInfo(leaderID)
	local isAfk = Spring.GetPlayerRulesParam(leaderID, "lagmonitor_lagging") and true or false
	local myAllyTeamID = Spring.GetMyAllyTeamID()
	local myTeamID = Spring.GetMyTeamID()
	local myPlayerID = Spring.GetMyPlayerID()
	local isDeadTeam = isDead or spectator or Spring.GetTeamRulesParam(teamID, "isDead") or false

	return {
		name = StatusPrefix(isDeadTeam, active, pingTime, isAfk) .. (name or "noname"),
		allyteam_num = allyTeamID + 1,
		is_me = leaderID == myPlayerID,
		teamID = teamID,
		is_ai = isAiTeam or false,
		color = (allyTeamID == myAllyTeamID) and ALLY_COLOR or ENEMY_COLOR,
		ping_color = PING_COLORS[(active and PingBucket(pingTime or 0)) or 5],
		cpu_color = PING_COLORS[CpuBucket(cpuUsage or 0)],
		share_visible = (myAllyTeamID == allyTeamID) and not isDeadTeam and (teamID ~= myTeamID),
	}
end

local model = { entries = {} }

model.rebuild = function()
	local entries = {}
	local teamList = Spring.GetTeamList()
	for i = 1, #teamList do
		local teamID = teamList[i]
		if teamID ~= Spring.GetGaiaTeamID() then
			entries[#entries + 1] = BuildEntry(teamID)
		end
	end
	table.sort(entries, function(a, b)
		if a.is_me ~= b.is_me then return a.is_me end
		if a.allyteam_num ~= b.allyteam_num then return a.allyteam_num < b.allyteam_num end
		return a.teamID < b.teamID
	end)
	model.entries = entries
end

model.share = function(teamID)
	if not teamID then
		Spring.Echo("Player List: Invalid team to share.")
		return
	end
	local selcnt = Spring.GetSelectedUnitsCount()
	if selcnt > 0 then
		Spring.SendCommands("say a: I gave " .. selcnt .. " units to team " .. teamID .. ".")
		Spring.ShareResources(teamID, "units")
	else
		Spring.Echo("Player List: No units selected to share.")
	end
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function widget:GetInfo()
	return {
		name = "RmlUi Crude Player List",
		desc = "RmlUi port of Chili Crude Player List",
		author = "GoogleFrog",
		date = "8 November 2019",
		license = "GNU GPL, v2 or later",
		layer = 50,
		enabled = false,
	}
end

local rmlContext, document, dm
local lastUpdate = 0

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
		widgetHandler:RemoveWidget(self)
		return
	end
	document:Show()

	Spring.SendCommands("info 0")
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
	if not dm then
		return
	end
	lastUpdate = lastUpdate + dt
	if lastUpdate < UPDATE_PERIOD then
		return
	end
	lastUpdate = 0

	model.rebuild()
	dm:__SetDirty("entries")
end
