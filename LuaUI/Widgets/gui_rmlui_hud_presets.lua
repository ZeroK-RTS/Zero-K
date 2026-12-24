--------------------------------------------------------------------------------
-- RmlUi HUD Presets
--
-- RmlUi port of HUD Presets (gui_hud_presets.lua): the switchover orchestrator.
-- Applies interface presets by enabling/disabling the RmlUi widget set and
-- positioning windows through the RmlUi docking service.
--
-- Differences from the chili original:
--   - Presets reference the RmlUi widget names; disabling the chili twins is
--     kept so the same preset works during coexistence (missing names no-op).
--   - Selections & CursorTip still referenced by its chili name; swap in the
--     RmlUi name when that port lands.
--   - Window positions go through WG.SetWindowPosAndSize (RmlUi docking); they
--     only affect windows registered with WG.RmlUiDocking under those names,
--     so ports that have not registered are left at their own defaults.
--   - Option values are set through WG.SetWidgetOption (epicmenu registry) —
--     unregistered option keys are safely ignored.
--   - Deferred presets: crafty, ensemble, westwood (commented out upstream).
--------------------------------------------------------------------------------

function widget:GetInfo()
	return {
		name = "RmlUi HUD Presets",
		desc = "Sets the default UI and provides presets for different HUD setups (RmlUi port of HUD Presets).",
		author = "Google Frog",
		date = "24 August, 2014",
		license = "GNU GPL, v2 or later",
		layer = 51,
		enabled = false,
		handler = true,
	}
end

----------------------------------------------------
----------------------------------------------------
-- Widget names

local CHAT_PADDING = 100
local DEFAULT_RESOURCE_BAR_HEIGHT = 116

local W = {
	minimap = "RmlUi Minimap",
	playerlist = "RmlUi Crude Player List",
	deluxe = "RmlUi Deluxe Player List",
	bubbles = "RmlUi Chat Bubbles",
	keyboard = "RmlUi Keyboard Menu",
	radial = "Chili Radial Build Menu",
	resbars = "RmlUi Resource Bars Classic",
	globalcmds = "RmlUi Global Commands",
	console = "RmlUi Pro Console",
	econ = "RmlUi Economy Panel 2",
	coreselector = "RmlUi Core Selector",
	integral = "RmlUi Integral Menu",
	selections = "Chili Selections & CursorTip v2",
	chat2 = "RmlUi Chat Console",
}

local coreName, corePath = W.coreselector, "Settings/HUD Panels/Quick Selection Bar"
local integralName, integralPath = W.integral, "Settings/HUD Panels/Command Panel"
local minimapName, minimapPath = W.minimap, "Settings/HUD Panels/Minimap"
local consoleName, consolePath = W.console, "Settings/HUD Panels/Chat"
local selName, selPath = W.selections, "Settings/HUD Panels/Selected Units Panel"
local globalName, globalPath = W.globalcmds, "Settings/HUD Panels/Global Commands"
local econName, econPath = W.econ, "Settings/HUD Panels/Economy Panel"
local specName, specPath = "RmlUi Spectator Panels", "Settings/Spectating/Economy Panels"
local dockName, dockPath = "Chili Docking", "Settings/HUD Panels/Extras/Docking"

----------------------------------------------------
-- Guarded service helpers

local function SetOption(wname, path, key, value)
	if WG.SetWidgetOption then
		WG.SetWidgetOption(wname, path, key, value)
	end
end

local function SetWindow(name, x, y, w, h)
	if WG.SetWindowPosAndSize then
		return WG.SetWindowPosAndSize(name, x, y, w, h)
	end
end

local function GetWindow(name)
	if WG.GetWindowPosAndSize then
		return WG.GetWindowPosAndSize(name)
	end
end

local function Enable(name)
	widgetHandler:EnableWidget(name)
end

local function Disable(name)
	widgetHandler:DisableWidget(name)
end

----------------------------------------------------
----------------------------------------------------
-- Widget option functions

local function Selections_SetOptions(group, showInfo, square, iconSize, showCommand, showDgun, alwaysShow)
	SetOption(selName, selPath, "groupalways", group)
	SetOption(selName, selPath, "showgroupinfo", showInfo)
	SetOption(selName, selPath, "squarepics", square)
	SetOption(selName, selPath, "uniticon_size", iconSize)
	SetOption(selName, selPath, "manualWeaponReloadBar", showDgun)
	SetOption(selName, selPath, "unitCommand", showCommand)
	SetOption(selName, selPath, "alwaysShowSelectionWin", alwaysShow)
end

----------------------------------------------------
----------------------------------------------------
-- Enabled Skinning

local fancySkinOverride = {}

local SKIN_DEFAULT = {}
local SKIN_FLUSH = {
	global = "panel_1001_small_flush",
	econ = "panel_2011",
	epic = "panel_0011_small",
}

local function SetMenuSkinClass(class)
	if WG.crude and WG.crude.SetMenuSkinClass then
		WG.crude.SetMenuSkinClass(class)
	end
end

