-- RmlUi widgets that can replace a Chili widget without losing anything.
-- [name of the original widget] = name of the RmlUi widget
local ports = {
	["Chili Chat Bubbles"] = "RmlUi Chat Bubbles",
	["Chili Core Selector"] = "RmlUi Core Selector",
	["Chili Selections & CursorTip v2"] = "RmlUi Selections & CursorTip",
	["Chili Pro Console"] = "RmlUi Pro Console",
	["Chili Crude Player List"] = "RmlUi Crude Player List",
	["Chili Share menu v1.24"] = "RmlUi Share menu",
	["Chili Vote Display"] = "RmlUi Vote Display",
	["Context Menu"] = "RmlUi Context Menu",
	["Attrition Counter"] = "RmlUi Attrition Counter",
	["Chili Core Selector"] = "RmlUi Core Selector",
	["Chili EndGame Window"] = "RmlUi EndGame Window",
	["Chili Vote Display"] = "RmlUi Vote Display",
	["RoI Tracker"] = "RmlUi RoI Tracker",
	["Chili Global Commands"] = "RmlUi Global Commands",
	["Chili Minimap"] = "RmlUi Minimap",
	["Chili Vote Display"] = "RmlUi Vote Display",
	["Map Draw Blocker"] = "RmlUi Map Draw Blocker",
	["Cheat Sheet"] = "RmlUi Cheat Sheet",
	["Display Keys 2"] = "RmlUi Display Keys 2",
	["Save Game Menu"] = "RmlUi Save Game Menu",
	["Loading failure pop-up"] = "RmlUi Loading failure pop-up",
	["Chili Custom Modoptions Info"] = "RmlUi Custom Modoptions Info",
	["Chili Inactivity Win"] = "RmlUi Inactivity Win",
	["Chili Chicken Panel"] = "RmlUi Chicken Panel",
	["Chili Nuke Warning"] = "RmlUi Nuke Warning",
	["Chili Rejoining Progress Bar"] = "RmlUi Rejoining Progress Bar",
	["Replay control buttons"] = "RmlUi Replay control buttons",
	["Action Tracking Camera"] = "RmlUi Action Tracking Camera",
	["News Ticker"] = "RmlUi News Ticker",
	["Nubtron 2.0"] = "RmlUi Nubtron 2.0",
	["Clippy Comments"] = "RmlUi Clippy Comments",
	["Automatic Tip Dispenser"] = "RmlUi Automatic Tip Dispenser",
}

-- RmlUi widgets that draw the windows of an original which stays on.
local views = {
	"RmlUi Defense Range",
	"RmlUi Music Player",
}

return ports, views
