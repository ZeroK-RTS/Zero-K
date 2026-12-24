--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function widget:GetInfo()
	return {
		name      = "RmlUi Chicken Panel",
		desc      = "Indian cuisine (RmlUi port of Chili Chicken Panel)",
		author    = "quantum, KingRaptor",
		date      = "May 04, 2008",
		license   = "GNU GPL, v2 or later",
		layer     = -9,
		enabled   = false
	}
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

if (not Spring.GetGameRulesParam("difficulty")) then
	return false
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
VFS.Include("LuaRules/Utilities/tobool.lua")

local gameSpeed = Game.gameSpeed

local panelFont      = "LuaUI/Fonts/komtxt__.ttf"

local viewSizeX, viewSizeY = 0, 0

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
local gameInfo = {}
local waveMessage = nil
local waveCount = 0
local waveTime

local MODEL_NAME = "zk_chicken_panel"

local rmlContext, document, dm

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

-- include the unsynced (widget) config data
local file              = LUAUI_DIRNAME .. 'Configs/chickengui_config.lua'
local configs           = VFS.Include(file, nil, VFS.ZIP)
local roostName         = configs.roostName
local chickenColorSet   = configs.colorSet

local function EscapeToRgba(escapeStr, alpha)
	local r, g, b = string.byte(escapeStr, 2, 4)
	return string.format("rgba(%i, %i, %i, %i)", r or 255, g or 255, b or 255, alpha or 255)
end

local chickenNamesPlural = {}
for chickenName, color in pairs(chickenColorSet) do
	chickenNamesPlural[chickenName] = Spring.Utilities.GetHumanName(UnitDefNames[chickenName])
end

local eggs = (Spring.GetModOptions().eggs == '1')
local speed = (Spring.GetModOptions().speedchicken == '1')

local function tobool(v)
	if Spring.Utilities and Spring.Utilities.tobool then
		return Spring.Utilities.tobool(v)
	end
	return v == '1' or v == true
end

local hidePanel = tobool(Spring.GetModOptions().chicken_hidepanel)
local noWaveMessages = tobool(Spring.GetModOptions().chicken_nowavemessages)

-- include the synced (gadget) config data
VFS.Include("LuaRules/Configs/spawn_defs.lua", nil, VFS.ZIP)

-- widget.X proxies widget-env globals in the handler, so widget.difficulties
-- is the global `difficulties` table set by spawn_defs.lua
local difficulty = difficulties[modes[Spring.GetGameRulesParam("difficulty")]]

local rules = {
	"queenTime",
	"humanAggro",
	"lagging",
	"difficulty",
	"techAccel",
	"malus",
	roostName .. "Count",
	roostName .. "Kills",
}

