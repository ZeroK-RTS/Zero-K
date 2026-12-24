--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function widget:GetInfo()
  return {
    name      = "RmlUi Spectator Panels",
    desc      = "Manages UI panels for displaying team information while spectating (RmlUi version of Chili Spectator Panels).",
    author    = "GoogleFrog, Sparkezel",
    date      = "5 August 2015",
    license   = "GNU GPL, v2 or later",
    layer     = 0,
    enabled   = false,
    replaces  = "Chili Spectator Panels",
  }
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

include("colors.lua")
VFS.Include("LuaRules/Configs/constants.lua")

local GetLeftRightAllyTeamIDs = VFS.Include("LuaUI/Headers/allyteam_selection_utilities.lua")
local GetFlowStr = VFS.Include("LuaUI/Headers/ecopanels.lua")
local RmlWindow = VFS.Include("LuaUI/Headers/rmlui/window.lua")

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local spGetTeamResources = Spring.GetTeamResources
local spGetTeamRulesParam = Spring.GetTeamRulesParam

local col_metal = {136/255,214/255,251/255,1}
local col_energy = {.93,.93,0,1}
local col_empty = {0,0,0,0}
local col_expense
local positiveColourStr
local negativeColourStr

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local playerWindow
local economyWindowData = {}
local allyTeamData

local enabled = false
local enabledPlayer = false
local enabledResource = false

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Options Functions

local function UpdatePanelFonts(window, panel)
	local arrows = options.flowAsArrows.value
	local flowID = panel.name .. "-flow"
	window:SetStyle(panel.name .. "-income", "font-size", options.resourceMainFontSize.value .. "dp")
	window:SetStyle(panel.name .. "-overdrive", "font-size", options.resourceFontSize.value .. "dp")
	window:SetStyle(panel.name .. "-reclaim", "font-size", options.resourceFontSize.value .. "dp")
	window:SetText(flowID, GetFlowStr(panel.net, arrows, positiveColourStr, negativeColourStr))
	window:SetStyle(flowID, "font-size", arrows and "20dp" or "16dp")
	window:SetStyle(flowID, "margin-top", arrows and "-12dp" or "-7dp")
end

local function option_UpdateFonts()
	for i = 1, #economyWindowData do
		local windowData = economyWindowData[i]
		UpdatePanelFonts(windowData.window, windowData.metalPanel)
		UpdatePanelFonts(windowData.window, windowData.energyPanel)
	end
	if playerWindow then
		local size = options.playerMainFontSize.value .. "dp"
		playerWindow:SetStyle("time", "font-size", size)
		playerWindow:SetStyle("name-left", "font-size", size)
		playerWindow:SetStyle("name-right", "font-size", size)
		playerWindow:SetStyle("wins-left", "font-size", size)
		playerWindow:SetStyle("wins-right", "font-size", size)
	end
end

local function option_ColourBlindUpdate()
	positiveColourStr = (options.colourBlind.value and YellowStr) or GreenStr
	negativeColourStr = (options.colourBlind.value and BlueStr) or RedStr
	col_expense = (options.colourBlind.value and {.2,.3,1,1}) or {1,.3,.2,1}
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Options

options_path = 'Settings/Spectating/Team Information Panels'

options_order = {
	'enableSpectator',
	'clanNameLengthCutoff',
	
	'lable_playerPanel',
	'enablePlayerPanel',
	'playerOpacity',
	'playerMainFontSize',
	'playerFontSize',
	
	'lable_economyPanels',
	'enableEconomyPanels',
	'resourceOpacity',
	'resourceMainFontSize',
	'resourceFontSize',
	'flowAsArrows',
	'colourBlind',
	'fancySkinning',
}
 