local function SetFancySkin()
	SetOption(coreName, corePath, "fancySkinning", "panel_1100_small")
	SetOption(integralName, integralPath, "fancySkinning", true)
	SetOption(integralName, integralPath, "flushLeft", false)
	SetOption(minimapName, minimapPath, "fancySkinning", "panel_1100_large")
	SetOption(selName, selPath, "fancySkinning", "panel_0120")
	SetOption(globalName, globalPath, "fancySkinning", fancySkinOverride.global or "panel_1001_small")
	SetOption(econName, econPath, "fancySkinning", fancySkinOverride.econ or "panel_2021")
	SetOption(specName, specPath, "fancySkinning", "panel_0001")

	SetMenuSkinClass(fancySkinOverride.epic or "panel_0021")
end

local function SetFancySkinBottomLeft()
	SetOption(coreName, corePath, "fancySkinning", "panel_0110_small")
	SetOption(integralName, integralPath, "fancySkinning", true)
	SetOption(integralName, integralPath, "flushLeft", true)
	SetOption(minimapName, minimapPath, "fancySkinning", "panel_1100_large")
	SetOption(selName, selPath, "fancySkinning", "panel_2100")
	SetOption(globalName, globalPath, "fancySkinning", fancySkinOverride.global or "panel_1001_small")
	SetOption(econName, econPath, "fancySkinning", fancySkinOverride.econ or "panel_2011")
	SetOption(specName, specPath, "fancySkinning", "panel_1011")

	SetMenuSkinClass(fancySkinOverride.epic or "panel_0011_small")
end

local function SetFancySkinBottomRight()
	SetOption(coreName, corePath, "fancySkinning", "panel_1100_small")
	SetOption(integralName, integralPath, "fancySkinning", true)
	SetOption(integralName, integralPath, "flushLeft", false)
	SetOption(minimapName, minimapPath, "fancySkinning", "panel_0110_large")
	SetOption(selName, selPath, "fancySkinning", "panel_0120")
	SetOption(globalName, globalPath, "fancySkinning", fancySkinOverride.global or "panel_1001_small")
	SetOption(econName, econPath, "fancySkinning", fancySkinOverride.econ or "panel_2011")
	SetOption(specName, specPath, "fancySkinning", "panel_1011")

	SetMenuSkinClass(fancySkinOverride.epic or "panel_0011_small")
end

local function SetNewOptions()
	SetOption(coreName, corePath, "background_opacity", 1)
	SetOption(coreName, corePath, "buttonSpacing", 0.75)
	SetOption(coreName, corePath, "horPaddingLeft", 5)
	SetOption(coreName, corePath, "horPaddingRight", 6)
	SetOption(coreName, corePath, "buttonSizeLong", 50)
	SetOption(coreName, corePath, "minButtonSpaces", 3)
	SetOption(coreName, corePath, "minSize", 196)
	SetOption(coreName, corePath, "showCoreSelector", "specSpace")
	SetOption(coreName, corePath, "vertPadding", 6.25)
	SetOption(coreName, corePath, "vertical", true)

	SetOption(integralName, integralPath, "background_opacity", 1)
	SetOption(integralName, integralPath, "hide_when_spectating", false)
	SetOption(integralName, integralPath, "leftPadding", 8)
	SetOption(integralName, integralPath, "rightPadding", 10)

	SetOption(minimapName, minimapPath, "alwaysResizable", false)
	SetOption(minimapName, minimapPath, "hidebuttons", true)
	SetOption(minimapName, minimapPath, "minimizable", false)
	SetOption(minimapName, minimapPath, "opacity", 1)
	SetOption(minimapName, minimapPath, "use_map_ratio", "armap")

	SetOption(consoleName, consolePath, "backlogHideNotChat", true)
	SetOption(consoleName, consolePath, "backlogShowWithChatEntry", true)

	SetOption(selName, selPath, "selection_opacity", 1)
	SetOption(selName, selPath, "leftPadding", 7)

	SetOption(econName, econPath, "opacity", 0.95)

	SetOption(specName, specPath, "playerOpacity", 0.95)

	SetOption(dockName, dockPath, "dockEnabledPanels", false)
end

----------------------------------------------------
----------------------------------------------------
-- Disable skinning

local function SetBoringSkin()
	SetOption(coreName, corePath, "fancySkinning", "panel")
	SetOption(integralName, integralPath, "fancySkinning", false)
	SetOption(minimapName, minimapPath, "fancySkinning", "panel")
	SetOption(selName, selPath, "fancySkinning", "panel")
	SetOption(globalName, globalPath, "fancySkinning", "panel")
	SetOption(econName, econPath, "fancySkinning", "panel")
	SetOption(specName, specPath, "fancySkinning", "panel")

	SetMenuSkinClass("panel")
end

local needToCallFunction

