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
	["Chili Deluxe Player List - Alpha 2.02"] = "RmlUi Deluxe Player List",
	["Chili Economy Panel Default"] = "RmlUi Economy Panel Default",
	["Chili EndGame Window"] = "RmlUi EndGame Window",
	["Chili FactoryBar"] = "RmlUi FactoryBar",
	["Chili FactoryPanel"] = "RmlUi FactoryPanel",
	["Chili Global Commands"] = "RmlUi Global Commands",
	["Chili Inactivity Win"] = "RmlUi Inactivity Win",
	["Chili Integral Menu"] = "RmlUi Integral Menu",
	["Chili Keyboard Menu"] = "RmlUi Keyboard Menu",
	["Chili Minimap"] = "RmlUi Minimap",
	["Chili Nuke Warning"] = "RmlUi Nuke Warning",
	["Chili Pro Console"] = "RmlUi Pro Console",
	["Chili Rejoining Progress Bar"] = "RmlUi Rejoining Progress Bar",
	["Chili Resource Bars Classic"] = "RmlUi Resource Bars Classic",
	["Chili Selections & CursorTip v2"] = "RmlUi Selections & CursorTip",
	["Chili Share menu v1.24"] = "RmlUi Share menu",
	["Chili Spectator Panels"] = "RmlUi Spectator Panels",
	["Chili Vote Display"] = "RmlUi Vote Display",
	["Chili Widget Selector"] = "RmlUi Widget Selector",
	["Clippy Comments"] = "RmlUi Clippy Comments",
	["Context Menu"] = "RmlUi Context Menu",
	["Display Keys 2"] = "RmlUi Display Keys 2",
	["Field Factory Selector"] = "RmlUi Field Factory Selector",
	["Galaxy Battle Handler"] = "RmlUi Galaxy Battle Handler",
	["Loading failure pop-up"] = "RmlUi Loading failure pop-up",
	["Local Widgets Config"] = "RmlUi Local Widgets Config",
	["Map Draw Blocker"] = "RmlUi Map Draw Blocker",
	["MessageBoxes ZK"] = "RmlUi MessageBoxes ZK",
	["News Ticker"] = "RmlUi News Ticker",
	["Nubtron 2.0"] = "RmlUi Nubtron 2.0",
	["Objectives"] = "RmlUi Objectives",
	["PlanetWars Info"] = "RmlUi PlanetWars Info",
	["Replay control buttons"] = "RmlUi Replay control buttons",
	["RoI Tracker"] = "RmlUi RoI Tracker",
	["Save Game Menu"] = "RmlUi Save Game Menu",
	["Startup Info and Selector"] = "RmlUi Startup Info and Selector",
}

-- RmlUi widgets that draw the windows of an original which stays on.
local views = {
	"RmlUi Defense Range",
	"RmlUi Music Player",
	"RmlUi EPIC Menu",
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