local econName, econPath = "Chili Economy Panel Default", "Settings/HUD Panels/Economy Panel"
options = {
	enableSpectator = {
		name  = "Enable as Spectator",
		type  = "bool",
		value = false,
		OnChange = function(self)
			local enabled = option_CheckEnable(self)
			WG.SetWidgetOption(econName, econPath, "ecoPanelHideSpec", enabled)
		end,
		desc = "Automatically enables the spectator panels and disables the player resource bar when spectating."
	},
	clanNameLengthCutoff = {
		name  = "Max Clan Name Length",
		type  = "number",
		value = 12, min = 0, max = 60, step = 1,
		desc = "Clans with full names shorter than this are displayed in full. Otherwise the short name is used. Requires reload."
	},
	
	lable_playerPanel = {type = 'label', name = 'Player Panel',},
	enablePlayerPanel = {
		name  = "Enable Player Panel",
		type  = "bool",
		value = true,
		OnChange = function(self) option_CheckEnablePlayer(self) end,
	},
	playerOpacity = {
		name  = "Opacity",
		type  = "number",
		value = 0.6, min = 0, max = 1, step = 0.01,
		OnChange = function(self)
			if playerWindow then
				playerWindow:SetStyle("panel", "image-color", RmlWindow.ToColor({1, 1, 1, self.value}))
			end
		end,
	},
	playerMainFontSize = {
		name  = "Main Font Size",
		type  = "number",
		value = 25, min = 8, max = 60, step = 1,
		OnChange = option_UpdateFonts,
	},
	playerFontSize = {
		name  = "Font Size",
		type  = "number",
		value = 16, min = 8, max = 40, step = 1,
		OnChange = option_UpdateFonts,
	},
	
	lable_economyPanels = {type = 'label', name = 'Economy Panels',},
	enableEconomyPanels = {
		name  = "Enable Economy Panels",
		type  = "bool",
		value = true,
		OnChange = function(self) option_CheckEnableResource(self) end,
	},
	flowAsArrows = {
		name  = "Flow as arrows",
		desc = "Use arrows instead of a number for the flow. Each arrow is 5 resources per second.",
		type  = "bool",
		value = true,
		noHotkey = true,
		OnChange = option_UpdateFonts,
	},
	resourceOpacity = {
		name  = "Opacity",
		type  = "number",
		value = 0.6, min = 0, max = 1, step = 0.01,
	},
	resourceMainFontSize = {
		name  = "Main Font Size",
		type  = "number",
		value = 25, min = 8, max = 60, step = 1,
		OnChange = option_UpdateFonts,
	},
	resourceFontSize = {
		name  = "Font Size",
		type  = "number",
		value = 16, min = 8, max = 40, step = 1,
		OnChange = option_UpdateFonts,
	},
	colourBlind = {
		name  = "Colourblind mode",
		type  = "bool",
		value = false,
		noHotkey = true,
		OnChange = option_ColourBlindUpdate,
		desc = "Uses Blue and Yellow instead of Red and Green for number display"
	},
	fancySkinning = {
		name = 'Fancy Skinning',
		type = 'radioButton',
		value = 'panel',
		items = {
			{key = 'panel', name = 'None'},
			--{key = 'panel_0001', name = 'Flush',},
			{key = 'panel_1011', name = 'Not Flush',},
		},
		OnChange = function (self)
			if playerWindow then
				playerWindow:SetAttribute("panel", "class", "zk-" .. self.value:gsub("_", "-"))
			end
		end,
		hidden = true,
		ignoreReset = true,
		noHotkey = true,
	},
}

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Resource Window Management

local function Mix(startColour, endColour, interpParam)
	return {endColour[1] * interpParam + startColour[1] * (1 - interpParam),
	endColour[2] * interpParam + startColour[2] * (1 - interpParam),
	endColour[3] * interpParam + startColour[3] * (1 - interpParam),
	endColour[4] * interpParam + startColour[4] * (1 - interpParam), }
end

local function BlinkStatus(index)
	index = index%12
	if index < 6 then
		return index*0.8/5
	else
		return (11 - index)*0.8/5
	end
end

local BLINK_UPDATE_RATE = 0.1

