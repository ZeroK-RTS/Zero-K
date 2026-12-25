--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function widget:GetInfo()
  return {
    name      = "RmlUi Pro Console",
    desc      = "Chat console (RmlUi version of Chili Pro Console).",
    author    = "CarRepairer, Sparkezel, moss-orbit-9f339e",
    date      = "2014-04-20",
    license   = "GNU GPL, v2 or later",
    layer     = 50,
    experimental = false,
    enabled   = false,
    replaces  = "Chili Pro Console",
  }
end

include("keysym.lua")
include("Widgets/COFCTools/ExportUtilities.lua")

local RmlWindow = VFS.Include("LuaUI/Headers/rmlui/window.lua")

-- Chat is hidden in campaign battles until the player chats, except in coop so that allies' messages show.
local missionMode = Spring.GetModOptions().singleplayercampaignbattleid and Spring.Utilities.Gametype.IsSinglePlayer()

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

-- message rules - widget stuff
--[[
each message definition can have:
	- either 1 format
	- either name + output, output containing pairs of { name = '', format = '' }
all the names are used when displaying the options

format syntax:
- #x : switch to color 'x' where 'x' can be:
	- a : ally (option)
	- e : everyone (option)
	- o : other (option)
	- s : spec (option)
	- h : highlight (option)
	- p : color of the player who sent message (dynamic)
- $var : gets replaced by msg['var'] ; interesting vars:
	- playername
	- argument	for messages, this is only the message part; for labels, this is the caption
	- msgtype	type of message as identified by parseMessage()
	- priority	as received by widget:AddConsoleLine()
	- text		full message, as received by widget:AddConsoleLine()

--]]
local MESSAGE_RULES = {
	player_to_allies = {
		name = "Player to allies message",
		output = {
			{
				name = "Only bracket in player's color, message in 'ally' color",
				format = '#p<#e$playername#p> #a$argument'
			},
			{
				name = "Playername in his color, message in 'ally' color",
				format = '#p<$playername> #a$argument',
				default = true
			},
			{
				name = "Playername and message in player's color",
				format = '#p<$playername> $argument'
			},
		}
	},
	player_to_player_received = { format = '#p*$playername* $argument' },
	player_to_player_sent = { format = '#p -> *$playername* $argument' }, -- NOTE: #p will be color of destination player!
	player_to_specs = { format = '#p<$playername> #s$argument' },
	player_to_everyone = { format = '#p<$playername> #e$argument' },

	spec_to_specs = { format = '#s[$playername] $argument' },
	spec_to_allies = { format = '#s[$playername] $argument' }, -- TODO is there a reason to differentiate spec_to_specs and spec_to_allies??
	spec_to_everyone = { format = '#s[$playername] #e$argument' },

	-- shameful copy-paste -- TODO remove this duplication
	replay_spec_to_specs = { format = '#s[$playername (replay)] $argument' },
	replay_spec_to_allies = { format = '#s[$playername (replay)] $argument' }, -- TODO is there a reason to differentiate spec_to_specs and spec_to_allies??
	replay_spec_to_everyone = { format = '#s[$playername (replay)] #e$argument' },

	label = {
		name = "Labels",
		output = {
			{
				name = "Show label text in white",
				format = '#p$playername#e added label: $argument',
				default = true
			},
			{
				name = "Show label text in 'ally' color",
				format = '#p$playername#e added label: #a$argument',
			},
			{
				name = "Show label text in the player's color",
				format = '#p$playername#e added label: #p$argument'
			},
		}
	},
	point = { format = '#p$playername#e added point.' },
	autohost = { format = '#o> $argument', noplayername = true },
	other = { format = '#o$text' }, -- no pattern... will match anything else
	game_message = { format = '#o$text' }, -- no pattern...
	game_priority_message = { format = '#e$text' }, -- no pattern...
}

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local SOUNDS = {
	ally = "sounds/talk.wav",
	label = "sounds/talk.wav",
	lobby = "sounds/beep4_decrackled.wav",
	highlight = "LuaUI/Sounds/communism/cash-register-01.wav" -- TODO find a better sound :)
}

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local HIGHLIGHT_SURROUND_SEQUENCE_1 = ' >>> '
local HIGHLIGHT_SURROUND_SEQUENCE_2 = ' <<<'
local DEDUPE_SUFFIX = 'x '

local MIN_HEIGHT = 50
local MIN_WIDTH = 300
local MAX_STORED_MESSAGES = 300

local inputsize = 25
local CONCURRENT_SOUND_GAP = 0.1 -- seconds

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local myName -- my console name

local window_console, window_chat
local consoleOpened = false

-- The three lists of lines are the elements "chat", "backchat" and "console".
local lines = {backchat = {}, console = {}} -- ids of the lines, oldest first
local lastLine = {} -- id of the newest line in each list
local fadeTracker = {} -- remaining life of the lines in "chat"
local lineCount = 0
local playerLines = {} -- lines in "backchat" of players whose cursor is known, by id: cursor, text, size

local incolor_dup
local incolor_highlight
local incolors = {} -- incolors indexed by playername + special #a/#e/#o/#s/#h colors based on config

local consoleMessages = {} -- message buffer
local chatMessages = {} -- message buffer
local highlightPattern -- currently based on player name -- TODO add configurable list of highlight patterns

local firstEnter = true --used to activate ally-chat at game start. To run once
local recentSoundTime = false -- Limit the rate at which sounds are played.

------------------------------------------------------------
-- options

options_path = "Settings/HUD Panels/Chat"

local dedupe_path = options_path .. '/De-Duplication'
local hilite_path = options_path .. '/Highlighting'
local filter_path = options_path .. '/Filtering'
local color_path = options_path .. '/Color Setup'

