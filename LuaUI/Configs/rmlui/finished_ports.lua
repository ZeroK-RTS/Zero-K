-- RmlUi widgets that can replace a Chili widget without losing anything.
-- [name of the original widget] = name of the RmlUi widget
local ports = {
	["Chili Core Selector"] = "RmlUi Core Selector",
	["Chili Vote Display"] = "RmlUi Vote Display",
	["Chili Chicken Panel"] = "RmlUi Chicken Panel",
	["Chili Nuke Warning"] = "RmlUi Nuke Warning",
	["Chili Rejoining Progress Bar"] = "RmlUi Rejoining Progress Bar",
	["Replay control buttons"] = "RmlUi Replay control buttons",
	["Action Tracking Camera"] = "RmlUi Action Tracking Camera",
	["News Ticker"] = "RmlUi News Ticker",
}

-- RmlUi widgets that draw the windows of an original which stays on.
local views = {
	"RmlUi Music Player",
}

return ports, views