local function UpdateResourceWindowFlash(sideID, blinkIndex)
	local windowData = economyWindowData[sideID]
	local window = windowData.window
	local strength = BlinkStatus(blinkIndex)
	
	if windowData.metalPanel.flashing then
		window:SetStyle("metal-fill", "image-color", RmlWindow.ToColor(Mix({col_metal[1], col_metal[2], col_metal[3], 0.65}, col_expense, strength)))
	end

	if windowData.energyPanel.flashing then
		window:SetStyle("energy-flash", "image-color", RmlWindow.ToColor({col_expense[1], col_expense[2], col_expense[3], strength*0.7}))
	end
end

local function UpdateResourceWindowFlashMain(blinkIndex)
	UpdateResourceWindowFlash(1, blinkIndex)
	UpdateResourceWindowFlash(2, blinkIndex)
end

local function GetFontMult(input)
	if input < 10^3 - 0.5 then
		return 1
	else
		return 0.8
	end
end

local function Format(input, override)
	
	local leadingString = positiveColourStr .. "+"
	if input < 0 then
		leadingString = negativeColourStr .. "-"
	end
	leadingString = override or leadingString
	input = math.abs(input)
	
	if input < 0.05 then
		if override then
			return override .. "0.0"
		end
		return WhiteStr .. "0"
	elseif input < 10 - 0.05 then
		return leadingString .. ("%.1f"):format(input) .. WhiteStr
	elseif input < 10^3 - 0.5 then
		return leadingString .. ("%.0f"):format(input) .. WhiteStr
	elseif input < 10^4 then
		return leadingString .. ("%.1f"):format(input/1000) .. "k" .. WhiteStr
	elseif input < 10^5 then
		return leadingString .. ("%.0f"):format(input/1000) .. "k" .. WhiteStr
	else
		return leadingString .. ("%.0f"):format(input/1000) .. "k" .. WhiteStr
	end
end

local function GetTimeString()
  local secs = math.floor(Spring.GetGameSeconds())
  if (timeSecs ~= secs) then
    timeSecs = secs
    local h = math.floor(secs / 3600)
    local m = math.floor((secs % 3600) / 60)
    local s = math.floor(secs % 60)
    if (h > 0) then
      timeString = string.format('%02i:%02i:%02i', h, m, s)
    else
      timeString = string.format('%02i:%02i', m, s)
    end
  end
  return timeString
end

local function UpdateResourcePanel(window, panel, income, net, overdrive, reclaim, storage, storageMax)
	local name = panel.name
	local fill = (storageMax > 0) and math.max(0, math.min(100, 100*storage/storageMax)) or 0
	window:SetStyle(name .. "-fill", "width", ("%.1f%%"):format(fill))
	
	window:SetStyle(name .. "-income", "font-size", math.floor(GetFontMult(income)*options.resourceMainFontSize.value) .. "dp")
	window:SetText(name .. "-income", Format(income, ""))
	
	window:SetText(name .. "-flow", GetFlowStr(net, options.flowAsArrows.value, positiveColourStr, negativeColourStr))
	panel.net = net
	
	window:SetText(name .. "-overdrive", "OD: " .. Format(overdrive))
	window:SetText(name .. "-reclaim", "Re: " .. Format(reclaim))
end

