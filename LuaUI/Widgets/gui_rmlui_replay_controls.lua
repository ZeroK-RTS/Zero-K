function widget:GetInfo()
	return {
		name    = "RmlUi Replay control buttons",
		desc    = "Graphical buttons for controlling replay speed, pausing and skipping pregame chatter (RmlUi version of Replay control buttons)",
		author  = "knorke, Sparkezel",
		date    = "August 2012", --updated on 20 May 2015
		license = "stackable",
		layer   = 1,
		handler = true,
		enabled = false,
		replaces = "Replay control buttons",
	}
end

-- 5 May 2015 added progress bar, by xponen

local RmlWindow = VFS.Include("LuaUI/Headers/rmlui/window.lua")

local floor = math.floor
local format = string.format
local spGetGameSpeed = Spring.GetGameSpeed

local BAR_WIDTH = 232 -- of the filled part
local BAR_UPDATE_PERIOD = 0.1
local PAUSE_GRACE_TIME = 3 -- frames may still arrive after a pause

local window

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
local barUpdateTime = 0
local lastSpeed

local replayFrames = Spring.GetReplayLength and (Spring.GetReplayLength() or 0)*30
if replayFrames == 0 then -- replay info broken
	replayFrames = nil
end
local showProgress = (replayFrames and true) or false

local function UpdateProgress()
	local progress = showProgress and math.min(1, Spring.GetGameFrame()/replayFrames) or 0
	window:SetStyle("progress", "width", floor(progress*BAR_WIDTH + 0.5) .. "dp")
	window:SetText("percent", showProgress and (floor(progress*100) .. "%") or "")
end

local function SetTarget(target)
	window:SetStyle("target", "width", floor(target*BAR_WIDTH + 0.5) .. "dp")
end

---------------------------------
-- Epic Menu
---------------------------------
i18nPrefix = 'replaycontrolbuttons_'
options_path = 'Settings/HUD Panels/Replay Controls'
options_order = { 'visibleprogress'}
options = {
	-- Useful if you want to keep the battle length a secret
	visibleprogress = {
		type = 'bool',
		value = true,
		noHotkey = true,
		OnChange = function(self)
			if not window then -- not a replay
				return
			end
			if not replayFrames then
				self.value = false
			end
			showProgress = self.value
			UpdateProgress()
		end,
	},
}

---------------------------------
---------------------------------

-- Position of the mouse on the bar from 0 to 1, or nil when it is somewhere else.
local function GetBarPosition(ev)
	if not showProgress then
		return
	end
	local bar = window:GetElement("bar")
	local x = (ev.parameters.mouse_x - bar.absolute_left)/bar.offset_width
	local y = (ev.parameters.mouse_y - bar.absolute_top)/bar.offset_height
	if x > 0 and x < 1 and y > 0 and y < 1 then
		return x
	end
end

