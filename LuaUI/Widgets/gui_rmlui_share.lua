function widget:GetInfo()
	return {
		name     = "RmlUi Share menu",
		desc     = "FPS style (whole screen, hold to show) player list with comsharing UI (RmlUi version of Chili Share menu)",
		author   = "Commshare by Shaman, Playerlist by DeinFreund, Sparkezel",
		date     = "12-3-2016",
		license  = "PD",
		layer    = 2000,
		enabled  = false,
		replaces = "Chili Share menu v1.24",
	}
end

local RmlWindow = VFS.Include("LuaUI/Headers/rmlui/window.lua")

local unitCategoryDefs = VFS.Include("LuaRules/Configs/unit_category.lua")
VFS.Include("LuaRules/Configs/constants.lua")

local MIN_STORAGE = 0.5
local INVITE_TIMEOUT = 60 -- frames without an update from the gadget

local TITLE_SIZE = 25
local TITLE_FONT_SIZE = 21
local ROW_HEIGHT = 64
local NAME_FONT_SIZE = 19
local NAME_WIDTH = 124
local WHR_WIDTH = 35
local SPECTATORS = 100 -- in place of an ally team ID

local window

local automergeid = -1
local subjects = {}
local invites = {}
local inviteUpdates = {}
local isBuilt = false
local wantRebuild = false
local sharemode = (Spring.GetModOptions().sharemode or "invite") == "invite"
local mySubjectID = -1
local teamZeroPlayers = {}
local playerInfo = {}
local images = {
	inviteplayer = 'LuaUI/Images/Commshare.png',
	leave = 'LuaUI/Images/epicmenu/exit.png',
	report = 'LuaUI/Images/Crystal_Clear_app_error.png',
	merge = 'LuaUI/Images/Commshare_Merge.png',
	give = 'LuaUI/Images/gift2.png',
	giftmetal = 'LuaUI/Images/ibeam.png',
	giftenergy = 'LuaUI/Images/energy.png',
}
local defaultamount = 100

local GIVE_TOOLTIP = "Give 100 %s.\nHolding ctrl will give 20.\nHolding shift will give 500.\nHolding alt will give all."
local INVITE_TOOLTIP = "Invite this player to join your squad.\nPlayers on a squad share control of units and have access to all resources each individual player would have/get normally.\nOnly invite people you trust. Use with caution!"

local Buildme
local UpdateSubjects
local SetWantRebuild

local KICK_USER = "StartKickPoll_"

local pingCpuColors = {
	'\255\0\255\0',
	'\255\178\255\0',
	'\255\255\255\0',
	'\255\255\153\0',
	'\255\255\0\0',
}

-- RGBA. Used as font color of players' WHR.
local rankColors = {
	["7"] = {1  , 0   , 1  ,  1},
	["6"] = {0  , 0.6 , 1  ,  1},
	["5"] = {0.7, 0.8 , 1  ,  1},
	["4"] = {1  , 1   , 0  ,  1},
	["3"] = {1  , 0.65, 0  ,  1},
	["2"] = {0.8, 0.4 , 0.1,  1},
	["1"] = {1  , 0   , 0  ,  1},
	["0"] = {0.5, 0.5 , 0.5,  1},
}

local function PingTimeOut(pingTime)
	local pingBucket = math.max(1, math.min(5, math.ceil(math.min(pingTime, 1) * 5)))
	if pingTime < 1 then
		return pingCpuColors[pingBucket] .. (math.floor(pingTime*1000) ..'ms')
	elseif pingTime > 999 then
		return pingCpuColors[pingBucket] .. ('' .. (math.floor(pingTime*100/60)/100)):sub(1,4) .. 'min'
	end
	--return (math.floor(pingTime*100))/100
	return pingCpuColors[pingBucket] .. ('' .. (math.floor(pingTime*100)/100)):sub(1,4) .. 's' --needed due to rounding errors.
end

