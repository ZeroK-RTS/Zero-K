-- RmlUi widgets that can replace a Chili widget without losing anything.
-- [name of the original widget] = name of the RmlUi widget
local ports = {
	["Chili Core Selector"] = "RmlUi Core Selector",
	["Chili Vote Display"] = "RmlUi Vote Display",
	["Cheat Sheet"] = "RmlUi Cheat Sheet",
	["Display Keys 2"] = "RmlUi Display Keys 2",
	["Save Game Menu"] = "RmlUi Save Game Menu",
	["Loading failure pop-up"] = "RmlUi Loading failure pop-up",
	["Chili Custom Modoptions Info"] = "RmlUi Custom Modoptions Info",
	["Chili Inactivity Win"] = "RmlUi Inactivity Win",
}

-- RmlUi widgets that draw the windows of an original which stays on.
local views = {
	"RmlUi Defense Range",
}

return ports, views
