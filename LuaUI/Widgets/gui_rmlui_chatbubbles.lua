function widget:GetInfo()
  return {
    name      = "RmlUi Chat Bubbles",
    desc      = "Shows Chat bubbles (RmlUi port of Chili Chat Bubbles)",
    author    = "jK",
    date      = "2009 & 2010",
    license   = "GNU GPL, v2 or later",
    layer     = 0,
    enabled   = false,
  }
end

include("Widgets/COFCTools/ExportUtilities.lua")

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
local GetSpectatingState = Spring.GetSpectatingState
local GetTimer = Spring.GetTimer
local DiffTimers = Spring.DiffTimers

local MODEL_NAME = "zk_chat_bubbles"

local rmlContext, document, dm

local colorAI = {} -- color for AI team indexed by botname

local msgTypeToColor = {
  player_to_allies = {0,1,0,1},
  player_to_player_received = {0,1,1,1},
  player_to_player_sent = {0,1,1,1},
  player_to_specs = {1,1,0.5,1},
  player_to_everyone = {1,1,1,1},

  spec_to_specs = {1,1,0.5,1},
  spec_to_allies = {1,1,0.5,1},
  spec_to_everyone = {1,1,1,1},

  replay_spec_to_specs = {1,1,0.5,1},
  replay_spec_to_allies = {1,1,0.5,1},
  replay_spec_to_everyone = {1,1,1,1},
}

local vsx,vsy = 0,0

local _bubble_id = 0

local bubbles = {} -- oldest first, [1] is removed next
local bubbles_fading = {}
local bubbles_points = {}

local model = {
  bubbles = {},
  clicked = function(ev, id)
    local p = bubbles_points[id]
    if p then
      SetCameraTarget(p.x, p.y, p.z, 1)
    end
  end,
}

options_path = 'Settings/HUD Panels/Chat/Bubbles'
options_order = {'setavatar','filterGlobalChat', 'filterAutohostMsg', 'text_height', 'window_margin', 'window_width', 'window_height', 'window_timeout', 'firstbubble_y',}
options = {
	setavatar = {
		name = 'Set An Avatar',
		desc = 'Avatar to show next to your bubble. Requires the Avatar widget',
		type = 'button',
		OnChange = function() Spring.SendCommands{"luaui enablewidget Avatars", "setavatar"} end,
		path = 'Settings/HUD Panels/Chat',
	},
	filterGlobalChat = {
		name = 'Filter Global Chat',
		desc = 'Filter out messages made in global chat',
		type = 'bool',
		value = true,
	},
	filterAutohostMsg = {
		name = 'Filter Autohost Messages',
		desc = 'Filter out messages from autohost',
		type = 'bool',
		value = true,
	},
	text_height = {
		name = 'Font Size (10-18)',
		type = 'number',
		value = 12,
		min=10,max=18,step=1,
	},
	window_margin = {
		name = 'Margin (0 - 10)',
		desc = 'Margin between bubbles',
		type = 'number',
		min = 0,
		max = 10,
		value = 0,
	},
	window_width  = {
		name = 'Width (200 - 600)',
		desc = '',
		type = 'number',
		min = 200,
		max = 600,
		value = 260,
	},
	window_height  = {
		name = 'Height 60-120',
		desc = '',
		type = 'number',
		min = 40,
		max = 120,
		value = 60,
	},

	window_timeout = {
		name = 'Timeout (5 - 50)',
		desc = '',
		type = 'number',
		min = 5,
		max = 50,
		value = 20,
	},
	firstbubble_y = {
		name = 'Screen Height of First Bubble',
		desc = 'How high up the first bubble should start on the right of the screen.',
		type = 'number',
		min = 0,
		max = 600,
		value = 120,
	},
}

local avatar_fallback = "LuaUI/Configs/Avatars/Crystal_personal.png"

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local playerNameToIDlist = {}

local function newBubbleID()
  _bubble_id = _bubble_id + 1
  return _bubble_id
end

local function SyncBubbles()
	if not dm then
		return
	end
	local t = dm:__GetTable()
	t.bubbles = bubbles
	dm:__SetDirty("bubbles")
end

