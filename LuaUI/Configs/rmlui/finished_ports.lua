-- RmlUi widgets that can replace a Chili widget without losing anything.
-- [name of the original widget] = name of the RmlUi widget
local ports = {
	["Chili Core Selector"] = "RmlUi Core Selector",
	["Chili Global Commands"] = "RmlUi Global Commands",
	["Chili Minimap"] = "RmlUi Minimap",
	["Chili Vote Display"] = "RmlUi Vote Display",
	["Map Draw Blocker"] = "RmlUi Map Draw Blocker",
}

-- RmlUi widgets that draw the windows of an original which stays on.
local views = {
}

return ports, views
