-- RmlUi widgets that can replace a Chili widget without losing anything.
-- [name of the original widget] = name of the RmlUi widget
local ports = {
	["Chili Core Selector"] = "RmlUi Core Selector",
	["Chili Vote Display"] = "RmlUi Vote Display",
	["Chili Chicken Panel"] = "RmlUi Chicken Panel",
}

-- RmlUi widgets that draw the windows of an original which stays on.
local views = {
}

return ports, views
