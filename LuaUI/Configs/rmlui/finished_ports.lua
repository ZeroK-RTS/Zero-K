-- RmlUi widgets that can replace a Chili widget without losing anything.
-- [name of the original widget] = name of the RmlUi widget
local ports = {
	["Chili Core Selector"] = "RmlUi Core Selector",
	["Chili Vote Display"] = "RmlUi Vote Display",
}

-- RmlUi widgets that draw the windows of an original which stays on.
local views = {
}

-- The file of every widget named above. The widget handler reads it when the widget is turned on.
local files = {
	["RmlUi Core Selector"] = "gui_rmlui_core_selector.lua",
	["RmlUi Vote Display"] = "gui_rmlui_vote.lua",
}

-- Widgets that can't be swapped during a game, only at the next start.
local swapAtStart = {
}

return ports, views, files, swapAtStart