local function AddBubble(data)
	data.id = newBubbleID()
	data.custom_timeadded = GetTimer()
	data.fading = false
	bubbles[#bubbles+1] = data
	local overflow = #bubbles - math.floor((vsy - options.firstbubble_y.value) / (options.window_height.value + options.window_margin.value))
	while overflow > 0 do
		table.remove(bubbles, 1)
		overflow = overflow - 1
	end
	SyncBubbles()
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function widget:Update()
	local w = bubbles[1]
	if (w) and (DiffTimers(GetTimer(), w.custom_timeadded) > options.window_timeout.value) then
		table.remove(bubbles, 1)
		w.fading = true
		w.fadetime = GetTimer()
		bubbles_fading[#bubbles_fading+1] = w
		SyncBubbles()
	end

	local removed = false
	for i = #bubbles_fading, 1, -1 do
		w = bubbles_fading[i]
		if DiffTimers(GetTimer(), w.fadetime) > 1 then
			bubbles_fading[i] = nil
			removed = true
		end
	end
	if removed then
		SyncBubbles()
	end
end

-- last message
local last_type = nil
local last_a = nil
local last_b = nil
local last_c = nil
local last_timeadded = GetTimer()

-- returns true if current message is same as last one
function DuplicateMessage(type, a, b, c)
	local samemessage = false
	if type == last_type and a == last_a and b == last_b and c == last_c then
		if DiffTimers(GetTimer(), last_timeadded) < options.window_timeout.value then
			samemessage = true
		end
	end
	if not samemessage then
		last_type = type
		last_a = a
		last_b = b
		last_c = c
		last_timeadded = GetTimer()
	end
	return samemessage
end

local function Rgba255(color)
	return string.format("rgba(%i, %i, %i, %i)",
		math.floor(color[1]*255), math.floor(color[2]*255),
		math.floor(color[3]*255), math.floor((color[4] or 1)*255))
end

local function AddChatBubble(msg)
	local playerID = msg.player and msg.player.id
	local type = msg.msgtype
	local text = msg.argument or ''

	if DuplicateMessage("chat", playerID, msg.argument, type) then
		return
	end

	local playerName,active,isSpec,teamID
	local teamcolor
	local avatar = nil
	if type == 'autohost' then
		active = false
		playerName = "Autohost"
		isSpec = true
		teamID = 0
	else
		if msg.player and msg.player.isAI then
			teamcolor = colorAI[msg.playername]
			playerName = msg.playername
			active = true
		else
			playerName,active,isSpec,teamID,allyTeamID,pingTime,cpuUsage,country,rank, customKeys  = Spring.GetPlayerInfo(playerID)
			teamcolor = {Spring.GetTeamColor(teamID)}
			if (customKeys ~= nil) and (customKeys.avatar~=nil) then
				avatar = "LuaUI/Configs/Avatars/" .. customKeys.avatar .. ".png"
			end
		end
	end

	if (not active or isSpec) then
		teamcolor = {1,1,1,0.7}
	end
	local bubbleColor = msgTypeToColor[type] or {1,1,1,1}

	if type == 'player_to_player_received' or type == 'player_to_player_sent' then
		text = "Private: " .. text
	end

	local pp = nil
	if WG.alliedCursorsPos then
		local cur = WG.alliedCursorsPos[playerID]
		if cur ~= nil then
			pp = {cur[1], cur[2], cur[3], cur[4]}
		end
	end

	AddBubble({
		avatar = ((WG.Avatar and WG.Avatar.GetAvatar(playerName)) or avatar) or avatar_fallback,
		name = playerName,
		name_color = Rgba255(teamcolor),
		text = text,
		border = Rgba255(bubbleColor),
		pp = pp,
	})
end

function widget:AddChatMessage(msg)

	if not GetSpectatingState() then
      if (msg.source == 'spec' or msg.source == "enemy") and options.filterGlobalChat.value then
	      return
      end
	end
	if msg.msgtype == 'other' then return end
	if msg.msgtype == 'autohost' and options.filterAutohostMsg.value then
      return
	end
	AddChatBubble(msg)

end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local lastPoint = nil


function widget:AddMapPoint(player, caption, px, py, pz)

	if DuplicateMessage("point", player, caption) then
		-- update point for camera target
		local w = bubbles[#bubbles]
		if w then
			local index = w.id
			bubbles_points[index].x = px
			bubbles_points[index].y = py
			bubbles_points[index].z = pz
		end
		return
	end

	local playerName,active,isSpec,teamID = Spring.GetPlayerInfo(player, false)
	local teamcolor = {Spring.GetTeamColor(teamID)}
	if (not active or isSpec) then
		teamcolor = {1,0,0,1}
	end

	local id = newBubbleID()
	bubbles_points[id] = {x = px, y = py, z = pz}

	local text = playerName .. " added point" .. (caption and (": " .. caption) or '')

	local bubble = {
		avatar = 'LuaUI/Images/Crystal_Clear_action_flag.png',
		name = playerName,
		name_color = Rgba255(teamcolor),
		text = text,
		border = Rgba255({1,0.2,0.2,1}),
		pp = nil,
	}
	bubble.custom_timeadded = GetTimer()
	bubble.fading = false
	bubbles[#bubbles+1] = bubble
	SyncBubbles()
end

function widget:MapDrawCmd(playerID, cmdType, px, py, pz, caption)
	if (cmdType == 'point') then
		widget:AddMapPoint(playerID,caption, px,py,pz)
	end
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function widget:AddWarning(text)

	if DuplicateMessage("warning", text) then return end

	AddBubble({
		avatar = 'LuaUI/Images/Crystal_Clear_app_error.png',
		name = "",
		name_color = Rgba255({1, 0.5, 0, 1}),
		text = text,
		border = Rgba255({1,0.5,0,1}),
		pp = nil,
	})
end


function widget:TeamDied(teamID)
	local player = Spring.GetPlayerList(teamID)[1]
	-- chicken team has no players (normally)
	if player then
		local playerName = Spring.GetPlayerInfo(player, false)
		widget:AddWarning(playerName .. ' died')
	end
end

function widget:PlayerChanged(playerID)
	local playerName,active,isSpec,teamID = Spring.GetPlayerInfo(playerID, false)
	local _,_,isDead = Spring.GetTeamInfo(teamID, false)
	if (isSpec) then
		if not isDead then
			widget:AddWarning(playerName .. ' resigned')
		end
	elseif (Spring.GetDrawFrame()>120) then --// skip `changed status` message flood when entering the game
		widget:AddWarning(playerName .. ' changed status')
	end
end

function widget:PlayerRemoved(playerID, reason)
	local playerName = Spring.GetPlayerInfo(playerID, false)
	if reason == 0 then
		widget:AddWarning(playerName .. ' timed out')
	elseif reason == 1 then
		widget:AddWarning(playerName .. ' quit')
	elseif reason == 2 then
		widget:AddWarning(playerName .. ' got kicked')
	else
		widget:AddWarning(playerName .. ' left (unknown reason)')
	end
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function widget:SetConfigData()
end

function widget:GetConfigData()
end

function widget:Shutdown()
	bubbles = {}
	bubbles_fading = {}
	if document then
		document:Close()
		document = nil
	end
	if rmlContext and dm then
		rmlContext:RemoveDataModel(MODEL_NAME)
		dm = nil
	end
end

function widget:ViewResize(vsx_, vsy_)
	vsx = vsx_
	vsy = vsy_
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local function SetupAITeamColor() --Copied from gui_chili_chat2_1.lua
	-- register any AIs
	local teamsSorted = Spring.GetTeamList()
	for i=1,#teamsSorted do
		local teamID = teamsSorted[i]
		if teamID ~= Spring.GetGaiaTeamID() then
			local isAI = select(4,Spring.GetTeamInfo(teamID, false))
			if isAI then
				local name = select(2,Spring.GetAIInfo(teamID))
				colorAI[name] = {Spring.GetTeamColor(teamID)}
			end
		end
	end
end

function widget:Initialize()

	if not RmlUi then
		widgetHandler:RemoveWidget(self)
		return
	end

	SetupAITeamColor()

	widget:ViewResize(Spring.GetViewGeometry())

	rmlContext = RmlUi.GetContext("shared")
	dm = rmlContext:OpenDataModel(MODEL_NAME, model)
	if not dm then
		Spring.Log(widget:GetInfo().name, LOG.ERROR, "failed to open data model")
		widgetHandler:RemoveWidget(self)
		return
	end
	document = rmlContext:LoadDocument("LuaUI/Widgets/rmlui/chatbubbles.rml", widget)
	if not document then
		Spring.Log(widget:GetInfo().name, LOG.ERROR, "failed to load document")
		widgetHandler:RemoveWidget(self)
		return
	end
	document:Show()
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