options_order = {
	
	'lblGeneral',
	
	'enableConsole',
	
	'defaultAllyChat',
	'defaultBacklogEnabled',
	'mousewheelBacklog',
	'enableSwap',
	'backlogHideNotChat',
	'backlogShowWithChatEntry',
	'backlogArrowOnRight',
	'changeFont',
	'enableChatBackground',
	'hideChat',
	'toggleBacklog',
	'text_height_chat',
	'text_height_console',
	'backchatOpacity',
	'autohide_text_time',
	'max_lines',
	'clickable_points',
	
	'lblMisc',
	
	'color_chat_background','color_console_background',
	'color_chat', 'color_ally', 'color_other', 'color_spec',
	'color_usernames',
	
	'hideSpec', 'hideAlly', 'hidePoint', 'hideLabel', 'hideLog',
	'error_opengl_source',
	
	'highlight_all_private', 'highlight_filter_allies', 'highlight_filter_enemies', 'highlight_filter_specs', 'highlight_filter_other',
	'highlight_surround', 'highlight_sound', 'send_lobby_updates', 'sound_for_lobby', 'color_highlight', 'color_from_lobby',
	
	--'highlighted_text_height',
	
	'dedupe_messages', 'dedupe_points','color_dup',
}

local function onOptionsChanged()
	RemakeConsole()
end

local showingBackchat = false
local wantHidden = false
local wantOptions = false
local OpenConsole

local function UpdateArrow()
	local shown = options.enableSwap.value and (WG.enteringText or not options.backlogHideNotChat.value)
	window_chat:SetShown("arrow", shown)
	window_chat:SetStyle("arrow", "left", options.backlogArrowOnRight.value and "auto" or "0dp")
	window_chat:SetStyle("arrow", "right", options.backlogArrowOnRight.value and "0dp" or "auto")
end

local function UpdateView()
	window_chat:SetShown("chat-view", not (showingBackchat or wantHidden))
	window_chat:SetShown("backchat-view", showingBackchat)
	window_chat:SetShown("backchat-border", showingBackchat)
	window_chat:SetImage("arrow-image", showingBackchat and "LuaUI/Images/arrowhead_flipped.png" or "LuaUI/Images/arrowhead.png")
end

local function SwapBacklog()
	showingBackchat = not showingBackchat
	UpdateView()
end

local function SetHidden(hidden)
	if hidden == wantHidden then
		return
	end
	wantHidden = hidden
	showingBackchat = false
	UpdateView()
end

