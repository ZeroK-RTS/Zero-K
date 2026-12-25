--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function widget:GetInfo()
	return {
		name     = "RmlUi Vote Display",
		desc     = "GUI for votes (RmlUi version of Chili Vote Display)",
		author   = "KingRaptor, Sparkezel",
		date     = "2025",
		license  = "GNU GPL, v2 or later",
		layer    = -9,
		enabled  = false,
		replaces = "Chili Vote Display",
	}
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local RmlWindow = VFS.Include("LuaUI/Headers/rmlui/window.lua")

local window

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local voteCount, voteMax = {}, {}
local pollActive = false
local hidePoll = false
local votingForceStart = false

local string_success = "END:SUCCESS"
local string_fail = "END:FAILED"
local string_vote = {"!y=", "!n="}
local string_titleStart = "Poll: "
local string_endvote = " poll cancelled"
local string_titleEnd = "?"
local string_noVote = "There is no poll going on, start some first"
local string_votemove = "Do you want to join"

local springieName = Spring.GetModOptions().springiename or ''

local VOTE_SPAM_DELAY = 1	--seconds
local CAN_RESIGN_VOTE_WHILE_RESIGNED = true

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
local function GetVotes(line)
	for i=1, 2 do
		local index_init = line:find(string_vote[i])
		local index_votesHave = line:find("%d[%d/]", index_init)
		local index_votesHaveEnd = line:find("/", index_votesHave) - 1
		local index_votesNeeded = index_votesHaveEnd + 2
		local index_votesNeededEnd = ( line:find("[,]", index_votesNeeded) or line:find("]", index_votesNeeded) ) - 1

		local numVotes = tonumber(line:sub(index_votesHave, index_votesHaveEnd))
		local maxVotes = tonumber(line:sub(index_votesNeeded, index_votesNeededEnd))
		voteCount[i] = numVotes
		voteMax[i] = maxVotes
		window:Set("votes" .. i, voteCount[i] .. "/" .. voteMax[i])
		window:Set("progress" .. i, math.min(100, 100*voteCount[i]/voteMax[i]) .. "%")
	end
end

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

local function RemoveWindow()
	WG.lastPoll = nil
	pollActive = false
	window:Hide()
	window:Set("canVote", true)
	for i=1,2 do
		voteCount[i] = 0
		voteMax[i] = 1	-- protection against div0
		window:Set("progress" .. i, "0%")
	end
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
			window:Show()
		end
		if not hidePoll then -- only draw when X button was not pressed
			WG.lastPoll = {text = line, msgtype = msg.msgtype} -- for the other version of this window
			local indexStart = select(2, line:find(string_titleStart))
			local indexEnd = line:find(string_titleEnd)
			if not (indexStart and indexEnd) then
				-- malformed poll line
				Spring.Log(widget:GetInfo().name, LOG.ERROR, "malformed poll notification text")
				return
			end
			
			local title = line:sub(indexStart, indexEnd - 1)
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
					window:Set("canVote", false)
				end
			else
				title = "Vote: " .. title .. "?"
				votingForceStart = ((title:find("force game"))~=nil)
			end
			window:Set("title", title)
			GetVotes(line)
		end
	end
	return false
end

local function CastVote(vote)
	if CheckForVoteSpam(os.clock()) then
		Spring.SendCommands({"say !vote " .. vote})
	end
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

-- The version of this window that takes over in the same frame shows the vote again.
function widget:Shutdown()
	if WG.lastPoll then
		WG.lastPoll.lastFrame = Spring.GetDrawFrame()
	end
end

function widget:Initialize()
	window = RmlWindow.New(widget, {
		name = "votes",
		document = "LuaUI/Widgets/rmlui/vote.rml",
		modelName = "zk_vote",
		model = {
			title = "",
			canVote = true,
			votes1 = "?/?",
			votes2 = "?/?",
			progress1 = "0%",
			progress2 = "0%",
		},
		right = 2,
		y = "45%",
		width = 300,
		height = 120,
		minWidth = 50,
		minHeight = 50,
		dockable = true,
		dockableSavePositionOnly = true,
		draggable = true,
		tweakDraggable = true,
		tweakResizable = true,
	})
	if not window then
		widgetHandler:RemoveWidget()
		return
	end
	for i = 1, 2 do
		voteCount[i] = 0
		voteMax[i] = 1	-- protection against div0
		window:OnClick("vote" .. i, function()
			CastVote(i)
		end)
	end
	window:OnClick("hide", function()
		window:Hide()
		hidePoll = true
		WG.lastPoll = nil
	end)
	local poll = WG.lastPoll
	WG.lastPoll = nil
	if poll and poll.lastFrame == Spring.GetDrawFrame() then
		widget:AddConsoleMessage(poll)
	end
end
