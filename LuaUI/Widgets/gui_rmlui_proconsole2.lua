--------------------------------------------------------------------------------
-- RmlUi Pro Console
--
-- RmlUi port of Chili Pro Console2 (gui_chili_proconsole2.lua). A fading chat
-- overlay plus a persistent backlog panel; chat lines show a player-name
-- column, a single message color, and flag buttons for map points.
-- Classification (highlight/hide/chat-info) comes from
-- api_rmlui_chat_core.lua; line layout differs from the plain chat console.
--
-- Deviations from the chili original:
-- - chat line opacity fades via data-bound opacity instead of per-control
--   font-color fades; font-size/background options are CSS-defined
-- - the engine input-text repositioning (inputtextgeo) is not replicated
-- - options live under Settings/HUD Panels/Chat (RmlUi Pro Console)
--------------------------------------------------------------------------------

function widget:GetInfo()
	return {
		name      = "RmlUi Pro Console",
		desc      = "RmlUi port of Chili Pro Console2",
		author    = "CarRepairer",
		date      = "2014, 2026",
		license   = "GNU GPL, v2 or later",
		layer     = 50,
		enabled   = false,
	}
end

include("keysym.lua")

local MODEL_NAME = "zk_pro_console"
local DOC_PATH = "LuaUI/Widgets/rmlui/proconsole.rml"

local MAX_STORED_MESSAGES = 300
local DECAY_TIME = 20        -- seconds until a chat line starts fading
local FADE_LENGTH = 4        -- seconds of fade before removal
local UPDATE_PERIOD = 1
local FADE_PERIOD = 0.1

local SOUNDS = {
	ally = "sounds/talk.wav",
	label = "sounds/talk.wav",
	highlight = "LuaUI/Sounds/communism/cash-register-01.wav",
}

--------------------------------------------------------------------------------
-- Options
--------------------------------------------------------------------------------

local RemakeConsole

options_path = 'Settings/HUD Panels/Chat (RmlUi Pro Console)'
options_order = {
	'lblGeneral',
	'defaultAllyChat', 'defaultBacklogEnabled', 'max_lines', 'clickable_points',
	'lblFilter',
	'hideSpec', 'hideAlly', 'hidePoint', 'hideLabel', 'hideLog',
	'error_opengl_source',
	'lblHighlight',
	'highlight_all_private',
	'highlight_filter_allies', 'highlight_filter_enemies',
	'highlight_filter_specs', 'highlight_filter_other',
	'highlight_sound', 'color_highlight',
	'lblDedupe',
	'dedupe_messages', 'dedupe_points',
	'lblColors',
	'color_chat', 'color_ally', 'color_other', 'color_spec',
}

options = {
	lblGeneral = { name = 'General Settings', type = 'label' },
	lblFilter = { name = 'Filtering', type = 'label' },
	lblHighlight = { name = 'Highlighting', type = 'label' },
	lblDedupe = { name = 'De-Duplication', type = 'label' },
	lblColors = { name = 'Color Setup', type = 'label' },

	defaultAllyChat = {
		name = 'Default to ally chat at game start',
		type = 'bool', value = true, noHotkey = true,
	},
	defaultBacklogEnabled = {
		name = 'Open with the backlog visible',
		type = 'bool', value = false, noHotkey = true,
	},
	max_lines = {
		name = 'Maximum lines',
		type = 'number', value = 60, min = 10, max = 100, step = 1,
		OnChange = function() RemakeConsole() end,
	},
	clickable_points = {
		name = 'Clickable points and labels',
		type = 'bool', value = true, noHotkey = true,
	},

	hideSpec = { name = 'Hide spectator chat', type = 'bool', value = false, OnChange = function() RemakeConsole() end },
	hideAlly = { name = 'Hide ally chat', type = 'bool', value = false, OnChange = function() RemakeConsole() end },
	hidePoint = { name = 'Hide points', type = 'bool', value = false, OnChange = function() RemakeConsole() end },
	hideLabel = { name = 'Hide labels', type = 'bool', value = false, OnChange = function() RemakeConsole() end },
	hideLog = { name = 'Hide engine log messages', type = 'bool', value = true, OnChange = function() RemakeConsole() end },
	error_opengl_source = {
		name = 'Filter out "Error: OpenGL: source" spam',
		type = 'bool', value = true, advanced = true,
	},

	highlight_all_private = { name = 'Highlight all private messages', type = 'bool', value = true, noHotkey = true },
	highlight_filter_allies = { name = 'Check ally messages for highlight', type = 'bool', value = true, noHotkey = true },
	highlight_filter_enemies = { name = 'Check enemy messages for highlight', type = 'bool', value = true, noHotkey = true },
	highlight_filter_specs = { name = 'Check spectator messages for highlight', type = 'bool', value = true, noHotkey = true },
	highlight_filter_other = { name = 'Check other messages for highlight', type = 'bool', value = false, noHotkey = true },
	highlight_sound = { name = 'Play a sound on highlight', type = 'bool', value = false, noHotkey = true },
	color_highlight = { name = 'Highlight text color', type = 'colors', value = { 1, 1, 0.2, 1 }, OnChange = function() RemakeConsole() end },

	dedupe_messages = { name = 'Dedupe messages', type = 'bool', value = true, noHotkey = true },
	dedupe_points = { name = 'Dedupe points and labels', type = 'bool', value = true, noHotkey = true },

	color_chat = { name = 'Everyone chat color', type = 'colors', value = { 1, 1, 1, 1 }, OnChange = function() RemakeConsole() end },
	color_ally = { name = 'Ally chat color', type = 'colors', value = { 0.2, 1, 0.2, 1 }, OnChange = function() RemakeConsole() end },
	color_other = { name = 'Other text color', type = 'colors', value = { 0.6, 0.6, 0.6, 1 }, OnChange = function() RemakeConsole() end },
	color_spec = { name = 'Spectator color', type = 'colors', value = { 0.8, 0.8, 0.8, 1 }, OnChange = function() RemakeConsole() end },
}

