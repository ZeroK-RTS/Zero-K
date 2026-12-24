--------------------------------------------------------------------------------
-- RmlUi Chat Console
--
-- RmlUi port of Chili Chat (gui_chili_chat2_1). Message classification,
-- output formats, highlight/hide rules and color-token substitution live in
-- api_rmlui_chat_core.lua; this widget owns display state, dedupe and the
-- engine callins (AddConsoleMessage, MapDrawCmd, KeyPress).
--
-- Deviations from the chili original:
-- - messages render as nested color spans instead of chili color escapes
-- - the engine input-text repositioning (inputtextgeo) is not replicated
-- - option values live under Settings/HUD Panels/Chat (RmlUi Console)
--------------------------------------------------------------------------------

function widget:GetInfo()
	return {
		name      = "RmlUi Chat Console",
		desc      = "RmlUi port of the Chili chat console",
		author    = "CarRepairer, Licho, Shaun",
		date      = "2012, 2026",
		license   = "GNU GPL, v2 or later",
		layer     = 50,
		enabled   = false,
	}
end

include("keysym.lua")

local MODEL_NAME = "zk_chat_console"
local DOC_PATH = "LuaUI/Widgets/rmlui/chat.rml"

local MAX_STORED_MESSAGES = 300
local HIGHLIGHT_SURROUND_1 = " >>> "
local HIGHLIGHT_SURROUND_2 = " <<<"
local DEDUPE_SUFFIX = "x "

