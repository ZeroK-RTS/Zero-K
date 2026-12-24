--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function widget:GetInfo()
	return {
		name    = "RmlUi Replay control buttons",
		desc    = "Graphical buttons for controlling replay speed, pausing and skipping pregame chatter (RmlUi port of Replay control buttons)",
		author  = "knorke",
		date    = "August 2012",
		license = "stackable",
		layer   = 1,
		handler = true,
		enabled = false
	}
end

-- 5 May 2015 added progress bar, by xponen

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local widgetName = widget:GetInfo().name
local modf = math.modf
local format = string.format

local MODEL_NAME = "zk_replay_controls"
local DOC_PATH = "LuaUI/Widgets/rmlui/replay_controls.rml"

local rmlContext, document, dm

---------------------------------
-- Globals
---------------------------------
local maxSpeed = 50
local speeds = { 0.5, 1, 2, 3, 5, maxSpeed }
local speedLabels = { "0.5x", "1x", "2x", "3x", "5x", WG.Translate("interface", "replay_controls_speed_max" ) }
local isPaused = false
local skipped = false
local fastForwardTo = -1
local currentFrameTime = 0
local demoStarted = false
local showProgress = true
local currSpeed = 2 --default button setting
local replayLen

local model
model = {
	speed_buttons = {},
	play_label = 'pause',
	playpause_tooltip = '',
	skip_label = '',
	skip_tooltip = '',
	skip_visible = false,
	speed_fill = '0%',
	speed_color = 'rgba(229,38,51,191)',
	target_fill = '0%',
	click_speed = function(ev, i)
		snapButton(i)
		model.target_fill = '0%'
		if dm then dm:__SetDirty("target_fill") end
		setReplaySpeed (speeds[i], i)
	end,
	click_playpause = function()
		currentFrameTime = -3
		if (isPaused) then
			unpause()
		else
			pause()
		end
	end,
	click_skip = function()
		skipPreGameChatter ()
	end,
}

---------------------------------
---------------------------------

local function RebuildSpeedButtons()
	local t = dm:__GetTable()
	t.speed_buttons = {}
	for i = 1, #speeds do
		t.speed_buttons[i] = {
			label = speedLabels[i],
			tooltip = WG.Translate("interface", "replay_controls_speed_tooltip", {speed = speedLabels[i]}),
			selected = (i == currSpeed),
		}
	end
	dm:__SetDirty("speed_buttons")
end

function snapButton(pushButton)
	currSpeed = pushButton
	RebuildSpeedButtons()
end

function pause(supressCommand)
	Spring.Echo ("Playback paused")
	if not supressCommand then
		Spring.SendCommands ("pause 1")
	end
	isPaused = true
	model.play_label = "play"
	if dm then dm:__SetDirty("play_label") end
end

function unpause(supressCommand)
	Spring.Echo ("Playback continued")
	if not supressCommand then
		Spring.SendCommands ("pause 0")
	end
	isPaused = false
	model.play_label = "pause"
	if dm then dm:__SetDirty("play_label") end
end

function setReplaySpeed (speed, i)
	local s = Spring.GetGameSpeed()
	if (speed > s) then	--speedup
		Spring.SendCommands ("setminspeed " .. speed)
		Spring.SendCommands ("setminspeed " .. 0.1)
	else
		Spring.SendCommands ("setmaxspeed " .. speed)
		Spring.SendCommands ("setmaxspeed " .. maxSpeed)
	end
	currSpeed = i
	RebuildSpeedButtons()
end

local function SetupUI()
	if Spring.GetReplayLength and Spring.GetReplayLength() == 0 then --replay info broken
		showProgress = false
		replayLen = 100
	else
		replayLen = (Spring.GetReplayLength and Spring.GetReplayLength() or 100) * 30 -- in frame
	end
	local frame = Spring.GetGameFrame()

	model.play_label = isPaused and "play" or "pause"
	if dm then dm:__SetDirty("play_label") end
	model.playpause_tooltip = WG.Translate("interface", "replay_controls_playback_tooltip")
	if dm then dm:__SetDirty("playpause_tooltip") end
	model.skip_label = WG.Translate("interface", "replay_controls_skip_pregame")
	if dm then dm:__SetDirty("skip_label") end
	model.skip_tooltip = WG.Translate("interface", "replay_controls_skip_pregame_tooltip")
	if dm then dm:__SetDirty("skip_tooltip") end
	model.skip_visible = (frame == 0)
	if dm then dm:__SetDirty("skip_visible") end
	model.speed_fill = showProgress and (math.floor(frame/replayLen*100) .. "%") or '0%'
	if dm then dm:__SetDirty("speed_fill") end

	RebuildSpeedButtons()
end

local lastSkippedTime = 0
function widget:Update(dt)
	if skipped and demoStarted then --do not do "skip 1" at or before demoStart because,it Hung Spring/broke the command respectively.
		if lastSkippedTime > 1.5 then
			Spring.SendCommands("skip 1")
			lastSkippedTime = 0
		else
			lastSkippedTime = lastSkippedTime + dt
		end
	end
	currentFrameTime = currentFrameTime + dt
	if currentFrameTime > 0 then
		if (currentFrameTime > 1) ~= isPaused then
			if not isPaused then
				pause(true)
			else
				unpause(true)
			end
		end
	end
end

function widget:GameFrame (f)
	if currentFrameTime > 0 then
		currentFrameTime = 0
	end
	if (fastForwardTo > 0) then
		if f == fastForwardTo then
			pause ()
			snapButton(2)
			model.target_fill = '0%'
			if dm then dm:__SetDirty("target_fill") end
			setReplaySpeed (speeds[2], 2)
			fastForwardTo = -1
		elseif f > fastForwardTo then
			model.target_fill = '0%'
			if dm then dm:__SetDirty("target_fill") end
			fastForwardTo = -1
		end
	end
	if (f == 1) then
		model.skip_visible = false
		if dm then dm:__SetDirty("skip_visible") end
		skipped = false
		lastSkippedTime = nil
		widgetHandler:RemoveWidgetCallIn("AddConsoleMessage")
	elseif showProgress and (f%2 == 0) and replayLen then
		model.speed_fill = math.floor(f/replayLen*100) .. "%"
		if dm then dm:__SetDirty("speed_fill") end
	end
end

function widget:AddConsoleMessage(msg)
	if msg.text == "Beginning demo playback" then
		demoStarted = true
		widgetHandler:RemoveWidgetCallIn("AddConsoleMessage")
	end
end

function skipPreGameChatter ()
	Spring.Echo("Skipping pregame chatter")
	if (demoStarted) then
		Spring.SendCommands("skip 1")
	else
		Spring.SendCommands("forcestart")
		Spring.SendCommands("skip 0")
	end
	skipped = true
end

function widget:Initialize()
	if not RmlUi then
		widgetHandler:RemoveWidget(self)
		return
	end
	if (not Spring.IsReplay()) then
		Spring.Echo ("<" .. widgetName .. "> Live mode. Widget removed.")
		widgetHandler:RemoveWidget(self)
		return
	end

	rmlContext = RmlUi.GetContext("shared")
	dm = rmlContext:OpenDataModel(MODEL_NAME, model)
	if not dm then
		Spring.Log(widgetName, LOG.ERROR, "failed to open data model")
		widgetHandler:RemoveWidget(self)
		return
	end

	document = rmlContext:LoadDocument(DOC_PATH, widget)
	if not document then
		Spring.Log(widgetName, LOG.ERROR, "failed to load document")
		widgetHandler:RemoveWidget(self)
		return
	end
	document:Show()

	SetupUI()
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
