function widget:GetInfo()
  return {
    name      = "RmlUi Chat Bubbles",
    desc      = "Shows chat bubbles (RmlUi version of Chili Chat Bubbles)",
    author    = "jK, Sparkezel",
    date      = "2009 & 2010",
    license   = "GNU GPL, v2 or later",
    layer     = 0,
    enabled   = false,
    replaces  = "Chili Chat Bubbles",
  }
end

include("Widgets/COFCTools/ExportUtilities.lua")

local RmlWindow = VFS.Include("LuaUI/Headers/rmlui/window.lua")

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
local GetSpectatingState = Spring.GetSpectatingState
local GetTimer = Spring.GetTimer
local DiffTimers = Spring.DiffTimers

local window -- covers the screen and lets the mouse through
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
  
  --shameful copy-paste -- TODO rewrite pattern matcher to remove this duplication
  replay_spec_to_specs = {1,1,0.5,1},
  replay_spec_to_allies = {1,1,0.5,1},
  replay_spec_to_everyone = {1,1,1,1},
}

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local vsx,vsy = 0,0

local _window_id = 0

local windows = {} -- the bubbles in the column: id, x, y, custom_timeadded, point
local needPlacement = false

--[[
local window_margin = 5
local window_width  = 400
local window_timeout = 10
--]]
--options_section = 'Interface'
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
local windows_fading = {}

local avatar_fallback = "LuaUI/Configs/Avatars/Crystal_personal.png"

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local function color2incolor(color)
	if not (color and color[1]) then
		return "\255\255\255\255"
	end
	return string.char(255, color[1]*255, color[2]*255, color[3]*255)
end

local function newWindowID()
  _window_id = _window_id + 1
  return _window_id
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

-- The height of a bubble depends on its text and is known one frame after it was added.
local function PlaceWindows()
	local heights = {}
	for i = 1, #windows do
		heights[i] = window:GetElement(windows[i].id).offset_height/(WG.uiScale or 1)
		if heights[i] == 0 then
			return
		end
	end
	needPlacement = false
	
	local margin = options.window_margin.value
	local x, y = windows[1].x, options.firstbubble_y.value
	local newestY = y
	for i = 1, #windows - 1 do
		newestY = newestY + heights[i] + margin
	end
	while #windows > 1 and newestY > vsy do -- overflow, get rid of top window
		window:RemoveElement(windows[1].id)
		newestY = newestY - heights[1] - margin
		table.remove(windows, 1)
		table.remove(heights, 1)
	end
	
	for i = 1, #windows do
		local w = windows[i]
		w.x = x
		window:SetStyle(w.id, "left", x .. "dp")
		window:SetStyle(w.id, "top", y .. "dp")
		window:SetStyle(w.id, "visibility", "visible")
		y = y + heights[i] + margin
	end
end

