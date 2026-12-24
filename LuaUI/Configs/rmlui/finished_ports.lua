-- RmlUi widgets that can replace a Chili widget without losing anything.
-- [name of the original widget] = name of the RmlUi widget
local ports = {
	["Chili Core Selector"] = "RmlUi Core Selector",
	["Chili Vote Display"] = "RmlUi Vote Display",
	["Nubtron 2.0"] = "RmlUi Nubtron 2.0",
	["Clippy Comments"] = "RmlUi Clippy Comments",
	["Automatic Tip Dispenser"] = "RmlUi Automatic Tip Dispenser",
}

-- RmlUi widgets that draw the windows of an original which stays on.
local views = {
}

return ports, views