local function ResetOptionsFromNew()
	SetBoringSkin()
	needToCallFunction = SetBoringSkin

	SetOption(coreName, corePath, "background_opacity", 0)
	SetOption(coreName, corePath, "buttonSpacing", 0)
	SetOption(coreName, corePath, "horPaddingLeft", 0)
	SetOption(coreName, corePath, "horPaddingRight", 0)
	SetOption(coreName, corePath, "buttonSizeLong", 58)
	SetOption(coreName, corePath, "minButtonSpaces", 0)
	SetOption(coreName, corePath, "minSize", 0)
	SetOption(coreName, corePath, "showCoreSelector", "specHide")
	SetOption(coreName, corePath, "vertPadding", 0)
	SetOption(coreName, corePath, "vertical", false)

	SetOption(integralName, integralPath, "hide_when_spectating", false)
	SetOption(integralName, integralPath, "leftPadding", 0)
	SetOption(integralName, integralPath, "rightPadding", 0)
	SetOption(integralName, integralPath, "tabFontSize", 14)

	SetOption(minimapName, minimapPath, "alwaysResizable", false)
	SetOption(minimapName, minimapPath, "hidebuttons", false)
	SetOption(minimapName, minimapPath, "minimizable", false)
	SetOption(minimapName, minimapPath, "opacity", 0)
	SetOption(minimapName, minimapPath, "use_map_ratio", "arwindow")

	SetOption(consoleName, consolePath, "backlogHideNotChat", false)
	SetOption(consoleName, consolePath, "backlogShowWithChatEntry", false)

	SetOption(selName, selPath, "leftPadding", 0)

	SetOption(econName, econPath, "opacity", 0.8)

	SetOption(specName, specPath, "playerOpacity", 0.6)

	SetOption(dockName, dockPath, "dockEnabledPanels", true)
end

----------------------------------------------------
-- Useful Functions
----------------------------------------------------

local function GetSelectionIconSize(height)
	local rows = math.floor((height - 25) / 50)
	local size = math.floor((height - 25) / rows)
	local scale = (options.bottomPanelScale.value or 1)
	local iconHeight = math.floor((math.min(53, size) + 4) * scale + (scale - 1) * 10 + 0.5)
	return iconHeight
end

----------------------------------------------------
----------------------------------------------------

local function SetupMissionGUI(preset)
	local screenWidth, screenHeight = Spring.GetViewGeometry()
	-- mission objectives
	local objOnLeft = (preset == "new") or (preset == "newMinimapLeft") or (preset == "newMinimapRight")
	local objX = objOnLeft and 0 or screenWidth - 64
	local objY = 50 + screenHeight * 0.2	-- menu bar height + console height
	if (preset == "new") then
		objY = 50	-- thick button bar height
	elseif (preset == "newMinimapLeft") or (preset == "newMinimapRight") then
		objY = 32 -- thin menu/button bar height
	end

	SetWindow("objectivesButtonWindow",
		objX,
		objY,
		64,
		64
	)

	local persistentOnLeft = (preset == "newMinimapRight")
	local persistentY = objY + 64
	if (preset == "new") then
		persistentY = 50 + screenHeight * 0.2	-- menu bar height + console height
	elseif (preset == "newMinimapLeft") then
		persistentY = 32 + screenHeight * 0.2	-- thin menu bar height + console height
	end

	-- mission persistent messagebox
	SetWindow("msgPersistentWindow",
		persistentOnLeft and 0 or screenWidth - 64,	-- let it be auto-pushed to the left
		persistentY,
		360,
		160
	)

	-- tutorial next button
	local nextButtonY = persistentY + 200 + 60

	SetWindow("msgNextButtonWindow",
		persistentOnLeft and 0 or screenWidth - 120,
		nextButtonY,
		120,
		80
	)
end

----------------------------------------------------
-- Default Preset
----------------------------------------------------
local function SetupDefaultPreset()
	-- Disable
	Disable(W.chat2)
	Disable(W.deluxe)
	Disable(W.bubbles)
	Disable(W.keyboard)
	Disable(W.radial)
	Disable(W.resbars)
	Disable(W.globalcmds)

	-- Enable
	Enable(W.minimap)
	Enable(W.playerlist)
	Enable(W.integral)
	Enable(W.console)
	Enable(W.econ)
	Enable(W.coreselector)
	Enable(W.selections)

	Spring.SendCommands("resbar 0")

	ResetOptionsFromNew()

	-- Settings for window positions and settings.
	local screenWidth, screenHeight = Spring.GetViewGeometry()

	-- Minimap
	local minimapWidth = math.ceil(screenWidth * 2 / 11)
	local minimapHeight = math.ceil(screenWidth * 2 / 11 + 20)
	SetWindow("Minimap Window",
		0,
		screenHeight - minimapHeight,
		minimapWidth,
		minimapHeight
	)

	local playerlistWidth = 296
	local playerlistHeight = 150
	SetWindow("Player List",
		screenWidth - playerlistWidth,
		screenHeight - playerlistHeight,
		playerlistWidth,
		playerlistHeight
	)

	-- Chat
	local consoleWidth = 380
	local consoleHeight = math.ceil(screenHeight * 0.25)
	SetWindow("ProChat",
		0,
		screenHeight - minimapHeight - consoleHeight,
		consoleWidth,
		consoleHeight
	)

	-- Pro Console backlog
	SetWindow("ProConsole",
		screenWidth - consoleWidth,
		math.ceil(screenHeight * 0.05),
		consoleWidth,
		consoleHeight
	)

	-- Economy
	local resourceBarWidth = math.min(screenWidth - 700, 660)
	local resourceBarHeight = DEFAULT_RESOURCE_BAR_HEIGHT
	local resourceBarX = math.floor(math.min(screenWidth / 2 - resourceBarWidth / 2, screenWidth - resourceBarWidth - 350))
	SetWindow("EconomyPanelDefaultTwo",
		resourceBarX,
		0,
		resourceBarWidth,
		resourceBarHeight
	)
