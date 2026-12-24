--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function widget:GetInfo()
	return {
		name      = "RmlUi Galaxy Battle Handler",
		desc      = "Reports outcome of galaxy battle (RmlUi version of Galaxy Battle Handler).",
		author    = "GoogleFrog, Sparkezel",
		date      = "7 February 2016",
		license   = "GNU GPL, v2 or later",
		layer     = 1500, -- Put the end screen below chili
		enabled   = false,
		replaces  = "Galaxy Battle Handler",
		swapAtStart = true, -- the lobby is told that the player resigned when this widget is turned off
	}
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
local campaignBattleID = Spring.GetModOptions().singleplayercampaignbattleid
local missionDifficulty = tonumber(Spring.GetModOptions().planetmissiondifficulty) or 2
if not campaignBattleID then
	return
end

local RmlWindow = VFS.Include("LuaUI/Headers/rmlui/window.lua")

local spGetDescription = Spring.Utilities.GetDescription
local spGetHumanName = Spring.Utilities.GetHumanName
local spGetModKeyState = Spring.GetModKeyState
local spGetMouseState = Spring.GetMouseState
local spGetUnitDefID = Spring.GetUnitDefID

local max, min = math.max, math.min

local glColor               = gl.Color
local glTexture             = gl.Texture
local glPopMatrix           = gl.PopMatrix
local glPushMatrix          = gl.PushMatrix
local glTranslate           = gl.Translate
local glText                = gl.Text
local glBeginEnd            = gl.BeginEnd
local glTexRect             = gl.TexRect
local glLoadFont            = gl.LoadFont
local glDeleteFont          = gl.DeleteFont
local glRect                = gl.Rect
local glLineWidth           = gl.LineWidth
local glDepthTest           = gl.DepthTest

local osClock               = os.clock

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Variables/config

local WIN_MESSAGE = "Campaign_PlanetBattleWon"
local LOST_MESSAGE = "Campaign_PlanetBattleLost"
local RESIGN_MESSAGE = "Campaign_PlanetBattleResign"
local LOAD_CAMPAIGN_MESSAGE = "Campaign_LoadCampaign"
local myAllyTeamID = Spring.GetMyAllyTeamID()

local SUCCESS_ICON = LUAUI_DIRNAME .. "images/tick.png"
local FAILURE_ICON = LUAUI_DIRNAME .. "images/cross.png"
local OBJECTIVE_ICON = LUAUI_DIRNAME .. "images/bullet.png"

local mainObjectiveBlock, bonusObjectiveBlock

local objectivesWindow
local briefingWindow

local missionWon, missionEndFrame, missionEndTime, missionResultSent, missionSustainedTime

-- wait this many frames after victory to make sure your commander doesn't die.
local VICTORY_SUSTAIN_FRAMES = 50

local SCREEN_EDGE = 8
local TIP_IMAGE_SIZE = 64

----------------------------------------------------------------------------------
----------------------------------------------------------------------------------
-- Endgame screen

local boxWidth = 240
local boxHeight = 60
local autoFadeTime = 1.9
local continueFadeInTime = 1.3
local wndBorderSize = 4
local fontSizeHeadline = 84
local fontSizeAddon = 20
local fontPath = "LuaUI/Fonts/MicrogrammaDBold.ttf"
local minTransparency_autoFade = 0.1
local maxTransparency_autoFade = 0.7

local gameNotStarted = true
local wantPause = false
local wantUnpause = false
local initialized = false
local firstUpdates = 0

local screenx, screeny, myFont
local screenCenterX, screenCenterY, wndX1, wndY1, wndX2, wndY2
local victoryTextX, defeatTextX, defeatTextX, lowerTextX
local textY, lineOffset, yCenter, xCut, mouseOver

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Utilities

VFS.Include("LuaRules/Utilities/tablefunctions.lua")

local function TakeMouseOffEdge()
	-- Take off the edge to prevent pregame scroll and commander loss.
	-- This usually doesn't matter because in other game modes the player starts zoomed out.
	local mx, my, lmb, mmb, rmb, outsideSpring = Spring.GetMouseState()
	if outsideSpring then
		return
	end
	
	local screenWidth, screenHeight = Spring.GetViewGeometry()
	local changed = false
	
	if mx < SCREEN_EDGE then
		mx = SCREEN_EDGE
		changed = true
	elseif mx > screenWidth - SCREEN_EDGE then
		mx = screenWidth - SCREEN_EDGE
		changed = true
	end
	
	if my < SCREEN_EDGE then
		my = SCREEN_EDGE
		changed = true
	elseif my > screenHeight - SCREEN_EDGE then
		my = screenHeight - SCREEN_EDGE
		changed = true
	end
	
	if changed then
		Spring.WarpMouse(mx, my)
	end
	return changed