--------------------------------------------------------------------------------
-- Core
--------------------------------------------------------------------------------

local CreateChatCore = VFS.Include("LuaUI/Widgets/api_rmlui_chat_core.lua")
local chatCore = CreateChatCore({ options = options })

--------------------------------------------------------------------------------
-- State
--------------------------------------------------------------------------------

local rmlContext, document, dm

local chatMessages = {}      -- chat + backlog buffer
local consoleMessages = {}   -- debug console buffer

local teamColors = {}        -- playername -> color string
local nextLineId = 1

local firstEnter = true
local noAlly = false

WG.enteringText = false
WG.chat = WG.chat or {}

local model = {
	chat_lines = {},
	backchat_lines = {},
	console_lines = {},
	backlog_shown = false,
	console_enabled = false,
}

local function PlaySound(id, condition)
	if condition ~= nil and not condition then
		return
	end
	local file = SOUNDS[id]
	if file then
		Spring.PlaySoundFile(file, 1, 'ui')
	end
end

local function Rgba(c)
	return string.format('rgba(%d, %d, %d, %d)',
		math.floor(c[1] * 255 + 0.5),
		math.floor(c[2] * 255 + 0.5),
		math.floor(c[3] * 255 + 0.5),
		math.floor((c[4] or 1) * 255 + 0.5))
end

local function escape_lua_pattern(s)
	return (s:gsub(".", {
		["^"] = "%^", ["$"] = "%$", ["("] = "%(", [")"] = "%)",
		["%"] = "%%", ["."] = "%.", ["["] = "%[", ["]"] = "%]",
		["*"] = "%*", ["+"] = "%+", ["-"] = "%-", ["?"] = "%?",
		["\0"] = "%z",
	}))
end

-- proconsole2 colors the whole message with one color (unlike the chat console)
local msgTypeColors = {
	player_to_allies = 'color_ally',
	spec_to_allies = 'color_ally',
	player_to_specs = 'color_spec',
	spec_to_specs = 'color_spec',
	other = 'color_other',
	autohost = 'color_other',
}

local function GetColor(msg)
	if msg.highlight then
		return Rgba(options.color_highlight.value)
	end
	if msg.point then
		return Rgba(options.color_ally.value)
	end
	return Rgba((options[msgTypeColors[msg.msgtype]] or options.color_chat).value)
end

-- Builds a display line: name column + text with the player prefix stripped
-- and dedupe counter prefixed (msg.textFormatted/dup handling of the original).
local function BuildLine(msg)
	local name = msg.playername or ''
	local text = msg.text or ''
	if msg.playername then
		local pattern = escape_lua_pattern(msg.playername)
		text = text:gsub('^<' .. pattern .. '> ', '')
		text = text:gsub('^%[' .. pattern .. '%] ', '')
	end
	if (msg.dup or 1) > 1 then
		text = msg.dup .. 'x ' .. text
	end
	return {
		id = msg.id,
		dup = msg.dup or 1,
		name = name,
		name_color = teamColors[name] or 'rgba(255, 255, 255, 255)',
		text = text,
		text_color = GetColor(msg),
		ispoint = msg.point ~= nil,
		highlight = msg.highlight and true or false,
		opacity = 1,
		life = DECAY_TIME,
	}