end

----------------------------------------------------
-- New Preset
----------------------------------------------------
local function SetupNewPreset()
	-- Disable
	Disable(W.chat2)
	Disable(W.bubbles)
	Disable(W.keyboard)
	Disable(W.radial)
	Disable(W.resbars)

	-- Enable
	Enable(W.minimap)
	Enable(W.playerlist)
	Enable(W.integral)
	Enable(W.console)
	Enable(W.econ)
	Enable(W.coreselector)
	Enable(W.selections)
	Enable(W.globalcmds)

	Spring.SendCommands("resbar 0")

	fancySkinOverride = {}
	SetFancySkin()
	needToCallFunction = SetFancySkin

	SetNewOptions()

	-- Settings for window positions and settings.
	local screenWidth, screenHeight = Spring.GetViewGeometry()

	------------------------------------------------------------------------
	------------------------------------------------------------------------
	-- Bottom of the UI

	-- Minimap
	local minimapSize = math.floor(screenWidth * options.minimapScreenSpace.value)
	if minimapSize < 1650 * options.minimapScreenSpace.value then
		if screenWidth > 1340 then
			minimapSize = 1650 * options.minimapScreenSpace.value
		else
			minimapSize = screenWidth * options.minimapScreenSpace.value
		end
	end
	SetWindow("Minimap Window",
		0,
		screenHeight - minimapSize,
		minimapSize,
		minimapSize
	)

	local _, _, coreSelectorWidth, coreSelectorHeight = GetWindow("selector_window")
	coreSelectorHeight = coreSelectorHeight or 150
	coreSelectorWidth = math.ceil(coreSelectorWidth or 60)
	SetWindow("selector_window",
		minimapSize,
		screenHeight - coreSelectorHeight,
		coreSelectorWidth,
		coreSelectorHeight
	)

	-- Integral Menu
	local integralWidth = math.max(350, math.min(480, screenWidth * 0.4))
	local integralHeight = 7 * math.floor((math.min(screenHeight / 4.5, 200 * integralWidth / 450)) / 7)
	if integralWidth / integralHeight > 2.5 then
		integralWidth = integralHeight * 2.5
	end
	if minimapSize + coreSelectorWidth + integralWidth < screenWidth / 2 then
		integralWidth = screenWidth / 2 - (minimapSize + coreSelectorWidth)
	end

	if integralWidth < 480 then
		SetOption(integralName, integralPath, "tabFontSize", math.floor(13 * integralWidth / 480))
	else
		SetOption(integralName, integralPath, "tabFontSize", 14)
	end

	integralWidth = math.floor(integralWidth)

	SetWindow("integralwindow",
		minimapSize + coreSelectorWidth,
		screenHeight - integralHeight,
		integralWidth,
		integralHeight
	)

	local thinMode = screenWidth < 1645

	-- Selections
	local selectionsHeight = integralHeight * 0.85
	local selectionsWidth = 450
	if thinMode then
		selectionsWidth = screenWidth - (minimapSize + coreSelectorWidth + integralWidth)
	end
	if screenWidth > 1750 then
		selectionsWidth = 475
	end

	Selections_SetOptions(false, true, false, GetSelectionIconSize(selectionsHeight), false, true, false)
	SetWindow("selections",
		math.max(screenWidth / 2, minimapSize + coreSelectorWidth + integralWidth),
		screenHeight - selectionsHeight,
		selectionsWidth,
		selectionsHeight
	)

	SetOption(coreName, corePath, "specSpaceOverride", selectionsHeight, integralHeight)

	-- Player List
	local playerlistWidth = 296
	local playerlistHeight = 150
	SetWindow("Player List",
		screenWidth - playerlistWidth,
		screenHeight - playerlistHeight - ((thinMode and selectionsHeight) or 0),
		playerlistWidth,
		playerlistHeight
	)

	-- Chat
	SetWindow("ProChat",
		0,
		screenHeight - minimapSize - selectionsHeight,
		minimapSize,
		selectionsHeight
	)

	-- Commander Upgrade
	local commUpgradeWidth = 200
	local commUpgradeHeight = 325
	local commUpgradeY = screenHeight - integralHeight - commUpgradeHeight - 25
	SetWindow("CommanderUpgradeWindow",
		minimapSize + coreSelectorWidth,
		commUpgradeY,
		commUpgradeWidth,
		commUpgradeHeight
	)

	SetWindow("ModuleSelectionWindow",
		minimapSize + coreSelectorWidth + commUpgradeWidth,
		commUpgradeY,
		500,
		500
	)

	------------------------------------------------------------------------
	------------------------------------------------------------------------
	-- Top of the UI

	local menuWidth = 380
	local menuHeight = 50

	-- Resource Bar
	local resourceBarWidth = math.min(screenWidth - 700, 660)
	local resourceBarHeight = DEFAULT_RESOURCE_BAR_HEIGHT
	local resourceBarX = math.floor(math.min(screenWidth / 2 - resourceBarWidth / 2, screenWidth - resourceBarWidth - menuWidth))
	SetWindow("EconomyPanelDefaultTwo",
		resourceBarX,
		0,
		resourceBarWidth,
		resourceBarHeight
	)

	SetWindow("SpectatorPlayerPanel",
		resourceBarX,
		0,
		resourceBarWidth,
		menuHeight
	)

	-- Menu
	if screenWidth - (resourceBarX + resourceBarWidth) > menuWidth then
		menuWidth = screenWidth - (resourceBarX + resourceBarWidth)
	end
	SetWindow("epicmenubar",
		screenWidth - menuWidth,
		0,
		menuWidth,
		menuHeight
	)

	-- Global build buttons
	SetWindow("globalCommandsWindow",
		0,
		0,
		resourceBarX,
		menuHeight
	)

	-- Console
	local consoleWidth = 380
	local consoleHeight = screenHeight * 0.20
	SetWindow("ProConsole",
		screenWidth - consoleHeight,
		menuHeight,
		consoleWidth,
		consoleHeight
	)

	SetupMissionGUI("new")