local function OnMouseDown(_, ev)
	local target = GetBarPosition(ev)
	if not target then
		return
	end
	if target > Spring.GetGameFrame()/replayFrames then
		setReplaySpeed(speeds[#speeds], #speeds)
		SetTarget(target)
		fastForwardTo = floor(target*replayFrames)
		window:SetText("hover-time", "> >")
	else
		setReplaySpeed(speeds[2], 2)
	end
end

local function OnMouseMove(_, ev)
	local target = GetBarPosition(ev)
	local seconds = target and floor(target*replayFrames/30)
	window:SetText("hover-time", seconds and format("%d:%02d", floor(seconds/60), seconds%60) or "")
end

local function OnMouseOut()
	window:SetText("hover-time", "")
end

function widget:Initialize()
	if (not Spring.IsReplay()) then
		Spring.Echo ("<replay control buttons> Live mode. Widget removed.")
		widgetHandler:RemoveWidget(widget)
		return
	end
	local screenWidth, screenHeight = Spring.GetViewGeometry()
	window = RmlWindow.New(widget, {
		name = "replaycontroller3",
		document = "LuaUI/Widgets/rmlui/replay_controls.rml",
		width = 270,
		height = 86,
		right = 10,
		y = floor(screenHeight/8),
		dockable = true,
		dockableSavePositionOnly = true,
		draggable = true,
		tweakDraggable = true,
	})
	if not window then
		widgetHandler:RemoveWidget(widget)
		return
	end
	-- The bar lets the mouse through to the window, so that the window can be dragged by it.
	window:Listen("mousedown", OnMouseDown)
	window:Listen("mousemove", OnMouseMove)
	window:Listen("mouseout", OnMouseOut)

	for i = 1, #speeds do
		window:SetText("speed" .. i, speedLabels[i])
		window:SetTooltip("speed" .. i, WG.Translate("interface", "replay_controls_speed_tooltip", {speed = speedLabels[i]}))
		window:OnClick("speed" .. i, function()
			setReplaySpeed(speeds[i], i)
		end)
	end
	snapButton(2)

	window:SetText("pause", WG.Translate("interface", "replay_controls_playback_pause"))
	window:SetTooltip("pause", WG.Translate("interface", "replay_controls_playback_tooltip"))
	window:OnClick("pause", function()
		if isPaused then
			unpause()
		else
			pause()
		end
	end)

	window:SetText("skip", WG.Translate("interface", "replay_controls_skip_pregame"))
	window:SetTooltip("skip", WG.Translate("interface", "replay_controls_skip_pregame_tooltip"))
	window:SetStyle("skip", "display", Spring.GetGameFrame() == 0 and "block" or "none")
	window:OnClick("skip", function()
		skipPreGameChatter()
	end)

	UpdateProgress()
	window:Show()
end

function snapButton(pushButton)
	for i = 1, #speeds do
		window:SetClass("speed" .. i, "current", i == pushButton)
	end
end

function pause(supressCommand)
	Spring.Echo ("Playback paused")
	if not supressCommand then
		Spring.SendCommands ("pause 1")
		currentFrameTime = -PAUSE_GRACE_TIME
	end
	isPaused = true
	window:SetText("pause", "play")
end

function unpause(supressCommand)
	Spring.Echo ("Playback continued")
	if not supressCommand then
		Spring.SendCommands ("pause 0")
		currentFrameTime = -PAUSE_GRACE_TIME
	end
	isPaused = false
	window:SetText("pause", "pause")
end

function setReplaySpeed (speed, i)
	fastForwardTo = -1
	SetTarget(0)
	local s = spGetGameSpeed()
	if (speed > s) then	--speedup
		Spring.SendCommands ("setmaxspeed " .. maxSpeed) -- the start script may have a lower limit
		Spring.SendCommands ("setminspeed " .. speed)
		Spring.SendCommands ("setminspeed " .. 0.1)
	else
		Spring.SendCommands ("setmaxspeed " .. speed)
		Spring.SendCommands ("setmaxspeed " .. maxSpeed)
	end
	snapButton(i)
end

-- Hotkeys change the speed too.
local function CheckSpeed()
	local speed = spGetGameSpeed()
	if speed == lastSpeed then
		return
	end
	lastSpeed = speed
	for i = 1, #speeds do
		if speeds[i] == speed then
			snapButton(i)
		end
	end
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
	if currentFrameTime > 1 and not isPaused then
		pause(true)
	end

	CheckSpeed()

	barUpdateTime = barUpdateTime + dt
	if barUpdateTime > BAR_UPDATE_PERIOD then
		barUpdateTime = 0
		UpdateProgress()
	end
end

function widget:GameFrame (f)
	if currentFrameTime > 0 then
		currentFrameTime = 0
		if isPaused then
			unpause(true)
		end
	end
	if (fastForwardTo>0) then
		if f==fastForwardTo then
			pause ()
			setReplaySpeed (speeds[2],2)
		elseif f>fastForwardTo then
			SetTarget(0)
			fastForwardTo = -1
		end
	end
	if (f==1) then
		window:SetStyle("skip", "display", "none")
		skipped = nil
		lastSkippedTime = nil
	end
end

function widget:AddConsoleMessage(msg)
	if msg.text == "Beginning demo playback" then
		demoStarted = true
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