local SOUNDS = {
	ally = "sounds/talk.wav",
	label = "sounds/talk.wav",
	highlight = "LuaUI/Sounds/communism/cash-register-01.wav",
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

--------------------------------------------------------------------------------
-- Options
--------------------------------------------------------------------------------

local RemakeConsole

options_path = 'Settings/HUD Panels/Chat/RmlUi Console'
options_order = {
	'lblGeneral',
	'max_lines', 'defaultAllyChat',
	'color_chat', 'color_ally', 'color_other', 'color_spec',
	'lblFilter',
	'hideSpec', 'hideAlly', 'hidePoint', 'hideLabel', 'hideLog',
	'error_opengl_source',
	'lblHighlight',
	'highlight_all_private',
	'highlight_filter_allies', 'highlight_filter_enemies',
	'highlight_filter_specs', 'highlight_filter_other',
	'highlight_surround', 'highlight_sound', 'color_highlight',
	'lblDedupe',
	'dedupe_messages', 'dedupe_points', 'color_dup',
	'lblAutohide',
	'autohide', 'autohide_time',
}


options = {
	lblGeneral = { name = 'General', type = 'label' },
	lblFilter = { name = 'Filtering', type = 'label' },
	lblHighlight = { name = 'Highlighting', type = 'label' },
	lblDedupe = { name = 'Deduplication', type = 'label' },
	lblAutohide = { name = 'Auto Hiding', type = 'label' },

	max_lines = {
		name = 'Maximum lines',
		type = 'number',
		value = 60, min = 10, max = 100, step = 1,
		OnChange = function() RemakeConsole() end,
	},
	defaultAllyChat = {
		name = 'Default to ally chat at game start',
		type = 'bool', value = true, noHotkey = true,
	},

	color_chat = { name = 'Everyone chat color', type = 'colors', value = { 1, 1, 1, 1 }, OnChange = function() RemakeConsole() end },
	color_ally = { name = 'Ally chat color', type = 'colors', value = { 0.2, 1, 0.2, 1 }, OnChange = function() RemakeConsole() end },
	color_other = { name = 'Other text color', type = 'colors', value = { 0.6, 0.6, 0.6, 1 }, OnChange = function() RemakeConsole() end },
	color_spec = { name = 'Spectator color', type = 'colors', value = { 0.8, 0.8, 0.8, 1 }, OnChange = function() RemakeConsole() end },
	color_highlight = { name = 'Highlight mark color', type = 'colors', value = { 1, 1, 0.2, 1 }, OnChange = function() RemakeConsole() end },
	color_dup = { name = 'Duplicate mark color', type = 'colors', value = { 1, 0.2, 0.2, 1 }, OnChange = function() RemakeConsole() end },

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
	highlight_surround = {
		name = 'Surround highlighted messages',
		type = 'bool', value = true, OnChange = function() RemakeConsole() end,
	},
	highlight_sound = { name = 'Play a sound on highlight', type = 'bool', value = false, noHotkey = true },

	dedupe_messages = { name = 'Dedupe messages', type = 'bool', value = true, noHotkey = true },
	dedupe_points = { name = 'Dedupe points and labels', type = 'bool', value = true, noHotkey = true },

	autohide = {
		name = 'Auto-hide when inactive',
		type = 'bool', value = false, OnChange = function() RemakeConsole() end,
	},
	autohide_time = {
		name = 'Auto-hide delay (seconds)',
		type = 'number', value = 8, min = 1, max = 30, step = 1,
	},
}

--------------------------------------------------------------------------------
-- Core
--------------------------------------------------------------------------------

local VFSInclude = VFS.Include
local CreateChatCore = VFSInclude("LuaUI/Widgets/api_rmlui_chat_core.lua")

local outputFormats = {}
local chatCore = CreateChatCore({
	options = options,
	outputFormats = outputFormats,
})

-- options entry for the per-rule output format selection
for msgtype, rule in pairs(chatCore.rules) do
	if rule.output then
		local optionName = chatCore.getMessageRuleOptionName(msgtype, 'output_format')
		options_order[#options_order + 1] = optionName
		local items = {}
		local defaultValue = 1
		for i, output in ipairs(rule.output) do
			items[i] = { key = tostring(i), name = output.name }
			if output.default then
				defaultValue = i
			end
		end
		options[optionName] = {
			name = 'Format: ' .. (rule.name or msgtype),
			type = 'list',
			value = tostring(defaultValue),
			items = items,
			OnChange = function(self)
				outputFormats[msgtype] = tonumber(self.value) or 1
				RemakeConsole()
			end,
		}
		outputFormats[msgtype] = defaultValue
	end
end

--------------------------------------------------------------------------------
-- State
--------------------------------------------------------------------------------

local rmlContext, document, dm
local buffer = {}        -- every accepted message, oldest first
local incolors = {}      -- '#a'/'#e'/'#o'/'#s'/'#h'/'#p' + playername -> color string
local dupColor = '#o'
local nextMsgId = 1
local visible = false
local timeOpened = nil
local firstEnter = true
local noAlly = false

WG.enteringText = false
WG.chat = WG.chat or {}

local model = {
	messages = {},
}

local function ShowConsole()
	if not visible and document then
		document:Show()
		visible = true
	end
	timeOpened = Spring.GetTimer()
end

local function HideConsole()
	if visible and document then
		document:Hide()
		visible = false
	end
	timeOpened = nil
end

WG.chat.showConsole = ShowConsole
WG.chat.hideConsole = HideConsole

local function MaxLines()
	return math.max(1, math.floor(options.max_lines.value or 60))
end

local function Rgba(c)
	return string.format('rgba(%d, %d, %d, %d)',
		math.floor(c[1] * 255 + 0.5),
		math.floor(c[2] * 255 + 0.5),
		math.floor(c[3] * 255 + 0.5),
		math.floor((c[4] or 1) * 255 + 0.5))
end

local function BuildLine(msg)
	local parts = {}
	if (msg.dup or 1) > 1 then
		parts[#parts + 1] = { color = dupColor, text = msg.dup .. DEDUPE_SUFFIX }
	end
	if msg.highlight and options.highlight_surround.value then
		parts[#parts + 1] = { color = incolors['#h'], text = HIGHLIGHT_SURROUND_1 }
	end
	local segs = chatCore.formatSegments(msg, incolors)
	for i = 1, #segs do
		parts[#parts + 1] = segs[i]
	end
	if msg.highlight and options.highlight_surround.value then
		parts[#parts + 1] = { color = incolors['#h'], text = HIGHLIGHT_SURROUND_2 }
	end
	return {
		id = msg.id,
		dup = msg.dup or 1,
		ispoint = msg.point ~= nil,
		highlight = msg.highlight and true or false,
		parts = parts,
	}
end

local function SyncMessages()
	if not dm then
		return
	end
	local visibleMsgs = {}
	for i = 1, #buffer do
		if not chatCore.hideMessage(buffer[i]) then
			visibleMsgs[#visibleMsgs + 1] = buffer[i].line
		end
	end
	while #visibleMsgs > MaxLines() do
		table.remove(visibleMsgs, 1)
	end
	model.messages = visibleMsgs
	dm:__SetDirty('messages')
end

RemakeConsole = function()
	if not dm then
		return
	end
	for i = 1, #buffer do
		buffer[i].line = BuildLine(buffer[i])
	end
	dupColor = Rgba(options.color_dup.value)
	SyncMessages()
	if options.autohide.value then
		HideConsole()
	else
		ShowConsole()
	end
end

RemakeConsole = RemakeConsole

--------------------------------------------------------------------------------
-- Message intake
--------------------------------------------------------------------------------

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

	local last = buffer[#buffer]
	local canDedupe = ((msg.msgtype == 'point' or msg.msgtype == 'label') and options.dedupe_points.value)
		or options.dedupe_messages.value
	if last and canDedupe and last.text == msg.text then
		last.dup = (last.dup or 1) + 1
		if msg.point then
			last.point = msg.point
		end
		last.line = BuildLine(last)
		SyncMessages()
		return
	end

	msg.id = nextMsgId
	nextMsgId = nextMsgId + 1
	msg.dup = 1

	chatCore.detectHighlight(msg)
	msg.line = BuildLine(msg)
	buffer[#buffer + 1] = msg
	if #buffer > MAX_STORED_MESSAGES then
		table.remove(buffer, 1)
	end
	SyncMessages()
	ShowConsole()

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
		text = 'MapDrawCmd ' .. caption,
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
-- Colors / players
--------------------------------------------------------------------------------

local function SetupColors()
	incolors['#a'] = Rgba(options.color_ally.value)
	incolors['#e'] = Rgba(options.color_chat.value)
	incolors['#o'] = Rgba(options.color_other.value)
	incolors['#s'] = Rgba(options.color_spec.value)
	incolors['#h'] = Rgba(options.color_highlight.value)
	dupColor = Rgba(options.color_dup.value)
end

local function SetPlayerColor(name, teamID, spec)
	if not name then
		return
	end
	if spec then
		incolors[name] = incolors['#s']
	else
		local r, g, b, a = Spring.GetTeamColor(teamID)
		incolors[name] = Rgba({ r or 1, g or 1, b or 1, a or 1 })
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
				local r, g, b, a = Spring.GetTeamColor(teamID)
				if name then
					incolors[name] = Rgba({ r or 1, g or 1, b or 1, a or 1 })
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

local function SetupAll()
	SetupMyself()
	SetupColors()
	SetupPlayers()
	SetupAIColors()
end

--------------------------------------------------------------------------------
-- Model handlers
--------------------------------------------------------------------------------

function model.lineClick(id)
	local msg
	for i = 1, #buffer do
		if buffer[i].id == id then
			msg = buffer[i]
			break
		end
	end
	if msg and msg.point then
		SetCameraTarget(msg.point.x, msg.point.y, msg.point.z, 1)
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

	SetupAll()

	local spectating = Spring.GetSpectatingState()
	local teams = Spring.GetTeamList(Spring.GetMyAllyTeamID()) or {}
	if #teams == 1 and not spectating then
		noAlly = true
	end

	Spring.SendCommands("bind Any+enter chat")
	Spring.SendCommands("console 0")

	if options.autohide.value then
		HideConsole()
	else
		ShowConsole()
	end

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
		ShowConsole()
	else
		WG.enteringText = false
	end
end

function widget:Update()
	if options.autohide.value and timeOpened
		and Spring.DiffTimers(Spring.GetTimer(), timeOpened) > options.autohide_time.value then
		HideConsole()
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
