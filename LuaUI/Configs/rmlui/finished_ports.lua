-- RmlUi widgets that can replace a Chili widget without losing anything.
-- [name of the original widget] = name of the RmlUi widget
local ports = {
	["Chili Core Selector"] = "RmlUi Core Selector",
	["Chili Economy Panel Default"] = "RmlUi Economy Panel Default",
	["Chili Resource Bars Classic"] = "RmlUi Resource Bars Classic",
	["Chili Vote Display"] = "RmlUi Vote Display",
}

-- RmlUi widgets that draw the windows of an original which stays on.
local views = {
}

return ports, views
