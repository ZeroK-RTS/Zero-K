-- RmlUi widgets that can replace a Chili widget without losing anything.
-- [name of the original widget] = name of the RmlUi widget
local ports = {
	["Action Tracking Camera"] = "RmlUi Action Tracking Camera",
	["Attrition Counter"] = "RmlUi Attrition Counter",
	["Automatic Tip Dispenser"] = "RmlUi Automatic Tip Dispenser",
	["Cheat Sheet"] = "RmlUi Cheat Sheet",
	["Chili AI Set Start"] = "RmlUi AI Set Start",
	["Chili Chat Bubbles"] = "RmlUi Chat Bubbles",
	["Chili Chicken Panel"] = "RmlUi Chicken Panel",
	["Chili Commander Upgrade"] = "RmlUi Commander Upgrade",
	["Chili Core Selector"] = "RmlUi Core Selector",
	["Chili Crude Player List"] = "RmlUi Crude Player List",
	["Chili Custom Modoptions Info"] = "RmlUi Custom Modoptions Info",
	["Chili Economy Panel Default"] = "RmlUi Economy Panel Default",
	["Chili EndGame Window"] = "RmlUi EndGame Window",
	["Chili Global Commands"] = "RmlUi Global Commands",
	["Chili Inactivity Win"] = "RmlUi Inactivity Win",
	["Chili Integral Menu"] = "RmlUi Integral Menu",
	["Chili Minimap"] = "RmlUi Minimap",
	["Chili Nuke Warning"] = "RmlUi Nuke Warning",
	["Chili Pro Console"] = "RmlUi Pro Console",
	["Chili Rejoining Progress Bar"] = "RmlUi Rejoining Progress Bar",
	["Chili Resource Bars Classic"] = "RmlUi Resource Bars Classic",
	["Chili Selections & CursorTip v2"] = "RmlUi Selections & CursorTip",
	["Chili Share menu v1.24"] = "RmlUi Share menu",
	["Chili Vote Display"] = "RmlUi Vote Display",
	["Clippy Comments"] = "RmlUi Clippy Comments",
	["Context Menu"] = "RmlUi Context Menu",
	["Display Keys 2"] = "RmlUi Display Keys 2",
	["Field Factory Selector"] = "RmlUi Field Factory Selector",
	["Loading failure pop-up"] = "RmlUi Loading failure pop-up",
	["Map Draw Blocker"] = "RmlUi Map Draw Blocker",
	["News Ticker"] = "RmlUi News Ticker",
	["Nubtron 2.0"] = "RmlUi Nubtron 2.0",
	["Replay control buttons"] = "RmlUi Replay control buttons",
	["RoI Tracker"] = "RmlUi RoI Tracker",
	["Save Game Menu"] = "RmlUi Save Game Menu",
	["Startup Info and Selector"] = "RmlUi Startup Info and Selector",
	["Galaxy Battle Handler"] = "RmlUi Galaxy Battle Handler",
	["MessageBoxes ZK"] = "RmlUi MessageBoxes ZK",
	["Objectives"] = "RmlUi Objectives",
	["PlanetWars Info"] = "RmlUi PlanetWars Info",
}

-- RmlUi widgets that draw the windows of an original which stays on.
local views = {
	"RmlUi Defense Range",
	"RmlUi Music Player",
}

return ports, views