options_path = 'Settings/HUD Panels/Player List'
options = {
	automation_clanmerge = {
		name = 'Auto clan merge',
		desc = 'Automatically merge with clan members.',
		type = 'bool',
		value = false,
		noHotkey = true,
	},
	fixHotkeys = {
		name  = "Fix hotkeys on start",
		type  = "bool",
		value = true,
		desc = "Fixes old hotkey issues once and then disables.",
		advanced = true,
		noHotkey = true,
	},
	enableNumWHR = {
		name  = "Show player rating",
		type  = "bool",
		value = false,
		desc = "Shows the WHR current rating of each player after their name. Uses the rating category of the current game mode (Casual or MM).",
		noHotkey = true,
		OnChange = function(self)
			SetWantRebuild()
		end,
	},
	sharemenu = {
		name = 'Show Player List',
		desc = 'Hold this button to bring up the Player List.',
		type = 'button',
		hotkey = "tab",
		OnChange = function(self)
			if isBuilt then
				UpdateSubjects()
				if wantRebuild then
					Buildme()
				end
				window:Show()
			end
		end,
		path = 'Hotkeys/Misc',
	},
}

local function deepcompare(t1,t2)
	local ty1 = type(t1)
	local ty2 = type(t2)
	if ty1 ~= ty2 then return false end
	-- non-table types can be directly compared
	if ty1 ~= 'table' and ty2 ~= 'table' then return t1 == t2 end
	for k1,v1 in pairs(t1) do
		local v2 = t2[k1]
		if v2 == nil or not deepcompare(v1,v2) then return false end
	end
	for k2 in pairs(t2) do
		if t1[k2] == nil then return false end
	end
	return true
end

--returns offensive, defensive metal value
local function getValueStats(teamID)
	local def, off = 0, 0
	for _, unitID in pairs(Spring.GetTeamUnits(teamID)) do
		local unitDefID = Spring.GetUnitDefID(unitID)
		if unitDefID then
			local metal = Spring.Utilities.GetUnitCost(unitID, unitDefID)
			local isbuilt = not select(3, Spring.GetUnitIsStunned(unitID))
			if metal and isbuilt then
				local cat = unitDefID and unitCategoryDefs[unitDefID]
				if cat == "army" then
					off = off + metal
				elseif cat == "def" then
					def = def + metal
				end
			end
		end
	end
	return off, def
end

-- returns metal income, energy income, and the filled part of the metal and energy storage
local function getEcoInfo(teamID)
	local eCurr, eStor, _, eInco = Spring.GetTeamResources(teamID, "energy")
	local mCurr, mStor, _, mInco, _, _, _, mReci = Spring.GetTeamResources(teamID, "metal")
	
	if not mCurr then
		return
	end
	
	local energyIncome = Spring.GetTeamRulesParam(teamID, "OD_energyIncome") or 0
	local energyChange = Spring.GetTeamRulesParam(teamID, "OD_energyChange") or 0
	
	-- reduce by hidden storage
	mStor = math.max(mStor - HIDDEN_STORAGE, MIN_STORAGE)
	eStor = math.max(eStor - HIDDEN_STORAGE, MIN_STORAGE)
	
	return mInco + mReci,
		eInco - math.max(0, energyChange) + energyIncome,
		mStor > 1 and math.min(1, mCurr/mStor) or 0,
		eStor > 1 and math.min(1, eCurr/eStor) or 0
end

local function FormatIncome(income)
	local color = (income < 0 and '\255\255\1\1') or '\255\1\255\1'
	if income < 1000 then
		return color .. ("%.1f"):format(income)
	end
	return color .. ("%.1fK"):format(income/1000)
end

local function FormatValue(value)
	if value < 1000 then
		return ("%.0f"):format(value)
	elseif value < 10000 then
		return ("%.1fK"):format(value/1000)
	end
	return ("%.0fK"):format(value/1000)
end

-- Use the same action set to build the row and to detect state changes.
local function GetPlayerActions(subject)
	local myPlayerID = Spring.GetMyPlayerID()
	local mySpec = Spring.GetSpectatingState()
	local myTeamID = Spring.GetMyTeamID()
	local actions = {}
	if subject.player then
		actions.battlekick = true -- Report, including spectators and myself.
	end
	if mySpec or subject.spec or subject.dead or subject.allyteam ~= Spring.GetMyAllyTeamID() then
		return actions
	end
	local teamLeader = select(2, Spring.GetTeamInfo(subject.team, false))
	if subject.player == myPlayerID then
		if sharemode and teamLeader ~= myPlayerID and #Spring.GetPlayerList(myTeamID) > 1 then
			actions.leave = true
		end
	elseif subject.ai or (subject.team == myTeamID and not sharemode) or (subject.team ~= myTeamID and subject.player == teamLeader) then
		actions.unit = true
		actions.metal = true
		actions.energy = true
		if subject.player and sharemode and subject.team ~= myTeamID then
			actions.commshare = true
		end
	elseif sharemode and subject.team == myTeamID and teamLeader == myPlayerID then
		actions.kick = true
	end
	if sharemode and subject.player and subject.player ~= myPlayerID and subject.team ~= myTeamID and invites[subject.player] then
		actions.accept = true
	end
	return actions
