--------------------------------------------------------------------------------
-- RmlUi chat console - logic core
--
-- Pure logic extracted from gui_chili_chat2_1.lua: message classification,
-- highlight detection, hide filtering and display formatting. No engine
-- calls; every setting is read from the config table passed to
-- CreateChatCore, so this file tests standalone and backs any renderer.
--
-- Format strings (MESSAGE_RULES) use two placeholders:
--   $var   - substituted from message fields ($playername, $argument, ...)
--   #x     - colour switch: #a lly, #e veryone, #o ther, #s pec,
--            #h ighlight, #p layer (sender's own colour)
--
-- config:
--   rules         = message rule table (defaults to MESSAGE_RULES)
--   outputFormats = { [msgtype] = selected output index } for rules with
--                   multiple output formats (falls back to the default-flagged
--                   entry, otherwise 1)
--   options       = shared widget options table ({name = {value = ...}})
--   highlightPattern = initial case-insensitive name pattern
--------------------------------------------------------------------------------

local MESSAGE_RULES = {
	player_to_allies = {
		name = "Player to allies message",
		output = {
			{
				name = "Only bracket in player's color, message in 'ally' color",
				format = '#p<#e$playername#p> #a$argument',
			},
			{
				name = "Playername in his color, message in 'ally' color",
				format = '#p<$playername> #a$argument',
				default = true,
			},
			{
				name = "Playername and message in player's color",
				format = '#p<$playername> $argument',
			},
		},
	},
	player_to_player_received = { format = '#p*$playername* $argument' },
	player_to_player_sent = { format = '#p -> *$playername* $argument' },
	player_to_specs = { format = '#p<$playername> #s$argument' },
	player_to_everyone = { format = '#p<$playername> #e$argument' },

	spec_to_specs = { format = '#s[$playername] $argument' },
	spec_to_allies = { format = '#s[$playername] $argument' },
	spec_to_everyone = { format = '#s[$playername] #e$argument' },

	replay_spec_to_specs = { format = '#s[$playername (replay)] $argument' },
	replay_spec_to_allies = { format = '#s[$playername (replay)] $argument' },
	replay_spec_to_everyone = { format = '#s[$playername (replay)] #e$argument' },

	label = { format = '#p *** $playername added label \'$argument\'' },
	point = { format = '#p *** $playername added point' },
	autohost = { format = '#o> $argument', noplayername = true },
	other = { format = '#o$text' },
	game_message = { format = '#o$text' },
	game_priority_message = { format = '#o$text' },
	userinfo = { format = '#o$text' },
}

-- Engine console noise that should never reach the chat display.
local CHAT_INFO_PATTERNS = {
	'Speed set to',
	'following',
	'Connection attempted',
	'exited',
	'is no more',
	'paused the game',
	'Sync error for',
	'Cheating is',
	'resigned',
}

-- Engine messages counted as info only when both substrings appear.
local CHAT_INFO_PATTERNS_ANY2 = {
	{ 'left the game', 'Player' },
}

