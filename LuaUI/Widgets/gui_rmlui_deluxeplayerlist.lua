--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function widget:GetInfo()
  return {
    name      = "RmlUi Deluxe Player List",
    desc      = "Bigger player list with army, defence and income (RmlUi version of Chili Deluxe Player List).",
    author    = "CarRepairer, KingRaptor, CrazyEddie, Sparkezel",
    date      = "2012-06-30",
    license   = "GNU GPL, v2 or later",
    layer     = 50,
    enabled   = false,
    replaces  = "Chili Deluxe Player List - Alpha 2.02",
  }
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

VFS.Include("LuaRules/Configs/constants.lua")
VFS.Include ("LuaRules/Utilities/lobbyStuff.lua")

local RmlWindow = VFS.Include("LuaUI/Headers/rmlui/window.lua")

function SetupPlayerNames() end
function SetupScrollPanel() end
function SetupPanels() end
function ToggleVisibility() end
function UpdateBackground() end

local spGetUnitIsStunned = Spring.GetUnitIsStunned
local spGetTeamRulesParam = Spring.GetTeamRulesParam

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local window

options_path = 'Settings/HUD Panels/Player List'
options_order = { 'visible', 'backgroundOpacity', 'reset_wins', 'inc_wins_1', 'inc_wins_2','win_show_condition', 'text_height', 'name_width', 'stats_width', 'income_width', 'mousewheel', 'alignToTop', 'alignToLeft', 'showSummaries', 'show_stats', 'colorResourceStats', 'show_ccr', 'show_cpu_ping', 'cpu_ping_as_text', 'show_tooltips', 'list_size'}
options = {
	visible = {
		name = "Visible",
		type = 'bool',
		value = true,
		desc = "Set a hotkey here to toggle the playerlist on and off",
		OnChange = function() ToggleVisibility() end,
	},
	backgroundOpacity = {
		name = "Background Opacity",
		type = "number",
		value = 0, min = 0, max = 1, step = 0.01,
		OnChange = function() UpdateBackground() end,
	},
	reset_wins = {
		name = "Reset Wins",
		desc = "Reset the win counts of all players",
		type = 'button',
		OnChange = function()
		if WG.WinCounter_Reset ~= nil then WG.WinCounter_Reset() end
		end,
	},
	inc_wins_1 = {
		name = "Increment Team 1 Wins",
		desc = "",
		type = 'button',
		OnChange = function()
		if WG.WinCounter_Increment ~= nil then
			local allyTeams = Spring.GetAllyTeamList()
			WG.WinCounter_Increment(allyTeams[1])
		end
		end,
		advanced = true
	},
	inc_wins_2 = {
		name = "Increment Team 2 Wins",
		desc = "",
		type = 'button',
		OnChange = function()
		if WG.WinCounter_Increment ~= nil then
			local allyTeams = Spring.GetAllyTeamList()
			WG.WinCounter_Increment(allyTeams[2])
		end
		end,
		advanced = true
	},
	win_show_condition = {
		name = 'Show Wins',
		type = 'radioButton',
		value = 'whenRelevant',
		items = {
			{key ='always', 	name='Always'},
			{key ='whenRelevant', 		name='When someone has wins'},
			{key ='never', 		name='Never'},
		},
		OnChange = function() SetupPanels() end,
	},
	text_height = {
		name = 'Font Size (10-18)',
		type = 'number',
		value = 13,
		min=10,max=18,step=1,
		OnChange = function() SetupPanels() end,
		advanced = true
	},
	name_width = {
		name = 'Name Width (50-200)',
		type = 'number',
		value = 120,
		min=50,max=200,step=10,
		OnChange = function() SetupPanels() end,
		advanced = true
	},
	stats_width = {
		name = 'Metal worth stats width (2-5)',
		type = 'number',
		value = 4,
		min=2,max=5,step=1,
		OnChange = function() SetupPanels() end,
		advanced = true
	},
	income_width = {
		name = 'Income width (2-5)',
		type = 'number',
		value = 3,
		min=2,max=5,step=1,
		OnChange = function() SetupPanels() end,
		advanced = true
	},
	mousewheel = {
		name = "Scroll with mousewheel",
		type = 'bool',
		value = false,
	},
	alignToTop = {
		name = "Align to top",
		type = 'bool',
		value = false,
		desc = "Align to top and grow downwards (vs. align to bottom and grow upwards)",
		OnChange = function() SetupPlayerNames() end,
	},
	alignToLeft = {
		name = "Align to left",
		type = 'bool',
		value = false,
		desc = "Align to left and grow rightwards (vs. align to right and grow leftwards)",
		OnChange = function() SetupScrollPanel() end,
	},
	showSummaries = {
		name = "Show team summaries",
		type = 'bool',
		value = true,
		desc = "Display summary information for each team (note: even with this checked, summaries won't be displayed if all the teams are very small)",
		OnChange = function() SetupPlayerNames() end,
	},
	show_stats = {
		name = "Show unit and income stats",
		type = 'bool',
		value = true,
		desc = "Display resource statistics: metal in mobile units and static defences; metal and energy income.",
		OnChange = function() SetupPanels() end,
	},
	colorResourceStats = {
		name = "Show stats in color",
		type = 'bool',
		value = false,
		desc = "Display resource statistics such as unit metal and income in each player's color (vs. white)",
		OnChange = function() SetupPlayerNames() end,
	},
	show_ccr = {
		name = "Show clan/country/rank",
		type = 'bool',
		value = true,
		desc = "Show the clan, country, and rank columns",
		OnChange = function() SetupPanels() end,
	},
	show_cpu_ping = {
		name = "Show ping and cpu",
		type = 'bool',
		value = true,
		desc = "Show player's ping and cpu",
		OnChange = function() SetupPanels() end,
	},
	cpu_ping_as_text = {
		name = "Show ping/cpu as text",
		type = 'bool',
		value = false,
		desc = "Show ping and cpu stats as text (vs. as an icon)",
		OnChange = function() SetupPanels() end,
	},
	show_tooltips = {
		name = "Show tooltips",
		type = 'bool',
		value = true,
		desc = "Show tooltips where available (vs. hiding all tooltips. Note: tooltip might block mouse click in some cases)",
		OnChange = function() SetupPanels() end,
	},
	list_size = {
		name = 'List Size: Who should be included?',
		type = 'list',
		value = 3,
		items = {
				{ key = 0, name = "Nobody" },
				{ key = 1, name = "Just you" },
				{ key = 2, name = "Just your team" },
				{ key = 3, name = "All players" },
				{ key = 4, name = "All players and spectators" },
		},
		OnChange = function() SetupPlayerNames() end,
	},
}

local name_width
local showWins = false
local wins_width

local IsMission = VFS.FileExists("mission.lua")

local myID = Spring.GetMyPlayerID()
local _,_,amSpec = Spring.GetPlayerInfo(myID, false)
local localTeam = Spring.GetMyTeamID()
local localAlliance = Spring.GetMyAllyTeamID()

local x_icon_clan
local x_icon_country
local x_icon_rank
local x_status
local x_name
local x_teamsize
local x_teamsize_dude
local x_share
local x_m_mobiles
local x_m_defense
local x_m_income
local x_e_income
local x_m_fill
local x_e_fill
local x_cpu
local x_ping
local x_bound

