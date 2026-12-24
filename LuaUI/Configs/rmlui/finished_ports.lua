-- RmlUi widgets that can replace a Chili widget without losing anything.
-- [name of the original widget] = name of the RmlUi widget
local ports = {
	["Chili Core Selector"] = "RmlUi Core Selector",
	["Chili Vote Display"] = "RmlUi Vote Display",
	["Chili Spectator Panels"] = "RmlUi Spectator Panels",
	["Chili Deluxe Player List - Alpha 2.02"] = "RmlUi Deluxe Player List",
}

-- RmlUi widgets that draw the windows of an original which stays on.
local views = {
}

return ports, views