function widget:Update()
	local w = windows[1]
	local time_now = GetTimer()
	if (w)and(DiffTimers(time_now, w.custom_timeadded) > options.window_timeout.value) then
		table.remove(windows,1)
		windows_fading[#windows_fading+1] = w
	end

	for i = #windows_fading, 1, -1 do
		w = windows_fading[i]
		if (w.x > vsx) then
			window:RemoveElement(w.id)
			table.remove(windows_fading, i)
		else
			w.x = w.x + 10 -- this is where it moves the window off the screen
			window:SetStyle(w.id, "left", w.x .. "dp")
		end
	end

	if needPlacement and windows[1] then
		PlaceWindows()
	end
end

-- As in the engine's fonts, a dark name gets a light shadow.
local function NameToRml(name, color)
	color = (color and color[1] and color) or {1, 1, 1}
	local luminosity = 0.2126*color[1]^2.2 + 0.7152*color[2]^2.2 + 0.0722*color[3]^2.2
	local rml = RmlWindow.ToRml(color2incolor(color) .. name)
	return (luminosity < 0.2065 and '<span class="dark-name">' .. rml .. '</span>') or rml
end

-- RmlUi would split any word after a change of colour. Like Chili, split only words wider than half a line.
local function HasLongWord(text, size, width)
	for word in text:gsub("\255...", ""):gmatch("[^%s]+") do
		if 1.2*size*#word > width then
			return true
		end
	end
	return false
end

-- class is "chat", "point" or "warning". message is the text without the name.
local function PushWindow(class, color, image, nameRml, message, point)
	local width, height = options.window_width.value, options.window_height.value
	local id = "bubbles-" .. newWindowID()
	local imageSize = height - 24
	local textStyle = 'margin-left: ' .. imageSize .. 'dp; font-size: ' .. options.text_height.value .. 'dp;'
	if class == "warning" then
		textStyle = textStyle .. ' line-height: ' .. 0.9*imageSize .. 'dp;'
	end
	local long = HasLongWord(message, options.text_height.value, width - height)
	local rml = '<div class="text' .. (long and ' long' or '') .. '" style="' .. textStyle .. '">' .. nameRml .. RmlWindow.ToRml(message, true) .. '</div>'
	if VFS.FileExists(image) then
		rml = '<texture src="' .. RmlWindow.Escape(image) .. '" style="width: ' .. imageSize .. 'dp; height: ' .. imageSize .. 'dp;"/>' .. rml
	end
	window:AddElement("bubbles", id, "bubble " .. class, rml)
	window:SetStyle(id, "width", (class == "warning" and width or width - 5) .. "dp") -- the others shrink to their content
	window:SetStyle(id, "min-height", math.max(50, height) .. "dp")
	window:SetStyle(id, "image-color", RmlWindow.ToColor(color))
	
	local w = {
		id = id,
		x = vsx - width,
		custom_timeadded = GetTimer(),
		point = point,
	}
	if point then
		window:OnClick(id, function()
			SetCameraTarget(point.x, point.y, point.z, 1)
		end)
	end
	windows[#windows+1] = w
	needPlacement = true
end


-- last message
local last_type = nil
local last_a = nil
local last_b = nil
local last_c = nil
local last_timeadded = GetTimer()

-- returns true if current message is same as last one
-- TODO: graphical representation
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


function widget:AddChatMessage(msg)
	local playerID = msg.player and msg.player.id
	local type = msg.msgtype
	if not (playerID or type == 'autohost') then -- game messages
		return
	end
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

	--get avatar from "api_avatar.lua" or from server, or use the default avatar
	local image = (WG.Avatar and WG.Avatar.GetAvatar(playerName)) or avatar or avatar_fallback
	PushWindow("chat", bubbleColor, image, NameToRml(playerName .. ":", teamcolor), color2incolor(bubbleColor) .. " " .. text)
end

function widget:AddConsoleMessage(msg)
	
	if not GetSpectatingState() then
	      if (msg.source == 'spec' or msg.source == "enemy") and options.filterGlobalChat.value then
		      return
	      end
	end
	if msg.msgtype == 'other' then return end
	if msg.msgtype == 'autohost' and options.filterAutohostMsg.value then
	      return
	end
	widget:AddChatMessage(msg)
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local lastPoint = nil


function widget:AddMapPoint(player, caption, px, py, pz)

	if DuplicateMessage("point", player, caption) then
		-- update point for camera target
		local w = windows[#windows]
		if w and w.point then
			w.point.x = px
			w.point.y = py
			w.point.z = pz
		end
		return
	end

	local playerName,active,isSpec,teamID = Spring.GetPlayerInfo(player, false)
	local teamcolor = {Spring.GetTeamColor(teamID)}
	if (not active or isSpec) then
		teamcolor = {1,0,0,1}
	end
	
	local message = "\008 added point" .. (caption and (": " .. caption) or '')
	PushWindow("point", {1,0.2,0.2,1}, 'LuaUI/Images/Crystal_Clear_action_flag.png', NameToRml(playerName, teamcolor), message, {x = px, y = py, z = pz})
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

	PushWindow("warning", {1,0.5,0,1}, 'LuaUI/Images/Crystal_Clear_app_error.png', "", text)
end


function widget:TeamDied(teamID)
	local player = Spring.GetPlayerList(teamID)[1]
	-- chicken team has no players (normally)
	if player then
		local playerName = Spring.GetPlayerInfo(player, false)
		widget:AddWarning(playerName .. ' died')
	end
end

--[[
function widget:TeamChanged(teamID)
	--// ally changed
	local playerName = Spring.GetPlayerInfo(Spring.GetPlayerList(teamID)[1], false)
	widget:AddWarning(playerName .. ' allied')
end
--]]

local function SetupAITeamColor() --Copied from gui_chili_chat2_1.lua
	-- register any AIs
	-- Copied from gui_chili_crudeplayerlist.lua
	local teamsSorted = Spring.GetTeamList()
	for i=1,#teamsSorted do
		local teamID = teamsSorted[i]
		if teamID ~= Spring.GetGaiaTeamID() then
			local isAI = select(4,Spring.GetTeamInfo(teamID, false))
			if isAI then
				local name = select(2,Spring.GetAIInfo(teamID))
				colorAI[name] = {Spring.GetTeamColor(teamID)}
			end
		end --if teamID ~= Spring.GetGaiaTeamID()
	end --for each team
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

function widget:ViewResize(vsx_, vsy_)
	vsx = vsx_/(WG.uiScale or 1)
	vsy = vsy_/(WG.uiScale or 1)
	window:SetPos(0, 0, vsx, vsy)
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function widget:Initialize()
	window = RmlWindow.New(widget, {
		name = "chat_bubbles",
		document = "LuaUI/Widgets/rmlui/chatbubbles.rml",
		width = "100%",
		height = "100%",
		dockable = false,
	})
	if not window then
		widgetHandler:RemoveWidget()
		return
	end
	SetupAITeamColor()
	widget:ViewResize(Spring.Orig.GetViewGeometry())
	window:Show()
end
