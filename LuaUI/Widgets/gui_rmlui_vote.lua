--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function widget:GetInfo()
  return {
    name      = "RmlUi Vote Display",
    desc      = "GUI for votes (RmlUi port of Chili Vote Display)",
    author    = "KingRaptor",
    date      = "2025",
    license   = "GNU GPL, v2 or later",
    layer     = -9,
    enabled   = false  --  pilot: opt-in until parity with the Chili version is verified
  }
end
--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
local VOTE_SPAM_DELAY = 1	--seconds
local CAN_RESIGN_VOTE_WHILE_RESIGNED = true

local string_success = "END:SUCCESS"
local string_fail = "END:FAILED"
local string_vote = {"!y=", "!n="}
local string_titleStart = "Poll: "
local string_endvote = " poll cancelled"
local string_titleEnd = "?"
local string_noVote = "There is no poll going on, start some first"
local string_votemove = "Do you want to join"

local MODEL_NAME = "zk_vote"

local voteCount, voteMax = {}, {}
local pollActive = false
local hidePoll = false
local votingForceStart = false

local rmlContext, document, dm

local lastClickTimestamp = 0
local function CheckForVoteSpam (currentTime) --// function return "true" if not a voteSpam
	local elapsedTimeFromLastClick = currentTime - lastClickTimestamp
	if elapsedTimeFromLastClick < VOTE_SPAM_DELAY then
		return false
	else
		lastClickTimestamp= currentTime
		return true
	end
end

local model = {
	title = "",
	yes_text = "?/?",
	no_text = "?/?",
	yes_pct = "0%",
	no_pct = "0%",
	can_vote = true,
	cast = function(vote)
		if CheckForVoteSpam(os.clock()) then
			Spring.SendCommands({'say !vote ' .. vote})
		end
	end,
	hide = function()
		hidePoll = true
		if document then
			document:Hide()
		end
	end,
}

local function SetVote(i, count, max)
	voteCount[i] = count
	voteMax[i] = max
	local pct = math.floor(100 * count / max)
	if i == 1 then
		dm.yes_text = count .. "/" .. max
		dm.yes_pct = pct .. "%"
	else
		dm.no_text = count .. "/" .. max
		dm.no_pct = pct .. "%"
	end
end

local function GetVotes(line)
	for i=1, 2 do
		local index_init = line:find(string_vote[i])
		local index_votesHave = line:find("%d[%d/]", index_init)
		local index_votesHaveEnd = line:find("/", index_votesHave) - 1
		local index_votesNeeded = index_votesHaveEnd + 2
		local index_votesNeededEnd = ( line:find("[,]", index_votesNeeded) or line:find("]", index_votesNeeded) ) - 1

		local numVotes = tonumber(line:sub(index_votesHave, index_votesHaveEnd))
		local maxVotes = tonumber(line:sub(index_votesNeeded, index_votesNeededEnd))
		SetVote(i, numVotes, maxVotes)
	end
end

local function ResetVoteState()
	for i=1,2 do
		voteCount[i] = 0
		voteMax[i] = 1	-- protection against div0
	end
	if dm then
		dm.yes_text = "?/?"
		dm.no_text = "?/?"
		dm.yes_pct = "0%"
		dm.no_pct = "0%"
		dm.can_vote = true
	end
end

local function RemoveWindow()
	pollActive = false
	if document then
		document:Hide()
	end
	ResetVoteState()
end

function widget:AddConsoleMessage(msg)
	local line = msg.text
	if votingForceStart and line:sub(1,7) == "GameID:" then
		RemoveWindow()
		votingForceStart = false
	end
	if msg.msgtype ~= "autohost" then	-- no spoofing messages
		return false
	end
	if line:find(string_success) or line:find(string_fail) or line:find(string_endvote) or line:find(string_noVote) or ((not Spring.GetSpectatingState()) and line:find(string_votemove)) then	--terminate existing vote
		RemoveWindow()
		votingForceStart = false
	elseif line:find(string_titleStart) and line:find(string_vote[1]) and line:find(string_vote[2]) then	--start new vote
		if not pollActive then -- new poll was called
			pollActive = true
			hidePoll = false
			if document then
				document:Show()
			end
		end
		if not hidePoll then -- only draw when X button was not pressed
			local indexStart = select(2, line:find(string_titleStart))
			local indexEnd = line:find(string_titleEnd)
			if not (indexStart and indexEnd) then
				-- malformed poll line
				Spring.Log(widget:GetInfo().name, LOG.ERROR, "malformed poll notification text")
				return
			end

			local title = line:sub(indexStart, indexEnd - 1)
			local canVote = true
			if title:find("Resign team ") then	-- handle resign vote
				local allyTeamID = string.match(title, '%d+') - 1
				local teamName = Spring.GetGameRulesParam("allyteam_long_name_" .. allyTeamID)
				local spec = Spring.GetSpectatingState()

				local isSameAllyTeam = (not spec) and (allyTeamID == Spring.GetLocalAllyTeamID())
				local canVoteAsSpec = spec and (Spring.GetPlayerRulesParam(Spring.GetLocalPlayerID(), "initiallyPlayingPlayer") == 1) and CAN_RESIGN_VOTE_WHILE_RESIGNED
				if isSameAllyTeam or canVoteAsSpec then
					title = "Vote: resign?"
				else
					title = teamName .. " voting on resign..."
					canVote = false
				end
			else
				title = "Vote: " .. title .. "?"
				votingForceStart = ((title:find("force game"))~=nil)
			end
			dm.title = title
			dm.can_vote = canVote
			GetVotes(line)
		end
	end
	return false
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function widget:Initialize()
	if not RmlUi then
		widgetHandler:RemoveWidget(self)
		return
	end
	rmlContext = RmlUi.GetContext("shared")
	dm = rmlContext:OpenDataModel(MODEL_NAME, model)
	if not dm then
		Spring.Log(widget:GetInfo().name, LOG.ERROR, "failed to open data model")
		widgetHandler:RemoveWidget(self)
		return
	end
	document = rmlContext:LoadDocument("LuaUI/Widgets/rmlui/vote.rml", widget)
	if not document then
		Spring.Log(widget:GetInfo().name, LOG.ERROR, "failed to load vote document")
		widgetHandler:RemoveWidget(self)
		return
	end
	document:Hide()
end

function widget:Shutdown()
	if document then
		document:Close()
		document = nil
	end
	if rmlContext and dm then
		rmlContext:RemoveDataModel(MODEL_NAME)
		dm = nil
	end
end

function widget:Reload()
	if not document then
		return
	end
	self:Shutdown()
	self:Initialize()
end
