function widget:GetInfo()
  return {
    name      = "RmlUi Rejoining Progress Bar",
    desc      = "Show the progress of rejoining and temporarily turn-off Text-To-Speech while rejoining (RmlUi port of Chili Rejoining Progress Bar)",
    author    = "msafwan",
    date      = "Oct 10, 2012",
    license   = "GNU GPL, v2 or later",
    layer     = 0,
    enabled   = false,
  }
end

if Spring.IsReplay() then return end

local gameSpeed = Game.gameSpeed

local CATCH_UP_THRESHOLD = 10 * gameSpeed -- only show the window if behind this much
local UPDATE_RATE_F = 10 -- frames
local MOVING_AVG_COUNT = 30 -- update periods

local UPDATE_RATE_S = UPDATE_RATE_F / gameSpeed

local MODEL_NAME = "zk_rejoin_progress"

local rmlContext, document, dm
local active = false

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

local model = {
	title = "Catching up...",
	bar_caption = "?/?",
	bar_pct = "0%",
}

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

function widget:GameOver()
	widgetHandler:RemoveCallIn("Update")
end

local t = UPDATE_RATE_S
function widget:Update (dt)
	if not serverFrame then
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
		if not active then
			if document then
				document:Show()
			end
			if WG.TextToSpeech then
				WG.TextToSpeech.SetEnabled(false)
			end
			active = true
		end
	else
		if active then
			if document then
				document:Hide()
			end
			if WG.TextToSpeech then
				WG.TextToSpeech.SetEnabled(true)
			end
			active = false
		end
		return
	end

	local currentCatchUpRate = previousFramesLeft - framesLeft
	previousFramesLeft = framesLeft

	movingAvgTotal = movingAvgTotal - movingAvg[movingAvgIndex] + currentCatchUpRate
	movingAvg[movingAvgIndex] = currentCatchUpRate
	movingAvgIndex = (movingAvgIndex % MOVING_AVG_COUNT) + 1

	dm.bar_caption = "The server is " .. ParseFrameTime(framesLeft) .. " ahead, at " .. ParseFrameTime(serverFrame)
	dm.bar_pct = math.floor(100 * localFrame / serverFrame) .. "%"

	if movingAvgTotal > 0 then
		local avgCatchupRatePerPeriod = movingAvgTotal / MOVING_AVG_COUNT
		local avgCatchupRatePerFrame = avgCatchupRatePerPeriod / UPDATE_RATE_F
		local etaFrames = framesLeft / avgCatchupRatePerFrame
		dm.title = "Catching up, ETA: " .. ParseFrameTime(etaFrames)
	else
		dm.title = "Catching up, ETA: unknown"
	end
end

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
	document = rmlContext:LoadDocument("LuaUI/Widgets/rmlui/rejoin_progress.rml", widget)
	if not document then
		Spring.Log(widget:GetInfo().name, LOG.ERROR, "failed to load document")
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