for chickenName, _ in pairs(chickenColorSet) do
	rules[#rules + 1] = chickenName .. 'Count'
	rules[#rules + 1] = chickenName .. 'Kills'
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local panelHidden = false

local model
model = {
	anger_text = "",
	anger_color = "rgba(255, 255, 255, 255)",
	chickens_text = "",
	burrows_text = "",
	aggro_text = "",
	aggro_color = "rgba(255, 255, 255, 255)",
	tech_text = "",
	mode_text = "",
	mode_color = "rgba(255, 255, 255, 255)",
	wave_active = false,
	wave_lines = {},
	toggle = function()
		panelHidden = not panelHidden
		if document then
			if panelHidden then
				document:Hide()
			else
				document:Show()
			end
		end
	end,
}

--------------------------------------------------------------------------------
-- utility functions
--------------------------------------------------------------------------------

local function GetCount(type)
	local total = 0
	for chickenName, colorInfo in pairs(chickenColorSet) do
		total = total + (gameInfo[chickenName .. type] or 0)
	end
	return total
end

local function FormatTime(s)
	if not s then return '' end
	s = math.floor(s)
	local neg = (s < 0)
	if neg then s = -s end
	local m = math.floor(s/60)
	s = s % 60
	local h = math.floor(m/60)
	m = m % 60
	if s < 10 then s = "0" .. s end
	if m < 10 then m = "0" .. m end
	local str = (h .. ":" .. m .. ":" .. s)
	if neg then str = "-" .. str end
	return str
end

local function GetColor(percent)
	local midpt = (percent > 50)
	local r, g
	if midpt then
		r = 255
		g = math.floor(255 * (100 - percent) / 50)
	else
		r = math.floor(255 * percent / 50)
		g = 255
	end
	return string.format("rgba(%i, %i, 0, 255)", r, g)
end

local function GetColorAggression(value)
	local r, g, b
	if (value <= -1) then
		r = 255
		g = math.max(255 + value * 25, 0)
		b = math.max(255 + value * 25, 0)
	elseif (value >= 1) then
		r = math.max(255 - value * 25, 0)
		g = 255
		b = math.max(255 - value * 25, 0)
	else
		r = 255
		g = 255
		b = 255
	end
	return string.format("rgba(%i, %i, %i, 255)", r, g, b)
end

-- gets the synced config setting for current difficulty
local function GetDifficultyValue(value)
	return difficulty[value] or widget[value]
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
local tooltipAnger, tooltipBurrowRespawn, tooltipBurrowTech = '', '', ''

local function WriteTooltipsOnce()
	local regressTime = GetDifficultyValue('burrowRegressTime') / (gameInfo.malus or 1)
	tooltipBurrowRespawn = "When killed, each burrow has a " .. math.floor(GetDifficultyValue('burrowRespawnChance') * 100) .. "% chance of respawning"
	tooltipBurrowTech = "Each burrow killed reduces chicken tech progress by " .. ("%.1f"):format(regressTime) .. " seconds"
end

-- generates breakdown of kills and deaths for each chicken type, sorted by appearance order ingame
local function MakeChickenBreakdown()
	local chickenTypes = difficulty.chickenTypes
	local t = {}
	local tNames = {}
	for chickenName, colorInfo in pairs(chickenColorSet) do
		local count = gameInfo[chickenName .. "Count"] or 0
		local kills = gameInfo[chickenName .. "Kills"] or 0
		t[#t + 1] = {
			name = chickenNamesPlural[chickenName] or chickenName,
			color = EscapeToRgba(colorInfo),
			text = count .. "/" .. kills,
		}
		tNames[#tNames + 1] = {name = chickenName, entry = t[#t]}
	end
	table.sort(tNames, function(a, b)
		local ta = chickenTypes and chickenTypes[a.name]
		local tb = chickenTypes and chickenTypes[b.name]
		if (not ta) or (not tb) then
			return false
		end
		return ta["time"] < tb["time"]
	end)
	local out = {}
	for i = 1, #tNames do
		out[i] = tNames[i].entry
	end
	return out
end

-- done every second
local function UpdateAnger()
	local curTime = Spring.GetGameSeconds()
	local angerPercent = (curTime / (gameInfo.queenTime or 1)) * 100
	model.anger_color = GetColor(math.min(angerPercent, 100))
	if dm then dm:__SetDirty("anger_color") end
	model.anger_text = "Hive Anger : " .. math.floor(angerPercent) .. "%"
	if dm then dm:__SetDirty("anger_text") end
	if (angerPercent < 100) and (not endlessMode) then
		model.anger_text = model.anger_text .. " (" .. FormatTime((gameInfo.queenTime or 0) - curTime) .. " left)"
		if dm then dm:__SetDirty("anger_text") end
	end
	if dm then
		dm.anger_text = model.anger_text
		dm.anger_color = model.anger_color
	end
end

-- done every 2 seconds
local function UpdateRules()
	for _, rule in pairs(rules) do
		gameInfo[rule] = Spring.GetGameRulesParam(rule) or 0
	end

	local chickenCount, chickenKills = GetCount("Count"), GetCount("Kills")
	model.chickens_text = "Chickens alive/killed : " .. chickenCount .. "/" .. chickenKills
	if dm then dm:__SetDirty("chickens_text") end
	model.burrows_text = "Burrows alive/killed : " .. gameInfo[roostName .. "Count"] .. "/" .. gameInfo[roostName .. "Kills"]
	if dm then dm:__SetDirty("burrows_text") end
	model.aggro_text = "Player aggression rating: " .. ("%.3f"):format(gameInfo["humanAggro"])
	if dm then dm:__SetDirty("aggro_text") end
	model.aggro_color = GetColorAggression(gameInfo["humanAggro"])
	if dm then dm:__SetDirty("aggro_color") end
	model.tech_text = "Tech progress modifier : " .. FormatTime(gameInfo["techAccel"])
	if dm then dm:__SetDirty("tech_text") end

	if (gameInfo.lagging == 1) then
		model.mode_text = "Anti-Lag Enabled"
		if dm then dm:__SetDirty("mode_text") end
		model.mode_color = "rgba(255, 51, 51, 255)"
		if dm then dm:__SetDirty("mode_color") end
	else
		local substr = ''
		if eggs and speed then
			substr = " (Spd Eggs)"
		elseif eggs then
			substr = " (Eggs)"
		elseif speed then
			substr = " (Speed)"
		end
		model.mode_text = "Mode: " .. (configs.difficulties[gameInfo.difficulty] or '?') .. substr
		if dm then dm:__SetDirty("mode_text") end
		model.mode_color = "rgba(255, 255, 255, 255)"
		if dm then dm:__SetDirty("mode_color") end
	end

	if dm then
		dm.chickens_text = model.chickens_text
		dm.burrows_text = model.burrows_text
		dm.aggro_text = model.aggro_text
		dm.aggro_color = model.aggro_color
		dm.tech_text = model.tech_text
		dm.mode_text = model.mode_text
		dm.mode_color = model.mode_color
	end
end

--------------------------------------------------------------------------------
-- wave messages
--------------------------------------------------------------------------------

local function ShowWaveMessage()
	model.wave_lines = waveMessage
	model.wave_active = true
	if dm then dm:__SetDirty("wave_active") end
	if dm then
		local t = dm:__GetTable()
		t.wave_lines = waveMessage
		dm.wave_active = true
		dm:__SetDirty("wave_lines")
	end
	waveTime = Spring.GetTimer()
end

local function MakeLine(chicken, n)
	if (n <= 0) then
		return nil
	end
	local humanName = chickenNamesPlural[chicken] or Spring.Utilities.GetHumanName(UnitDefNames[chicken]) or chicken
	local color = chickenColorSet[chicken]
	return {
		name = humanName,
		color = color and EscapeToRgba(color) or "rgba(255, 255, 255, 255)",
		text = humanName .. " x" .. n,
	}
end

function ChickenEvent(chickenEventArgs)
	if (chickenEventArgs.type == "wave") then
		if noWaveMessages then
			return
		end

		local chicken1Name       = chickenEventArgs[1]
		local chicken2Name       = chickenEventArgs[2]
		local chicken1Number     = chickenEventArgs[3]
		local chicken2Number     = chickenEventArgs[4]
		if (gameInfo[roostName .. 'Count'] < 1) then
			return
		end
		waveMessage = {}
		waveCount = waveCount + 1
		waveMessage[1] = {text = "Wave " .. waveCount, color = "rgba(255, 255, 255, 255)"}
		if (chicken1Name and chicken2Name and chicken1Name == chicken2Name) then
			if (chicken2Number and chicken2Number) then
				waveMessage[2] = MakeLine(chicken1Name, (chicken2Number + chicken1Number) * gameInfo[roostName .. 'Count'])
			else
				waveMessage[2] = MakeLine(chicken1Name, chicken1Number * gameInfo[roostName .. 'Count'])
			end
		elseif (chicken1Name and chicken2Name) then
			waveMessage[2] = MakeLine(chicken1Name, chicken1Number * gameInfo[roostName .. 'Count'])
			waveMessage[3] = MakeLine(chicken2Name, chicken2Number * gameInfo[roostName .. 'Count'])
		end

		ShowWaveMessage()

	elseif (chickenEventArgs.type == "burrowSpawn") then
		UpdateRules()
	elseif (chickenEventArgs.type == "miniQueen") then
		waveMessage = {{text = "Here be dragons!", color = "rgba(255, 255, 255, 255)"}}
		ShowWaveMessage()
	elseif (chickenEventArgs.type == "queen") then
		waveMessage = {{text = "The Hive is angered!", color = "rgba(255, 255, 255, 255)"}}
		ShowWaveMessage()
	elseif (chickenEventArgs.type == "refresh") then
		UpdateRules()
		UpdateAnger()
	end
end

function widget:Update()
	if model.wave_active and waveTime and Spring.DiffTimers(Spring.GetTimer(), waveTime) > 5 then
		model.wave_active = false
		if dm then dm:__SetDirty("wave_active") end
		if dm then
			dm.wave_active = false
		end
	end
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
	document = rmlContext:LoadDocument("LuaUI/Widgets/rmlui/chicken.rml", widget)
	if not document then
		Spring.Log(widget:GetInfo().name, LOG.ERROR, "failed to load document")
		widgetHandler:RemoveWidget(self)
		return
	end

	widgetHandler:RegisterGlobal("ChickenEvent", ChickenEvent)
	UpdateRules()
	WriteTooltipsOnce()
	UpdateAnger()

	panelHidden = hidePanel or false
	if hidePanel then
		document:Hide()
	else
		document:Show()
	end

	if WG.GlobalCommandBar and not hidePanel then
		WG.GlobalCommandBar.AddCommand("LuaUI/Images/chicken.png", "Chicken info", model.toggle)
	end
end

function widget:Shutdown()
	widgetHandler:DeregisterGlobal("ChickenEvent")
	if document then
		document:Close()
		document = nil
	end
	if rmlContext and dm then
		rmlContext:RemoveDataModel(MODEL_NAME)
		dm = nil
	end
end

function widget:GameFrame(n)
	if (n % 60 < 1) then UpdateRules() end
	-- every second for smoother countdown
	if (n % 30 < 1) then UpdateAnger() end
end
