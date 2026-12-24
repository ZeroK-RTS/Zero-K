function widget:GetInfo()
	return {
		name      = "RmlUi Crude Player List",
		desc      = "An inexpensive playerlist (RmlUi version of Chili Crude Player List).",
		author    = "GoogleFrog, Sparkezel",
		date      = "8 November 2019",
		license   = "GNU GPL, v2 or later",
		layer     = 50,
		enabled   = false,
		replaces  = "Chili Crude Player List",
	}
end

if Spring.GetModOptions().singleplayercampaignbattleid then
	function widget:Initialize()
		Spring.SendCommands("info 0")
	end

	return
end

-- A test game: http://zero-k.info/Battles/Detail/797379
--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local RmlWindow = VFS.Include("LuaUI/Headers/rmlui/window.lua")

local myAllyTeamID          = Spring.GetMyAllyTeamID()
local myTeamID              = Spring.GetMyTeamID()
local myPlayerID            = Spring.GetMyPlayerID()
local spGetPlayerRulesParam = Spring.GetPlayerRulesParam

if Spring.GetSpectatingState() then
	myTeamID = false
	myAllyTeamID = false
end
local fallbackAllyTeamID    = Spring.GetMyAllyTeamID()

local window

local function GetAIName(teamID)
	local _, name = Spring.GetAIInfo(teamID)
	local fallbackName = Spring.GetTeamRulesParam(teamID, "initAIName") or "Unknown AI"
	return name or "<Broken> " .. fallbackName
end

local function IsTeamAI(teamID) -- Creates a fallback. Probably should be a Utility function
	local _, _, _, isAiTeam = Spring.GetTeamInfo(teamID, false)
	return isAiTeam or Spring.GetTeamRulesParam(teamID, "initAI")
end

local pingCpuColors = {
	{0, 1, 0, 1},
	{0.7, 1, 0, 1},
	{1, 1, 0, 1},
	{1, 0.6, 0, 1},
	{1, 0, 0, 1},
	{1, 1, 1, 1},
}

local ALLY_COLOR  = {0, 1, 1, 1}
local ENEMY_COLOR = {1, 0, 0, 1}

local PING_TIMEOUT = 2 -- seconds

local DOUBLE_CLICK_TIME = 0.45

local MAX_NAME_LENGTH = 150

local UPDATE_PERIOD = 1

local IMAGE_SHARE  = LUAUI_DIRNAME .. "Images/playerlist/share.png"
local IMAGE_CPU    = LUAUI_DIRNAME .. "Images/playerlist/cpu.png"
local IMAGE_PING   = LUAUI_DIRNAME .. "Images/playerlist/ping.png"

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local function PingTimeOut(pingTime)
	if pingTime < 1 then
		return "Ping " .. (math.floor(pingTime*1000) ..'ms')
	elseif pingTime > 999 then
		return "Ping " .. ('' .. (math.floor(pingTime*100/60)/100)):sub(1,4) .. 'min'
	end
	--return (math.floor(pingTime*100))/100
	return "Ping " .. ('' .. (math.floor(pingTime*100)/100)):sub(1,4) .. 's' --needed due to rounding errors.
end

local function CpuUsageOut(cpuUsage)
	return "CPU usage " .. math.ceil(cpuUsage*100) .. "%"
end

local function ToGrey(v)
	if v < 0.6 then
		return 0.6 - 0.1*(0.6 - v)
	end
	return 0.6 + 0.1*(v - 0.6)
end

local function GetName(entryData)
	if entryData.isDead then
		return "<Dead> " .. entryData.name
	elseif entryData.isLagging then
		return "<Lagging> " .. entryData.name
	elseif entryData.isWaiting then
		return "<Waiting> " .. entryData.name
	elseif entryData.isAfk then
		return "<AFK> " .. entryData.name
	end
	return entryData.name
end

local function GetPlayerTeamColor(teamID, isDead)
	local r, g, b, a = Spring.GetTeamColor(teamID)
	if isDead then
		r, g, b = ToGrey(r), ToGrey(g), ToGrey(b)
	end
	return {r, g, b, a}
end

local function ShareUnits(playername, teamID)
	if not teamID then
		Spring.Echo('Player List: Invalid team to share.')
		return
	end
	local selcnt = Spring.GetSelectedUnitsCount()
	if selcnt > 0 then
		Spring.SendCommands("say a: I gave "..selcnt.." units to "..playername..".")
		Spring.ShareResources(teamID, "units")
	else
		Spring.Echo('Player List: No units selected to share.')
	end
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