end

local function MaxLines()
	return math.max(1, math.floor(options.max_lines.value or 60))
end

local function Trim(list)
	while #list > MaxLines() do
		table.remove(list, 1)
	end
end

local function SyncMessages()
	if not dm then
		return
	end
	local chatLines, backchatLines, consoleLines = {}, {}, {}
	for i = 1, #chatMessages do
		local msg = chatMessages[i]
		if not chatCore.hideMessage(msg) then
			local line = msg.line
			chatLines[#chatLines + 1] = line
			backchatLines[#backchatLines + 1] = line
		end
	end
	for i = 1, #consoleMessages do
		if not chatCore.hideMessage(consoleMessages[i]) then
			consoleLines[#consoleLines + 1] = consoleMessages[i].line
		end
	end
	Trim(chatLines)
	Trim(backchatLines)
	Trim(consoleLines)
	model.chat_lines = chatLines
	model.backchat_lines = backchatLines
	model.console_lines = consoleLines
	dm:__SetDirty("chat_lines")
	dm:__SetDirty("backchat_lines")
	dm:__SetDirty("console_lines")
end

RemakeConsole = function()
	if not dm then
		return
	end
	for i = 1, #chatMessages do
		chatMessages[i].line = BuildLine(chatMessages[i])
	end
	for i = 1, #consoleMessages do
		consoleMessages[i].line = BuildLine(consoleMessages[i])
	end
	SyncMessages()
end

function model.toggleBacklog()
	model.backlog_shown = not model.backlog_shown
	dm:__SetDirty("backlog_shown")
end

function model.toggleConsole()
	model.console_enabled = not model.console_enabled
	dm:__SetDirty("console_enabled")
end

function model.lineClick(id)
	if not options.clickable_points.value then
		return
	end
	local all = { chatMessages, consoleMessages }
	for i = 1, #all do
		for j = 1, #all[i] do
			local msg = all[i][j]
			if msg.id == id and msg.point then
				SetCameraTarget(msg.point.x, msg.point.y, msg.point.z, 1)
				return
			end
		end
	end
end

--------------------------------------------------------------------------------
-- Message intake
--------------------------------------------------------------------------------

local function isChat(msg)
	return msg.msgtype ~= 'other' or chatCore.MessageIsChatInfo(msg)
end

local function AddMessage(msg)
	if options.error_opengl_source.value
		and msg.msgtype == 'other'
		and msg.argument
		and string.find(msg.argument, 'Error: OpenGL: source', 1, true) then
		return
	end
	if msg.msgtype == 'other' and msg.argument and string.find(msg.argument, 'added point', 1, true) then
		return
	end

	local chat = isChat(msg)
	local isPoint = msg.msgtype == 'point' or msg.msgtype == 'label'
	local messages = chat and chatMessages or consoleMessages

	local last = messages[#messages]
	local canDedupe = (isPoint and options.dedupe_points.value) or options.dedupe_messages.value
	if last and canDedupe and last.text == msg.text then
		if isPoint then
			last.point = msg.point
		end
		last.dup = (last.dup or 1) + 1
		last.line = BuildLine(last)
		SyncMessages()
		return
	end

	msg.id = nextLineId
	nextLineId = nextLineId + 1
	msg.dup = 1

	chatCore.detectHighlight(msg)
	msg.line = BuildLine(msg)

	messages[#messages + 1] = msg
	if #messages > MAX_STORED_MESSAGES then
		table.remove(messages, 1)
	end
	SyncMessages()

	if msg.highlight and options.highlight_sound.value then
		PlaySound('highlight')
	elseif msg.msgtype == 'player_to_allies' then
		PlaySound('ally')
	elseif msg.msgtype == 'label' then
		PlaySound('label')
	end

	if WG.enteringText then
		WG.enteringText = false
	end
end

function widget:AddConsoleMessage(msg)
	if not msg or not msg.msgtype then
		return
	end
	AddMessage(msg)
end

function widget:AddMapPoint(playerId, px, py, pz, caption)
	local name, _, spec, _, allyTeamId = Spring.GetPlayerInfo(playerId, false)
	caption = caption or ''
	AddMessage({
		msgtype = (caption:len() > 0) and 'label' or 'point',
		playername = name,
		source = chatCore.getSource(spec, allyTeamId, Spring.GetMyTeamID()),
		text = caption,
		argument = caption,
		priority = 0,
		point = { x = px, y = py, z = pz },
	})
end

function widget:MapDrawCmd(playerId, cmdType, px, py, pz, caption)
	if cmdType == 'point' then
		widget:AddMapPoint(playerId, px, py, pz, caption)
	end
end

--------------------------------------------------------------------------------
-- Players
--------------------------------------------------------------------------------

local function SetPlayerColor(name, teamID, spec)
	if not name then
		return
	end
	if spec then
		teamColors[name] = Rgba(options.color_spec.value)
	else
		local r, g, b, a = Spring.GetTeamColor(teamID)
		teamColors[name] = Rgba({ r or 1, g or 1, b or 1, a or 1 })
	end
end

local function SetupPlayers(playerID)
	if playerID then
		local name, _, spec, teamID = Spring.GetPlayerInfo(playerID, false)
		SetPlayerColor(name, teamID, spec)
		return
	end
	local players = Spring.GetPlayerList() or {}
	for i = 1, #players do
		local name, _, spec, teamID = Spring.GetPlayerInfo(players[i], false)
		SetPlayerColor(name, teamID, spec)
	end
end

local function SetupAIColors()
	local teams = Spring.GetTeamList() or {}
	local gaiaID = Spring.GetGaiaTeamID()
	for i = 1, #teams do
		local teamID = teams[i]
		if teamID ~= gaiaID then
			local _, _, _, isAI = Spring.GetTeamInfo(teamID, false)
			if isAI then
				local _, name = Spring.GetAIInfo(teamID)
				if name then
					local r, g, b, a = Spring.GetTeamColor(teamID)
					teamColors[name] = Rgba({ r or 1, g or 1, b or 1, a or 1 })
				end
			end
		end
	end
end

local function SetupMyself()
	local name = Spring.GetPlayerInfo(Spring.GetMyPlayerID(), false)
	if name then
		chatCore.setHighlightPattern(chatCore.buildHighlightPattern(name))
	end
end

--------------------------------------------------------------------------------
-- Callins
--------------------------------------------------------------------------------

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
		widgetHandler:RemoveWidget(self)
		return
	end
	document:Show()

	SetupMyself()
	SetupPlayers()
	SetupAIColors()

	local spectating = Spring.GetSpectatingState()
	local teams = Spring.GetTeamList(Spring.GetMyAllyTeamID()) or {}
	if #teams == 1 and not spectating then
		noAlly = true
	end

	Spring.SendCommands("bind Any+enter chat")
	Spring.SendCommands("console 0")

	local ok, consoleBuffer = pcall(function()
		return widget.ProcessConsoleBuffer and widget:ProcessConsoleBuffer(nil, MaxLines())
	end)
	if ok and type(consoleBuffer) == 'table' then
		for i = 1, #consoleBuffer do
			widget:AddConsoleMessage(consoleBuffer[i])
		end
	end
end

function widget:PlayerChanged(playerID)
	SetupPlayers(playerID)
end

function widget:GameStart()
	SetupPlayers()
end

function widget:KeyPress(key, modifier, isRepeat)
	if KEYSYMS and key == KEYSYMS.RETURN then
		if noAlly then
			firstEnter = false
		end
		if firstEnter then
			if not (modifier and (modifier.Shift or modifier.Ctrl)) and options.defaultAllyChat.value then
				Spring.SendCommands("chatally")
			end
			firstEnter = false
		end
		WG.enteringText = true
	elseif KEYSYMS and key == KEYSYMS.F9 then
		model.toggleConsole()
	else
		WG.enteringText = false
	end
end

local firstUpdate = true
local lifeTimer = 0
local fadeTimer = 0

function widget:Update(dt)
	if firstUpdate then
		if options.defaultBacklogEnabled.value and not model.backlog_shown then
			model.toggleBacklog()
		end
		firstUpdate = false
	end

	lifeTimer = lifeTimer + dt
	fadeTimer = fadeTimer + dt

	local dirty = false
	if lifeTimer >= UPDATE_PERIOD then
		lifeTimer = 0
		for i = #model.chat_lines, 1, -1 do
			local line = model.chat_lines[i]
			line.life = line.life - UPDATE_PERIOD
			if line.life <= 0 then
				table.remove(model.chat_lines, i)
			end
			dirty = true
		end
	end
	if fadeTimer >= FADE_PERIOD then
		fadeTimer = 0
		for i = 1, #model.chat_lines do
			local line = model.chat_lines[i]
			if line.life <= FADE_LENGTH then
				line.opacity = math.max(0, line.life / FADE_LENGTH)
				dirty = true
			end
		end
	end
	if dirty and dm then
		dm:__SetDirty("chat_lines")
	end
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
	Spring.SendCommands({ "console 1" })
end
