-- RmlUi widgets that can replace a Chili widget without losing anything.
-- [name of the original widget] = name of the RmlUi widget
local ports = {
	["Chili Core Selector"] = "RmlUi Core Selector",
	["Chili Vote Display"] = "RmlUi Vote Display",
	["Chili Widget Selector"] = "RmlUi Widget Selector",
	["Local Widgets Config"] = "RmlUi Local Widgets Config",
}

-- RmlUi widgets that draw the windows of an original which stays on.
local views = {
	"RmlUi EPIC Menu",
}

return ports, views