local function UpdateResourceWindowPanel(sideID)
	local allyTeamID = allyTeamData[sideID].allyTeamID
	local teams = Spring.GetTeamList(allyTeamID)
	local windowData = economyWindowData[sideID]
	
	if not (teams and teams[1]) or (not windowData) then
		return
	end
	
	--// Update Economy Values
	-- These are the values displayed on the UI
	local metalIncome = 0
	local metalOverdrive = spGetTeamRulesParam(teams[1], "OD_team_metalOverdrive") or 0
	-- metalReclaim set below
	local metalStorage = 0
	local metalStorageMax = 0
	
	local metalSpent = 0
	
	local energyWaste = spGetTeamRulesParam(teams[1], "OD_team_energyWaste") or 0
	-- energyIncome set below
	local energyOverdrive = spGetTeamRulesParam(teams[1], "OD_team_energyOverdrive") or 0
	local energyReclaim = 0
	local energyStorage = 0
	local energyStorageMax = 0
	
	-- Calculate the values
	for i = 1, #teams do
		local mCurr, mStor, mPull, mInco, mExpe, mShar, mSent, mReci = spGetTeamResources(teams[i], "metal")
		metalIncome = metalIncome + (mInco or 0)
		metalStorage = metalStorage + (mCurr or 0)
		metalStorageMax = metalStorageMax + (mStor or 0) - HIDDEN_STORAGE
		
		metalSpent = metalSpent + (mExpe or 0)
		
		local extraMetalPull = spGetTeamRulesParam(teams[i], "extraMetalPull") or 0
		
		local eCurr, eStor, ePull, eInco, eExpe, eShar, eSent, eReci = spGetTeamResources(teams[i], "energy")
		local extraEnergyPull = spGetTeamRulesParam(teams[i], "extraEnergyPull") or 0
		
		local energyOverdrive = spGetTeamRulesParam(teams[i], "OD_energyOverdrive") or 0
		local energyChange    = spGetTeamRulesParam(teams[i], "OD_energyChange") or 0
		local extraChange     = math.min(0, energyChange) - math.min(0, energyOverdrive)
		
		energyReclaim = energyReclaim + (eInco or 0) - math.max(0, energyChange)
		
		energyStorage = energyStorage + math.min((eCurr or 0), (eStor or 0) - HIDDEN_STORAGE)
		energyStorageMax = energyStorageMax + (eStor or 0) - HIDDEN_STORAGE
	end
	
	energyReclaim = math.max(0, energyReclaim)
	
	local metalReclaim = metalIncome
			- (spGetTeamRulesParam(teams[1], "OD_team_metalOverdrive") or 0)
			- (spGetTeamRulesParam(teams[1], "OD_team_metalBase") or 0)
			- (spGetTeamRulesParam(teams[1], "OD_team_metalMisc") or 0)
	local energyIncome = (spGetTeamRulesParam(teams[1], "OD_team_energyIncome") or 0) + energyReclaim
	
	local metalNet = metalStorage - (economyWindowData[sideID].lastMetalStorage or 0)
	economyWindowData[sideID].lastMetalStorage = metalStorage
	
	local energyNet = energyStorage - (economyWindowData[sideID].lastEnergyStorage or 0)
	economyWindowData[sideID].lastEnergyStorage = energyStorage
	
	--// Flashing
	local newMetalFlash = (metalIncome - metalSpent + metalStorage >= metalStorageMax)
	if windowData.metalPanel.flashing and not newMetalFlash then
		windowData.window:SetStyle("metal-fill", "image-color", RmlWindow.ToColor(col_metal))
	end
	windowData.metalPanel.flashing = newMetalFlash and 1
	
	local newEnergyFlash = (energyStorage <= energyStorageMax*0.1)
		or (energyWaste > 0)
	if windowData.energyPanel.flashing and not newEnergyFlash then
		windowData.window:SetStyle("energy-flash", "image-color", RmlWindow.ToColor(col_empty))
	end
	windowData.energyPanel.flashing = newEnergyFlash and 1

	--// Update GUI
	UpdateResourcePanel(windowData.window, windowData.metalPanel, metalIncome, metalNet,
		metalOverdrive, metalReclaim, metalStorage, metalStorageMax)
	UpdateResourcePanel(windowData.window, windowData.energyPanel, energyIncome, energyNet,
		-energyOverdrive, energyReclaim, energyStorage, energyStorageMax)
end

local function UpdateResourceWindowMain()
	UpdateResourceWindowPanel(1)
	UpdateResourceWindowPanel(2)
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Windows

local ECON_SPACING = 360
local ECON_WIDTH = 480
local PLAYER_WIDTH = 500

local function CreateWindow(name, document, y, width, height)
	return RmlWindow.New(widget, {
		name = name,
		document = document,
		y = y,
		width = width,
		height = height,
		minWidth = 50,
		minHeight = 50,
		dockable = true,
		tweakDraggable = true,
		tweakResizable = true,
		passClicks = true,
		optionsPath = options_path,
	})