end

----------------------------------------------------
-- Shared bottom/top geometry for the minimap presets
----------------------------------------------------

local function SetupNewWidgets()
	-- Disable
	Disable(W.chat2)
	Disable(W.bubbles)
	Disable(W.keyboard)
	Disable(W.radial)
	Disable(W.resbars)

	-- Enable
	Enable(W.minimap)
	Enable(W.integral)
	Enable(W.console)
	Enable(W.econ)
	Enable(W.coreselector)
	Enable(W.selections)
	Enable(W.globalcmds)

	Spring.SendCommands("resbar 0")
end

local function GetBottomSizes(screenWidth, screenHeight, parity)
	local SIZE_FACTOR = (options.bottomPanelScale.value or 1)

	-- Integral Menu
	local integralWidth = math.max(350 * SIZE_FACTOR, math.min(500 * SIZE_FACTOR, screenWidth * 0.45))
	local integralHeight = 7 * math.floor((math.min(screenHeight / 3.5, 200 * integralWidth / 450)) / 7)

	if integralWidth / integralHeight > 2.5 then
		integralWidth = integralHeight * 2.5
	end
	SetOption(integralName, integralPath, "buttonFontScale", SIZE_FACTOR)
	SetOption(coreName, corePath, "buttonFontScale", SIZE_FACTOR)
	SetOption(selName, selPath, "tooltipScale", SIZE_FACTOR)
	SetOption(selName, selPath, "selectionScale", SIZE_FACTOR)

	if integralWidth < 480 then
		SetOption(integralName, integralPath, "tabFontSize", math.floor(13 * integralWidth / 480) * SIZE_FACTOR)
	else
		SetOption(integralName, integralPath, "tabFontSize", 14 * SIZE_FACTOR)
	end
	integralWidth = math.floor(integralWidth)

	-- Core Selector
	local coreSelectorHeight = math.floor(screenHeight / 2)
	local coreSelectorWidth = math.ceil(integralHeight / 3) + 3

	local hPad = math.ceil(screenWidth / 300) + 2
	SetOption(coreName, corePath, "horPaddingLeft", hPad - 5 * parity)
	SetOption(coreName, corePath, "horPaddingRight", hPad + 5 * parity)
	SetOption(coreName, corePath, "vertPadding", math.floor(hPad))
	SetOption(coreName, corePath, "buttonSpacing", math.floor(hPad / 2))
	SetOption(coreName, corePath, "buttonSizeLong", coreSelectorWidth - 2 * hPad - 1)

	local coreMinHeight = 3 * (coreSelectorWidth - 2 * hPad - 1) + 2 * math.floor(hPad / 2) + 2 * math.floor(1.5 * hPad)

	-- Minimap
	local mapRatio = Game.mapX / Game.mapY

	local minimapWidth, minimapHeight
	if mapRatio > 1 then
		minimapWidth = math.floor(screenWidth * options.minimapScreenSpace.value)
		minimapHeight = (minimapWidth / mapRatio)
	else
		minimapHeight = math.floor(screenWidth * options.minimapScreenSpace.value)
		minimapWidth = math.floor(minimapHeight * mapRatio)
	end

	minimapWidth = minimapWidth + 4 -- padding differences
	if minimapWidth < 160 then
		minimapWidth = 160
	end

	if minimapHeight < coreMinHeight then
		minimapHeight = coreMinHeight
	end

	-- Selections
	local selectionsHeight = integralHeight * 0.85
	local selectionsWidth = screenWidth - integralWidth - minimapWidth - coreSelectorWidth

	SetOption(selName, selPath, "uniticon_size", GetSelectionIconSize(selectionsHeight))

	SetOption(coreName, corePath, "specSpaceOverride", math.floor(integralHeight * 6 / 7))

	-- Chat
	local maxWidth = screenWidth - 2 * math.max(minimapWidth, coreSelectorWidth + integralWidth) - CHAT_PADDING

	local chatWidth = math.max(maxWidth, math.floor(screenWidth / 5))
	local chatHeight = selectionsHeight

	-- Player List
	local playerlistWidth = 296 * SIZE_FACTOR
	local playerlistHeight = 150 * SIZE_FACTOR

	return integralWidth, integralHeight,
		coreSelectorWidth, coreSelectorHeight,
		minimapWidth, minimapHeight,
		selectionsWidth, selectionsHeight,
		chatWidth, chatHeight,
		playerlistWidth, playerlistHeight
