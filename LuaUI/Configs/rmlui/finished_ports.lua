-- RmlUi widgets that can replace a Chili widget without losing anything.
-- [name of the original widget] = name of the RmlUi widget
local ports = {
	["Attrition Counter"] = "RmlUi Attrition Counter",
	["Chili Core Selector"] = "RmlUi Core Selector",
	["Chili EndGame Window"] = "RmlUi EndGame Window",
	["Chili Vote Display"] = "RmlUi Vote Display",
	["RoI Tracker"] = "RmlUi RoI Tracker",
}

-- RmlUi widgets that draw the windows of an original which stays on.
local views = {
}

return ports, views