end

local function UpdatePlayer(subject)
	local id = "list-" .. subject.id
	local _, specFullView = Spring.GetSpectatingState()
	local active = subject.ai or subject.active
	local showEco = not subject.spec and (subject.allyteam == Spring.GetMyAllyTeamID() or specFullView)
	window:SetClass(id, "no-eco", not showEco)
	
	if showEco and active then
		local incomeM, incomeE, storedM, storedE = getEcoInfo(subject.team)
		if incomeM then
			window:SetText(id .. "-metalin", FormatIncome(incomeM))
			window:SetText(id .. "-energyin", FormatIncome(incomeE))
			window:SetStyle(id .. "-metalbar", "width", math.floor(100*storedM + 0.5) .. "%")
			window:SetStyle(id .. "-energybar", "width", math.floor(100*storedE + 0.5) .. "%")
			
			local off, def = getValueStats(subject.team)
			window:SetText(id .. "-off", FormatValue(off))
			window:SetText(id .. "-def", FormatValue(def))
		end
	end
	if subject.player then
		local pingTime = select(6, Spring.GetPlayerInfo(subject.player, false))
		window:SetText(id .. "-ping", PingTimeOut(pingTime))
	end
	local color = (active and not subject.spec and {Spring.GetTeamColor(subject.team)}) or {1, 1, 1, 1}
	window:SetStyle(id .. "-name", "color", RmlWindow.ToColor(color))
end

local function InvitePlayer(playerid)
	local name, _, _, teamID = Spring.GetPlayerInfo(playerid, false)
	local leaderID = select(2,Spring.GetTeamInfo(teamID, false))
	Spring.SendLuaRulesMsg("sharemode invite " .. playerid)
	if #Spring.GetPlayerList(teamID) > 1 and playerid == leaderID then
		Spring.SendCommands("say a:I invited " .. name .. "'s squad to a merger.")
	else
		Spring.SendCommands("say a:I invited " .. name .. " to join my squad.")
	end
end