options = {
	
	lblAutohide = {name='Auto Hiding', type='label'},
	lblGeneral = {name='General Settings', type='label'},
	lblMisc = {name='Misc. Settings', type='label'},
	
	error_opengl_source = {
		name = "Filter out \'Error: OpenGL: source\' error",
		type = 'bool',
		value = true,
		desc = "This filter out \'Error: OpenGL: source\' error message from ingame chat, which happen specifically in Spring 91 with Intel Mesa driver."
		.."\nTips: the spam will be written in infolog.txt, if the file get unmanageably large try set it to Read-Only to prevent write.",
		path = filter_path ,
		advanced = true,
	},
	enableConsole = {
		name = "Enable the debug console",
		type = 'bool',
		value = false,
		advanced = true,
		OnChange = function(self)
			if window_console then
				if self.value then
					OpenConsole()
				else
					window_console:Hide()
				end
			end
		end
	},
	
	text_height_chat = {
		name = 'Chat Text Size',
		type = 'number',
		value = 14,
		min = 8, max = 30, step = 1,
		OnChange = onOptionsChanged,
	},
	text_height_console = {
		name = 'Log Text Size',
		type = 'number',
		value = 14,
		min = 8, max = 30, step = 1,
		OnChange = onOptionsChanged,
	},
	
	highlighted_text_height = {
		name = 'Highlighted Text Size',
		type = 'number',
		value = 16,
		min = 8, max = 30, step = 1,
		OnChange = onOptionsChanged,
	},
	clickable_points = {
		name = "Clickable points and labels",
		type = 'bool',
		value = true,
		noHotkey = true,
		OnChange = onOptionsChanged,
		advanced = true,
	},
	-- TODO work in progress
	dedupe_messages = {
		name = "Dedupe messages",
		type = 'bool',
		value = true,
		OnChange = onOptionsChanged,
		advanced = true,
		noHotkey = true,
		path = dedupe_path,
	},
	dedupe_points = {
		name = "Dedupe points and labels",
		type = 'bool',
		value = true,
		noHotkey = true,
		OnChange = onOptionsChanged,
		advanced = true,
		path = dedupe_path,
	},
	highlight_all_private = {
		name = "Highlight all private messages",
		type = 'bool',
		value = true,
		noHotkey = true,
		advanced = true,
		path = hilite_path,
	},
	highlight_filter_allies = {
		name = "Check allies messages for highlight",
		type = 'bool',
		value = true,
		noHotkey = true,
		advanced = true,
		path = hilite_path,
	},
	highlight_filter_enemies = {
		name = "Check enemy messages for highlight",
		type = 'bool',
		value = true,
		noHotkey = true,
		advanced = true,
		path = hilite_path,
	},
	highlight_filter_specs = {
		name = "Check spec messages for highlight",
		type = 'bool',
		value = true,
		noHotkey = true,
		advanced = true,
		path = hilite_path,
	},
	highlight_filter_other = {
		name = "Check other messages for highlight",
		type = 'bool',
		value = false,
		noHotkey = true,
		advanced = true,
		path = hilite_path,
	},
	
	highlight_surround = {
		name = "Surround highlighted messages",
		type = 'bool',
		value = true,
		noHotkey = true,
		OnChange = onOptionsChanged,
		advanced = true,
		path = hilite_path,
	},
	highlight_sound = {
		name = "Sound for highlighted messages",
		type = 'bool',
		value = false,
		noHotkey = true,
		OnChange = onOptionsChanged,
		advanced = true,
		path = hilite_path,
	},
	send_lobby_updates = {
		name = "Display lobby chat and updates",
		type = 'bool',
		value = true,
		noHotkey = true,
		OnChange = onOptionsChanged,
		path = hilite_path,
	},
	sound_for_lobby = {
		name = "Play sound for lobby updates",
		type = 'bool',
		value = true,
		noHotkey = true,
		OnChange = onOptionsChanged,
		path = hilite_path,
	},
	hideSpec = {
		name = "Hide Spectator Chat",
		type = 'bool',
		value = false,
		OnChange = onOptionsChanged,
		advanced = false,
		path = filter_path,
	},
	hideAlly = {
		name = "Hide Ally Chat",
		type = 'bool',
		value = false,
		OnChange = onOptionsChanged,
		advanced = true,
		path = filter_path,
	},
	hidePoint = {
		name = "Hide Points",
		type = 'bool',
		value = false,
		OnChange = onOptionsChanged,
		advanced = true,
		path = filter_path,
	},
	hideLabel = {
		name = "Hide Labels",
		type = 'bool',
		value = false,
		OnChange = onOptionsChanged,
		advanced = true,
		path = filter_path,
	},
	hideLog = {
		name = "Hide Engine Logging Messages",
		type = 'bool',
		value = false,
		OnChange = onOptionsChanged,
		advanced = true,
		path = filter_path,
	},
	max_lines = {
		name = 'Maximum Lines (20-100)',
		type = 'number',
		value = 60,
		min = 20, max = 100, step = 1,
		OnChange = onOptionsChanged,
	},
	
	color_chat = {
		name = 'Everyone chat text',
		type = 'colors',
		value = { 1, 1, 1, 1 },
		OnChange = onOptionsChanged,
		path = color_path,
	},
	color_ally = {
		name = 'Ally text',
		type = 'colors',
		value = { 0.2, 1, 0.2, 1 },
		OnChange = onOptionsChanged,
		path = color_path,
	},
	color_other = {
		name = 'Other text',
		type = 'colors',
		value = { 0.6, 0.6, 0.6, 1 },
		OnChange = onOptionsChanged,
		path = color_path,
	},
	color_spec = {
		name = 'Spectator text',
		type = 'colors',
		value = { 0.8, 0.8, 0.8, 1 },
		OnChange = onOptionsChanged,
		path = color_path,
	},
	color_usernames = {
		name = "Color usernames in messages",
		type = 'bool',
		value = true,
		OnChange = onOptionsChanged,
		advanced = true,
		path = color_path,
	},
	color_dup = {
		name = 'Duplicate message mark',
		type = 'colors',
		value = { 1, 0.2, 0.2, 1 },
		OnChange = onOptionsChanged,
		path = dedupe_path,
	},
	color_highlight = {
		name = 'Highlight mark',
		type = 'colors',
		value = { 1, 1, 0.2, 1 },
		OnChange = onOptionsChanged,
		path = hilite_path,
	},
	color_from_lobby = {
		name = 'Lobby notification color',
		type = 'colors',
		value = { 1, 0.2, 1, 1 },
		OnChange = onOptionsChanged,
		path = hilite_path,
	},
	color_chat_background = {
		name = "Chat Background color",
		type = "colors",
		value = { 0, 0, 0, 0},
		OnChange = function(self)
			window_chat:SetStyle("chat-view", "image-color", RmlWindow.ToColor(self.value))
		end,
		path = color_path,
	},
	color_console_background = {
		name = "Console Background color",
		type = "colors",
		value = { 0, 0, 0, 0},
		OnChange = function(self)
			window_console:SetStyle("background", "image-color", RmlWindow.ToColor(self.value))
			window_console:SetStyle("console-border", "image-color", RmlWindow.ToColor(self.value))
		end,
		path = color_path,
	},
	defaultAllyChat = {
		name = "Default Chat Mode",
		type = 'radioButton',
		desc = "Sets default chat mode to allies at game start",
		value = 'auto',
		items = {
			{key = 'on',   name = 'Ally/Spectator Chat', desc = "Always start the game with ally chat or spectator chat enabled."},
			{key = 'auto', name = 'Context Dependant',   desc = "Start the game with ally chat enabled if you have any allies. Always start the game with spectator chat enabled."},
			{key = 'off',  name = 'All Chat',            desc = "Start the game with ally and spectator chat disabled."},
		},
		OnChange = CheckHide,
		noHotkey = true,
	},
	defaultBacklogEnabled = {
		name = "Enable backlog at start",
		desc = "Starts with the backlog chat enabled.",
		type = 'bool',
		value = false,
		noHotkey = true,
	},
	toggleBacklog = {
		name = "Toggle backlog",
		desc = "The toggle backlog button is here to let you hotkey this action.",
		type = 'button',
	},
	mousewheelBacklog = {
		name = "Mousewheel Backlog",
		desc = "Scroll the backlog chat with the mousewheel.",
		type = 'bool',
		value = true,
		noHotkey = true,
	},
	enableSwap = {
		name = "Show backlog arrow",
		desc = "Enable the button to swap between chat and backlog chat.",
		type = 'bool',
		value = true,
		noHotkey = true,
		OnChange = UpdateArrow,
	},
	backlogHideNotChat = {
		name = "Hide arrow when not chatting",
		desc = "Enable to hide the backlog arrow when not entering chat.",
		type = 'bool',
		value = false,
		OnChange = UpdateArrow,
	},
	backlogShowWithChatEntry = {
		name = "Auto-toggle backlog",
		desc = "Enable to have the backlog enabled when entering text and disabled when not entering text.",
		type = 'bool',
		value = false,
	},
	backlogArrowOnRight = {
		name = "Backlong Arrow On Right",
		desc = "Puts the backlong arrow on the right. It appear on the left if disabled..",
		type = 'bool',
		value = true,
		noHotkey = true,
		OnChange = UpdateArrow,
	},
	changeFont = {
		name = "Change message entering font.",
		desc = "With this enabled the text-entering font will be changed to match the chat. May cause Spring to competely lock up intermittently on load. Requires reload to update.",
		type = 'bool',
		value = false,
		advanced = true,
		noHotkey = true,
	},
	enableChatBackground = {
		name = "Enable chat background.",
		desc = "Enables a background for the text-entering box.",
		type = 'bool',
		value = false,
		noHotkey = true,
		advanced = true,
	},
	hideChat = {
		name = "Hide when not chatting",
		desc = "Hide the chat completely when not entering chat.",
		type = 'bool',
		value = false,
		OnChange = function(self)
			SetHidden(self.value)
		end,
	},
	backchatOpacity = {
		name = "Backlog Border Opacity",
		type = 'number',
		value = 0.5,
		min = 0, max = 1, step = 0.05,
		OnChange = function(self)
			window_chat:SetStyle("backchat-border", "image-color", RmlWindow.ToColor({0, 0, 0, self.value}))
		end,
	},
	autohide_text_time = {
		name = "Text decay time",
		type = 'number',
		value = 20,
		min = 10, max = 60, step = 5,
	},
	
}
--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
--functions

