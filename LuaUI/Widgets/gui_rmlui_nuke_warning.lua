--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

function widget:GetInfo()
  return {
    name      = "RmlUi Nuke Warning",
    desc      = "Displays a warning to players whenever a nuke is launched. (RmlUi port of Chili Nuke Warning)",
    author    = "GoogleFrog",
    date      = "15 August 2015",
    license   = "GNU GPL, v2 or later",
    layer     = 0,
    enabled   = false
  }
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local rmlContext, document, dm

local wantedShown = false
local currentlyShown = false
local flashState = 1
local flashTime = 0
local previewShow = false

local FLASH_PERIOD = 0.4

local MODEL_NAME = "zk_nuke_warning"

local flashStateDefs

local model = {
	caption = "",
	color = "rgba(255, 51, 0, 153)",
	text_shadow = "",
	font_size = "32dp",
	top = "109dp",
	translate = "none",
}

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local function RgbaString(color, opacity)
	return string.format("rgba(%i, %i, %i, %i)",
		math.floor(color[1] * 255), math.floor(color[2] * 255),
		math.floor(color[3] * 255), math.floor(color[4] * 255))
end

local function UpdateFlashStateDefs()
	local opacity = options and options.nukeWarningOpacity and (options.nukeWarningOpacity.value / 100.0) or 0.6

	flashStateDefs = {
		{
			color = {1,0.2,0,opacity},
			shadow = {0.3,0.1,0,opacity},
		},
		{
			color = {0.9,0.6,0.1,opacity},
			shadow = {0.25,0.15,0,opacity},
		}
	}

	model.color = RgbaString(flashStateDefs[1].color, flashStateDefs[1].color[4])
	if dm then dm:__SetDirty("color") end
	model.text_shadow = "0dp 0dp 3dp " .. RgbaString(flashStateDefs[1].shadow, flashStateDefs[1].shadow[4])
	if dm then dm:__SetDirty("text_shadow") end

	if currentlyShown then
		UpdateFont(flashState)
	end
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- Update Text

function UpdateFont(state)
	if not dm then
		return
	end
	local c = flashStateDefs[state].color
	local s = flashStateDefs[state].shadow
	dm.color = RgbaString(c, c[4])
	dm.text_shadow = "0dp 0dp 3dp " .. RgbaString(s, s[4])
	dm.flash_a = (state == 1)
	dm.flash_b = (state == 2)
end

local function UpdateLayout()
	if not dm then
		return
	end
	dm.font_size = options.fontSize.value .. "dp"
	if options.nukeWarningIsHuge.value then
		dm.top = "50%"
		dm.translate = "translate(0px, -50%)"
	else
		dm.top = (options.yOffset.value + 109) .. "dp"
		dm.translate = "none"
	end
end

local function ShowWindow()
	if document then
		document:Show()
	end
	currentlyShown = true
	flashState = 1
	flashTime = 0
end

local function HideWindow()
	if document then
		document:Hide()
	end
	currentlyShown = false
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------

local function languageChanged ()
	if dm then
		dm.caption = WG.Translate ("interface", "nuclear_launch_detected")
	end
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
	WG.ShutdownTranslation(GetInfo().name)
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
	document = rmlContext:LoadDocument("LuaUI/Widgets/rmlui/nuke_warning.rml", widget)
	if not document then
		Spring.Log(widget:GetInfo().name, LOG.ERROR, "failed to load document")
		widgetHandler:RemoveWidget(self)
		return
	end
	document:Hide()

	WG.InitializeTranslation (languageChanged, GetInfo().name)
	model.caption = WG.Translate ("interface", "nuclear_launch_detected")
	if dm then dm:__SetDirty("caption") end
	dm.caption = model.caption
	UpdateFlashStateDefs()
	UpdateLayout()
end

function widget:Update(dt)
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
			UpdateFont(flashState)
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

local function RecreateWindow()
	UpdateFlashStateDefs()
	UpdateLayout()

	if wantedShown then
		ShowWindow()
	end
	if not currentlyShown then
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
		OnChange = RecreateWindow,
	},
	yOffset = {
		name = "Warning offset",
		type = "number",
		value = 0,
		min = 0, max = 1000,
		step = 5,
		OnChange = RecreateWindow,
	},
	fontSize = {
		name = "Warning size",
		type = "number",
		value = 32,
		min = 32, max = 250,
		step = 1,
		OnChange = RecreateWindow,
	},
	nukeWarningIsHuge = {
		name = "Warn in the middle of the screen",
		type = "bool",
		value = false,
		noHotkey = true,
		OnChange = RecreateWindow,
	},
}