end

local function CreateResourceWindow(sideID)
	local window = CreateWindow("SpectatorEconomyPanel_vz_" .. sideID, "LuaUI/Widgets/rmlui/spectator_economy.rml", 58, ECON_WIDTH, 62)
	return window and {
		window = window,
		metalPanel = {name = "metal", net = 0},
		energyPanel = {name = "energy", net = 0},
	}
end

local function CreateWindows()
	playerWindow = CreateWindow("SpectatorPlayerPanel", "LuaUI/Widgets/rmlui/spectator_players.rml", 0, PLAYER_WIDTH, 50)
	economyWindowData[1] = CreateResourceWindow(1)
	economyWindowData[2] = CreateResourceWindow(2)
	return playerWindow and economyWindowData[1] and economyWindowData[2]
end

-- The screen may have changed since the windows were created.
local function ShowWindow(window, offsetFromCentre)
	if not window.moved then
		window:SetPos(Spring.GetViewGeometry()/2 + offsetFromCentre)
	end
	window:Show()
end

local function AddEconomyWindows()
	if enabledResource then
		return
	end
	Spring.SendCommands("resbar 0")
	for i = 1, 2 do
		economyWindowData[i].window:SetTooltip("", "Economy for " .. allyTeamData[i].name)
	end
	ShowWindow(economyWindowData[1].window, -ECON_SPACING/2 - ECON_WIDTH)
	ShowWindow(economyWindowData[2].window, ECON_SPACING/2)
	enabledResource = true
end

local function RemoveEconomyWindows()
	if enabledResource then
		economyWindowData[1].window:Hide()
		economyWindowData[2].window:Hide()
		enabledResource = false
	end
end

local function GetWinString(name)
	local winTable = WG.WinCounter_currentWinTable
	if winTable and winTable[name] and winTable[name].wins then
		return (winTable[name].wonLastGame and "*" or "") .. winTable[name].wins
	end
	return ""
end

local function UpdatePlayerWindow()
	playerWindow:SetText("time", GetTimeString())
	playerWindow:SetText("wins-left", GetWinString(allyTeamData[1].playerName))
	playerWindow:SetText("wins-right", GetWinString(allyTeamData[2].playerName))
end

local function AddPlayerWindow()
	if enabledPlayer then
		return
	end
	UpdatePlayerWindow()
	playerWindow:SetText("name-left", allyTeamData[1].name)
	playerWindow:SetText("name-right", allyTeamData[2].name)
	for i, side in ipairs({"left", "right"}) do
		local color = RmlWindow.ToColor(allyTeamData[i].color)
		playerWindow:SetStyle("name-" .. side, "color", color)
		playerWindow:SetStyle("wins-" .. side, "color", color)
	end
	ShowWindow(playerWindow, -PLAYER_WIDTH/2)
	enabledPlayer = true
end

local function RemovePlayerWindow()
	if enabledPlayer then
		playerWindow:Hide()
		enabledPlayer = false
	end
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Window Visiblity Management

local function GetOpposingAllyTeams()
	local gaiaAllyTeamID = select(6, Spring.GetTeamInfo(Spring.GetGaiaTeamID(), false))
	local returnData = {}
	local allyTeamList = GetLeftRightAllyTeamIDs()
	for i = 1, #allyTeamList do
		local allyTeamID = allyTeamList[i]

		local teamList = Spring.GetTeamList(allyTeamID)
		if allyTeamID ~= gaiaAllyTeamID and #teamList > 0 then

			local playerName
			for j = 1, #teamList do
				local _, playerID, _, isAI = Spring.GetTeamInfo (teamList[j], false)
				if not isAI then
					playerName = Spring.GetPlayerInfo(playerID, false)
					break
				end
			end

			local name = Spring.GetGameRulesParam("allyteam_long_name_" .. allyTeamID) or "Unknown"
			if name and string.len(name) > options.clanNameLengthCutoff.value then
				name = Spring.GetGameRulesParam("allyteam_short_name_" .. allyTeamID) or name
			end

			returnData[#returnData + 1] = {
				allyTeamID = allyTeamID, -- allyTeamID for the team
				name = name, -- Large display name of the team
				teamID = teamList[1], -- representitive teamID
				color = {Spring.GetTeamColor(teamList[1])} or {1,1,1,1}, -- color of the teams text (color of first player)
				playerName = playerName or "AI", -- representitive player name (for win counter)
			}
		end
	end

	if #returnData ~= 2 then
		return false
	end
	
	return returnData