local function CreateChatCore(config)
	config = config or {}
	local rules = config.rules or MESSAGE_RULES
	local outputFormats = config.outputFormats or {}

	-- Reads a boolean setting; accepts shared-widget option entries
	-- ({value = ...}) as well as plain values, either under config.options
	-- or directly on the config table.
	local function getOption(name)
		local option = config.options and config.options[name]
		if type(option) == 'table' then
			return option.value
		end
		if option ~= nil then
			return option
		end
		return config[name]
	end

	--------------------------------------------------------------------------------
	-- Case-insensitive pattern helpers
	--------------------------------------------------------------------------------

	local function nocase(s)
		local result = string.gsub(s, "%a", function(c)
			return string.format("[%s%s]", string.lower(c), string.upper(c))
		end)
		return result
	end

	local function escapePatternMatchChars(s)
		local result = string.gsub(s, "(%W)", "%%%1")
		return result
	end

	local function caseInsensitivePattern(s)
		return nocase(escapePatternMatchChars(s))
	end

	--------------------------------------------------------------------------------
	-- Output format selection
	--------------------------------------------------------------------------------

	local function getMessageRuleOptionName(msgtype, suboption)
		return msgtype .. "_" .. suboption
	end

	local function getOutputFormat(msgtype)
		local rule = rules[msgtype]
		if not rule then
			return nil
		end
		if not rule.output then
			return rule.format
		end
		local selected = outputFormats[msgtype]
		if not selected then
			for i, output in ipairs(rule.output) do
				if output.default then
					selected = i
					break
				end
			end
		end
		local choice = rule.output[selected or 1]
		return choice and choice.format or rule.format
	end

	--------------------------------------------------------------------------------
	-- Message classification
	--------------------------------------------------------------------------------

	local function MessageIsChatInfo(msg)
		if not msg or not msg.argument then
			return false
		end
		local argument = msg.argument
		for _, pattern in ipairs(CHAT_INFO_PATTERNS) do
			if string.find(argument, pattern, 1, true) then
				return true
			end
		end
		for _, pair in ipairs(CHAT_INFO_PATTERNS_ANY2) do
			if string.find(argument, pair[1], 1, true) and string.find(argument, pair[2], 1, true) then
				return true
			end
		end
		return false
	end

	local highlightPattern = config.highlightPattern

	local function setHighlightPattern(pattern)
		highlightPattern = pattern
	end

	local function detectHighlight(msg)
		if not msg then
			return false
		end
		-- private messages always highlight when the option is on
		if msg.msgtype == 'player_to_player_received' and getOption('highlight_all_private') then
			msg.highlight = true
			return true
		end
		-- otherwise the message source must pass its filter first
		local source = msg.source
		if (source == 'ally' and not getOption('highlight_filter_allies'))
			or (source == 'enemy' and not getOption('highlight_filter_enemies'))
			or (source == 'spec' and not getOption('highlight_filter_specs'))
			or (source == 'other' and not getOption('highlight_filter_other')) then
			return false
		end
		if msg.argument and highlightPattern and string.find(msg.argument, highlightPattern) then
			msg.highlight = true
			return true
		end
		return false
	end

	local function hideMessage(msg)
		if not msg then
			return false
		end
		if msg.msgtype == 'spec_to_everyone' and getOption('hideSpec') then return true end
		if msg.msgtype == 'player_to_allies' and getOption('hideAlly') then return true end
		if msg.msgtype == 'point' and getOption('hidePoint') then return true end
		if msg.msgtype == 'label' and getOption('hideLabel') then return true end
		if msg.msgtype == 'other' and getOption('hideLog') and not MessageIsChatInfo(msg) then
			return true
		end
		return false
	end

	-- Message source bucket for map points/labels; myTeamID is injected so the
	-- core stays engine-free. Mirrors the widget's original comparison.
	local function getSource(spec, allyTeamId, myTeamID)
		if spec then
			return 'spec'
		end
		if myTeamID ~= nil and allyTeamId == myTeamID then
			return 'ally'
		end
		return 'enemy'
	end

	--------------------------------------------------------------------------------
	-- Formatting
	--------------------------------------------------------------------------------

	-- Flat substitution: resolves $vars from the message and #tokens from
	-- incolors into one display string (colors embedded as raw values).
	local function formatMessage(msg, incolors)
		if not msg then
			return ''
		end
		local format = getOutputFormat(msg.msgtype)
		if not format then
			return ''
		end
		incolors = incolors or {}
		local result = format:gsub('([%$#]%w+)', function(parameter)
			if parameter:sub(1, 1) == '$' then
				local value = msg[parameter:sub(2)]
				return value ~= nil and tostring(value) or parameter
			end
			if parameter == '#p' then
				return (msg.playername and incolors[msg.playername]) or incolors['#o'] or parameter
			end
			local color = incolors[parameter]
			return color or parameter
		end)
		return result
	end

	-- Segment substitution for structural renderers (RmlUi spans): walks the
	-- format string once, so tokens inside $var values are never mistaken for
	-- colour switches. Returns an array of { color = string, text = string }
	-- with colors resolved from incolors ('#p' resolves to the sender's color,
-- falling back to the 'other' color when the player is unknown).
	local function formatSegments(msg, incolors)
		if not msg then
			return {}
		end
		local format = getOutputFormat(msg.msgtype)
		if not format then
			return {}
		end
		incolors = incolors or {}

		local segments = {}
		local currentColor = incolors['#o']
		local buf = {}

		local function flush()
			if #buf > 0 then
				segments[#segments + 1] = { color = currentColor, text = table.concat(buf) }
				buf = {}
			end
		end

		local i = 1
		while i <= #format do
			local varName = string.match(format, '^%$(%w+)', i)
			if varName then
				local value = msg[varName]
				buf[#buf + 1] = value ~= nil and tostring(value) or ('$' .. varName)
				i = i + #varName + 1
			else
				local token = string.match(format, '^#(%a)', i)
				if token then
					local color
					if token == 'p' then
						color = (msg.playername and incolors[msg.playername]) or incolors['#o']
					else
						color = incolors['#' .. token]
					end
					if color then
						flush()
						currentColor = color
					else
						-- unknown token stays as literal text, as in the flat path
						buf[#buf + 1] = '#' .. token
					end
					i = i + 2
				else
					buf[#buf + 1] = string.sub(format, i, i)
					i = i + 1
				end
			end
		end
		flush()
		return segments
	end

	return {
		rules = rules,
		getOption = getOption,
		getMessageRuleOptionName = getMessageRuleOptionName,
		getOutputFormat = getOutputFormat,
		getOutputRuleName = function(msgtype)
			local rule = rules[msgtype]
			return rule and rule.name or nil
		end,
		MessageIsChatInfo = MessageIsChatInfo,
		detectHighlight = detectHighlight,
		setHighlightPattern = setHighlightPattern,
		buildHighlightPattern = caseInsensitivePattern,
		getHighlightPattern = function() return highlightPattern end,
		hideMessage = hideMessage,
		getSource = getSource,
		formatMessage = formatMessage,
		formatSegments = formatSegments,
	}
end

return CreateChatCore