end

local function SetupNewUITop()
	local screenWidth, screenHeight = Spring.GetViewGeometry()
	screenHeight = math.floor(screenHeight)
	local SIZE_FACTOR = 1
	local sideHeight = 38 * SIZE_FACTOR
	local flushTop = (screenWidth <= 1650)

	-- Resource Bar
	local resourceBarWidth = math.max(580 * SIZE_FACTOR, math.min(screenWidth - 700, 660 * SIZE_FACTOR))
	local resourceBarHeight = DEFAULT_RESOURCE_BAR_HEIGHT * SIZE_FACTOR

	-- Chicken
	local chickenWidth = 189 * SIZE_FACTOR
	local chickenHeight = 270 * SIZE_FACTOR

	-- Menu
	local menuWidth, globalWidth
	if flushTop then
		menuWidth = math.max(350, math.ceil((screenWidth - resourceBarWidth) / 2))
		globalWidth = screenWidth - resourceBarWidth - menuWidth
	else
		menuWidth = math.floor((screenWidth - resourceBarWidth) / 2)
		if menuWidth > 445 then
			menuWidth = 445
		elseif menuWidth > 377 then
			menuWidth = 377
		else
			menuWidth = 347
		end
		menuWidth = menuWidth * SIZE_FACTOR
		globalWidth = menuWidth
	end

	local resourceBarX = math.floor(math.min(screenWidth / 2 - resourceBarWidth / 2, screenWidth - resourceBarWidth - menuWidth))

	-- Set Window Positions
	SetWindow("EconomyPanelDefaultTwo",
		resourceBarX,
		0,
		resourceBarWidth,
		resourceBarHeight
	)

	SetWindow("SpectatorPlayerPanel",
		resourceBarX,
		0,
		resourceBarWidth,
		55
	)

	-- Right Side
	SetWindow("epicmenubar",
		screenWidth - menuWidth - 3,
		0,
		menuWidth + 3,
		sideHeight
	)

	SetWindow("chickenpanel",
		screenWidth - chickenWidth - 1,
		resourceBarHeight,
		chickenWidth,
		chickenHeight
	)

	-- Left Side
	SetWindow("votes",
		0,
		resourceBarHeight,
		300 * SIZE_FACTOR,
		120 * SIZE_FACTOR
	)

	SetWindow("globalCommandsWindow",
		0,
		0,
		globalWidth + 3,
		sideHeight
	)

	-- Console
	local consoleWidth = 380 * SIZE_FACTOR
	local consoleHeight = screenHeight * 0.20
	SetWindow("ProConsole",
		screenWidth - consoleWidth,
		sideHeight,
		consoleWidth,
		consoleHeight
	)
end

----------------------------------------------------
-- New with Minimap Left
----------------------------------------------------
local function SetupMinimapLeftPreset()
	SetupNewWidgets()

	-- Settings for window positions and settings.
	local screenWidth, screenHeight = Spring.GetViewGeometry()
	screenHeight = math.ceil(screenHeight)
	local fudge = ((WG.uiScale or 1) > 1) and 1 or 0

	if screenWidth <= 1650 then
		fancySkinOverride = SKIN_FLUSH
	else
		fancySkinOverride = SKIN_DEFAULT
	end

	SetFancySkinBottomLeft()
	needToCallFunction = SetFancySkinBottomLeft

	SetNewOptions()

	------------------------------------------------------------------------
	------------------------------------------------------------------------
	-- Bottom of the UI

	local integralWidth, integralHeight,
		coreSelectorWidth, coreSelectorHeight,
		minimapWidth, minimapHeight,
		selectionsWidth, selectionsHeight,
		chatWidth, chatHeight,
		playerlistWidth, playerlistHeight = GetBottomSizes(screenWidth, screenHeight, -1)

	local chatX = math.floor((screenWidth - chatWidth) / 2)
	local chatY = screenHeight - chatHeight - selectionsHeight
	if chatX + chatWidth > screenWidth - coreSelectorWidth - integralWidth then
		chatY = screenHeight - chatHeight - integralHeight
	end

	-- Player List
	SetWindow("Player List",
		screenWidth - playerlistWidth,
		screenHeight - playerlistHeight - minimapHeight - 5,
		playerlistWidth,
		playerlistHeight
	)

	-- Chat
	SetWindow("ProChat",
		chatX,
		chatY,
		chatWidth,
		chatHeight
	)

	-- Set Windows
	SetWindow("Minimap Window",
		0,
		screenHeight - minimapHeight,
		minimapWidth + fudge,
		minimapHeight + fudge
	)
	SetWindow("selections",
		minimapWidth - 3,
		screenHeight - selectionsHeight,
		selectionsWidth + 3 + fudge,
		selectionsHeight
	)
	SetWindow("integralwindow",
		minimapWidth + selectionsWidth,
		screenHeight - integralHeight,
		integralWidth + 3 + fudge,
		integralHeight
	)
	SetWindow("selector_window",
		minimapWidth + selectionsWidth + integralWidth,
		screenHeight - coreSelectorHeight,
		coreSelectorWidth,
		coreSelectorHeight
	)
	SetOption(coreName, corePath, "leftsideofscreen", false)

	-- Commander Upgrade
	local commUpgradeWidth = 200
	local commUpgradeHeight = 325
	local commUpgradeY = screenHeight - integralHeight - commUpgradeHeight - 25
	SetWindow("CommanderUpgradeWindow",
		minimapWidth + selectionsWidth,
		commUpgradeY,
		commUpgradeWidth,
		commUpgradeHeight
	)

	SetWindow("ModuleSelectionWindow",
		minimapWidth + selectionsWidth + commUpgradeWidth,
		commUpgradeY,
		500,
		500
	)

	SetupNewUITop()
	SetupMissionGUI("newMinimapLeft")