local x_m_mobiles_width
local x_m_defense_width
local x_m_income_width
local x_e_income_width

local function CheckShowWins()
	return WG.WinCounter_currentWinTable ~= nil and (WG.WinCounter_currentWinTable.hasWins and options.win_show_condition.value == "whenRelevant") or options.win_show_condition.value == "always"
end

local function CalculateWidths()
	wins_width = 0
	if showWins then wins_width = (options.text_height.value * 3 + 10) end
	name_width = options.name_width.value or 120
	x_icon_clan		= wins_width + 10
	x_icon_country	= x_icon_clan + 18
	x_icon_rank		= x_icon_country + 20
	x_status		= options.show_ccr.value and x_icon_rank + 16 or x_icon_clan
	x_name			= x_status + 12
	x_teamsize		= x_icon_clan
	x_teamsize_dude	= x_icon_rank
	x_share			= x_name + name_width
	x_m_mobiles		= not amSpec and x_share + 12 or x_share
	x_m_mobiles_width = options.stats_width.value * options.text_height.value / 2 + 10
	x_m_defense		= x_m_mobiles + x_m_mobiles_width
	x_m_defense_width = options.stats_width.value * options.text_height.value / 2 + 10
	x_m_income		= x_m_defense + x_m_defense_width
	x_m_income_width = options.income_width.value * options.text_height.value / 2 + 10
	x_e_income		= x_m_income + x_m_income_width
	x_e_income_width = options.income_width.value * options.text_height.value / 2 + 10
	x_m_fill		= options.show_stats.value and x_e_income + x_e_income_width or x_m_mobiles
	x_e_fill		= x_m_fill + 30
	x_cpu			= x_e_fill + (options.show_cpu_ping.value and (options.cpu_ping_as_text.value and 52 or 30) or 0)
	x_ping			= x_cpu + (options.show_cpu_ping.value and (options.cpu_ping_as_text.value and 46 or 16) or 10)
	x_bound			= x_ping + 28
end

local UPDATE_FREQUENCY = 0.8	-- seconds
local LABEL_HEIGHT = 20
local BAR_WIDTH = 24
local WHEEL_STEP = 30
local DOUBLE_CLICK_TIME = 0.45
local DOUBLE_CLICK_DISTANCE = 3

local allyTeams = {}	-- [id] = {team1, team2, ...}
local teams = {}	-- [id] = {leaderName = name, roster = {entity1, entity2, ...}}
local teamZeroPlayers = {}

-- entity = player (including specs) or bot
-- ordered list; contains isAI, isSpec, playerID, teamID, name and the ids of its elements: nameLabel, cpuImg, pingImg, ...
local entities = {}
local allyTeamEntities = {}
local allyTeamOrderRank = {}
local allyTeamsDead = {}
local playerTeamStatsCache = {}
local finishedUnits = {}
local numBigTeams = 0
local existsVeryBigTeam = nil
local specTeam = {roster = {}}

local sharePic        = LUAUI_DIRNAME.."Images/playerlist/share.png"
local cpuPic		  = LUAUI_DIRNAME.."Images/playerlist/cpu.png"
local pingPic		  = LUAUI_DIRNAME.."Images/playerlist/ping.png"

local row
local fontsize
local list_size
local timer = 0
local playersChanged = false
local lastSizeX
local lastSizeY
local lastChosenSizeX = 0
local savedGeometry

local contentRml = {}	-- the elements of the list while it is built
local shareButtons = {}
local elementCount = 0
local iconEntities = {}	-- entities with cpu and ping icons

local panelY = 0
local panelHeight = 0
local contentHeight = 0
local scrollPos = 0
local mouseOverPanel = false
local specTooltip

local lastClickTime
local lastClickX = 0
local lastClickY = 0

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local function ShareUnits(playername, team)
	local selcnt = Spring.GetSelectedUnitsCount()
	if selcnt > 0 then
		Spring.SendCommands("say a: I gave "..selcnt.." units to "..playername..".")
		Spring.ShareResources(team, "units")
	else
		Spring.Echo('Player List: No units selected to share.')
	end
end

-- The same rule as for Chili's OnDblClick, which any mouse button triggers.
local function IsDoubleClick()
	local now = Spring.GetTimer()
	local scale = WG.uiScale or 1
	local x, y = Spring.GetMouseState()
	x, y = x/scale, y/scale
	local isDouble = lastClickTime and Spring.DiffTimers(now, lastClickTime) < DOUBLE_CLICK_TIME
		and math.abs(x - lastClickX) < DOUBLE_CLICK_DISTANCE and math.abs(y - lastClickY) < DOUBLE_CLICK_DISTANCE
	lastClickTime, lastClickX, lastClickY = now, x, y
	return isDouble
end

-- makes a color char from a color table
-- explanation for string.char: http://springrts.com/phpbb/viewtopic.php?f=23&t=24952
local function GetColorChar(colorTable)
	if colorTable == nil then return string.char(255,255,255,255) end
	local col = {}
	for i=1,4 do
		col[i] = math.ceil(colorTable[i]*255)
	end
	return string.char(col[4],col[1],col[2],col[3])
end

local function FormatPingCpu(ping,cpu)
	-- guard against being called with nils
	ping = ping or 0
	cpu = cpu or 0
	-- guard against silly values
	ping = math.max(math.min(ping,999),0)
	cpu = math.max(math.min(cpu,9.99),0)

	local pingMult = 2/3	-- lower = higher ping needed to be red
	local pingCpuColors = {
		{0, 1, 0, 1},
		{0.7, 1, 0, 1},
		{1, 1, 0, 1},
		{1, 0.6, 0, 1},
		{1, 0, 0, 1}
	}

	local pingCol = pingCpuColors[ math.ceil( math.min(ping * pingMult, 1) * 5) ] or {.85,.85,.85,1}
	local cpuCol = pingCpuColors[ math.ceil( math.min(cpu, 1) * 5 ) ] or {.85,.85,.85,1}

	local pingText
	if ping < 1 then
		pingText = (math.floor(ping*1000) ..'ms')
	else
		pingText = ('' .. (math.floor(ping*100)/100)):sub(1,4) .. 's'
	end

	local cpuText = math.round(cpu*100) .. '%'
	
	return pingCol,cpuCol,pingText,cpuText
end

local function FormatMetalStats(stat)
	return stat < 1000
		and string.format("%.0f", stat)
		or string.format("%.1f", stat/1000) .. "k"
end

local function FormatWins(name) --Assumes Win Counter is on and all tables are valid, and the given name is in the wins table
	local winCount = WG.WinCounter_currentWinTable[name].wins
	if WG.WinCounter_currentWinTable[name].wonLastGame then
		return "*"..winCount.."*"
	end
	return winCount
end