-- Returns whether the entries have to be sorted again.
local function UpdateEntryData(entryData, pingCpuOnly)
	local newTeamID, newAllyTeamID = entryData.teamID, entryData.allyTeamID
	local isSpectator = false
	
	if entryData.playerID then
		local _, active, spectator, teamID, allyTeamID, pingTime, cpuUsage = Spring.GetPlayerInfo(entryData.playerID, false)
		newTeamID, newAllyTeamID = teamID, allyTeamID
		
		if spectator then
			isSpectator = true
			newTeamID, newAllyTeamID = entryData.initTeamID, entryData.initAllyTeamID
		end
		
		entryData.pingBucket = (active and math.max(1, math.min(5, math.ceil(math.min(pingTime, 1) * 5)))) or 6
		entryData.cpuBucket = (active and math.max(1, math.min(5, math.ceil(cpuUsage * 5)))) or 6
		entryData.pingTooltip = PingTimeOut(pingTime)
		entryData.cpuTooltip = CpuUsageOut(cpuUsage)
		
		entryData.isLagging = (pingTime > PING_TIMEOUT)
		entryData.isWaiting = (not active)
		entryData.isAfk = (spGetPlayerRulesParam(entryData.playerID, "lagmonitor_lagging") and true) or false
	end
	
	-- Ping and CPU cannot resort
	if pingCpuOnly then
		return false
	end
	
	local isMyTeam = (newTeamID == myTeamID)
	local isMyAlly = (newAllyTeamID == (myAllyTeamID or fallbackAllyTeamID))
	local resortRequired = newTeamID ~= entryData.teamID or newAllyTeamID ~= entryData.allyTeamID
		or isMyTeam ~= entryData.isMyTeam or isMyAlly ~= entryData.isMyAlly
	
	entryData.teamID = newTeamID
	entryData.allyTeamID = newAllyTeamID
	entryData.isMyTeam = isMyTeam
	entryData.isMyAlly = isMyAlly
	entryData.isDead = ((isSpectator or Spring.GetTeamRulesParam(newTeamID, "isDead")) and true) or false
	
	return resortRequired
end

local function GetEntryData(playerID, teamID, allyTeamID, isAiTeam)
	local entryData = {
		id = "team" .. teamID,
		playerID = playerID,
		teamID = teamID,
		allyTeamID = allyTeamID,
		initTeamID = teamID,
		initAllyTeamID = allyTeamID,
		isAiTeam = isAiTeam,
	}
	
	if playerID then
		local playerName, _, _, _, _, _, _, country, _, customKeys = Spring.GetPlayerInfo(playerID, true)
		customKeys = customKeys or {}
		
		entryData.isMe = (entryData.playerID == myPlayerID)
		entryData.name = playerName
		entryData.country = Spring.Utilities.GetCountryFlagPath(country)
		entryData.rank = ("LuaUI/Images/LobbyRanks/" .. (customKeys.icon or "0_0") .. ".png")
		
		if customKeys.clan and customKeys.clan ~= "" then
			entryData.clan = "LuaUI/Configs/Clans/" .. customKeys.clan ..".png"
		elseif customKeys.faction and customKeys.faction ~= "" then
			entryData.clan = "LuaUI/Configs/Factions/" .. customKeys.faction .. ".png"
		end
	end
	
	if isAiTeam then
		entryData.name = GetAIName(teamID)
	end
	
	if not entryData.name then
		entryData.name = "noname"
	end
	
	UpdateEntryData(entryData)
	
	return entryData
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local function UpdateControls(entryData)
	local id = entryData.id
	window:SetText(id .. "-ally", entryData.allyTeamID + 1)
	window:SetStyle(id .. "-ally", "color", RmlWindow.ToColor((entryData.isMyAlly and ALLY_COLOR) or ENEMY_COLOR))
	window:SetText(id .. "-name", GetName(entryData))
	window:SetStyle(id .. "-name", "color", RmlWindow.ToColor(GetPlayerTeamColor(entryData.teamID, entryData.isDead)))
	
	local canShare = myAllyTeamID and entryData.isMyAlly and not entryData.isMyTeam and not entryData.isDead
	window:SetStyle(id .. "-share", "display", canShare and "block" or "none")
	
	if entryData.playerID then
		window:SetStyle(id .. "-cpu-image", "image-color", RmlWindow.ToColor(pingCpuColors[entryData.cpuBucket]))
		window:SetTooltip(id .. "-cpu", entryData.cpuTooltip)
		window:SetStyle(id .. "-ping-image", "image-color", RmlWindow.ToColor(pingCpuColors[entryData.pingBucket]))
		window:SetTooltip(id .. "-ping", entryData.pingTooltip)
	end
end