local function color2incolor(r, g, b)
	if type(r) == "table" then
		r, g, b = r[1], r[2], r[3]
	end
	if r then
		return string.char(255, r*255, g*255, b*255)
	end
	return "\255\255\255\255"
end

local function SetInputFontSize(size)
	if options.changeFont.value then
		Spring.SetConfigInt("FontSize", size, true) --3rd param true is "this game only"
		Spring.SendCommands('font FreeSansBold.otf')
	end
end

--------------------------------------------------------------------------------
-- TODO : should these pattern/escape functions be moved to some shared file/library?

local function nocase(s)
  return string.gsub(s, "%a", function (c)
		return string.format("[%s%s]", string.lower(c), string.upper(c))
	  end
  )
end

local function escapePatternMatchChars(s)
  return string.gsub(s, "(%W)", "%%%1")
end

local function caseInsensitivePattern(s)
  return nocase(escapePatternMatchChars(s))
end

-- local widget only
function getMessageRuleOptionName(msgtype, suboption)
  return msgtype .. "_" .. suboption
end

for msgtype,rule in pairs(MESSAGE_RULES) do
	if rule.output and rule.name then -- if definition has multiple output formats, make associated config option
		local option_name = getMessageRuleOptionName(msgtype, "output_format")
		options_order[#options_order + 1] = option_name
		local o = {
			name = "Format for " .. rule.name,
			type = 'list',
			OnChange = function (self)
				Spring.Echo('Selected: ' .. self.value)
				onOptionsChanged()
			end,
			value = '1', -- may be overriden
			items = {},
			advanced = true,
		}
		
		for i, output in ipairs(rule.output) do
			o.items[i] = { key = i, name = output.name }
			if output.default then
				o.value = i
			end
		end
		options[option_name] = o
    end
end

local function getOutputFormat(msgtype)
  local rule = MESSAGE_RULES[msgtype]
  if not rule then
	Spring.Echo("UNKNOWN MESSAGE TYPE: " .. msgtype or "NiL")
	return
  elseif rule.output then -- rule has multiple user-selectable output formats
    local option_name = getMessageRuleOptionName(msgtype, "output_format")
    local value = options[option_name].value
    return rule.output[value].format
  else -- rule has only 1 format defined
	return rule.format
  end
end

local function getSource(spec, allyTeamId)
	return (spec and 'spec')
		or ((Spring.GetMyTeamID() == allyTeamId) and 'ally')
		or 'enemy'
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local function PlaySound(id, condition)
	if recentSoundTime then
		return
	end
	if condition ~= nil and not condition then
		return
	end
	local file = SOUNDS[id]
	if file then
		Spring.PlaySoundFile(file, 1, 'ui')
		recentSoundTime = CONCURRENT_SOUND_GAP
	end
end

local function detectHighlight(msg)
	-- must handle case where we are spec and message comes from player
	
	if msg.msgtype == 'game_priority_message' then
		msg.highlight = true
		return
	end
	if msg.msgtype == 'player_to_player_received' and options.highlight_all_private.value then
		msg.highlight = true
		return
	end
	
	if msg.source == 'ally' and not options.highlight_filter_allies.value
	or msg.source == 'enemy' and not options.highlight_filter_enemies.value
	or msg.source == 'spec' and not options.highlight_filter_specs.value
	or msg.source == 'other' and not options.highlight_filter_other.value then
		return
	end

	if (msg.argument and msg.argument:find(highlightPattern)) then
		msg.highlight = true
	end
end

local function SanitizeNick(name)
	return name:gsub("([%(%)%.%%%+%-%*%?%[%]%^%$])", "%%%1")
end

local function formatMessage(msg)
	local format = getOutputFormat(msg.msgtype) or getOutputFormat("other")

	-- Find and colour any usernames in the message body
	if options.color_usernames.value then
		-- This could be slightly faster by caching the value for each format rule,
		-- but that's more effort elsewhere, risks cache bugs,
		-- this operation is much faster than the N regex replacements,
		-- and this code path isn't that hot to begin with (not many chat messages per second)
		local last_colour_code = format:match('.*(#%w)') or '#o'
		local message_colour = incolors[last_colour_code]

		-- Lua lacks \b, so we match with spaces instead and strip the added ones afterwards
		local formatted_arg = ' '..(msg.argument or '')..' '
		-- incolors contains the control codes #[aehos] and also each player's username
		-- we get all the usernames by iterating it and just ignoring the #[aehos] control codes
		for name, colour in pairs(incolors) do
			if name:sub(1,1) ~= '#' then
				local sanitized = SanitizeNick(name)
				local pattern = '([^%w_])(' .. sanitized .. ')([^%w_])'
				local sub = '%1'..colour..'%2'..message_colour..'%3'
				formatted_arg, _ = formatted_arg:gsub(pattern, sub)
			end
		end
		msg.argument = formatted_arg:sub(2, -2)  -- strip added spaces
	end

	-- insert/sandwich colour string into text
	local formatted, _ = format:gsub('([#%$]%w+)', function(parameter) -- FIXME pattern too broad for 1-char color specifiers
			if parameter:sub(1,1) == '$' then
				return msg[parameter:sub(2,parameter:len())]
			elseif parameter == '#p' then
				if msg.playername and incolors[msg.playername] then
					return incolors[msg.playername]
				else
					return incolors['#o'] -- player still at lobby, use grey text
				end
			else
				return incolors[parameter]
			end
		end)
	msg.formatted = formatted
end

local function MessageIsChatInfo(msg)
	return string.find(msg.argument,'Speed set to') or
	string.find(msg.argument,'following') or
	string.find(msg.argument,'Connection attempted') or
	string.find(msg.argument,'exited') or
	string.find(msg.argument,'is no more') or
	string.find(msg.argument,'paused the game') or
	string.find(msg.argument,'Sync error for') or
	string.find(msg.argument,'Cheating is') or
	string.find(msg.argument,'GodModeAction') or
	string.find(msg.argument,'GlobalLosActionExecutor') or
	string.find(msg.argument,'Everything%-for%-free') or
	string.find(msg.argument,'resigned') or
	(string.find(msg.argument,'left the game') and string.find(msg.argument,'Player'))
	--string.find(msg.argument,'Team') --endgame comedic message. Engine message, loaded from gamedata/messages.lua (hopefully 'Team' with capital 'T' is not used anywhere else)
end

local function hideMessage(msg)
	return (msg.msgtype == "spec_to_everyone" and options.hideSpec.value) -- can only hide spec when playing
		or (msg.msgtype == "player_to_allies" and options.hideAlly.value)
		or (msg.msgtype == "point" and options.hidePoint.value)
		or (msg.msgtype == "label" and options.hideLabel.value)
		or (msg.msgtype == 'other' and options.hideLog.value and not MessageIsChatInfo(msg))
end

local function GetWindow(target)
	return (target == 'console' and window_console) or window_chat
end

local function RemoveLine(target, id)
	GetWindow(target):RemoveElement(id)
	playerLines[id] = nil
	if lastLine[target] == id then
		lastLine[target] = nil
	end
end

local function AddMessage(msg, target, remake)
	if hideMessage(msg) or (target == 'console' and not consoleOpened) then
		return
	end
	
	-- TODO betterify this / make configurable
	local highlight_sequence1 = (msg.highlight and options.highlight_surround.value and (incolor_highlight .. HIGHLIGHT_SURROUND_SEQUENCE_1) or '')
	local highlight_sequence2 = (msg.highlight and options.highlight_surround.value and (incolor_highlight .. HIGHLIGHT_SURROUND_SEQUENCE_2) or '')
	local text = (msg.dup > 1 and (incolor_dup .. msg.dup .. DEDUPE_SUFFIX) or '') .. highlight_sequence1 .. msg.formatted .. highlight_sequence2
	text = text:gsub("^(\255...) ", "%1\194\160") -- RmlUi drops a space at the start of a line
	
	local window = GetWindow(target)
	if msg.dup > 1 and not remake then
		if lastLine[target] then
			window:SetText(lastLine[target] .. "-text", text, true)
			if playerLines[lastLine[target]] then
				playerLines[lastLine[target]].text = text
			end
		end
		return
	end
	
	lineCount = lineCount + 1
	local id = target .. "-" .. lineCount
	local size = (target == 'console' and options.text_height_console.value) or options.text_height_chat.value
	local long = RmlWindow.HasLongWord(text, size, window.width)
	local textRml = '<div id="' .. id .. '-text" class="text' .. (long and ' long' or '') .. '" style="font-size: ' .. size .. 'dp;">' .. RmlWindow.ToRml(text, true) .. '</div>'
	
	if msg.point and options.clickable_points.value then --message is a marker, make obvious looking button
		window:AddElement(target, id, "marker", '<button id="' .. id .. '-flag" class="zk-button zk-button-overlay-tiny flag">'
			.. '<texture src="LuaUI/Images/Crystal_Clear_action_flag.png"/></button>' .. textRml)
		window:OnClick(id .. "-flag", function(mouse)
			local alt,ctrl, meta,shift = Spring.GetModKeyState()
			if (shift or ctrl or meta or alt) or ( mouse ~= 1 ) then --skip modifier key since they indirectly meant player are using click to issue command
				return
			end
			SetCameraTarget(msg.point.x, msg.point.y, msg.point.z, 1)
		end)
	else
		window:AddElement(target, id, (options.clickable_points.value and "line") or "line plain", textRml)
		local cursor = msg.player and WG.alliedCursorsPos and WG.alliedCursorsPos[msg.player.id]
		if cursor and target == 'backchat' and options.clickable_points.value then
			playerLines[id] = {cursor = cursor, text = text, size = size}
		end
	end
	
	if target == 'chat' then
		fadeTracker[id] = 1
	else
		lines[target][#lines[target] + 1] = id
	end
	if msg.dup > 0 then -- lobby messages have no repeats
		lastLine[target] = id
	end
end

local function setupColors()
	incolor_dup			= color2incolor(options.color_dup.value)
	incolor_highlight	= color2incolor(options.color_highlight.value)
	incolor_fromlobby	= color2incolor(options.color_from_lobby.value)
	incolors['#h']		= incolor_highlight
	incolors['#a'] 		= color2incolor(options.color_ally.value)
	incolors['#e'] 		= color2incolor(options.color_chat.value)
	incolors['#o'] 		= color2incolor(options.color_other.value)
	incolors['#s'] 		= color2incolor(options.color_spec.value)
	incolors['#p'] 		= '' -- gets replaced with a player-specific color later; here just not to crash
end

local function setupPlayers(playerID)
	if playerID then
		local name, active, spec, teamId, allyTeamId = Spring.GetPlayerInfo(playerID, false)
		--lobby: grey chat, spec: white chat, player: color chat
		incolors[name] = (spec and incolors['#s']) or color2incolor(Spring.GetTeamColor(teamId))
	else
		local playerroster = Spring.GetPlayerList()
		for i, id in ipairs(playerroster) do
			local name,active, spec, teamId, allyTeamId = Spring.GetPlayerInfo(id, false)
			--lobby: grey chat, spec: white chat, player: color chat
			incolors[name] = (spec and incolors['#s']) or color2incolor(Spring.GetTeamColor(teamId))
		end
	end
end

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
				incolors[name] = color2incolor(Spring.GetTeamColor(teamID))
			end
		end --if teamID ~= Spring.GetGaiaTeamID()
	end --for each team
end

local function setupMyself()
	myName = Spring.GetPlayerInfo(Spring.GetMyPlayerID(), false) -- or do it in the loop?
	highlightPattern = caseInsensitivePattern(myName)
end

local function setup()
	setupMyself()
	setupColors()
	setupPlayers()
	SetupAITeamColor()
end

local function removeToMaxLines()
	for target, ids in pairs(lines) do
		while #ids > options.max_lines.value do
			RemoveLine(target, table.remove(ids, 1))
		end
	end
end

local function RemakeList(target, messages)
	GetWindow(target):SetRml(target, "")
	for _, id in ipairs(lines[target]) do
		playerLines[id] = nil
	end
	lines[target] = {}
	lastLine[target] = nil
	
	local first = #messages + 1
	local count = 0
	while first > 1 and count < options.max_lines.value do
		first = first - 1
		if not hideMessage(messages[first]) then
			count = count + 1
		end
	end
	for i = first, #messages do
		AddMessage(messages[i], target, true)
	end
end

function RemakeConsole()
	setup()
	RemakeList('backchat', chatMessages)
	RemakeList('console', consoleMessages)
end

OpenConsole = function()
	if not consoleOpened then
		consoleOpened = true
		RemakeList('console', consoleMessages)
	end
	window_console:Show()
end

local function ShowInputSpace()
	WG.enteringText = true
	UpdateArrow()
end
local function HideInputSpace()
	WG.enteringText = false
	UpdateArrow()
end

local function MakeMessageWindow(name, document)

	local x,y,bottom,width,height
	local screenWidth, screenHeight = Spring.GetViewGeometry()
	if name == "ProChat" then
		local integralWidth = math.max(350, math.min(450, screenWidth*screenHeight*0.0004))
		local integralHeight = math.min(screenHeight/4.5, 200*integralWidth/450)
		width = 450
		x = integralWidth
		height = integralHeight*0.84
		bottom = integralHeight*0.84
	else
		width  = 380 - 4	--screenWidth * 0.30	-- 380 is epic menu bar width
		height = screenHeight * 0.20
		x = screenWidth - width
		y = 50
	end
	
	return RmlWindow.New(widget, {
		name = name,
		document = document,
		x = x,
		y = y,
		bottom = bottom,
		width  = width,
		height = height,
		dockable = true,
		tweakDraggable = true,
		tweakResizable = true,
		minWidth = MIN_WIDTH,
		minHeight = MIN_HEIGHT,
		optionsPath = options_path,
	})
end

local function SetBacklogShow(newShow)
	if newShow == showingBackchat then
		return
	end
	SwapBacklog()
end

options.toggleBacklog.OnChange = SwapBacklog

-----------------------------------------------------------------------
-- scrolling

local maxScroll = {}
local atBottom = {backchat = true, console = true}

-- A list that is scrolled to its end stays there when lines are added.
local function UpdateScroll(window, target)
	local view = window:GetElement(target .. "-view")
	local newMaxScroll = view.scroll_height - view.client_height
	if newMaxScroll ~= maxScroll[target] then
		maxScroll[target] = newMaxScroll
		if atBottom[target] then
			view.scroll_top = newMaxScroll
		end
		window:SetStyle(target .. "-border", "margin-right", newMaxScroll > 0 and "12dp" or "0dp") -- beside the scroll bar
	end
	atBottom[target] = view.scroll_top >= newMaxScroll - 1
end

-- The distance of the mouse from the left edge of an element, or false if it is outside.
local function GetMouseOffset(element)
	local mx, my = Spring.GetMouseState()
	local x = mx - element.absolute_left
	local y = select(2, Spring.Orig.GetViewSizes()) - my - element.absolute_top
	return x >= 0 and y >= 0 and x <= element.offset_width and y <= element.offset_height and x
end

local function ScrollIfAbove(window, target, value)
	local view = window:GetElement(target .. "-view")
	if not GetMouseOffset(view) or view.scroll_height <= view.client_height then
		return false
	end
	view.scroll_top = view.scroll_top - value*30*(WG.uiScale or 1)
	return true
end

-----------------------------------------------------------------------
-- callins
-----------------------------------------------------------------------

local function CheckEnableAllyChat()
	if options.defaultAllyChat.value == "off" then
		return false
	elseif options.defaultAllyChat.value == "on" then
		return true
	end
	if Spring.GetSpectatingState() then
		return true
	end
	local myAllyTeamID = Spring.GetMyAllyTeamID()
	if not myAllyTeamID then
		return true
	end
	local myTeamList = Spring.GetTeamList(myAllyTeamID)
	return (not myTeamList) or (#myTeamList > 1)
end

local keypadEnterPressed = false

-- The lists let the mouse through to the game, so RmlUi doesn't scroll them.
function widget:MouseWheel(up, value)
	return (window_chat.shown and showingBackchat and options.mousewheelBacklog.value and ScrollIfAbove(window_chat, 'backchat', value))
		or (window_console.shown and ScrollIfAbove(window_console, 'console', value))
end

-- A click on the line of a player in the backlog moves the camera to where that player points.
-- As with Chili the game gets the click too, but not with space, which opens the options.
function widget:MousePress(x, y, button)
	local _, activeCommand = Spring.GetActiveCommand()
	if not (window_chat.shown and showingBackchat) or activeCommand or WG.Chili.Screen0.hoveredControl
			or not GetMouseOffset(window_chat:GetElement("backchat-view")) then
		return false
	end
	for id, line in pairs(playerLines) do
		local offset = GetMouseOffset(window_chat:GetElement(id .. "-text"))
		if offset then
			local alt, ctrl, meta, shift = Spring.GetModKeyState()
			if meta then
				wantOptions = true
				return true
			end
			local isOnText = offset <= WG.GetFont(line.size):GetTextWidth(line.text)*(WG.uiScale or 1)
			if button == 1 and isOnText and not (alt or ctrl or shift) then
				SetCameraTarget(line.cursor[1], 0, line.cursor[2], 1)
			end
			return false
		end
	end
	return false
end

-- A window that opens under a pressed mouse button would get the release.
local function OpenOptions()
	local _, _, left, middle, right = Spring.GetMouseState()
	if not (left or middle or right) then
		wantOptions = false
		WG.crude.OpenPath(options_path)
		WG.crude.ShowMenu()
	end
end

function widget:KeyPress(key, modifier, isRepeat)
	if key == KEYSYMS.KP_ENTER then
		keypadEnterPressed = true
	end
	if (key == KEYSYMS.RETURN) or (key == KEYSYMS.KP_ENTER) then
		if firstEnter then
			if (not (modifier.Shift or modifier.Ctrl)) and CheckEnableAllyChat() then
				Spring.SendCommands("chatally")
			else
				Spring.SendCommands("chatall")
			end
			firstEnter = false
		end
		
		if options.backlogShowWithChatEntry.value then
			SetBacklogShow(true)
		end
		ShowInputSpace()
	else
		if options.backlogShowWithChatEntry.value then
			SetBacklogShow(false)
		end
		HideInputSpace()
	end
end

function widget:KeyRelease(key, modifier, isRepeat)
	if (key == KEYSYMS.RETURN) or (key == KEYSYMS.KP_ENTER) then
		if key == KEYSYMS.KP_ENTER and keypadEnterPressed then
			keypadEnterPressed = false
			return
		end
		if options.backlogShowWithChatEntry.value then
			SetBacklogShow(false)
		end
		HideInputSpace()
	end
	keypadEnterPressed = false
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function widget:MapDrawCmd(playerId, cmdType, px, py, pz, caption)
	if (cmdType == 'point') then
		widget:AddMapPoint(playerId, px, py, pz, caption) -- caption may be an empty string
		-- FIXME return true or false?
	end
end

function widget:AddMapPoint(playerId, px, py, pz, caption)
	local playerName, active, spec, teamId, allyTeamId = Spring.GetPlayerInfo(playerId, false)

	widget:AddConsoleMessage({
		msgtype = ((caption:len() > 0) and 'label' or 'point'),
		playername = playerName,
		source = getSource(spec, allyTeamId),
		text = 'MapDrawCmd ' .. caption,
		argument = caption,
		priority = 0, -- just in case ... probably useless
		point = { x = px, y = py, z = pz }
	})
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
local function isChat(msg)
	return msg.msgtype ~= 'other' or MessageIsChatInfo(msg)
end

-- new callin! will remain in widget
function widget:AddConsoleMessage(msg)
	if msg.msgtype == 'other' then
		if options.error_opengl_source.value and (msg.argument):find('Error: OpenGL: source') then
			return
		end
		if (msg.argument):find('added point') then
			return
		end
		
		if (msg.argument):find("LuaMenuServerMessage") then
			return
		end
		
		if (msg.argument):find("GroundDetail set to") then
			return
		end
	end
	
	local isChat = isChat(msg)
	local isPoint = msg.msgtype == "point" or msg.msgtype == "label"
	local messages = isChat and chatMessages or consoleMessages
	
	if #messages > 0
		and messages[#messages].text == msg.text
		and (isPoint and options.dedupe_points.value or options.dedupe_messages.value)
		then
		
		if isPoint then
			-- update MapPoint position with most recent, as it is probably more relevant
			messages[#messages].point = msg.point
		end
		
		messages[#messages].dup = messages[#messages].dup + 1
		
		if isChat then
			AddMessage(messages[#messages], 'chat')
			AddMessage(messages[#messages], 'backchat')
		else
			AddMessage(messages[#messages], 'console')
		end
		return
	end
	
	msg.dup = 1
	
	detectHighlight(msg)
	formatMessage(msg) -- does not handle dedupe or highlight
	
	messages[#messages + 1] = msg
	
	if isChat then
		AddMessage(msg, 'chat')
		AddMessage(msg, 'backchat')
	else
		AddMessage(msg, 'console')
	end
	
	if msg.highlight and options.highlight_sound.value then
		PlaySound("highlight")
	elseif (msg.msgtype == "player_to_allies") or (msg.msgtype == "game_priority_message") then -- FIXME not for sent messages
		PlaySound("ally")
	elseif msg.msgtype == "label" then
		PlaySound("label")
	end

	if #messages > MAX_STORED_MESSAGES then
		table.remove(messages, 1)
	end
	
	removeToMaxLines()
end

-----------------------------------------------------------------------
local firstUpdate = true
local timer = 0

-- FIXME wtf is this obsessive function?
function widget:Update(s)
	if recentSoundTime then
		recentSoundTime = recentSoundTime - s
		if recentSoundTime < 0 then
			recentSoundTime = false
		end
	end
	timer = timer + s
	if timer > 2 then
		timer = 0
		local sub = 2 / options.autohide_text_time.value
		
		local inputWidthAdd = 0
		if not options.backlogArrowOnRight.value then
			inputWidthAdd = inputsize
		end
		
		Spring.SendCommands(
			{
				string.format("inputtextgeo %f %f 0.02 %f",
					(window_chat.x + inputWidthAdd)/ window_chat.screenWidth + 0.003,
					1 - (window_chat.y + window_chat.height) / window_chat.screenHeight + 0.004,
					window_chat.width / window_chat.screenWidth
				)
			}
		)
		
		for id, fade in pairs(fadeTracker) do
			fade = math.max( fade - sub, 0 ) --removes old lines
			fadeTracker[id] = fade
			
			if fade == 0 then
				RemoveLine('chat', id)
				fadeTracker[id] = nil
			end
		end
	end
	
	if firstUpdate then
		firstUpdate = false
		SetInputFontSize(18)
		if missionMode then
			SetHidden(true)
		end
		SetBacklogShow(options.defaultBacklogEnabled.value)
	end
	
	if wantOptions then
		OpenOptions()
	end
	
	if showingBackchat and window_chat.shown then
		UpdateScroll(window_chat, 'backchat')
	end
	if window_console.shown then
		UpdateScroll(window_console, 'console')
	end
end

-- The engine draws the text being typed after this and before RmlUi.
function widget:DrawScreen()
	if not (options.enableChatBackground.value and WG.enteringText) then
		return
	end
	local scale = WG.uiScale or 1
	local arrowWidth = (options.enableSwap.value and inputsize) or 0
	local arrowOnRight = options.backlogArrowOnRight.value
	local left = window_chat.x + (arrowOnRight and 0 or arrowWidth)
	local right = window_chat.x + window_chat.width - (arrowOnRight and arrowWidth or 0)
	local bottom = window_chat.screenHeight - window_chat.y - window_chat.height
	local top = bottom + inputsize
	local corner = inputsize/2
	
	gl.PushMatrix()
	gl.Scale(scale, scale, 1)
	gl.Color(1, 1, 1, 1)
	gl.Texture("LuaUI/Widgets/chili/Skins/Evolved/panel2_bg.png")
	gl.TexRect(left, bottom, left + corner, top, 0, 1, 0.22, 0)
	gl.TexRect(left + corner, bottom, right - corner, top, 0.22, 1, 0.78, 0)
	gl.TexRect(right - corner, bottom, right, top, 0.78, 1, 1, 0)
	gl.Texture(false)
	gl.Color(0, 0, 0, 1)
	gl.Rect(left, bottom, right, bottom + 1)
	gl.Rect(left, top - 1, right, top)
	gl.Rect(left, bottom, left + 1, top)
	gl.Rect(right - 1, bottom, right, top)
	gl.Color(1, 1, 1, 1)
	gl.PopMatrix()
end

-----------------------------------------------------------------------

function widget:PlayerChanged(playerID)
	setupPlayers(playerID)
end

-----------------------------------------------------------------------
function widget:LocalColorRegister()
	if WG.LocalColor and WG.LocalColor.RegisterListener then
		WG.LocalColor.RegisterListener(widget:GetInfo().name, onOptionsChanged)
	end
end

function widget:LocalColorUnregister()
	if WG.LocalColor and WG.LocalColor.UnregisterListener then
		WG.LocalColor.UnregisterListener(widget:GetInfo().name)
	end
end

-----------------------------------------------------------------------

function widget:Initialize()
	window_chat = MakeMessageWindow("ProChat", "LuaUI/Widgets/rmlui/proconsole.rml")
	window_console = MakeMessageWindow("ProConsole", "LuaUI/Widgets/rmlui/proconsole_log.rml")
	if not (window_chat and window_console) then
		widgetHandler:RemoveWidget()
		return
	end
	
	WG.enteringText = false
	WG.chat = WG.chat or {}
	
	Spring.SendCommands("bind Any+enter  chat")
	
	window_chat:OnClick("arrow", SwapBacklog)
	UpdateView()
	window_chat:Show()
	if options.enableConsole.value then
		OpenConsole()
	end
	
	RemakeConsole()
	local buffer = widget:ProcessConsoleBuffer(nil, options.max_lines.value)
	for i=1,#buffer do
	  widget:AddConsoleMessage(buffer[i])
	end
	
	Spring.SendCommands({"console 0"})
	
	HideInputSpace()
 	
	self:LocalColorRegister()
end

function widget:GameStart()
	setupPlayers() --re-check teamColor at gameStart for Singleplayer (special case. widget Initialized before player join).
end

function widget:RecvLuaMsg(msg, playerID)
	if msg:sub(1,16) == 'LobbyChatUpdate_' then -- FIXME: why does an in-world object care about the overlay?
		local message = msg:sub(17, msg:len())
		if message then
			if options.send_lobby_updates.value then
				local toAdd = {
					formatted = "[" .. incolor_fromlobby .. "Lobby Message" .. "\255\255\255\255] " .. message,
					dup = 0,
				}
				AddMessage(toAdd, 'chat')
				AddMessage(toAdd, 'backchat')
			end
			if options.sound_for_lobby.value and not Spring.IsGameOver() then
				PlaySound('lobby')
			end
		end
	end
end

-----------------------------------------------------------------------

function widget:Shutdown()
	SetInputFontSize(18)
	Spring.SendCommands({"console 1", "inputtextgeo default"}) -- not saved to spring's config file on exit
	Spring.SetConfigString("InputTextGeo", "0.26 0.73 0.02 0.028") -- spring default values
	
	self:LocalColorUnregister()
end