local function ProcessUnit(unitID, unitDefID, unitTeam, remove)
	local stats = playerTeamStatsCache[unitTeam]
	if UnitDefs[unitDefID] and stats then -- shouldn't need to guard against nil here, but I've had it happen
		local metal = Spring.Utilities.GetUnitCost(unitID, unitDefID)
		local unarmed = UnitDefs[unitDefID].springCategories.unarmed
		local isbuilt = not select(3, spGetUnitIsStunned(unitID))
		if metal and metal < 1000000 then -- tforms show up as 1million cost, so ignore them
			if remove then
				metal = -metal
			end
			-- for mobiles, count only completed units
			if not UnitDefs[unitDefID].isImmobile then
				if remove then
					if finishedUnits[unitID] then
						finishedUnits[unitID] = nil
						stats.mMobs = stats.mMobs + metal
					end
				elseif isbuilt then
					finishedUnits[unitID] = true
					stats.mMobs = stats.mMobs + metal
				end
			-- for static defense, include full cost of unfinished units so you can see when your teammates are trying to build too much
			elseif not unarmed then
				stats.mDefs = stats.mDefs + metal
			end
		end
	end
end

local function GetPlayerTeamStats(teamID)
	if not playerTeamStatsCache[teamID] then
		playerTeamStatsCache[teamID] = {mMobs = 0, mDefs = 0}
		local units = Spring.GetTeamUnits(teamID)
		for i=1,#units do
			local unitID = units[i]
			local unitDefID = Spring.GetUnitDefID(unitID)
			ProcessUnit(unitID, unitDefID, teamID)
		end
	end
	
	local stats = playerTeamStatsCache[teamID]
	
	local eCurr, eStor, ePull, eInco, eExpe, eShar, eSent, eReci = Spring.GetTeamResources(teamID, "energy")
	local mCurr, mStor, mPull, mInco, mExpe, mShar, mSent, mReci = Spring.GetTeamResources(teamID, "metal")

	if eInco then
		local energyIncome = spGetTeamRulesParam(teamID, "OD_energyIncome") or 0
		local energyChange = spGetTeamRulesParam(teamID, "OD_energyChange") or 0
		eInco = eInco + energyIncome - math.max(0, energyChange)
	end
	
	if mStor then
		mStor = mStor - HIDDEN_STORAGE
	end
	if eStor then
		eStor = eStor - HIDDEN_STORAGE					-- eStor has a "hidden 10k" to account for
		if eStor > 50000 then eStor = 1000 end	-- fix for weirdness where sometimes storage is reported as huge, assume it should be 1000
	end
	-- guard against dividing by zero later, when the fill bar percentage is calculated
	-- these probably aren't ever going to be zero, but better safe than sorry
	if mStor and mStor == 0 then mStor = 1000 end
	if eStor and eStor == 0 then eStor = 1000 end

	-- Default these to 1 if the value is nil for some reason.
	-- These should never be 1 in normal play, so if you see
	--   them showing up as 1 then that means that something got nil,
	--   which should perhaps then be looked into further.
	-- Whereas it's quite reasonable for them to sometimes be zero.
	stats.mInco = mInco or 1
	stats.eInco = eInco or 1
	stats.mCurr = mCurr or 1
	stats.mStor = mStor or 1
	stats.eCurr = eCurr or 1
	stats.eStor = eStor or 1
	
	return playerTeamStatsCache[teamID]
end