end


function option_CheckEnable(self)
	if not self.value then
		if enabled then
			RemovePlayerWindow()
			RemoveEconomyWindows()
			enabled = false
			WG.SpectatorPanels_enabled = false
		end
		return false
	end
	
	local spectating = select(1, Spring.GetSpectatingState())
	if not spectating then
		if enabled then
			RemovePlayerWindow()
			RemoveEconomyWindows()
			enabled = false
			WG.SpectatorPanels_enabled = false
		end
		return false
	end
	
	if enabled then
		WG.SpectatorPanels_enabled = true
		return true
	end
	
	allyTeamData = GetOpposingAllyTeams()
	if not allyTeamData then
		enabled = false
		WG.SpectatorPanels_enabled = false
		return false
	end
	
	if options.enablePlayerPanel.value then
		AddPlayerWindow()
	end
	
	if options.enableEconomyPanels.value then
		AddEconomyWindows()
	end
	
	option_UpdateFonts()

	enabled = true
	WG.SpectatorPanels_enabled = true
	return true
end

function option_CheckEnablePlayer(self)
	if not enabled then
		return
	end
	
	if self.value then
		AddPlayerWindow()
	else
		RemovePlayerWindow()
	end
end

function option_CheckEnableResource(self)
	if not enabled then
		return
	end
	
	if self.value then
		AddEconomyWindows()
	else
		RemoveEconomyWindows()
	end
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function widget:Shutdown()
	WG.SpectatorPanels_enabled = false
end

function widget:PlayerChanged(pID)
	if pID == Spring.GetMyPlayerID() then
		local oldEnabled = enabled
		local newEnabled = option_CheckEnable(options.enableSpectator)
		if WG.EconomyPanel and (newEnabled ~= oldEnabled) then
			-- new second arg is "dispose"
			-- I don't know if it specifically requires panel to be disposed, but let's do so to avoid behavior changes - KR
			WG.EconomyPanel.SetEconomyPanelVisibility(not newEnabled, true)
		end
	end
end

function widget:Initialize()
	if not CreateWindows() then
		widgetHandler:RemoveWidget()
		return
	end
	option_ColourBlindUpdate()
	options.playerOpacity.OnChange(options.playerOpacity)
	options.fancySkinning.OnChange(options.fancySkinning)
end

local timer = 0
local blinkTimer = 0
local blinkIndex = 0
local loadOrderIndependentSpectatorCheckDone = false
function widget:Update(dt)
	--If the Economy Panel loads after this, then option_CheckEnable won't properly
	--set the Economy Panel's visibility. This check works around that problem.
	if not loadOrderIndependentSpectatorCheckDone then
		options.enableSpectator.OnChange(options.enableSpectator)
		loadOrderIndependentSpectatorCheckDone = true
	end

	timer = timer + dt
	blinkTimer = blinkTimer + dt
	if blinkTimer >= BLINK_UPDATE_RATE then
		blinkTimer = blinkTimer - BLINK_UPDATE_RATE
		blinkIndex = (blinkIndex + 1)%24
		if enabledResource then
			UpdateResourceWindowFlashMain(blinkIndex)
		end
	end
	if timer >= 1 and enabledPlayer then
		UpdatePlayerWindow()
		timer = 0
	end
end

function widget:GameFrame(n)
	if allyTeamData and n%TEAM_SLOWUPDATE_RATE == 0 then
		UpdateResourceWindowMain()
	end
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
