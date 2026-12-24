-- RmlUi widgets that can replace a Chili widget without losing anything.
-- [name of the original widget] = name of the RmlUi widget
local ports = {
	["Chili Core Selector"] = "RmlUi Core Selector",
	["Chili Commander Upgrade"] = "RmlUi Commander Upgrade",
	["Startup Info and Selector"] = "RmlUi Startup Info and Selector",
	["Chili AI Set Start"] = "RmlUi AI Set Start",
	["Field Factory Selector"] = "RmlUi Field Factory Selector",
	["Chili Vote Display"] = "RmlUi Vote Display",
}

-- RmlUi widgets that draw the windows of an original which stays on.
local views = {
}

return ports, views