-- Fits the image into a square and keeps its aspect.
local function GetImageRml(id, file, x, size)
	local info = VFS.FileExists(file) and gl.TextureInfo(file)
	if not (info and info.xsize > 0) then
		return ""
	end
	local scale = size/math.max(info.xsize, info.ysize)
	local width, height = info.xsize*scale, info.ysize*scale
	return ('<texture id="%s" src="%s" style="left: %.1fdp; top: %.1fdp; width: %.1fdp; height: %.1fdp;"/>'):format(
		id, RmlWindow.Escape(file), x + (size - width)/2, (size - height)/2, width, height)
end

-- The whole square shows the tooltip.
local function GetTooltipImageRml(id, file, x, size)
	return ('<div class="icon zk-pass-clicks" id="%s" style="left: %ddp; width: %ddp; height: %ddp;">%s</div>'):format(
		id, x, size, size, GetImageRml(id .. "-image", file, 0, size))
end

local function AddControls(entryData)
	local id = entryData.id
	local textSize = options.text_height.value
	local imageSize = textSize + 3
	
	local rml = {}
	local offset = 1
	for i, file in ipairs({entryData.country or "", entryData.rank or "", entryData.clan or ""}) do
		rml[#rml + 1] = GetImageRml(id .. "-icon" .. i, file, offset, imageSize)
		offset = offset + imageSize + 1
	end
	
	offset = offset + 14
	rml[#rml + 1] = ('<div id="%s-ally" style="left: %ddp;"></div>'):format(id, offset)
	
	offset = offset + textSize + 5
	rml[#rml + 1] = ('<div class="name" id="%s-name" style="left: %ddp;"></div>'):format(id, offset)
	
	offset = offset + MAX_NAME_LENGTH + 3
	rml[#rml + 1] = ('<button class="zk-button share" id="%s-share" style="left: %ddp; width: %ddp; height: %ddp;"'
		.. ' tooltip="Double click to share the units you have selected to this player."><texture src="%s"/></button>'):format(
		id, offset, textSize - 1, textSize - 1, IMAGE_SHARE)
	
	if entryData.playerID then
		offset = offset + textSize
		rml[#rml + 1] = GetTooltipImageRml(id .. "-cpu", IMAGE_CPU, offset, imageSize)
		offset = offset + textSize + 1
		rml[#rml + 1] = GetTooltipImageRml(id .. "-ping", IMAGE_PING, offset, imageSize)
	end
	
	window:AddElement("list", id, "player", table.concat(rml))
	window:SetStyle(id, "height", (textSize + 4) .. "dp")
	window:SetStyle(id, "font-size", textSize .. "dp")
	
	local lastClick
	window:OnClick(id .. "-share", function()
		local now = Spring.GetTimer()
		if lastClick and Spring.DiffTimers(now, lastClick) < DOUBLE_CLICK_TIME then
			ShareUnits(entryData.name, entryData.teamID)
		end
		lastClick = now
	end)
	
	UpdateControls(entryData)
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local entries = {}
local entryByPlayerID = {}
local entryByTeamID = {}

local function Compare(a, b)
	if a == b then -- table.sort may ask
		return false
	end
	
	if not a.isMe ~= not b.isMe then
		return b.isMe
	end
	
	if not a.isMyTeam ~= not b.isMyTeam then
		return b.isMyTeam
	end
	
	if not a.isMyAlly ~= not b.isMyAlly then
		return b.isMyAlly
	end
	
	if a.allyTeamID ~= b.allyTeamID then
		return a.allyTeamID > b.allyTeamID
	end
	
	if not a.isAiTeam ~= not b.isAiTeam then
		return a.isAiTeam
	end
	
	if a.teamID ~= b.teamID then
		return a.teamID > b.teamID
	end
	
	if a.playerID then
		return (not b.playerID) or a.playerID > b.playerID
	end
	return (not b.playerID)
end

local function SortEntries()
	table.sort(entries, Compare)
	
	local toTop = options.alignToTop.value
	local offset = 0
	for i = 1, #entries do
		window:SetStyle(entries[i].id, "top", toTop and (offset .. "dp") or "auto")
		window:SetStyle(entries[i].id, "bottom", toTop and "auto" or (offset .. "dp"))
		offset = offset + options.text_height.value + 2
	end
end

local function UpdateEntry(entryData)
	if not entryData then
		return
	end
	
	local toSort = UpdateEntryData(entryData)
	UpdateControls(entryData)
	if toSort then
		SortEntries()
	end
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local function GetWindowWidth()
	return MAX_NAME_LENGTH + 10*options.text_height.value
end

local function InitializePlayerlist()
	for i = 1, #entries do
		window:RemoveElement(entries[i].id)
	end
	entries = {}
	entryByPlayerID = {}
	entryByTeamID = {}
	
	local gaiaTeamID = Spring.GetGaiaTeamID()
	local teamList = Spring.GetTeamList()
	for i = 1, #teamList do
		local teamID = teamList[i]
		if teamID ~= gaiaTeamID then
			local _, leaderID, _, _, _, allyTeamID = Spring.GetTeamInfo(teamID, false)
			local isAiTeam = IsTeamAI(teamID)
			if leaderID < 0 then
				leaderID = Spring.GetTeamRulesParam(teamID, "initLeaderID") or leaderID
			end
			
			if leaderID >= 0 then
				if isAiTeam then
					leaderID = nil
				end
				
				local entryData = GetEntryData(leaderID, teamID, allyTeamID, isAiTeam)
				AddControls(entryData)
				
				entries[#entries + 1] = entryData
				entryByTeamID[teamID] = entryData
				if leaderID then
					entryByPlayerID[leaderID] = entryData
				end
			end
		end
	end
	
	SortEntries()
end

-- Stays at the nearer side of the screen.
local function UpdateTextHeight()
	local screenWidth = Spring.GetViewGeometry()
	local minWidth = GetWindowWidth()
	local width = (window.width > window.minWidth and math.max(window.width, minWidth)) or minWidth
	local x = window.x
	if screenWidth - (x + window.width) < x then
		x = x + window.width - width
	end
	window.minWidth = minWidth
	window:SetPos(x, nil, width)
	InitializePlayerlist()
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

options_path = 'Settings/HUD Panels/Player List'
options_order = {'text_height', 'backgroundOpacity', 'alignToTop'}
options = {
	text_height = {
		name = 'Font Size (10-18)',
		type = 'number',
		value = 13,
		min = 10, max = 18, step = 1,
		OnChange = UpdateTextHeight,
		advanced = true
	},
	backgroundOpacity = {
		name = "Background opacity",
		type = "number",
		value = 0, min = 0, max = 1, step = 0.01,
		OnChange = function(self)
			window:SetStyle("background", "image-color", RmlWindow.ToColor({1, 1, 1, self.value}))
		end,
	},
	alignToTop = {
		name = "Align to top",
		type = 'bool',
		value = false,
		desc = "Align list entries to top (i.e. don't push to bottom)",
		OnChange = SortEntries,
	},
}

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local lastUpdate = 0
function widget:Update(dt)
	lastUpdate = lastUpdate + dt
	if lastUpdate < UPDATE_PERIOD then
		return
	end
	lastUpdate = 0
	
	for i = 1, #entries do
		UpdateEntryData(entries[i], true)
		UpdateControls(entries[i])
	end
end

function widget:PlayerChanged(playerID)
	if playerID == myPlayerID then
		local spectating = Spring.GetSpectatingState()
		local newAllyTeamID = (not spectating and Spring.GetMyAllyTeamID())
		local newTeamID = (not spectating and Spring.GetMyTeamID())
		
		if myAllyTeamID ~= newAllyTeamID or myTeamID ~= newTeamID then
			myAllyTeamID = newAllyTeamID
			myTeamID = newTeamID
			for i = 1, #entries do
				UpdateEntryData(entries[i])
				UpdateControls(entries[i])
			end
			SortEntries()
			return
		end
	end
	
	UpdateEntry(entryByPlayerID[playerID])
end

function widget:PlayerAdded(playerID)
	UpdateEntry(entryByPlayerID[playerID])
end

function widget:PlayerRemoved(playerID)
	UpdateEntry(entryByPlayerID[playerID])
end

function widget:TeamDied(teamID)
	UpdateEntry(entryByTeamID[teamID])
end

function widget:TeamChanged(teamID)
	UpdateEntry(entryByTeamID[teamID])
end

function widget:Initialize()
	local _, screenHeight = Spring.GetViewGeometry()
	local windowWidth = GetWindowWidth()
	
	window = RmlWindow.New(widget, {
		name = "Player List", -- NB: this exact string is needed for HUD preset playerlist handling
		document = "LuaUI/Widgets/rmlui/crudeplayerlist.rml",
		right = 0,
		y = math.floor(screenHeight/10),
		width = windowWidth,
		minWidth = windowWidth,
		height = math.floor(screenHeight/2),
		minHeight = 100,
		dockable = true,
		tweakDraggable = true,
		tweakResizable = true,
	})
	if not window then
		widgetHandler:RemoveWidget()
		return
	end
	
	InitializePlayerlist()
	window:Show()
	Spring.SendCommands("info 0")
end
