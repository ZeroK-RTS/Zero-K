-------------------------------------------------------------------------------

function widget:GetInfo()
  return {
    name      = "RmlUi FactoryBar",
    desc      = "Factories with their queues or build options (RmlUi version of Chili FactoryBar).",
    author    = "CarRepairer (converted from jK's Buildbar), Sparkezel",
    date      = "2010-11-10",
    license   = "GNU GPL, v2 or later",
    layer     = 1001,
    enabled   = false,
    replaces  = "Chili FactoryBar",
  }
end

local factoryList = VFS.Include("LuaUI/Headers/rmlui/factory_list.lua")

-------------------------------------------------------------------------------
-------------------------------------------------------------------------------

options_path = 'Settings/HUD Panels/FactoryBar'
options = {
	maxVisibleBuilds = {
		type = 'number',
		name = 'Visible Units in Que',
		desc = "The maximum units to show in the factory's queue",
		min = 2, max = 14,
		value = 5,
	},
	
	buttonsize = {
		type = 'number',
		name = 'Button Size',
		min = 40, max = 100, step=5,
		value = 50,
		OnChange = function() factoryList.Recreate() end,
	},
}

-------------------------------------------------------------------------------
-------------------------------------------------------------------------------

function widget:Initialize()
	local window = factoryList.Open({
		name = "facbar",
		document = "LuaUI/Widgets/rmlui/facbar.rml",
		enterMessage = "FactoryBar: Entered easy waypoint mode",
		exitMessage = "FactoryBar: Exited easy waypoint mode",
		facColor = {0, 0, 0, 0.5},
		queueColor = {0, 0.4, 0.4, 0.9},
		buttonColor = {0, 0, 0, 0.5},
	})
	if not window then
		widgetHandler:RemoveWidget()
	end
end
