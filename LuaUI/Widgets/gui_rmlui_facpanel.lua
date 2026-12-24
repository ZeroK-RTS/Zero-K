-------------------------------------------------------------------------------

function widget:GetInfo()
  return {
    name      = "RmlUi FactoryPanel",
    desc      = "Factories, their queues and build options (RmlUi version of Chili FactoryPanel).",
    author    = "CarRepairer, Sparkezel",
    date      = "2013-07-06",
    license   = "GNU GPL, v2 or later",
    layer     = 1001,
    enabled   = false,
    replaces  = "Chili FactoryPanel",
  }
end

local factoryList = VFS.Include("LuaUI/Headers/rmlui/factory_list.lua")

-------------------------------------------------------------------------------
-------------------------------------------------------------------------------

local window

local function UpdateOpacity()
	local opacity = options.backgroundOpacity.value
	window.document.style["image-color"] = "rgba(255, 255, 255, " .. math.floor(opacity*255 + 0.5) .. ")"
	window:SetStyle("caption", "display", opacity == 0 and "none" or "block")
end

options_path = 'Settings/HUD Panels/FactoryPanel'
options = {
	buttonsize = {
		type = 'number',
		name = 'Button Size',
		min = 40, max = 100, step=5,
		value = 50,
		OnChange = function() factoryList.Recreate() end,
	},
	
	backgroundOpacity = {
		name = "Background opacity",
		type = "number",
		value = 0.7, min = 0, max = 1, step = 0.01,
		OnChange = UpdateOpacity,
	},
	showAllPlayers = {
		name = "Show All Players",
		type = 'bool',
		desc = 'When spectating, show the factory queues of all players. When disabled, only shows the factory queue of the currently spectated player.',
		value = false,
		OnChange = function() factoryList.UpdateList() end,
	},
	
	showETA = {
		name = "Show ETA",
		type = 'bool',
		desc = 'Show ETA for the unit currently being built.',
		value = true,
		OnChange = function() factoryList.Recreate() end,
	},
	
	showBuildPanel = {
		name = "Show Selected Factory's Units Panel",
		type = 'radioButton',
		value = 'always',
		items = {
			{key = 'always', 		name = 'Always'},
			{key = 'playerOnly', name = 'Only when not spectating'},
			{key = 'never', 			name = 'Never'},
		},
		OnChange = function() factoryList.UpdateSelection(Spring.GetSelectedUnits()) end,
		noHotkey = true,
	},
}

-------------------------------------------------------------------------------
-------------------------------------------------------------------------------

function widget:Initialize()
	window = factoryList.Open({
		name = "facpanel",
		document = "LuaUI/Widgets/rmlui/facpanel.rml",
		enterMessage = "FactoryPanel: Entered Quick Rallypoint mode",
		exitMessage = "FactoryPanel: Exited Quick Rallypoint mode",
		isPanel = true,
		facColor = {1, 1, 1, 1},
		selectedFacColor = {0.8, 0, 0, 1},
		queueColor = {1, 1, 1, 1},
		buttonColor = {0, 0, 0, 0.4},
	})
	if not window then
		widgetHandler:RemoveWidget()
		return
	end
	UpdateOpacity()
end