local function MakeSpecTooltip()

	if (not options.show_tooltips.value) or list_size == 4 or (list_size == 3 and #specTeam.roster == 0) then
		specTooltip = nil
		return
	end
	
	local windowTooltip
	local players = {}
	local spectators = {}

	local playerlist = Spring.GetPlayerList()
	for i=1, #playerlist do
		local playerID = playerlist[i]
		local name,active,spectator,teamID,allyTeamID,pingTime,cpuUsage,country,rank = Spring.GetPlayerInfo(playerID, false)
		local pingCol, cpuCol, pingText, cpuText = FormatPingCpu(pingTime,cpuUsage)
		local cpuColChar = GetColorChar(cpuCol)
		local pingColChar = GetColorChar(pingCol)
		if active and not spectator then
			players[#players+1] = { name = name, pingText = pingText, cpuText = cpuText, pingColChar = pingColChar, cpuColChar = cpuColChar }
		elseif spectator then
			spectators[#spectators+1] = { name = name, pingText = pingText, cpuText = cpuText, pingColChar = pingColChar, cpuColChar = cpuColChar }
		end
	end
	
	table.sort (players, function(a,b)
			return a.name:lower() < b.name:lower()
		end
	)

	table.sort (spectators, function(a,b)
			return a.name:lower() < b.name:lower()
		end
	)

	if list_size <= 2 then
		windowTooltip = "PLAYERS"
		for i=1, #players do
			windowTooltip = windowTooltip .. "\n  "..players[i].name.."  "..players[i].cpuColChar..(players[i].cpuText)..'\008' .. "  "..players[i].pingColChar..(players[i].pingText).."\008"
		end
	end

	if #spectators ~= 0 then
		windowTooltip = windowTooltip and (windowTooltip .. "\n\n") or ""
		windowTooltip = windowTooltip .. "SPECTATORS"
		for i=1, #spectators do
			windowTooltip = windowTooltip .. "\n  "..spectators[i].name.."  "..spectators[i].cpuColChar..(spectators[i].cpuText)..'\008' .. "  "..spectators[i].pingColChar..(spectators[i].pingText).."\008"
		end
	end

	specTooltip = windowTooltip
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- These add an element to the list that is being built and remember its id in entity[name].

local function AddElement(entity, name, tag, class, style, o, content, attributes)
	o.y = o.y or (fontsize+1) * row
	contentHeight = math.max(contentHeight, o.y + o.height)
	elementCount = elementCount + 1
	local id = "content-" .. elementCount
	if entity then
		entity[name] = id
	end
	contentRml[#contentRml+1] = ('<%s id="%s" class="%s" style="left: %gdp; top: %gdp; width: %gdp; height: %gdp; %s" %s'):format(
		tag, id, class, o.x, o.y, o.width, o.height, style, attributes or "")
	contentRml[#contentRml+1] = content and (">" .. content .. "</" .. tag .. ">") or "/>"
	return id
end

local function MakeNewLabel(entity,name,o)
	-- pass in x, width, caption, optionally textColor, align and class
	local style = "color: " .. RmlWindow.ToColor(o.textColor or {1,1,1,1}) .. ";"
	if o.align then
		style = style .. " text-align: " .. o.align .. ";"
		-- RmlUi lets a text that is too wide grow to the right, so there is room on the left
		o.x = o.x - 50
		o.width = o.width + 50 - 1 - fontsize*0.1 -- Chili leaves this for the shadow
	end
	o.height = LABEL_HEIGHT
	AddElement(entity, name, "div", "label " .. (o.class or ""), style, o, RmlWindow.ToRml(o.caption))
end

local function GetBarFillWidth(value)
	value = math.max(0, math.min(1, value))
	return ("%.1fdp"):format(2 + (BAR_WIDTH - 8)*value)
end

local function MakeNewBar(entity,name,o)
	-- pass in x, color, value
	o.y = (fontsize+1) * row + 6
	o.width = BAR_WIDTH
	o.height = 10
	local id = AddElement(nil, nil, "div", "bar", "", o, ('<div id="content-%d-fill" style="width: %s; image-color: %s;"></div>'):format(
		elementCount + 1, GetBarFillWidth(o.value), RmlWindow.ToColor(o.color)))
	entity[name] = id .. "-fill"
end

local function MakeNewIcon(entity,name,o)
	-- pass in x, file, optionally y, width, height, color and stretch
	if not VFS.FileExists(o.file) then
		return
	end
	o.y				= o.y			or ((fontsize+1) * row) + 2
	o.width			= o.width		or fontsize + 3
	o.height		= o.height		or fontsize + 3

	local info = not o.stretch and gl.TextureInfo(o.file)
	if info and info.xsize > 0 then
		local aspect = math.min(o.width/info.xsize, o.height/info.ysize)
		local width, height = info.xsize*aspect, info.ysize*aspect
		local x, y = (o.width - width)/2, (o.height - height)/2
		o.x, o.y = o.x + math.ceil(x), o.y + math.ceil(y)
		o.width, o.height = math.ceil(x + width) - math.ceil(x), math.ceil(y + height) - math.ceil(y)
	end
	local style = o.color and "image-color: " .. RmlWindow.ToColor(o.color) .. ";" or ""
	AddElement(entity, name, "texture", "", style, o, nil, 'src="' .. RmlWindow.Escape(o.file) .. '"')
end

local function MakeShareButton(playerName, teamID)
	local id = AddElement(nil, nil, "div", "zk-button share", "", {
		x = x_share,
		y = (fontsize+1) * (row+0.5) - 2.5,
		width = fontsize,
		height = fontsize,
	}, ('<texture src="%s" style="width: %gdp; height: %gdp;"/>'):format(sharePic, fontsize, fontsize))
	shareButtons[#shareButtons+1] = {id = id, playerName = playerName, teamID = teamID}
end

local function AccumulatePlayerTeamStats(r,s)
	r.eCurr = r.eCurr + s.eCurr
	r.eStor = r.eStor + s.eStor
	r.eInco = r.eInco + s.eInco
	r.mCurr = r.mCurr + s.mCurr
	r.mStor = r.mStor + s.mStor
	r.mInco = r.mInco + s.mInco
	r.mMobs = r.mMobs + s.mMobs
	r.mDefs = r.mDefs + s.mDefs
end

local function DrawPlayerTeamStats(entity,teamcolor,s)
	if not options.colorResourceStats.value then teamcolor = {.85,.85,.85,1} end
	if options.show_stats.value then
		MakeNewLabel(entity,"m_mobilesLabel",{x=x_m_mobiles,width=x_m_mobiles_width,caption = FormatMetalStats(s.mMobs),textColor = teamcolor,align = 'right',})
		MakeNewLabel(entity,"m_defenseLabel",{x=x_m_defense,width=x_m_defense_width,caption = FormatMetalStats(s.mDefs),textColor = teamcolor,align = 'right',})
		MakeNewLabel(entity,"m_incomeLabel",{x=x_m_income,width=x_m_income_width,caption = string.format("%.0f", s.mInco),textColor = teamcolor,align = 'right',})
		MakeNewLabel(entity,"e_incomeLabel",{x=x_e_income,width=x_e_income_width,caption = string.format("%.0f", s.eInco),textColor = teamcolor,align = 'right',})
	end
	MakeNewBar(entity,"m_fillBar",{x=x_m_fill + 6,color = {.7,.75,.9,1},value = s.mCurr/s.mStor,})
	MakeNewBar(entity,"e_fillBar",{x=x_e_fill + 2,color = {1,1,0,1},    value = s.eCurr/s.eStor,})
end

local function UpdatePlayerTeamStats(entity,s)
	if entity.m_mobilesLabel then
		window:SetText(entity.m_mobilesLabel, FormatMetalStats(s.mMobs))
		window:SetText(entity.m_defenseLabel, FormatMetalStats(s.mDefs))
		window:SetText(entity.m_incomeLabel, string.format("%.0f", s.mInco))
		window:SetText(entity.e_incomeLabel, string.format("%.0f", s.eInco))
	end
	window:SetStyle(entity.m_fillBar, "width", GetBarFillWidth(s.mCurr/s.mStor))
	window:SetStyle(entity.e_fillBar, "width", GetBarFillWidth(s.eCurr/s.eStor))
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local function GetWins(name)
	local winTable = showWins and name and WG.WinCounter_currentWinTable
	return winTable and winTable[name] and FormatWins(name)
end

-- Returns the player status, the text and colour of the status column and the name to show.
local function GetPlayerStatus(playerID,name,active,spectator,teamID,cpuUsage,teamcolor)
	local pstatus = nil
	if not active then
		if Spring.GetGameSeconds() < 0.1 or cpuUsage > 1 then
			return nil, '?', teamcolor, name
		end
		pstatus = 'gone'
	elseif spectator and (teamID ~= 0 or teamZeroPlayers[playerID]) then
		pstatus = 'spec'
	else
		return nil, '', {1,1,1,1}, name
	end

	local displayname = (pstatus == 'spec' and " ss: " or " xx: ") .. name
	if Spring.GetTeamUnitCount(teamID) > 0 then
		return pstatus, '!!', {1,1,0,1}, displayname
	end
	return pstatus, 'X', {1,0,0,1}, displayname
end

local function UpdatePingCpu(entity,pingTime,cpuUsage,pstatus)
	if pstatus == 'gone' then
		pingTime = 0
		cpuUsage = 0
	end
	local pingCol, cpuCol, pingText, cpuText = FormatPingCpu(pingTime,cpuUsage)
	if entity.cpuLabel then
		window:SetText(entity.cpuLabel, cpuText)
		window:SetStyle(entity.cpuLabel, "color", RmlWindow.ToColor(cpuCol))
		window:SetText(entity.pingLabel, pingText)
		window:SetStyle(entity.pingLabel, "color", RmlWindow.ToColor(pingCol))
	elseif entity.cpuImg then
		window:SetStyle(entity.cpuImg, "image-color", RmlWindow.ToColor(cpuCol))
		window:SetStyle(entity.pingImg, "image-color", RmlWindow.ToColor(pingCol))
		entity.cpuTooltip = 'CPU: ' .. cpuText
		entity.pingTooltip = 'Ping: ' .. pingText
	end
end

-- updates as needed: status, name, ping, cpu, resource stats, etc.
local function UpdatePlayerInfo()
	for i=1,#entities do
		local entity = entities[i]
		local teamID = entity.teamID
		if entity.nameLabel and not entity.isAI then
			local playerID = entity.playerID
			local name,active,spectator,localteamID,allyTeamID,pingTime,cpuUsage = Spring.GetPlayerInfo(playerID, false)
			teamID = localteamID
			local teamcolor = teamID and {Spring.GetTeamColor(teamID)} or {1,1,1,1}
			local pstatus, tstatus, tstatuscolor, displayname = GetPlayerStatus(playerID,name,active,spectator,teamID,cpuUsage,teamcolor)

			window:SetText(entity.nameLabel, displayname)
			window:SetText(entity.statusLabel, tstatus)
			window:SetStyle(entity.statusLabel, "color", RmlWindow.ToColor(tstatuscolor))
			local wins = entity.winsLabel and GetWins(name)
			if wins then
				window:SetText(entity.winsLabel, wins)
			end

			UpdatePingCpu(entity,pingTime,cpuUsage,pstatus)
		end	-- if not isAI

		-- update the resource stats for all entities that show them, including AIs
		if entity.m_fillBar then
			UpdatePlayerTeamStats(entity,GetPlayerTeamStats(teamID))
		end
	end	-- for entities

	-- update ping and cpu for the spectators
	if list_size == 4 then
		for i = 1,#specTeam.roster do
			local _,_,_,_,_,pingTime,cpuUsage = Spring.GetPlayerInfo(specTeam.roster[i].playerID, false)
			UpdatePingCpu(specTeam.roster[i],pingTime,cpuUsage)
		end
	end
	MakeSpecTooltip()

	-- update resource totals for the allyTeams
	for k,v in pairs(allyTeamEntities) do
		local r = { eCurr = 0, eStor = 0, eInco = 0, mCurr = 0, mStor = 0, mInco = 0, mMobs = 0, mDefs = 0 }
		for j=1,#allyTeams[k] do
			local teamID = allyTeams[k][j]
			if v.m_fillBar then
				AccumulatePlayerTeamStats(r,GetPlayerTeamStats(teamID))
			end
			if v.winsLabel then
				local _,leader = Spring.GetTeamInfo(teamID, false)
				local wins = GetWins(Spring.GetPlayerInfo(leader, false))
				if wins then
					window:SetText(v.winsLabel, wins)
				end
			end
		end
		if v.m_fillBar then
			UpdatePlayerTeamStats(v,r)
		end
	end
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local function AddTableHeaders()
	-- these labels are only as high as their text in Chili
	local y = (fontsize+1) * row - (LABEL_HEIGHT - fontsize)/2
	if options.show_stats.value then
		-- Chili centres these pictures in the default width of an image
		local function AddHeaderIcon(x, file, color)
			MakeNewIcon(nil, nil, {x=x, y=((fontsize+1) * row) + 3, width = 64, height = fontsize+1, file = file, color = color})
		end
		AddHeaderIcon(x_m_mobiles - 10, 'LuaUI/Images/commands/Bold/attack.png', {1, .3, .3, 1})
		AddHeaderIcon(x_m_defense - 7, 'LuaUI/Images/commands/Bold/guard.png', {.3, .3, 1, 1})
		AddHeaderIcon(x_e_income - 15, 'LuaUI/Images/energyplus.png')
		AddHeaderIcon(x_m_income - 15, 'LuaUI/Images/metalplus.png')
	end
	if options.show_cpu_ping.value then
		MakeNewLabel(nil, nil, {x=x_cpu, y=y, width=fontsize, caption = 'C'})
		MakeNewLabel(nil, nil, {x=x_ping, y=y, width=fontsize, caption = 'P'})
	end
	if showWins then
		MakeNewLabel(nil, nil, {x=0, y=y, width=wins_width + 2, caption = 'Wins', align = "right"})
	end
end

-- adds all the entity information
local function AddEntity(entity, teamID, allyTeamID)
	local teamcolor = teamID ~= -1 and {Spring.GetTeamColor(teamID)} or {1,1,1,1}

	if entity.isAI then
		MakeNewLabel(entity,"nameLabel",{x=x_name,width=name_width,caption = entity.name,textColor = teamcolor,class = "name",})

	else

		-- clan/faction emblems, country, rank
		if options.show_ccr.value then
			local icon = nil
			if entity.clan and entity.clan ~= "" then
				icon = "LuaUI/Configs/Clans/" .. entity.clan ..".png"
			elseif entity.faction and entity.faction ~= "" then
				icon = "LuaUI/Configs/Factions/" .. entity.faction ..".png"
			end
			MakeNewIcon(entity,"countryIcon",{x=x_icon_country,file=Spring.Utilities.GetCountryFlagPath(entity.country),})
			MakeNewIcon(entity,"rankIcon",{x=x_icon_rank,file="LuaUI/Images/LobbyRanks/" .. (entity.rank or "0_0") .. ".png",})
			if icon then MakeNewIcon(entity,"clanIcon",{x=x_icon_clan,file=icon,y=((fontsize+1)*row)+5,width=fontsize-1,height=fontsize-1}) end
		end

		-- status (player status and team status) and name, including player status designators
		local pstatus, tstatus, tstatuscolor, displayname = nil, '', {1,1,1,1}, entity.name
		if teamID ~= -1 then
			pstatus, tstatus, tstatuscolor, displayname = GetPlayerStatus(entity.playerID,entity.name,entity.isActive,entity.isSpec,teamID,entity.cpuUsage,teamcolor)
		end
		MakeNewLabel(entity,"statusLabel",{x=x_status,width=16,caption = tstatus,textColor = tstatuscolor,})
		MakeNewLabel(entity,"nameLabel",{x=x_name,width=name_width,caption = displayname,textColor = teamcolor,class = "name",})

		-- ping and cpu icons / labels
		if options.show_cpu_ping.value then
			local pingCol, cpuCol, pingText, cpuText = FormatPingCpu(pstatus == 'gone' and 0 or entity.pingTime,pstatus == 'gone' and 0 or entity.cpuUsage)
			local width = (fontsize+3)*10/16
			if options.cpu_ping_as_text.value then
				MakeNewLabel(entity,"cpuLabel",{x=x_cpu,width = width,caption = cpuText,textColor = cpuCol,align = 'right',})
				MakeNewLabel(entity,"pingLabel",{x=x_ping,width = width,caption = pingText,textColor = pingCol,align = 'right',})
			else
				MakeNewIcon(entity,"cpuImg",{x=x_cpu,file=cpuPic,width = width,stretch = true,color = cpuCol,})
				MakeNewIcon(entity,"pingImg",{x=x_ping,file=pingPic,width = width,stretch = true,color = pingCol,})
				entity.cpuTooltip = 'CPU: ' .. cpuText
				entity.pingTooltip = 'Ping: ' .. pingText
				entity.iconY = (fontsize+1) * row + 2
				iconEntities[#iconEntities+1] = entity
			end
		end

		local wins = GetWins(entity.name)
		if wins then
			MakeNewLabel(entity,"winsLabel",{x=0,width=wins_width,caption = wins,textColor = teamcolor, align = "right"})
		end

	end -- if not isAI

	-- share button
	if teamID ~= -1 and teams[teamID].isPlaying and not teams[teamID].isDead and allyTeamID == localAlliance and teamID ~= localTeam and not amSpec then
		MakeShareButton(entity.name, teamID)
	end

	-- mobile and defense metal, metal and energy income, resource bars
	if teamID ~= -1 and (allyTeamID == localAlliance or amSpec) then
		DrawPlayerTeamStats(entity,teamcolor,GetPlayerTeamStats(teamID))
	end

	row = row + 1
end

local function AddAllAllyTeamSummaries(allyTeamsSorted)
	for i=1,#allyTeamsSorted do
		local allyTeamID = allyTeamsSorted[i]
		local teamList = allyTeams[allyTeamID]
		if teamList then
			local entity = {}
			allyTeamEntities[allyTeamID] = entity
			local allyTeamColor
			if (localTeam ~= 0 or teamZeroPlayers[myID]) and allyTeamID == localAlliance then
				allyTeamColor = {Spring.GetTeamColor(localTeam)}
			else
				allyTeamColor = {Spring.GetTeamColor(teamList[1])}
			end
			local teamName = Spring.GetGameRulesParam("allyteam_long_name_" .. allyTeamID)
			if string.len(teamName) > 10 then
				teamName = Spring.GetGameRulesParam("allyteam_short_name_" .. allyTeamID)
			end
			local numActivePlayers = 0
			for j=1,#teamList do
				if not teams[teamList[j]].isDead and teams[teamList[j]].isPlaying then
					numActivePlayers = numActivePlayers + 1
				end
			end
			MakeNewLabel(entity,"nameLabel",{x=x_name,width=150,caption = teamName,textColor = allyTeamColor,class = "name",})
			MakeNewLabel(entity,"teamsizeLabel", {x=x_teamsize,width=32,caption = (numActivePlayers .. "/" .. #teamList), textColor = {.85,.85,.85,1}, align = "right"})
			MakeNewIcon(entity,"teamsizeIcon", {x=x_teamsize_dude,file="LuaUI/Images/dude.png",})
			if allyTeamsDead[allyTeamID] then MakeNewLabel(entity,"statusLabel",{x=x_status,width=16,caption = "X",textColor = {1,0,0,1},}) end

			-- the resources of enemies are not known
			if allyTeamID == localAlliance or amSpec then
				local r = { eCurr = 0, eStor = 0, eInco = 0, mCurr = 0, mStor = 0, mInco = 0, mMobs = 0, mDefs = 0 }
				for j=1,#teamList do
					AccumulatePlayerTeamStats(r,GetPlayerTeamStats(teamList[j]))
				end
				DrawPlayerTeamStats(entity,allyTeamColor,r)
			end

			local _,leader = Spring.GetTeamInfo(teamList[1], false)
			local wins = GetWins(Spring.GetPlayerInfo(leader, false))
			if wins then
				MakeNewLabel(entity,"winsLabel",{x=0,width=wins_width,caption = wins,textColor = allyTeamColor, align = "right"})
			end
			row = row + 1
		end
	end
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- The scroll bar is not RmlUi's own, because RmlUi keeps the mouse wheel from the
-- game over everything inside an element that it can scroll.

local function ScrollTo(newPos)
	scrollPos = math.max(0, math.min(newPos, contentHeight - panelHeight))
	window:SetStyle("content", "top", -scrollPos .. "dp")
	window:SetStyle("knob", "top", math.floor(panelHeight*scrollPos/contentHeight) .. "dp")
end

local function AlignScrollPanel()
	local height = math.ceil(row * (fontsize+1.5) + 8)
	panelHeight = math.min(height,window.height)
	panelY = options.alignToTop.value and 0 or (window.height - panelHeight)
	window:SetStyle("panel", "top", panelY .. "dp")
	window:SetStyle("panel", "height", panelHeight .. "dp")
	window:SetClass("panel", "scrolling", contentHeight > panelHeight)
	window:SetStyle("knob", "height", math.floor(panelHeight*panelHeight/contentHeight) .. "dp")
	ScrollTo(scrollPos)
end

-- Clicks go through the list to the game, except on the share buttons and the scroll bar.
-- The list only has a tooltip, and space + click, while no other modifier key and
-- neither the middle nor the right mouse button is held.
local function UpdateMouse()
	local alt, ctrl, meta, shift = Spring.GetModKeyState()
	local mx, my, _, mmb, rmb = Spring.GetMouseState()
	local _, vsy = Spring.Orig.GetViewSizes()
	local scale = WG.uiScale or 1
	local x = mx/scale - window.x - (options.alignToLeft.value and 0 or (window.width - x_bound))
	local y = (vsy - my)/scale - window.y - panelY

	mouseOverPanel = window.shown and options.visible.value and x >= 0 and x < x_bound and y >= 0 and y < panelHeight
	if contentHeight > panelHeight then
		window:SetStyle("bar", "pointer-events", (shift or ctrl or alt) and "none" or "auto")
	end
	if window:GetElement("bar"):IsPseudoClassSet("active") then
		ScrollTo(y/panelHeight*contentHeight - panelHeight/2)
	end

	local iconTooltip
	if mouseOverPanel and options.show_tooltips.value then
		local width = (fontsize+3)*10/16
		local key = (x >= x_cpu and x < x_cpu + width and "cpuTooltip") or (x >= x_ping and x < x_ping + width and "pingTooltip")
		for i = 1, key and #iconEntities or 0 do
			local iconY = iconEntities[i].iconY - scrollPos
			if y >= iconY and y < iconY + fontsize + 3 then
				iconTooltip = iconEntities[i][key]
				break
			end
		end
	end
	window:SetTooltip("player-list", iconTooltip or specTooltip)
	window.passClicks = mouseOverPanel and (iconTooltip or
		(not (shift or ctrl or alt or mmb or rmb) and (specTooltip or meta))) and true or false
end

UpdateBackground = function()
	local color = RmlWindow.ToColor({1,1,1,options.backgroundOpacity.value})
	window:SetStyle("background", "image-color", color)
	window:SetStyle("bar", "image-color", color)
end

ToggleVisibility = function()
	window:SetStyle("panel", "display", options.visible.value and "block" or "none")
end

SetupPlayerNames = function()
	entities = {}
	teams = {}
	allyTeams = {}
	allyTeamEntities = {}
	
	specTeam = {roster = {}}
	playerTeamStatsCache = {}
	finishedUnits = {}

	fontsize = options.text_height.value
	contentRml = {}
	shareButtons = {}
	iconEntities = {}
	elementCount = 0
	contentHeight = LABEL_HEIGHT
	
	local playerlist = Spring.GetPlayerList()
	local teamsSorted = Spring.GetTeamList()
	local allyTeamsSorted = Spring.GetAllyTeamList()
	
	-- register any AIs as entities, assign teams to allyTeams
	for i=1,#teamsSorted do
		local teamID = teamsSorted[i]
		if teamID ~= Spring.GetGaiaTeamID() then
			teams[teamID] = teams[teamID] or {roster = {}}
			local _,leader,isDead,isAI,_,allyTeamID = Spring.GetTeamInfo(teamID, false)
			if isAI then
				local _, name, _, shortName = Spring.GetAIInfo(teamID)
				if not IsMission then
					name = '<'.. name ..'> '.. shortName
				end
				local entityID = #entities + 1
				entities[entityID] = {name = name, teamID = teamID, isAI = true}
				local index = #teams[teamID].roster + 1
				teams[teamID].roster[index] = entities[entityID]
				teams[teamID].isPlaying = true
			end
			teams[teamID].leader = leader
			allyTeams[allyTeamID] = allyTeams[allyTeamID] or {}
			allyTeams[allyTeamID][#allyTeams[allyTeamID]+1] = teamID
			if isDead then
				teams[teamID].isDead = true
			end
		end --if teamID ~= Spring.GetGaiaTeamID()
	end --for each team

	-- go through all players, register as entities, assign to teams
	for i=1, #playerlist do
		local playerID = playerlist[i]
		local name,active,spectator,teamID,allyTeamID,pingTime,cpuUsage,country,_,customKeys = Spring.GetPlayerInfo(playerID)
		local clan, faction, elo, rank
		if customKeys then
			clan = customKeys.clan
			faction = customKeys.faction
			elo = tonumber(customKeys.elo)
			rank = customKeys.icon
		end

		if teamID == 0 and not spectator then
			teamZeroPlayers[playerID] = true
		end
		if teamID ~= 0 or teamZeroPlayers[playerID] then
			local entityID = #entities + 1
			entities[entityID] = {
				playerID = playerID,
				name = name,
				isActive = active,
				isSpec = spectator,
				teamID = teamID,
				pingTime = pingTime,
				cpuUsage = cpuUsage,
				country = country,
				rank = rank,
				clan = clan,
				faction = faction,
				elo = elo,
			}
			local index = #teams[teamID].roster + 1
			teams[teamID].roster[index] = entities[entityID]
			if not (spectator or (not active and Spring.GetGameSeconds() > 0.1 and cpuUsage < 1)) then
				teams[teamID].isPlaying = true
			end
		end
		if spectator and active then
			specTeam.roster[#(specTeam.roster) + 1] = {
				playerID = playerID,
				name = name,
				isActive = active,
				isSpec = spectator,
				teamID = teamID,
				pingTime = pingTime,
				cpuUsage = cpuUsage,
				country = country,
				rank = rank,
				clan = clan,
				faction = faction,
				elo = elo,
			}
		end
	end

	list_size = options.list_size.value or 3
	if not (localTeam ~= 0 or teamZeroPlayers[myID]) then
		if list_size == 1 then list_size = 0 end
		if list_size == 2 then list_size = 3 end
	end

	-- sort each playerteam's roster: self first, then by elo
	for _,team in pairs(teams) do
		table.sort (team.roster, function(a,b)
				if (localTeam ~= 0 or teamZeroPlayers[myID]) and (a.playerID == myID) ~= (b.playerID == myID) then
					return a.playerID == myID
				end
				if not a.elo then
					return false
				end
				if not b.elo then
					return true
				end
				return a.elo > b.elo
			end
		)
	end

	-- sort each allyteam's list of playerteams:
	-- own pteam first, then by elo of the first player on the pteam, and alphabetically otherwise
	-- dead pteams (even your own) come after alive pteams
	-- dead pteams whose first player is speccing come before dead pteams whose first player is gone
	for i=1,#allyTeamsSorted do  -- for every ally team
		local allyTeamID = allyTeamsSorted[i]
		if allyTeams[allyTeamID] then
			table.sort(allyTeams[allyTeamID],
				function(a,b)
					if not teams[a] or not teams[b] then
						Spring.Echo('<ChiliDeluxePlayerlist> Critical Error #1!')
						return a > b
					else
						if (teams[a].isDead or not teams[a].isPlaying) and not (teams[b].isDead or not teams[b].isPlaying) then
							return false
						end
						if (teams[b].isDead or not teams[b].isPlaying) and not (teams[a].isDead or not teams[a].isPlaying) then
							return true
						end
						if (teams[a].isDead or not teams[a].isPlaying) and (teams[b].isDead or not teams[b].isPlaying) then
							local aActive = teams[a].roster and teams[a].roster[1] and teams[a].roster[1].isActive
							local bActive = teams[b].roster and teams[b].roster[1] and teams[b].roster[1].isActive
							if aActive and not bActive then
								return true
							end
							if bActive and not aActive then
								return false
							end
						end
					if (localTeam ~= 0 or teamZeroPlayers[myID]) and (a == localTeam) ~= (b == localTeam) then
						return a == localTeam
					end
					local aElo = teams[a].roster and teams[a].roster[1] and teams[a].roster[1].elo
					local bElo = teams[b].roster and teams[b].roster[1] and teams[b].roster[1].elo
					if aElo and bElo then
						return aElo > bElo
					end
					return a > b
				end
			end
			)
		end
	end
	
	-- if we haven't ever done so before, build the ally team sort order
	-- ally teams are sorted by total elo, so larger teams will be above smaller teams
	-- ally team sort order is determined at the very start, and doesn't change even if
	-- the team composition changes (except that dead teams will fall to the bottom)
	--
	-- while we're at it, determine whether or not to show the ally team summary lines
	--
	if #allyTeamOrderRank == 0 then
		for i=1,#allyTeamsSorted do  -- for every ally team
			local allyTeamID = allyTeamsSorted[i]
			allyTeamOrderRank[allyTeamID] = 0
			if allyTeams[allyTeamID] then
				if #allyTeams[allyTeamID] > 2 then existsVeryBigTeam = true end
				if #allyTeams[allyTeamID] > 1 then numBigTeams = numBigTeams + 1 end
				for j=1,#allyTeams[allyTeamID] do  -- for every player team on the ally team
					local teamID = allyTeams[allyTeamID][j]
					if teams[teamID] and teams[teamID].roster then
						for k=1,#teams[teamID].roster do -- for every player on the player team
							if teams[teamID].roster[k].elo then allyTeamOrderRank[allyTeamID] = allyTeamOrderRank[allyTeamID] + teams[teamID].roster[k].elo end
						end
					end
				end
			end
		end
	end

	-- find out which ally teams are dead
	allyTeamsDead = {}
	for i=1,#allyTeamsSorted do  -- for every ally team
		local allyTeamID = allyTeamsSorted[i]
		allyTeamsDead[allyTeamID] = true
		if allyTeams[allyTeamID] then
			for j=1,#allyTeams[allyTeamID] do  -- for every player team on the ally team
				local teamID = allyTeams[allyTeamID][j]
				if teams[teamID] and not (teams[teamID].isDead or not teams[teamID].isPlaying) then
					allyTeamsDead[allyTeamID] = nil
				end
			end
		end
	end

	-- sort allyteams: own at top, others in order by total elo, dead teams at bottom
	table.sort(allyTeamsSorted, function(a,b)
			if allyTeamsDead[a] and not allyTeamsDead[b] then return false end
			if allyTeamsDead[b] and not allyTeamsDead[a] then return true end
			if allyTeamsDead[b] and allyTeamsDead[a] and allyTeams[a] and allyTeams[b] then
				local teamIDa = allyTeams[a][1]
				local teamIDb = allyTeams[b][1]
				if teamIDa and teamIDb and teams[teamIDa].roster and teams[teamIDb].roster and teams[teamIDa].roster[1] and teams[teamIDb].roster[1]  then
					if teams[teamIDa].roster[1].isActive and not teams[teamIDb].roster[1].isActive then return true end
					if teams[teamIDb].roster[1].isActive and not teams[teamIDa].roster[1].isActive then return false end
				end
			end
			if (localTeam ~= 0 or teamZeroPlayers[myID]) and (a == localAlliance) ~= (b == localAlliance) then
				return a == localAlliance
			end
			return allyTeamOrderRank[a] > allyTeamOrderRank[b]
		end
	)

	-- sort the specteam
	table.sort(specTeam.roster, function(a,b)
		return a.name:lower() < b.name:lower()
	end)

	row = 0
	AddTableHeaders()
	row = row + 1

	-- add the team summaries
	if options.showSummaries.value and (existsVeryBigTeam or numBigTeams > 2) then
		AddAllAllyTeamSummaries(allyTeamsSorted)
		row = row + 0.5
	end

	-- add the player entities
	if list_size ~= 0 then
		for i=1,#allyTeamsSorted do  -- for every ally team
			local allyTeamID = allyTeamsSorted[i]
			if allyTeams[allyTeamID] and (list_size >= 3 or allyTeamID == localAlliance) then
				for j=1,#allyTeams[allyTeamID] do  -- for every player team on the ally team
					local teamID = allyTeams[allyTeamID][j]
					if teams[teamID] and teams[teamID].roster and (list_size >= 2 or teamID == localTeam) then
						for k=1,#teams[teamID].roster do -- for every player on the player team
							AddEntity(teams[teamID].roster[k], teamID, allyTeamID)
						end
					end
				end
				if existsVeryBigTeam or numBigTeams > 1 then row = row + 0.35 end
			end
		end
	end

	-- add the spectator entities
	if list_size == 4 and #specTeam.roster ~= 0 then
		for k=1,#specTeam.roster do
			AddEntity(specTeam.roster[k], -1, -1)
		end
	end
	MakeSpecTooltip()

	window:SetRml("content", table.concat(contentRml))
	for i=1,#shareButtons do
		local button = shareButtons[i]
		window:OnClick(button.id, function()
			if IsDoubleClick() then
				ShareUnits(button.playerName, button.teamID)
			end
		end)
		if options.show_tooltips.value then
			window:SetTooltip(button.id, 'Double click to share selected units to ' .. button.playerName)
		end
	end
	window:SetStyle("content", "font-size", fontsize .. "dp")
	AlignScrollPanel()
end

SetupScrollPanel = function ()
	window:SetStyle("panel", "width", x_bound .. "dp")
	window:SetStyle("panel", "left", options.alignToLeft.value and "0dp" or "auto")
	window:SetStyle("panel", "right", options.alignToLeft.value and "auto" or "0dp")
	scrollPos = 0
	SetupPlayerNames()
end

SetupPanels = function ()
	showWins = CheckShowWins()
	CalculateWidths()

	local width = math.max(x_bound, lastChosenSizeX)
	local x = options.alignToLeft.value and window.x or (window.x + window.width - width)
	window.minWidth = x_bound
	window:SetPos(x, window.y, width, window.height)
	lastSizeX = width

	SetupScrollPanel()
end

local function UpdatePlayers()
	if not amSpec then
		local _,_,amNowSpec = Spring.GetPlayerInfo(myID, false)
		if amNowSpec then
			amSpec = amNowSpec
			SetupPanels()
			return
		end
	end
	SetupPlayerNames()
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function widget:Update(s)
	-- The saved options come after Initialize, and each one that changes the width would lose the saved size.
	if savedGeometry then
		window:SetPos(savedGeometry[1], savedGeometry[2], savedGeometry[3], savedGeometry[4])
		savedGeometry = nil
		lastChosenSizeX = window.width
		lastSizeX = window.width
		lastSizeY = window.height
		AlignScrollPanel()
	end
	if playersChanged then
		playersChanged = false
		UpdatePlayers()
	end
	UpdateMouse()

	timer = timer + s
	if timer > UPDATE_FREQUENCY then
		timer = 0
		if (lastSizeX ~= window.width or lastSizeY ~= window.height) then --//if user resize the player-list
			AlignScrollPanel()
			lastChosenSizeX = window.width
			lastSizeX = window.width
			lastSizeY = window.height
		else
			if not options.visible.value then return end --//don't update when window is hidden
			if showWins ~= CheckShowWins() then
				SetupPanels()
			end
			UpdatePlayerInfo()
		end
	end
end

function widget:MouseWheel(up, value)
	if options.mousewheel.value and mouseOverPanel and contentHeight > panelHeight then
		ScrollTo(scrollPos - value*WHEEL_STEP)
		return true
	end
	return false
end

-- One resign or merge causes several of these, so the list is only rebuilt in the next Update.
-- By then GetTeamInfo also knows that a team is dead, which it does not inside TeamDied.
local function PlayersChanged()
	playersChanged = true
end

function widget:PlayerChanged(playerID)
	PlayersChanged()
end

function widget:PlayerAdded(playerID)
	PlayersChanged()
end

function widget:PlayerRemoved(playerID)
	PlayersChanged()
end

function widget:TeamDied(teamID)
	PlayersChanged()
end

function widget:TeamChanged(teamID)
	PlayersChanged()
end

function widget:GameStart()
	SetupPanels()
end

-----------------------------------------------------------------------
-- we need both UnitCreated and UnitFinished because mobiles and static defense aren't treated the same >:<
function widget:UnitCreated(unitID, unitDefID, unitTeam)
	local unarmed = UnitDefs[unitDefID].springCategories.unarmed
	if UnitDefs[unitDefID].isImmobile and not unarmed then -- is static-d
		ProcessUnit(unitID, unitDefID, unitTeam)
	end
end

function widget:UnitFinished(unitID, unitDefID, unitTeam)
	local unarmed = UnitDefs[unitDefID].springCategories.unarmed
	if not UnitDefs[unitDefID].isImmobile and (not finishedUnits[unitID]) then -- mobile unit
		ProcessUnit(unitID, unitDefID, unitTeam)
	end
end

function widget:UnitDestroyed(unitID, unitDefID, unitTeam)
	local unarmed = UnitDefs[unitDefID].springCategories.unarmed
	if not UnitDefs[unitDefID].isImmobile then -- mobile unit
		if finishedUnits[unitID] then
			ProcessUnit(unitID, unitDefID, unitTeam, true)
		end
	elseif not unarmed then	-- static defense
		ProcessUnit(unitID, unitDefID, unitTeam, true)
	end
end

function widget:UnitGiven(unitID, unitDefID, newTeamID, teamID)
	-- doing this twice is a bit inefficient but bah
	ProcessUnit(unitID, unitDefID, teamID, true)
	ProcessUnit(unitID, unitDefID, newTeamID)
end

-----------------------------------------------------------------------

function widget:Initialize()
	showWins = CheckShowWins()
	CalculateWidths()
	window = RmlWindow.New(widget, {
		name = "Player List", -- NB: needs to be this exact name for HUD preset playerlist handling
		document = "LuaUI/Widgets/rmlui/deluxeplayerlist.rml",
		right = 0,
		bottom = 0,
		width = x_bound,
		height = 150,
		minWidth = x_bound,
		minHeight = 50,
		dockable = true,
		tweakDraggable = true,
		tweakResizable = true,
		optionsPath = options_path,
	})
	if not window then
		widgetHandler:RemoveWidget()
		return
	end
	if WG.Docking_GetWindowSettings and WG.Docking_GetWindowSettings(window.name) then
		savedGeometry = {WG.Docking_GetWindowSettings(window.name)}
	end
	lastSizeX = window.width
	lastSizeY = window.height

	SetupScrollPanel()
	UpdateBackground()
	ToggleVisibility()
	window:Show()

	Spring.SendCommands({"info 0"})
	self:LocalColorRegister()
end

function widget:Shutdown()
	self:LocalColorUnregister()
end

function widget:LocalColorRegister()
	if WG.LocalColor and WG.LocalColor.RegisterListener then
		WG.LocalColor.RegisterListener(widget:GetInfo().name, SetupPlayerNames)
	end
end

function widget:LocalColorUnregister()
	if WG.LocalColor and WG.LocalColor.UnregisterListener then
		WG.LocalColor.UnregisterListener(widget:GetInfo().name)
	end
end
