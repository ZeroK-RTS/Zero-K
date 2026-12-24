-- RmlUi widgets that can replace a Chili widget without losing anything.
-- [name of the original widget] = name of the RmlUi widget
local ports = {
	["Chili Core Selector"] = "RmlUi Core Selector",
	["Chili Vote Display"] = "RmlUi Vote Display",
	["Galaxy Battle Handler"] = "RmlUi Galaxy Battle Handler",
	["MessageBoxes ZK"] = "RmlUi MessageBoxes ZK",
	["Objectives"] = "RmlUi Objectives",
	["PlanetWars Info"] = "RmlUi PlanetWars Info",
}

-- RmlUi widgets that draw the windows of an original which stays on.
local views = {
}

return ports, views
