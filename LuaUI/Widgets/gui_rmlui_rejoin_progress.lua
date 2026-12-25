function widget:GetInfo()
  return {
    name      = "RmlUi Rejoining Progress Bar",
    desc      = "v1.132 Show the progress of rejoining and temporarily turn-off Text-To-Speech while rejoining (RmlUi version of Chili Rejoining Progress Bar)",
    author    = "msafwan (use UI from KingRaptor's Chili-Vote), Sparkezel",
    date      = "Oct 10, 2012",
    license   = "GNU GPL, v2 or later",
    layer     = 0,
    enabled   = false,
    replaces  = "Chili Rejoining Progress Bar",
  }
end

if Spring.IsReplay() then return end

local RmlWindow = VFS.Include("LuaUI/Headers/rmlui/window.lua")

local gameSpeed = Game.gameSpeed

local CATCH_UP_THRESHOLD = 10 * gameSpeed -- only show the window if behind this much
local UPDATE_RATE_F = 10 -- frames
local MOVING_AVG_COUNT = 30 -- update periods

local UPDATE_RATE_S = UPDATE_RATE_F / gameSpeed

local window
local catchingUp -- unknown at first: the original may have left the speech off
local gameOver = false

local localFrame = Spring.GetGameFrame()
local serverFrame
local previousFramesLeft
local running = (localFrame > 0)

local movingAvg = {}
for i = 1, MOVING_AVG_COUNT do
	movingAvg[i] = 0
end
local movingAvgTotal = 0
local movingAvgIndex = 1

function widget:GameProgress (n) -- happens every 300 frames
	if not serverFrame then
		previousFramesLeft = n - localFrame
	end
	serverFrame = n
end

local spGetGameSpeed = Spring.GetGameSpeed
local function EstimateServerFrame()
	local speedFactor, _, isPaused = spGetGameSpeed()
	if running and not isPaused then
		serverFrame = serverFrame + math.ceil(speedFactor * UPDATE_RATE_F)
	end
end

function widget:GameFrame (n)
	localFrame = n
end

function widget:GameStart()
	running = true
end

local function SetCatchingUp(newCatchingUp)
	if catchingUp == newCatchingUp then
		return
	end
	catchingUp = newCatchingUp
	window:SetVisibility(catchingUp)
	if WG.TextToSpeech then
		WG.TextToSpeech.SetEnabled(not catchingUp)
	end
end

function widget:GameOver()
	gameOver = true
	SetCatchingUp(false)
end

function widget:Shutdown()
	if WG.TextToSpeech then
		WG.TextToSpeech.SetEnabled(true)
	end
end

local function ParseFrameTime(frames)
	local secs = math.floor(frames / gameSpeed)
	local h = math.floor(secs / 3600)
	local m = math.floor((secs % 3600) / 60)
	local s = secs % 60
	if (h > 0) then
		return string.format('%02i:%02i:%02i', h, m, s)
	else
		return string.format('%02i:%02i', m, s)
	end
end

local t = UPDATE_RATE_S
function widget:Update (dt)
	if gameOver or not serverFrame then
		return
	end

	t = t - dt
	if t > 0 then
		return
	end
	t = t + UPDATE_RATE_S

	EstimateServerFrame()

	local framesLeft = serverFrame - localFrame

	if framesLeft > CATCH_UP_THRESHOLD then
		if not catchingUp then
			previousFramesLeft = framesLeft
		end
		SetCatchingUp(true)
	else
		SetCatchingUp(false)
		return
	end

	local currentCatchUpRate = previousFramesLeft - framesLeft
	previousFramesLeft = framesLeft
	
	movingAvgTotal = movingAvgTotal - movingAvg[movingAvgIndex] + currentCatchUpRate
	movingAvg[movingAvgIndex] = currentCatchUpRate
	movingAvgIndex = (movingAvgIndex % MOVING_AVG_COUNT) + 1

	window:SetText("caption", "The server is " .. ParseFrameTime(framesLeft) .. " ahead, at " .. ParseFrameTime(serverFrame))
	window:SetStyle("fill", "width", string.format("%.1f%%", 100 * localFrame / serverFrame))

	if movingAvgTotal > 0 then
		local avgCatchupRatePerPeriod = movingAvgTotal / MOVING_AVG_COUNT
		local avgCatchupRatePerFrame = avgCatchupRatePerPeriod / UPDATE_RATE_F
		local etaFrames = framesLeft / avgCatchupRatePerFrame
		window:SetText("title", "Catching up, ETA: " .. ParseFrameTime(etaFrames))
	else
		window:SetText("title", "Catching up, ETA: unknown")
	end
end

function widget:Initialize()
	local screenWidth = Spring.GetViewGeometry()

	window = RmlWindow.New(widget, {
		name = "rejoinProgress",
		document = "LuaUI/Widgets/rmlui/rejoin_progress.rml",
		x = 0,
		y = screenWidth*2/11 + 32,
		width = 280,
		height = 60,
		minWidth = 50,
		minHeight = 50,
		dockable = true,
		tweakDraggable = true,
		tweakResizable = true,
	})
	if not window then
		widgetHandler:RemoveWidget()
	end
end