end

local function InitializeNewtonFirezones()
	local newtonFirezones = Spring.Utilities.CustomKeyToUsefulTable(Spring.GetModOptions().planetmissionnewtonfirezones) or {}
	if not (newtonFirezones and WG.NewtonFirezone_AddGroup) then
		return
	end
	local newtonDefID = UnitDefNames["turretimpulse"].id
	
	for i = 1, #newtonFirezones do
		local data = newtonFirezones[i]
		local units = Spring.GetUnitsInRectangle(data.newtons.x1, data.newtons.z1, data.newtons.x2, data.newtons.z2, Spring.GetMyTeamID())
		local newtons = {}
		
		for j = 1, #units do
			local unitID = units[j]
			if Spring.GetUnitDefID(unitID) == newtonDefID then
				newtons[#newtons + 1] = unitID
			end
		end
		
		if #newtons > 0 then
			data.firezone.x, data.firezone.z = data.firezone.x1, data.firezone.z1
			data.firezone.x1, data.firezone.z1 = nil, nil
			WG.NewtonFirezone_AddGroup(newtons, data.firezone)
		end
	end
end

local function GetUnitDefFromIconFilename(filename)
-- 	Spring.Echo('Searching for unit in filename: ' .. filename)
	local name = string.match(filename, "unitpics/(%w+).png")
	if name then
-- 		Spring.Echo('Found unitname: ' .. name)
		local udef = UnitDefNames[name]
		if udef then
			return udef
		end
	end
	return
end

local function GetUnitTooltip(udef)
	return spGetHumanName(udef) .. " - " .. spGetDescription(udef) .. "\n\255\1\255\1" .. WG.Translate("interface", "space_click_show_stats")
end

local function GetGameRulesHax(key)
	--return Spring.GetGameRulesParam(key)
	return Spring.GetTeamRulesParam(0, key)
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Briefing Window

local function AddTextEntry(window, index, textBody, imageFile)
	local id = "text-" .. index
	window:AddElement("text", id, "entry", '<texture id="' .. id .. '-image"/><div id="' .. id .. '-body"></div>')
	window:SetText(id .. "-body", textBody or "", true)
	window:SetClass(id, "with-image", imageFile)
	window:SetImage(id .. "-image", imageFile)
	if not imageFile then
		return
	end
	
	-- Keep the aspect ratio
	local info = gl.TextureInfo(imageFile)
	local xsize, ysize = info and info.xsize or 1, info and info.ysize or 1
	local width = TIP_IMAGE_SIZE*min(1, xsize/ysize)
	local height = TIP_IMAGE_SIZE*min(1, ysize/xsize)
	window:SetStyle(id .. "-image", "left", (4 + (TIP_IMAGE_SIZE - width)/2) .. "dp")
	window:SetStyle(id .. "-image", "top", ((TIP_IMAGE_SIZE - height)/2) .. "dp")
	window:SetStyle(id .. "-image", "width", width .. "dp")
	window:SetStyle(id .. "-image", "height", height .. "dp")
	
	local udef = GetUnitDefFromIconFilename(imageFile)
	if udef then
		window:SetTooltip(id .. "-image", GetUnitTooltip(udef))
		window:OnClick(id .. "-image", function(button)
			local _, _, meta, _ = spGetModKeyState()
			if meta and (button == 1) and WG.MakeStatsWindow then  -- Space+Click - show unit stats
				local x, y = spGetMouseState()
				WG.MakeStatsWindow(udef, x, y)
			end
		end)
	end
end

local function InitializeBriefingWindow()
	local planetInformation = Spring.Utilities.CustomKeyToUsefulTable(Spring.GetModOptions().planetmissioninformationtext) or {}
	WG.campaign_planetInformation = planetInformation
	
	local BRIEF_WIDTH = 720
	local BRIEF_HEIGHT = 680
	
	local DEFAULT_SCROLL_SIZE = 320
	
	local externalFunctions = {}
	
	local screenWidth, screenHeight = Spring.GetViewGeometry()
	
	local window = RmlWindow.New(widget, {
		name = 'mission_galaxy_brief',
		document = "LuaUI/Widgets/rmlui/galaxy_briefing.rml",
		x = math.floor((screenWidth - BRIEF_WIDTH)/2),
		y = math.max(50, math.floor((screenHeight - BRIEF_HEIGHT)/2.5)),
		width = BRIEF_WIDTH,
		height = BRIEF_HEIGHT,
		minWidth = BRIEF_WIDTH,
		minHeight = BRIEF_HEIGHT,
		dockable = false,
		tweakDraggable = true,
		tweakResizable = true,
	})
	if not window then
		return
	end
	
	window:SetText("title", "Planet " .. (planetInformation.name or ""))
	mainObjectiveBlock.AddTo(window)
	if bonusObjectiveBlock then
		bonusObjectiveBlock.AddTo(window)
	else
		window:SetStyle("bonus-panel", "display", "none")
	end
	
	AddTextEntry(window, 0, planetInformation.description)
	local tips = planetInformation.tips or {}
	for i = 1, #tips do
		AddTextEntry(window, i, tips[i].text, tips[i].image)
	end
	
	window:OnClick("continue", function()
		externalFunctions.Hide()
		objectivesWindow.Show()
	end)
	
	local fitted = false
	-- Makes room for all of the text, once its height is known.
	function externalFunctions.FitToText()
		if fitted then
			return
		end
		local textSize = window:GetElement("text").offset_height/window.context.dp_ratio
		if textSize <= 0 then
			return
		end
		fitted = true
		local totalSize = math.min(math.floor(screenHeight*0.90), (BRIEF_HEIGHT + math.max(0, math.ceil(textSize) - DEFAULT_SCROLL_SIZE)))
		window:SetPos(nil, math.max(50, math.floor((screenHeight - totalSize)/2.5)), nil, totalSize)
		window:SetStyle("text-panel", "overflow-y", "auto")
	end
	
	function externalFunctions.Show(withoutPause)
		if WG.PauseScreen_SetEnabled then
			WG.PauseScreen_SetEnabled(false, not gameNotStarted)
		end
		if not withoutPause then
			if gameNotStarted then
				wantPause = true
				wantUnpause = true
			else
				local paused = select(3, Spring.GetGameSpeed())
				if paused then
					wantUnpause = false
				else
					wantUnpause = true
					Spring.SendCommands("pause")
				end
			end
		end
		window:Show()
		window.document:PullToFront()
	end
	
	function externalFunctions.BringToFrontFix()
		if window.visible then
			window.document:PullToFront()
		end
	end
	
	function externalFunctions.Hide()
		if WG.PauseScreen_SetEnabled then
			WG.PauseScreen_SetEnabled(true)
		end
		if wantUnpause then
			wantPause = false
			local paused = select(3, Spring.GetGameSpeed())
			if paused then
				Spring.SendCommands("pause")
			end
		end
		window:Hide()
	end

	return externalFunctions
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Objectives Handler

-- blockID is the id of the element for the list in both documents.
local function GetObjectivesBlock(blockID, items, gameRulesParam)
	local windows = {}
	local objectives = {}
	
	for i = 1, #items do
		objectives[i] = {
			icon = OBJECTIVE_ICON,
		}
	end
	
	local function SetIcon(index, icon)
		objectives[index].icon = icon
		for i = 1, #windows do
			windows[i]:SetImage(blockID .. "-" .. index .. "-icon", icon)
		end
	end
	
	local function SetTentativeSuccess(index)
		-- This is success that the UI draws, but it may still be overridden with failure by luaRules.
		if objectives[index].terminated then
			return
		end
		SetIcon(index, SUCCESS_ICON)
	end
	
	local function UpdateSuccess(index)
		if objectives[index].terminated then
			return
		end
		local newSuccess = GetGameRulesHax(gameRulesParam .. index)
		if not newSuccess then
			return
		end
		
		SetIcon(index, (newSuccess > 0 and SUCCESS_ICON) or FAILURE_ICON)
		objectives[index].success = (newSuccess > 0)
		objectives[index].terminated = true
	end
	
	local function UpdateObjectiveSuccess()
		if gameRulesParam then
			for i = 1, #objectives do
				UpdateSuccess(i)
			end
		end
	end
	
	UpdateObjectiveSuccess()
	
	local externalFunctions = {}
	
	function externalFunctions.Update()
		UpdateObjectiveSuccess()
	end
	
	function externalFunctions.SetTentativeSuccess()
		for i = 1, #objectives do
			SetTentativeSuccess(i)
		end
	end
	
	function externalFunctions.UpdateHeader(text)
		for i = 1, #windows do
			windows[i]:SetText(blockID .. "-header", text)
		end
	end
	
	function externalFunctions.AddTo(window)
		windows[#windows + 1] = window
		for i = 1, #items do
			local id = blockID .. "-" .. i
			window:AddElement(blockID, id, "objective", '<texture id="' .. id .. '-icon"/><div id="' .. id .. '-text"></div>')
			window:SetText(id .. "-text", items[i].description or "", true)
			window:SetImage(id .. "-icon", objectives[i].icon)
		end
	end
	
	function externalFunctions.MakeObjectivesString()
		local objectivesString = ""
		for i = 1, #objectives do
			if objectives[i].success then
				objectivesString = objectivesString .. "1"
			else
				objectivesString = objectivesString .. "0"
			end
		end
		return objectivesString
	end
	
	return externalFunctions
end

-- Returns nil if there are no objectives and false if the window could not be made.
local function InitializeObjectivesWindow()
	local objectiveList = Spring.Utilities.CustomKeyToUsefulTable(Spring.GetModOptions().objectiveconfig) or {}
	local bonusObjectiveList = Spring.Utilities.CustomKeyToUsefulTable(Spring.GetModOptions().bonusobjectiveconfig) or {}
	
	local thereAreBonusObjectives = (bonusObjectiveList and #bonusObjectiveList > 0)
	if #objectiveList <= 0 and (not thereAreBonusObjectives) then
		return nil
	end
	
	local bonusVisible = true
	local bonusToggled = false
	
	local window
	window = RmlWindow.New(widget, {
		name = 'mission_galaxy_objectives_4',
		document = "LuaUI/Widgets/rmlui/galaxy_objectives.rml",
		x = 6,
		y = 44,
		width = 320,
		dockable = true,
		tweakDraggable = true,
		OnResize = function(_, height)
			if bonusToggled then
				window:SetClass("window", "zk-main-window-small-flat", height < 120)
			end
		end,
	})
	if not window then
		return false
	end
	
	mainObjectiveBlock = GetObjectivesBlock("main", objectiveList, "objectiveSuccess_")
	mainObjectiveBlock.AddTo(window)
	if thereAreBonusObjectives then
		bonusObjectiveBlock = GetObjectivesBlock("bonus", bonusObjectiveList, "bonusObjectiveSuccess_")
		bonusObjectiveBlock.AddTo(window)
	else
		window:SetStyle("bonus", "display", "none")
		window:SetStyle("toggle-bonus", "display", "none")
	end
	
	local externalFunctions = {}
	
	window:OnClick("briefing", function()
		externalFunctions.Hide()
		briefingWindow.Show()
	end)
	
	window:OnClick("toggle-bonus", function()
		bonusVisible = not bonusVisible
		bonusToggled = true
		window:SetStyle("bonus", "display", bonusVisible and "block" or "none")
	end)
	
	function externalFunctions.Show()
		window:Show()
	end
	
	function externalFunctions.Hide()
		window:Hide()
	end
	
	return externalFunctions
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Victory/Defeat

local function GetTimeString()
	local frames = GetGameRulesHax("MissionGameOver_frames") or select(1, Spring.GetGameFrame()) or 0
	return frames
end

local function GetLossesString()
	local losses = GetGameRulesHax("MissionGameOver_losses") or 10000000
	return losses
end

local function SendVictoryToLuaMenu(planetID)
	local luaMenu = Spring.GetMenuName and Spring.SendLuaMenuMsg and Spring.GetMenuName()
	if luaMenu then
		local bonusObjectiveString = bonusObjectiveBlock and bonusObjectiveBlock.MakeObjectivesString()
		Spring.SendLuaMenuMsg(WIN_MESSAGE .. " " .. planetID .. " " .. GetTimeString() .. " " .. (bonusObjectiveString or "") .. " " .. (missionDifficulty or "0") .. " " .. GetLossesString())
	end
end

local function SendDefeatToLuaMenu(planetID)
	local luaMenu = Spring.GetMenuName and Spring.SendLuaMenuMsg and Spring.GetMenuName()
	if luaMenu then
		Spring.SendLuaMenuMsg(LOST_MESSAGE .. " " .. planetID .. " " .. GetTimeString())
	end
end

local function SendResignToLuaMenu(planetID)
	local luaMenu = Spring.GetMenuName and Spring.SendLuaMenuMsg and Spring.GetMenuName()
	if luaMenu then
		Spring.SendLuaMenuMsg(RESIGN_MESSAGE .. " " .. planetID .. " " .. GetTimeString())
	end
end

local function SendMissionResult(shutdown)
	if missionResultSent or Spring.IsReplay() then
		return
	end
	
	if (not missionSustainedTime) then
		if shutdown then
			SendResignToLuaMenu(campaignBattleID)
		end
		return
	end
	missionResultSent = true
	
	local campaignPartialSaveData = Spring.GetModOptions().campaignpartialsavedata
	if campaignPartialSaveData and campaignPartialSaveData ~= "" then
		Spring.SendLuaMenuMsg(LOAD_CAMPAIGN_MESSAGE .. campaignPartialSaveData)
	end
	
	if bonusObjectiveBlock then
		bonusObjectiveBlock.Update()
	end
	
	if missionWon then
		SendVictoryToLuaMenu(campaignBattleID)
	else
		SendDefeatToLuaMenu(campaignBattleID)
	end
end

local function MissionGameOver(newMissionWon)
	if missionEndFrame and (newMissionWon == missionWon) then
		return
	end
	
	-- Don't turn lost missions into won missions.
	if newMissionWon and missionEndFrame then
		return
	end
	missionWon = newMissionWon
	missionEndFrame = Spring.GetGameFrame() + VICTORY_SUSTAIN_FRAMES
	missionEndTime = osClock()
	
	if missionWon and mainObjectiveBlock then
		mainObjectiveBlock.SetTentativeSuccess()
	end
	
	if WG.Music then
		WG.Music.PlayGameOverMusic(missionWon)
	end
end

-- Resign from within luaUI
local function MissionResign()
	Spring.SendLuaRulesMsg("galaxyMissionResign")
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Draw end screen

-- Mostly from pause screen (very_bad_soldier)

--Commons
local function ResetGl()
	glColor( { 1.0, 1.0, 1.0, 1.0 } )
	glLineWidth( 1.0 )
	glDepthTest(false)
	glTexture(false)
end

function IsOverWindow(x, y)
	if not missionEndTime then
		return false
	end
	if WG.Chili and WG.Chili.Screen0 and WG.Chili.Screen0.hoveredControl then
		return
	end
	
	if ((x > screenCenterX - boxWidth) and (y < screenCenterY + boxHeight) and
		(x < screenCenterX + boxWidth) and (y > screenCenterY - boxHeight)) then
		return true
	end
	return false
end
 
function widget:MousePress(x, y, button)
	if missionSustainedTime then
		local outsideSpring = select(6, spGetMouseState())
		if (not outsideSpring) and IsOverWindow(x, y) then
			SendMissionResult()
			if Spring.GetMenuName and Spring.GetMenuName() ~= "" then
				Spring.Reload("")
			else
				Spring.SendCommands("quitforce")
			end
			return true
		end
	end
end

local function SingleplayerMode()
	local playerList = Spring.GetPlayerList()
	return #playerList == 1
end

function widget:Update()
	if briefingWindow then
		briefingWindow.FitToText()
	end
	if missionSustainedTime then
		local x, y, _, _, _, outsideSpring = spGetMouseState()
		if (not outsideSpring) and (IsOverWindow(x, y)) then
			mouseOver = true
		else
			mouseOver = false
		end
	end
	if gameNotStarted and SingleplayerMode() and not VFS.FileExists("mission.lua") then
		Spring.SendCommands("forcestart")
	end
	if firstUpdates then
		if TakeMouseOffEdge() and WG.ZoomToStart then
			WG.ZoomToStart()
		end
		if firstUpdates < 2 and briefingWindow then
			briefingWindow.BringToFrontFix()
		end
		firstUpdates = firstUpdates + 1
		if firstUpdates > 30 then
			firstUpdates = false
		end
	end
end

local function DrawGameOverScreen(now)
	local diffPauseTime = (now - missionEndTime)
	
	local text =  { 1.0, 1.0, (mouseOver and 0.9) or 1.0, 1.0 }
	local text2 =  { 0.95, 0.95, (mouseOver and 0.85) or 0.95, 1.0 }
	local outline =  { 0.4, 0.4, 0.4, 1.0 }
	local colorWnd = { 0.0, 0.0, 0.0, 0.6 }
	local mouseOverColor = { 0.022, 0.036, 0.03, 0.6 }

	-- Fade in
	local factor = min(maxTransparency_autoFade, max(diffPauseTime / autoFadeTime, minTransparency_autoFade))
	colorWnd[4] = colorWnd[4]*factor
	text[4] = text[4]*factor
	outline[4] = outline[4]*factor
	mouseOverColor[4] = mouseOverColor[4]*factor
	
	
	--draw window
	glPushMatrix()
	
	if mouseOver then
		glColor(mouseOverColor)
	else
		glColor(colorWnd)
	end
	
	glRect( wndX1, wndY1, wndX2, wndY2 )
	glRect( wndX1 - wndBorderSize, wndY1 + wndBorderSize, wndX2 + wndBorderSize, wndY2 - wndBorderSize)
	
	myFont:Begin()
	myFont:SetOutlineColor( outline )

	myFont:SetTextColor( text )
	myFont:Print((missionWon and "Victory") or "Defeat", (missionWon and victoryTextX) or defeatTextX, textY, fontSizeHeadline, "O" )
	
	if missionSustainedTime then
		local secondaryFactor = min(maxTransparency_autoFade, max((now - missionSustainedTime) / continueFadeInTime, 0))
		text2[4] = text2[4]*secondaryFactor
		myFont:SetTextColor( text2 )
		myFont:Print( "Click to continue", lowerTextX, textY - lineOffset, fontSizeAddon, "O" )
	end
	
	myFont:End()
	
	glPopMatrix()
	
	glTexture(false)
end

local function UpdateWindowCoords()
	screenx, screeny = Spring.GetViewGeometry()
	
	screenCenterX = screenx / 2
	screenCenterY = screeny / 2
	wndX1 = screenCenterX - boxWidth
	wndY1 = screenCenterY + boxHeight
	wndX2 = screenCenterX + boxWidth
	wndY2 = screenCenterY - boxHeight

	victoryTextX = wndX1 + (wndX2 - wndX1) * 0.12
	defeatTextX = wndX1 + (wndX2 - wndX1) * 0.15
	lowerTextX = wndX1 + (wndX2 - wndX1) * 0.30
	textY = wndY2 + (wndY1 - wndY2) * 0.3
	lineOffset = (wndY1 - wndY2) * 0.24
	
	yCenter = wndY2 + (wndY1 - wndY2) * 0.5
	xCut = wndX1 + (wndX2 - wndX1) * 0.19
end

function widget:ViewResize(viewSizeX, viewSizeY)
	UpdateWindowCoords()
end

function widget:DrawScreen()
	if missionEndTime then
		local now = osClock()
		DrawGameOverScreen(now)
		ResetGl()
	end
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local function languageChanged()
	if mainObjectiveBlock then
		mainObjectiveBlock.UpdateHeader(WG.Translate("interface", "main_objectives"))
	end
	if bonusObjectiveBlock then
		bonusObjectiveBlock.UpdateHeader(WG.Translate("interface", "bonus_objectives"))
	end
end

function widget:GameFrame(n)
	if n%30 == 0 then
		if mainObjectiveBlock then
			mainObjectiveBlock.Update()
		end
		if bonusObjectiveBlock then
			bonusObjectiveBlock.Update()
		end
		gameNotStarted = false
	end
	if missionEndFrame and missionEndFrame <= n then
		missionSustainedTime = osClock()
		missionEndFrame = nil
	end
	if wantPause then
		local paused = select(3, Spring.GetGameSpeed())
		if not paused then
			Spring.SendCommands("pause")
		end
		wantPause = false
		WG.PauseScreen_SetEnabled(false)
	end
	
	if n == 10 then
		InitializeNewtonFirezones()
	end
end

function widget:Initialize()
	objectivesWindow = InitializeObjectivesWindow()
	if objectivesWindow then
		briefingWindow = InitializeBriefingWindow()
	end
	if objectivesWindow == false or (objectivesWindow and not briefingWindow) then
		widgetHandler:RemoveWidget()
		return
	end
	initialized = true
	if briefingWindow then
		briefingWindow.Show()
	end
	
	WG.InitializeTranslation (languageChanged, GetInfo().name)
	
	widgetHandler:RegisterGlobal('MissionGameOver', MissionGameOver)
	Spring.SendCommands("forcestart")
	
	WG.MissionResign = MissionResign
	
	myFont = glLoadFont(fontPath, fontSizeHeadline, nil, nil) -- FIXME: nils for #2564
	UpdateWindowCoords()
	
	local initMissionGameOver = GetGameRulesHax("MissionGameOver")
	if initMissionGameOver then
		MissionGameOver(initMissionGameOver == 1)
	end
end

function widget:Shutdown()
	if not initialized then
		return
	end
	SendMissionResult(true)
	glDeleteFont(myFont)
end
