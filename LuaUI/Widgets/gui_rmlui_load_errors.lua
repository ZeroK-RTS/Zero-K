function widget:GetInfo()
	return {
		name    = "RmlUi Loading failure pop-up",
		desc    = "Lets the game fail gracefully instead of crashing (RmlUi version of Loading failure pop-up)",
		author  = "Sprung, Histidine, Sparkezel",
		date    = "2023-08-10",
		license = "GNU GPL, v2 or later",
		layer   = math.huge, -- over any other elements
		enabled = false,
		replaces = "Loading failure pop-up",
	}
end

local RmlWindow = VFS.Include("LuaUI/Headers/rmlui/window.lua")

function widget:Initialize()
	if not UnitDefNames.unitdefs_failed_to_load then
		widgetHandler:RemoveWidget()
		return
	end

	local window = RmlWindow.New(widget, {
		name = "load_errors",
		document = "LuaUI/Widgets/rmlui/load_errors.rml",
		x = 2,
		y = 100,
		width = 950,
		height = 400,
		minWidth = 50,
		minHeight = 50,
		dockable = false,
		draggable = true,
		resizable = true,
	})
	if not window then
		widgetHandler:RemoveWidget()
		return
	end
	window:OnClick("exit", function()
		if Spring.GetMenuName and Spring.GetMenuName() ~= "" then
			Spring.Reload("")
		else
			Spring.SendCommands("quitforce")
		end
	end)
	window:Show()
end