end

----------------------------------------------------
-- New with Minimap Right
----------------------------------------------------
local function SetupMinimapRightPreset()
	SetupNewWidgets()

	-- Settings for window positions and settings.
	local screenWidth, screenHeight = Spring.GetViewGeometry()
	screenHeight = math.ceil(screenHeight)
	local fudge = ((WG.uiScale or 1) > 1) and 1 or 0

	if screenWidth <= 1650 then
		fancySkinOverride = SKIN_FLUSH
	else
		fancySkinOverride = SKIN_DEFAULT
	end

	SetFancySkinBottomRight()
	needToCallFunction = SetFancySkinBottomRight

	SetNewOptions()

	------------------------------------------------------------------------
	------------------------------------------------------------------------
	-- Bottom of the UI
	local integralWidth, integralHeight,
		coreSelectorWidth, coreSelectorHeight,
		minimapWidth, minimapHeight,
		selectionsWidth, selectionsHeight,
		chatWidth, chatHeight,
		playerlistWidth, playerlistHeight = GetBottomSizes(screenWidth, screenHeight, 1)

	local chatX = math.floor((screenWidth - chatWidth) / 2)
	local chatY = screenHeight - chatHeight - selectionsHeight
	if chatX < coreSelectorWidth + integralWidth then
		chatY = screenHeight - chatHeight - integralHeight
	end

	-- Player List
	SetWindow("Player List",
		screenWidth - playerlistWidth,
		screenHeight - playerlistHeight - minimapHeight - 5,
		playerlistWidth,
		playerlistHeight
	)

	-- Chat
	SetWindow("ProChat",
		chatX,
		chatY,
		chatWidth,
		chatHeight
	)

	-- Set Windows
	SetWindow("Minimap Window",
		coreSelectorWidth + integralWidth + selectionsWidth,
		screenHeight - minimapHeight,
		minimapWidth,
		minimapHeight
	)
	SetWindow("selections",
		coreSelectorWidth + integralWidth,
		screenHeight - selectionsHeight,
		selectionsWidth + 3 + fudge,
		selectionsHeight
	)
	SetWindow("integralwindow",
		0,
		screenHeight - integralHeight,
		integralWidth + 3 + fudge,
		integralHeight
	)
	SetWindow("selector_window",
		0,
		screenHeight - coreSelectorHeight,
		coreSelectorWidth,
		coreSelectorHeight
	)
	SetOption(coreName, corePath, "leftsideofscreen", true)

	-- Commander Upgrade
	local commUpgradeWidth = 200
	local commUpgradeHeight = 325
	local commUpgradeY = screenHeight - integralHeight - commUpgradeHeight - 25
	SetWindow("CommanderUpgradeWindow",
		minimapWidth + selectionsWidth,
		commUpgradeY,
		commUpgradeWidth,
		commUpgradeHeight
	)

	SetWindow("ModuleSelectionWindow",
		minimapWidth + selectionsWidth + commUpgradeWidth,
		commUpgradeY,
		500,
		500
	)

	SetupNewUITop()
	SetupMissionGUI("newMinimapRight")
end

----------------------------------------------------
-- Preset selection
----------------------------------------------------

local firstUpdate = true

local presetFunction = {
	default2 = SetupDefaultPreset,
	new = SetupNewPreset,
	minimapLeft = SetupMinimapLeftPreset,
	minimapRight = SetupMinimapRightPreset,
}

local function UpdateInterfacePreset(self)
	if firstUpdate then
		-- Don't reset UI while initializing
		return
	end
	local presetKey = self.value
	Spring.Echo("UpdateInterfacePreset", presetKey)
	if presetFunction[presetKey] then
		presetFunction[presetKey]()
	end
