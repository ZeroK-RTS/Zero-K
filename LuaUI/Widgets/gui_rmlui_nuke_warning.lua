--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function widget:GetInfo()
  return {
    name      = "RmlUi Nuke Warning",
    desc      = "Displays a warning to players whenever a nuke is launched (RmlUi version of Chili Nuke Warning).",
    author    = "GoogleFrog, Sparkezel",
    date      = "15 August 2015",
    license   = "GNU GPL, v2 or later",
    layer     = 0,
    enabled   = false,
    replaces  = "Chili Nuke Warning",
  }
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local RmlWindow = VFS.Include("LuaUI/Headers/rmlui/window.lua")

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local window

local wantedShown = false
local currentlyShown = false
local flashState = 1
local flashTime = 0
local previewShow = false
local postInit = false

local FLASH_PERIOD = 0.4

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Window

local function UpdateColor(state)
	window:SetClass("warning", "second-color", state == 2)
end

local function UpdateWindow()
	local screenWidth, screenHeight = Spring.GetViewGeometry()
	local huge = options.nukeWarningIsHuge.value
	local y = (huge and 0) or (options.yOffset.value + 109)
	window:SetPos(5, y, screenWidth - 10, screenHeight - y)
	window:SetClass("warning", "huge", huge)
	window:SetStyle("warning", "font-size", options.fontSize.value .. "dp")
	window:SetStyle("warning", "opacity", options.nukeWarningOpacity.value / 100)
end

local function UpdateText()
	window:SetText("warning", WG.Translate("interface", "nuclear_launch_detected"))
end

local function ShowWindow()
	window:Show()
	UpdateColor(1)
	currentlyShown = true
	flashState = 1
	flashTime = 0
end

local function HideWindow()
	window:Hide()
	currentlyShown = false
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function widget:ViewResize()
	UpdateWindow()
end

function widget:Initialize()
	window = RmlWindow.New(widget, {
		name = "NukeLaunchWarningWindow",
		document = "LuaUI/Widgets/rmlui/nuke_warning.rml",
		width = 100,
		height = 100,
		dockable = false,
		tweakDraggable = true,
		tweakResizable = true,
		OnTranslate = UpdateText,
	})
	if not window then
		widgetHandler:RemoveWidget()
		return
	end
	UpdateText()
	UpdateWindow()
end

function widget:Update(dt)
	postInit = true
	if previewShow then
		wantedShown = true
		ShowWindow()
		previewShow = false
	end
	if not currentlyShown then
		return
	end
	
	flashTime = flashTime + dt
	
	if flashTime > FLASH_PERIOD then
		flashTime = flashTime%FLASH_PERIOD
		flashState = 3 - flashState
		if wantedShown then
			UpdateColor(flashState)
		else
			HideWindow()
		end
	end
end

function widget:GameFrame(n)
	if wantedShown ~= (Spring.GetGameRulesParam("recentNukeLaunch") == 1) then
		if wantedShown then
			wantedShown = false
		else
			wantedShown = true
			ShowWindow()
		end
	end
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local function OnOptionChange()
	if window then
		UpdateWindow()
	end
	if postInit then
		previewShow = true
	end
end

options_path = "Settings/HUD Panels/Nuke Warning"
options_order = { "mainlabel", "nukeWarningOpacity", "fontSize", "yOffset", "nukeWarningIsHuge"}

options = {
	mainlabel = {
		name='Nuclear launch warning',
		type='label',
	},
	nukeWarningOpacity = {
		name = "Warning opacity",
		type = "number",
		value = 100,
		min = 1, max = 100, step = 1,
		OnChange = OnOptionChange,
	},
	yOffset = {
		name = "Warning offset",
		type = "number",
		value = 0,
		min = 0, max = 1000,
		step = 5,
		OnChange = OnOptionChange,
	},
	fontSize = {
		name = "Warning size",
		type = "number",
		value = 32,
		min = 32, max = 250,
		step = 1,
		OnChange = OnOptionChange,
	},
	nukeWarningIsHuge = {
		name = "Warn in the middle of the screen",
		type = "bool",
		value = false,
		noHotkey = true,
		OnChange = OnOptionChange,
	},
}