local function MergeWithClanMembers()
	local playerID = Spring.GetMyPlayerID()
	local customKeys = select(10, Spring.GetPlayerInfo(playerID)) or {}
	local myclanShort = customKeys.clan     or ""
	local myclanLong  = customKeys.clanfull or ""
	if myclanShort ~= "" then
		local teamlist = Spring.GetTeamList(Spring.GetMyAllyTeamID())
		local clanmembers = {}
		for i=1, #teamlist do
			local players = Spring.GetPlayerList(teamlist[i],true)
			for j=1, #players do
				local customKeys = select(10, Spring.GetPlayerInfo(players[j])) or {}
				local clanShort = customKeys.clan     or ""
				local clanLong  = customKeys.clanfull or ""
				--Spring.Echo(select(1,Spring.GetPlayerInfo(players[j], false)) .. " : " .. clanLong)
				if clanLong == myclanLong and players[j] ~= Spring.GetMyPlayerID() and select(4,Spring.GetPlayerInfo(players[j], false)) ~= Spring.GetMyTeamID() then
					clanmembers[#clanmembers+1] = players[j]
				end
			end
			if #clanmembers > 0 then
				local lowestid = playerID
				local recipent = false
				for i=1, #clanmembers do
					if lowestid > clanmembers[i] then
						recipent = true
						lowestid = clanmembers[i]
					end
				end
				if recipent == false then
					for i=1, #clanmembers do
						Spring.SendLuaRulesMsg("sharemode invite " .. clanmembers[i])
					end
				else
					automergeid = lowestid
				end
			end
		end
	end
end

local function LeaveMySquad()
	local leader = select(2,Spring.GetTeamInfo(Spring.GetMyTeamID(), false))
	local name = select(1,Spring.GetPlayerInfo(leader, false))
	Spring.SendCommands("say a: I left " .. name .. "'s squad.")
	Spring.SendLuaRulesMsg("sharemode unmerge")
end

local function AcceptInvite(playerid)
	Spring.SendLuaRulesMsg("sharemode accept " .. playerid)
end

local function KickPlayer(playerid)
	Spring.SendCommands("say a: I kicked " .. select(1,Spring.GetPlayerInfo(playerid, false)) .. " from my squad.")
	Spring.SendLuaRulesMsg("sharemode kick " .. playerid)
end

local function HandleKickMessage(msg)
	if string.find(msg, KICK_USER) ~= 1 then
		return
	end
	Spring.SendCommands("say !poll kick " .. msg:sub(#KICK_USER + 1))
end

local function ReportPlayer(subject)
	local extraText = ""
	local isSpec = select(3, Spring.GetPlayerInfo(subject.player, false))
	extraText = extraText .. ((isSpec and "Spectator, ") or "Player, ")

	--[[ Somewhat obsolete given the direct link to battle gives all that info,
	     but let it hang around in case we discover cases where it doesn't ]]
	local utils = Spring.Utilities
	local gametype = utils.Gametype
	if gametype.isCoop() then
		local humans = #(Spring.GetTeamList(0) or {})
		extraText = extraText .. humans .. " vs " .. (gametype.isChickens() and "Chickens" or "Bots")
	elseif gametype.isTeamFFA() then
		local playerCount = #Spring.GetTeamList() - 1 -- ignore gaia
		extraText = extraText .. playerCount .. "-man, " .. utils.GetTeamCount() .. "-way Team FFA"
	elseif gametype.isFFA() then
		extraText = extraText .. utils.GetTeamCount() .. "-way FFA"
	else
		local teamCountFirst = #(Spring.GetTeamList(0) or {}) -- fixme: technically the teams dont need to be 0 and 1
		local teamCountSecond = #(Spring.GetTeamList(1) or {})
		extraText = extraText .. teamCountFirst .. "v" .. teamCountSecond
	end
	extraText = extraText .. " on " .. Game.mapName

	local gameID = Spring.GetGameRulesParam("GameID")
	if gameID then
		extraText = extraText .. " https://zero-k.info/Battles/EngineDetail/" .. gameID
	end

	local seconds = math.floor(Spring.GetGameFrame()/30)
	local minutes = math.floor(seconds/60)
	extraText = extraText .. " at " .. string.format("%d:%02d", minutes, seconds - 60*minutes)
	Spring.SendLuaMenuMsg("reportUser;" .. subject.name .. ";" .. extraText)
end

local function GiveUnit(target)
	local num = Spring.GetSelectedUnitsCount()
	if num == 0 then
		--Spring.Echo("game_message: You should probably select some units first before you try to give some away.")
		--TODO: Remove this, grey out button.
		return
	end
	local playerslist = Spring.GetPlayerList(target)
	local units = "units"
	if num == 1 then
		units = "unit"
	end
	local _, leader, _, isAI = Spring.GetTeamInfo(target, false)
	local name = select(1,Spring.GetPlayerInfo(leader, false))
	if isAI then
		name = select(2,Spring.GetAIInfo(target))
	end
	if #playerslist > 1 then
		name = name .. "'s squad"
	end
	Spring.SendCommands("say a: I gave " .. num .. " " .. units .. " to " .. name .. ".")
	Spring.ShareResources(target,"units")
end

local function GiveResource(target,kind)
	local mod -- 20, 500 or all
	local alt,ctrl,_,shift = Spring.GetModKeyState()
	if alt then mod = "all"
	elseif ctrl then mod = defaultamount/5
	elseif shift then mod = defaultamount*5
	else mod = defaultamount end
	local _, leader, _, isAI = Spring.GetTeamInfo(target, false)
	local name = select(1,Spring.GetPlayerInfo(leader, false))
	if isAI then
		name = select(2,Spring.GetAIInfo(target))
	end
	local playerslist = Spring.GetPlayerList(target,true)
	if #playerslist > 1 then
		name = name .. "'s squad"
	end
	local num = 0
	local currentResourceValue = Spring.GetTeamResources(select(1,Spring.GetMyTeamID(),kind))
	if mod == "all" then
		num = currentResourceValue
	elseif mod ~= nil then
		num = math.min(mod, currentResourceValue)
	else
		return
	end
	Spring.SendCommands("say a: I gave " .. math.floor(num) .. " " .. kind .. " to " .. name .. ".")
	Spring.ShareResources(target,kind,num)
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local function ImageRml(class, file)
	if not VFS.FileExists(file) then
		return ""
	end
	return ('<texture class="%s" src="%s"/>'):format(class, RmlWindow.Escape(file))
end

local rowTooltips = {} -- of the list that is being built

local function ButtonRml(id, class, image, padding, tooltip)
	rowTooltips[id] = tooltip
	return ('<button id="%s" class="zk-button %s"><texture class="pad%d" src="%s"/></button>'):format(
		id, class, padding, image)
end

-- Shows its tooltip and lets clicks through.
local function InfoRml(id, class, tooltip, content)
	rowTooltips[id] = tooltip
	return ('<div id="%s" class="zk-pass-clicks %s">%s</div>'):format(id, class, content or "")
end

local function GetEcoRml(id)
	return InfoRml(id .. "-offense", "eco off", "This player's offensive units", '<texture src="LuaUI/Images/commands/Bold/attack.png"/><div id="' .. id .. '-off"></div>')
		.. InfoRml(id .. "-defence", "eco def", "This player's defence", '<texture src="LuaUI/Images/commands/Bold/guard.png"/><div id="' .. id .. '-def"></div>')
		.. '<div class="right">'
		.. InfoRml(id .. "-metalstored", "eco zk-progressbar metalbar", "Your ally's metal.", '<div class="zk-progressbar-fill" id="' .. id .. '-metalbar"></div>')
		.. InfoRml(id .. "-energystored", "eco zk-progressbar energybar", "Your ally's energy.", '<div class="zk-progressbar-fill" id="' .. id .. '-energybar"></div>')
		.. InfoRml(id .. "-metalin", "eco metalin", "Your ally's metal income.")
		.. InfoRml(id .. "-energyin", "eco energyin", "Your ally's energy income.")
		.. '</div>'
end

local function GetNameFontSize(name)
	local size = NAME_FONT_SIZE
	while size > 1 and WG.GetFont(size):GetTextWidth(name) > NAME_WIDTH do
		size = size - 1
	end
	return size
end

local function GetPlayerRml(subject)
	local id = "list-" .. subject.id
	local actions = subject.actions
	local rml = {}
	local function Add(text)
		rml[#rml + 1] = text
	end
	
	local icon, elo, badges, clan, avatar, faction
	if subject.player then
		local pdata = select(10, Spring.GetPlayerInfo(subject.player))
		icon = pdata.icon
		elo = pdata.elo
		badges = pdata.badges
		clan = pdata.clan
		avatar = pdata.avatar
		faction = pdata.faction
	end
	local info = playerInfo[subject.name]
	if info then
		clan = info.clan
		icon = info.icon
		badges = info.badges
		avatar = info.avatar
		faction = info.faction
	end

	-- approximate known bots skill (FIXME: bots should probably have their own distinct icon, and chickens another)
	if subject.ai then
		local name = string.lower(subject.name)
		icon = "0_0" -- >mfw unknown bot
		if string.match(name, "chicken") then icon = "7_1" end
		if string.match(name, "circuit") then icon = "7_3" end
		if string.match(name, "kgb") then icon = "6_5" end
		if string.match(name, "csi") then icon = "5_4" end
		if string.match(name, "cai") then icon = "3_2" end
	end

	avatar = (avatar or "clogger") .. ".png"
	if VFS.FileExists("unitpics/" .. avatar, VFS.GAME) then
		Add(ImageRml("avatar", "unitpics/" .. avatar))
	else
		Add(ImageRml("avatar", "LuaUI/Configs/Avatars/" .. avatar))
	end
	local badgeCount = 0
	for badge in (badges or ""):gmatch("[^,]+") do
		if badgeCount < 2 then
			badgeCount = badgeCount + 1
			Add(InfoRml(id .. "-badge" .. badgeCount, "badge badge" .. badgeCount, "A special award",
				ImageRml("badge-image", "LuaUI/Images/badges/" .. badge .. ".png")))
		end
	end
	if clan and clan ~= "" then
		Add(ImageRml("clan", "LuaUI/Configs/Clans/" .. clan .. ".png"))
	elseif faction and faction ~= "" then
		Add(ImageRml("clan", "LuaUI/Configs/Factions/" .. faction .. ".png"))
	end
	Add(ImageRml("rank", "LuaUI/Images/LobbyRanks/" .. (icon or "0_0") .. ".png"))
	
	local nameSize = GetNameFontSize(subject.name)
	local nameY = 13 + (NAME_FONT_SIZE - nameSize)/3 - 0.27*nameSize -- texts start lower in a line than in Chili
	Add(('<div class="name" id="%s-name" style="top: %.1fdp; font-size: %ddp;">%s</div>'):format(
		id, nameY, nameSize, RmlWindow.ToRml(subject.name)))
	if options.enableNumWHR.value and elo then
		rowTooltips[id .. "-rating"] = "WHR Current Rating"
		Add(('<div class="rating zk-pass-clicks" id="%s-rating" style="top: %.1fdp; color: %s;">%s</div>'):format(
			id, 10 + (NAME_FONT_SIZE - nameSize)/3, RmlWindow.ToColor((icon and rankColors[icon:sub(3,3)]) or {1,1,1,1}), RmlWindow.ToRml(elo)))
	end
	
	if not subject.spec then
		Add(GetEcoRml(id))
	end
	
	if actions.unit then
		Add(ButtonRml(id .. "-unit", "unit", images.give, 5, "Give selected units."))
		Add(ButtonRml(id .. "-metal", "metal", images.giftmetal, 2, GIVE_TOOLTIP:format("metal")))
		Add(ButtonRml(id .. "-energy", "energy", images.giftenergy, 1, GIVE_TOOLTIP:format("energy")))
	end
	if actions.accept then
		Add(ButtonRml(id .. "-accept", "squad", images.merge, 1, "Click this to accept this player's invite!"))
	elseif actions.commshare then
		Add(ButtonRml(id .. "-invite", "squad", images.inviteplayer, 1, INVITE_TOOLTIP))
	elseif actions.kick then
		Add(ButtonRml(id .. "-kick", "squad", images.leave, 1, "Kick this player from your squad."))
	end
	if actions.leave then
		Add(ButtonRml(id .. "-leave", "leave", images.leave, 1, "Leave your squad."))
	end
	
	if subject.player then
		Add('<div class="right">')
		Add(ButtonRml(id .. "-report", "report", images.report, 2, "Report this player to moderators."))
		Add(InfoRml(id .. "-delay", "ping", "This player's network delay (ping)",
			'<texture src="LuaUI/Images/playerlist/ping.png"/><div id="' .. id .. '-ping"></div>'))
		Add('</div>')
	end
	return table.concat(rml)
end

local function AddCallbacks(subject)
	local id = "list-" .. subject.id
	window:OnClick(id .. "-unit", function() GiveUnit(subject.team) end)
	window:OnClick(id .. "-metal", function() GiveResource(subject.team, "metal") end)
	window:OnClick(id .. "-energy", function() GiveResource(subject.team, "energy") end)
	window:OnClick(id .. "-accept", function() AcceptInvite(subject.player) end)
	window:OnClick(id .. "-invite", function() InvitePlayer(subject.player) end)
	window:OnClick(id .. "-kick", function() KickPlayer(subject.player) end)
	window:OnClick(id .. "-leave", LeaveMySquad)
	window:OnClick(id .. "-report", function() ReportPlayer(subject) end)
end

local function GetSectionRml(allyTeamID, rows, x, y, width, height)
	local name = Spring.GetGameRulesParam("allyteam_long_name_" .. allyTeamID) or ("Team " .. allyTeamID)
	if allyTeamID == SPECTATORS then
		name = "Spectators"
	end
	
	local lineWidth = math.max(0, (width - WG.GetFont(TITLE_FONT_SIZE):GetTextWidth(name) - 30)/2)
	return ('<div class="section" style="left: %ddp; top: %ddp; width: %ddp; height: %ddp;">'):format(x, y, width, height)
		.. ('<div class="section-title">%s</div>'):format(RmlWindow.ToRml(name))
		.. ('<div class="zk-line" style="left: 5dp; width: %.1fdp;"></div>'):format(lineWidth)
		.. ('<div class="zk-line" style="left: %.1fdp; width: %.1fdp;"></div>'):format(width - lineWidth - 7, lineWidth + 2.5)
		.. table.concat(rows) .. '</div>'
end

function Buildme()
	local whrWidth = options.enableNumWHR.value and WHR_WIDTH or 0
	local windowWidth = 768 + 2*whrWidth
	local sectionWidth = 359 + whrWidth
	
	local rows = {}
	local lastAllyTeam = 0
	for _, subject in ipairs(subjects) do
		lastAllyTeam = subject.allyteam
		rows[lastAllyTeam] = rows[lastAllyTeam] or {}
		local allyRows = rows[lastAllyTeam]
		allyRows[#allyRows + 1] = ('<div class="player" id="list-%d" style="top: %ddp;">%s</div>'):format(
			subject.id, TITLE_SIZE + 10 + #allyRows*ROW_HEIGHT, GetPlayerRml(subject))
	end
	
	local sections = {}
	local heightOffset = 0
	local XOffset = 0
	local nextHeightOffset = 0
	for _, subject in ipairs(subjects) do
		local allyTeamID = subject.allyteam
		if rows[allyTeamID] then
			local height = TITLE_SIZE + #rows[allyTeamID]*ROW_HEIGHT + 20
			if allyTeamID >= lastAllyTeam and XOffset < 1 then
				XOffset = windowWidth/2 - sectionWidth/2 - 10
			end
			sections[#sections + 1] = GetSectionRml(allyTeamID, rows[allyTeamID], XOffset, heightOffset, sectionWidth, height)
			rows[allyTeamID] = nil
			XOffset = XOffset + sectionWidth + 20
			nextHeightOffset = math.max(heightOffset + height + 10, nextHeightOffset)
			if XOffset + sectionWidth > windowWidth then
				XOffset = 0
				heightOffset = nextHeightOffset
			end
		end
	end
	
	local screenWidth, screenHeight = Spring.GetViewGeometry()
	local windowHeight = math.min(screenHeight - 100, heightOffset + 60)
	window:SetPos((screenWidth - windowWidth)/2, (screenHeight - windowHeight)/2, windowWidth, windowHeight)
	window.pressedId = nil -- a row may now belong to another player
	window:SetRml("list", table.concat(sections))
	for id, tooltip in pairs(rowTooltips) do
		window:SetTooltip(id, tooltip)
	end
	rowTooltips = {}
	window:SetStyle("list", "height", (heightOffset - 10) .. "dp")
	window:SetClass("list", "ratings", options.enableNumWHR.value)
	-- Only a list that can scroll catches the mouse between its buttons.
	window:SetClass("scroll", "scrolls", windowHeight < heightOffset + 60)
	
	for _, subject in ipairs(subjects) do
		AddCallbacks(subject)
		UpdatePlayer(subject)
	end
	isBuilt = true
	wantRebuild = false
end

function SetWantRebuild()
	if mySubjectID < 0 then
		return
	end
	if window.visible or not isBuilt then
		Buildme()
	else
		wantRebuild = true
	end
end

local function UpdateInviteTable()
	local myPlayerID = Spring.GetMyPlayerID()
	local frame = Spring.GetGameFrame()
	invites = {}
	for i=1,(Spring.GetPlayerRulesParam(myPlayerID, "commshare_invitecount") or 0) do
		local playerID = Spring.GetPlayerRulesParam(myPlayerID, "commshare_invite_"..i.."_id")
		local timeleft = Spring.GetPlayerRulesParam(myPlayerID, "commshare_invite_"..i.."_timeleft") or 0
		if playerID and timeleft > 1 then
			-- A closed invite keeps its last time.
			local update = inviteUpdates[playerID]
			if not update or update.timeleft ~= timeleft then
				update = {timeleft = timeleft, frame = frame}
				inviteUpdates[playerID] = update
			end
			if frame - update.frame < INVITE_TIMEOUT then
				invites[playerID] = true
				if playerID == automergeid then
					AcceptInvite(playerID)
				end
			end
		end
	end
end

local function EloComparator(subject1, subject2)
	if (not subject2.player and not subject1.player) then return subject1.id > subject2.id end
	if (not subject2.player) then return true end
	if (not subject1.player) then return false end
	local elo1 = tonumber(select(10,Spring.GetPlayerInfo(subject1.player)).elo)
	local elo2 = tonumber(select(10,Spring.GetPlayerInfo(subject2.player)).elo)
	if (not elo2 and not elo1) then return subject1.id > subject2.id end
	if (not elo2) then return true end
	if (not elo1) then return false end
	return elo1 > elo2
end

local function UpdateAllyTeam(allyTeam)
	local temp = {}
	local nonSpecs = false
	for _, teamID in ipairs(Spring.GetTeamList(allyTeam)) do
		local _, leader, dead, ai = Spring.GetTeamInfo(teamID, false)
		if (ai) then
			temp[#temp + 1] = {id = #temp + 1, team = teamID, ai = true, name = select(2, Spring.GetAIInfo(teamID)), allyteam = allyTeam, dead = dead}
			nonSpecs = true
		else
			for _, playerID in ipairs(Spring.GetPlayerList(teamID)) do
				local name,active,spec = Spring.GetPlayerInfo(playerID, false)
				if playerID ~= Spring.GetMyPlayerID() and (teamID ~= 0 or teamZeroPlayers[playerID]) or not spec then
					temp[#temp + 1] = {id = #temp + 1, team = teamID, player = playerID, name = name, allyteam = allyTeam, active = active, spec = spec, dead = dead}
				end
				nonSpecs = nonSpecs or active and not spec
			end
		end
	end
	table.sort(temp, EloComparator)
	if (nonSpecs or Spring.GetGameFrame() < 1) then
		for _, subject in ipairs(temp) do
			subjects[#subjects+1] = subject
			subjects[#subjects].id = #subjects
			if (subject.player) then
				if (subject.player == Spring.GetMyPlayerID()) then
					mySubjectID = #subjects
				end
			end
		end
	end
end

function UpdateSubjects()
	mySubjectID = -1
	local oldSubjects = subjects
	subjects = {}
	UpdateAllyTeam(Spring.GetMyAllyTeamID())
	for _, allyteamID in ipairs(Spring.GetAllyTeamList()) do
		if (allyteamID ~= Spring.GetMyAllyTeamID()) then
			UpdateAllyTeam(allyteamID)
		end
	end
	for _, playerID in ipairs(Spring.GetPlayerList()) do
		local name,active,spec, teamID = Spring.GetPlayerInfo(playerID, false)
		if spec and active then
			if (playerID == Spring.GetMyPlayerID()) then
				mySubjectID = #subjects + 1
			end
			subjects[#subjects + 1] = {id = #subjects + 1, team = teamID, player = playerID, name = name, allyteam = SPECTATORS, active = active, spec = spec}
		end
	end
	for _, subject in ipairs(subjects) do
		subject.actions = GetPlayerActions(subject)
	end
	if (not deepcompare(subjects, oldSubjects) and isBuilt) then
		SetWantRebuild()
	end
end

function widget:ReceiveUserInfo(info)
	playerInfo[info.name] = info
	if isBuilt then
		UpdateSubjects()
		SetWantRebuild()
	end
end

function widget:PlayerChanged(playerID)
	if isBuilt then
		UpdateSubjects()
	end
end

function widget:ViewResize()
	if isBuilt then
		SetWantRebuild()
	end
end

local lastUpdate = -100
local dtSum = 0
local wasVisible = false
local myAllyTeamID = -1

function widget:Update(dt)
	if isBuilt and not window.visible then
		return
	end
	if window.visible then
		local showkey = string.lower(WG.crude.GetHotkey("epic_chili_share_menu_v1.24_sharemenu"))
		if not Spring.GetKeyState(Spring.GetKeyCode(showkey)) then
			window:Hide()
			wasVisible = false
			return
		end
	end
	local f = Spring.GetGameFrame()
	dtSum = dtSum + dt
	if f - lastUpdate >= 30 or dtSum >= 2 or wasVisible ~= window.visible then
		wasVisible = window.visible
		dtSum = 0
		lastUpdate = f
		UpdateInviteTable()
		UpdateSubjects()
		if not isBuilt then
			SetWantRebuild()
			if isBuilt and sharemode and options.automation_clanmerge.value
					and not Spring.GetTeamRulesParam(Spring.GetMyTeamID(), "isCommsharing") then
				MergeWithClanMembers()
			end
		elseif Spring.GetMyAllyTeamID() ~= myAllyTeamID then
			SetWantRebuild()
		end
		myAllyTeamID = Spring.GetMyAllyTeamID()
		if window.visible and mySubjectID >= 0 then
			for _, subject in ipairs(subjects) do
				UpdatePlayer(subject)
			end
		end
	end
end

function widget:RecvLuaMsg(msg)
	HandleKickMessage(msg)
end

function widget:Initialize()
	window = RmlWindow.New(widget, {
		name = "share_menu",
		document = "LuaUI/Widgets/rmlui/share.rml",
		width = 768,
		height = 666,
		dockable = false,
	})
	if not window then
		widgetHandler:RemoveWidget()
		return
	end
	
	for _, playerID in ipairs(Spring.GetPlayerList()) do
		local _,_,spec, teamID = Spring.GetPlayerInfo(playerID, false)
		if teamID == 0 and not spec then
			teamZeroPlayers[playerID] = true
		end
	end
	if options.fixHotkeys.value then
		WG.crude.SetHotkey("sharedialog","")
		options.fixHotkeys.value = false
	end
end