end

----------------------------------------------------
-- Options
----------------------------------------------------
options_path = 'Settings/HUD Presets'
options_order = {'updateNewDefaults', 'setToDefault', 'maintainDefaultUI', 'minimapScreenSpace', 'bottomPanelScale', 'interfacePreset'}
options = {
	updateNewDefaults = {
		name  = "Stay up to date",
		type  = "bool",
		value = true,
		desc = "Updates your UI when new defaults are released.",
		noHotkey = true,
	},
	setToDefault = {
		name  = "Set To Default Once",
		type  = "bool",
		value = true,
		desc = "Resets the HUD to the default next time this widget is initialized.",
		advanced = true,
		noHotkey = true,
	},
	maintainDefaultUI = {
		name  = "Reset on screen resolution change",
		type  = "bool",
		value = true,
		desc = "Resets the UI when screen resolution changes. Disable if you plan to customise your UI.",
		noHotkey = true,
	},
	minimapScreenSpace = {
		name = "Minimap Size",
		type = "number",
		value = 0.19, min = 0.05, max = 0.4, step = 0.01,
		OnChange = function(self)
			UpdateInterfacePreset(options.interfacePreset)
		end,
	},
	bottomPanelScale = {
		name = "Bottom Panel Scale",
		type = "number",
		value = 1.04, min = 1, max = 2, step = 0.01,
		OnChange = function(self)
			UpdateInterfacePreset(options.interfacePreset)
		end,
	},
	interfacePreset = {
		name = 'UI Preset',
		type = 'radioButton',
		value = 'default',
		items = {
			{key = 'default2', name = 'Old Default', desc = "The old default UI. Not recommended",},
			{key = 'minimapLeft', name = 'Minimap Left',},
			{key = 'minimapRight', name = 'Minimap Right (default)',},
			{key = 'default', name = 'None', desc = [[This allows you to modify your UI with Alt+F11 and have the changes remembered on subsequent launches.
You must untick 'Stay up to date' above to select this option.]],},
		},
		noHotkey = true,
		OnChange = UpdateInterfacePreset
	},
}

----------------------------------------------------
-- Interface
----------------------------------------------------

function WG.HudEnableWidget(widgetName)
	widgetHandler:EnableWidget(widgetName)
end

function WG.HudDisableWidget(widgetName)
	widgetHandler:DisableWidget(widgetName)
end

function WG.IsWidgetEnabled(widgetName)
	local widgets = widgetHandler.widgets
	for i = 1, #widgets do
		local w = widgets[i]
		if w:GetInfo().name == widgetName then
			return true
		end
	end
end

----------------------------------------------------
-- Callins
----------------------------------------------------
local timeSinceUpdate = 0
local UPDATE_FREQUENCY = 5
local oldWidth = 0
local oldHeight = 0

local callCount = 0

function widget:Update(dt)
	if needToCallFunction then
		needToCallFunction()
		callCount = callCount + 1
		if callCount > 4 then
			needToCallFunction = nil
			callCount = 0
		end
	end

	if options.setToDefault.value then
		options.interfacePreset.value = "minimapRight"
		options.interfacePreset.OnChange(options.interfacePreset)
		options.setToDefault.value = false
	end

	if options.updateNewDefaults.value then
		if not ((options.interfacePreset.value == "minimapRight") or (options.interfacePreset.value == "minimapLeft")) then
			options.interfacePreset.value = "minimapRight"
			options.interfacePreset.OnChange(options.interfacePreset)
		end
	end

	if firstUpdate then
		firstUpdate = false

		local screenWidth, screenHeight = Spring.GetViewGeometry()
		oldWidth = screenWidth
		oldHeight = screenHeight
		UpdateInterfacePreset(options.interfacePreset)
	end

	if options.maintainDefaultUI.value then
		timeSinceUpdate = timeSinceUpdate + dt
		if timeSinceUpdate > UPDATE_FREQUENCY then
			local screenWidth, screenHeight = Spring.GetViewGeometry()
			if oldWidth ~= screenWidth or oldHeight ~= screenHeight then
				oldWidth = screenWidth
				oldHeight = screenHeight
				UpdateInterfacePreset(options.interfacePreset)
			end
			timeSinceUpdate = 0
		end
	end
end

function widget:ViewResize(screenWidth, screenHeight)
	if options.maintainDefaultUI.value then
		oldWidth = screenWidth
		oldHeight = screenHeight
		UpdateInterfacePreset(options.interfacePreset)
	end
end

function widget:GetConfigData()
	local screenWidth, screenHeight = Spring.GetViewGeometry()
	return { oldScreenWidth = screenWidth, oldScreenHeight = screenHeight }
end

function widget:SetConfigData(data)
	if data then
		oldWidth = data.oldScreenWidth or 0
		oldHeight = data.oldScreenHeight or 0
	end
end

function widget:Shutdown()
	WG.HudEnableWidget = nil
	WG.HudDisableWidget = nil
	WG.IsWidgetEnabled = nil
end
